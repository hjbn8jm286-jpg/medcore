"""邮件投递的真实网络层集成测试。

不连外网、不发真实邮件：
- Resend 适配器打到一个本地 HTTP 服务，验证 Authorization 头、请求体与失败码处理；
- SMTP 适配器用注入的假连接，验证消息头与登录调用；
- 两者组合验证"前一通道失败 → 自动切到后一通道"。
"""

import json
import os
import threading
import unittest
from unittest.mock import patch
from email.message import EmailMessage
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from email_delivery import (ErrorKind, EmailService, OutgoingEmail, ProviderError, ResendApiProvider,
                            SmtpProvider)
from mail_policy import MailPolicy


class RecordingServer:
    """本地 HTTP 服务：记录请求，按预设状态码返回。"""

    def __init__(self, status=200):
        self.requests = []
        self.status = status
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                body = self.rfile.read(length).decode("utf-8")
                outer.requests.append({
                    "path": self.path,
                    "authorization": self.headers.get("Authorization"),
                    "content_type": self.headers.get("Content-Type"),
                    "body": json.loads(body) if body else None,
                })
                payload = json.dumps({"id": "test-id"}).encode()
                self.send_response(outer.status)
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.server.shutdown()
        self.server.server_close()


def message(code="246810"):
    return OutgoingEmail(to="user@example.com", subject="MedCore 登录验证码",
                         text=f"本次登录验证码为 {code}，十分钟内有效。", purpose="login")


class FailingProvider:
    name = "aliyun"

    def __init__(self, kind=ErrorKind.NETWORK):
        self.kind = kind
        self.calls = 0

    def send(self, email, timeout=12):
        self.calls += 1
        raise ProviderError(self.kind, "synthetic")


class SucceedingProvider:
    name = "aliyun"

    def __init__(self):
        self.calls = 0
        self.sent = []

    def send(self, email, timeout=12):
        self.calls += 1
        self.sent.append(email)


class ResendIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.audit = []

    def service(self, providers):
        return EmailService(providers, audit=self.audit.append,
                            recipient_hash=lambda value: "h", sleeper=lambda _: None,
                            max_attempts_per_provider=1)

    def test_resend_adapter_posts_expected_payload(self):
        with RecordingServer(status=200) as server:
            provider = ResendApiProvider("resend", "re_test_key", "verify@getmedcore.com",
                                         endpoint=f"http://127.0.0.1:{server.port}/emails")
            result = self.service([provider]).send(message("135790"))
            self.assertEqual(result.provider, "resend")
            self.assertEqual(len(server.requests), 1)
            request = server.requests[0]
            self.assertEqual(request["authorization"], "Bearer re_test_key")
            self.assertEqual(request["content_type"], "application/json")
            self.assertEqual(request["body"]["to"], ["user@example.com"])
            self.assertEqual(request["body"]["from"], "verify@getmedcore.com")
            self.assertIn("135790", request["body"]["text"])
            # 审计里不得出现密钥或验证码
            rendered = repr(self.audit)
            self.assertNotIn("re_test_key", rendered)
            self.assertNotIn("135790", rendered)

    def test_rate_limited_response_is_classified(self):
        with RecordingServer(status=429) as server:
            provider = ResendApiProvider("resend", "re_test_key", "verify@getmedcore.com",
                                         endpoint=f"http://127.0.0.1:{server.port}/emails")
            with self.assertRaises(Exception) as context:
                self.service([provider]).send(message())
            failures = getattr(context.exception, "failures", [])
            self.assertTrue(failures)
            self.assertEqual(failures[0].error_kind, ErrorKind.RATE_LIMITED)

    def test_failover_reaches_resend_after_smtp_failure(self):
        with RecordingServer(status=200) as server:
            smtp = FailingProvider(ErrorKind.NETWORK)
            resend = ResendApiProvider("resend", "re_test_key", "verify@getmedcore.com",
                                       endpoint=f"http://127.0.0.1:{server.port}/emails")
            result = self.service([smtp, resend]).send(message("222333"))
            self.assertEqual(smtp.calls, 1)
            self.assertEqual(result.provider, "resend")
            self.assertIn("222333", server.requests[0]["body"]["text"])

    def test_auth_failure_switches_without_retry(self):
        with RecordingServer(status=401) as server:
            resend = ResendApiProvider("resend", "re_bad", "verify@getmedcore.com",
                                       endpoint=f"http://127.0.0.1:{server.port}/emails")
            helper = SucceedingProvider()
            service = EmailService([resend, helper], audit=self.audit.append,
                                   recipient_hash=lambda value: "h", sleeper=lambda _: None,
                                   max_attempts_per_provider=3)
            result = service.send(message())
            self.assertEqual(len(server.requests), 1)     # 401 不重试
            self.assertEqual(helper.calls, 1)             # 直接切到下一通道
            self.assertEqual(result.provider, "aliyun")


class SmtpProviderTests(unittest.TestCase):
    class FakeSmtp:
        def __init__(self):
            self.logged_in = None
            self.sent = []

        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

        def ehlo(self):
            pass

        def starttls(self, context=None):
            pass

        def login(self, user, password):
            self.logged_in = (user, password)

        def send_message(self, message):
            self.sent.append(message)

    def test_message_headers_and_login(self):
        fake = self.FakeSmtp()
        provider = SmtpProvider("aliyun", "smtpdm.aliyun.com", 465, "ssl",
                                "verify@getmedcore.com", "dm-secret", "verify@getmedcore.com",
                                smtp_factory=lambda provider, context, timeout: fake)
        provider.send(message("445566"))
        self.assertEqual(fake.logged_in, ("verify@getmedcore.com", "dm-secret"))
        sent: EmailMessage = fake.sent[0]
        self.assertEqual(sent["To"], "user@example.com")
        self.assertEqual(sent["From"], "verify@getmedcore.com")
        self.assertIn("445566", sent.get_content())

    def test_starttls_order_before_auth(self):
        calls = []

        class RecordingSmtp:
            def __enter__(self): return self
            def __exit__(self, *exc): return False
            def ehlo(self): calls.append("ehlo")
            def starttls(self, context=None): calls.append("starttls")
            def login(self, user, password): calls.append("login")
            def send_message(self, message): calls.append("send_message")

        provider = SmtpProvider("aliyun", "smtp.example.com", 587, "starttls",
                                "u", "p", "from@x.com",
                                smtp_factory=lambda provider, context, timeout: RecordingSmtp())
        provider.send(message())
        self.assertEqual(calls, ["ehlo", "starttls", "ehlo", "login", "send_message"])

    def test_rejects_header_injection(self):
        provider = SmtpProvider("aliyun", "smtp.example.com", 465, "ssl",
                                "u", "p", "from@x.com")
        bad = OutgoingEmail(to="a@example.com\r\nBcc: evil@example.com",
                            subject="s", text="t", purpose="login")
        with self.assertRaises(ProviderError) as context:
            provider.send(bad)
        self.assertEqual(context.exception.kind, ErrorKind.CONFIG)

    def test_tls_failure_never_authenticates(self):
        logged = []

        class BrokenTls:
            def __enter__(self): return self
            def __exit__(self, *exc): return False
            def ehlo(self): pass
            def starttls(self, context=None): raise OSError("tls handshake failed")
            def login(self, user, password): logged.append("login")
            def send_message(self, message): logged.append("send")

        provider = SmtpProvider("aliyun", "smtp.example.com", 587, "starttls",
                                "u", "p", "from@x.com",
                                smtp_factory=lambda provider, context, timeout: BrokenTls())
        with self.assertRaises(ProviderError):
            provider.send(message())
        self.assertEqual(logged, [])       # TLS 失败绝不应走到认证

    def test_rejects_plaintext_security(self):
        with self.assertRaises(ProviderError):
            SmtpProvider("aliyun", "h", 25, "plain", "u", "p", "f@x.com")


if __name__ == "__main__":
    unittest.main()


class MailPolicyAlignmentTests(unittest.TestCase):
    """策略检查必须与"实际配置的通道/选择器"对齐，否则会误报。"""

    class _Resolver:
        def __init__(self, records):
            self.records = records

        def __call__(self, name, rtype):
            return self.records.get((name, rtype), [])

    def test_aliyun_only_spf_does_not_complain_about_resend(self):
        resolver = self._Resolver({
            ("mail.example.test", "TXT"): ["v=spf1 include:spf1.dm.aliyun.com -all"],
            ("aliyun-cn-hangzhou._domainkey.mail.example.test", "TXT"): ["v=DKIM1; k=rsa; p=abc"],
            ("_dmarc.mail.example.test", "TXT"): ["v=DMARC1; p=none"],
        })
        issues = MailPolicy(resolver).check("mail.example.test", expected_providers=("aliyun",))
        codes = {issue.code for issue in issues}
        self.assertNotIn("spf-provider-missing", codes)
        self.assertNotIn("dkim-missing", codes)

    def test_missing_provider_still_reported(self):
        resolver = self._Resolver({
            ("mail.example.test", "TXT"): ["v=spf1 include:spf1.dm.aliyun.com -all"],
            ("aliyun-cn-hangzhou._domainkey.mail.example.test", "TXT"): ["v=DKIM1; k=rsa; p=abc"],
        })
        issues = MailPolicy(resolver).check("mail.example.test", expected_providers=("resend",))
        self.assertIn("spf-provider-missing", {issue.code for issue in issues})

    def test_selectors_can_be_overridden_by_env(self):
        resolver = self._Resolver({
            ("custom._domainkey.example.test", "TXT"): ["v=DKIM1; k=rsa; p=abc"],
        })
        with patch.dict(os.environ, {"DKIM_SELECTORS": "custom"}, clear=False):
            issues = MailPolicy(resolver).check("example.test")
        self.assertNotIn("dkim-missing", {issue.code for issue in issues})
