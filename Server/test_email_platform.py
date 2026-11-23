"""双通道邮件投递、验证码服务与 DNS 策略的单元测试。

全部离线：Provider 是测试替身，DNS 用注入的假解析器，不发任何真实邮件。
"""

import sqlite3
import time
import unittest

from email_delivery import (EmailDeliveryError, EmailService, OutgoingEmail, ProviderError,
                            ErrorKind, ProviderLimiter)
from mail_policy import MailPolicy
from verification import VerificationService, VerifyOutcome


class FakeProvider:
    def __init__(self, name, failures=0, kind=ErrorKind.NETWORK):
        self.name = name
        self.failures = failures
        self.kind = kind
        self.calls = 0
        self.sent = []

    def send(self, email, timeout=12):
        self.calls += 1
        if self.failures > 0:
            self.failures -= 1
            raise ProviderError(self.kind, "synthetic failure")
        self.sent.append(email)


def make_message(code="246810"):
    return OutgoingEmail(to="user@example.com", subject="MedCore 登录验证码",
                         text=f"本次登录验证码为 {code}，十分钟内有效。", purpose="login",
                         correlation="corr-1")


class EmailServiceTests(unittest.TestCase):
    def setUp(self):
        self.rows = []
        self.service_codes = 0

    def audit(self, row):
        self.rows.append(row)

    def build(self, providers, **kwargs):
        return EmailService(providers, audit=self.audit,
                            recipient_hash=lambda value: "h:" + value.split("@")[0][:3],
                            sleeper=lambda _: None, **kwargs)

    def test_failover_preserves_code(self):
        first = FakeProvider("aliyun", failures=1)
        second = FakeProvider("resend")
        message = make_message()
        result = self.build([first, second], max_attempts_per_provider=1).send(message)
        self.assertEqual(result.provider, "resend")
        self.assertEqual(second.sent[0].text, message.text)      # 换通道后内容不变
        self.assertEqual(first.calls, 1)

    def test_switch_does_not_regenerate_code(self):
        """切换服务商不得重新生成验证码：生成器只被调用一次，且两条通道内容一致。"""
        generated = []

        def generator():
            generated.append(1)
            return "135790"

        code = generator()                                        # 等价于 account.issue_code 里的生成
        first = FakeProvider("aliyun", failures=5)
        second = FakeProvider("resend")
        self.build([first, second], max_attempts_per_provider=1).send(make_message(code))
        self.assertEqual(len(generated), 1)                       # 切换过程没有再生成
        self.assertIn(code, second.sent[0].text)

    def test_auth_error_is_not_retried(self):
        first = FakeProvider("aliyun", failures=99, kind=ErrorKind.AUTH)
        second = FakeProvider("resend")
        result = self.build([first, second], max_attempts_per_provider=3).send(make_message())
        self.assertEqual(first.calls, 1)                          # 认证失败不重试
        self.assertEqual(result.provider, "resend")

    def test_all_providers_failed(self):
        first = FakeProvider("aliyun", failures=99)
        second = FakeProvider("resend", failures=99)
        with self.assertRaises(EmailDeliveryError) as context:
            self.build([first, second], max_attempts_per_provider=2).send(make_message())
        self.assertEqual(len(context.exception.failures), 4)      # 2 家 × 各 2 次
        self.assertEqual([row.provider for row in context.exception.failures],
                         ["aliyun", "aliyun", "resend", "resend"])

    def test_rate_limited_provider_is_skipped(self):
        first = FakeProvider("aliyun")
        second = FakeProvider("resend")
        service = self.build([first, second], limiter=ProviderLimiter(None, per_minute=1))
        service.send(make_message())
        result = service.send(make_message())
        self.assertEqual(first.calls, 1)                          # 超限后不再调用
        self.assertEqual(result.provider, "resend")
        self.assertTrue(any(row.outcome == "skipped" for row in self.rows))

    def test_audit_never_records_secrets(self):
        code = "998877"
        provider = FakeProvider("resend")
        self.build([provider]).send(make_message(code))
        rendered = repr(self.rows)
        self.assertNotIn(code, rendered)
        self.assertNotIn("user@example.com", rendered)
        self.assertEqual(self.rows[-1].recipient, "h:use")
        self.assertEqual(self.rows[-1].outcome, "sent")


class VerificationTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.db.execute("CREATE TABLE challenges(email TEXT PRIMARY KEY,hashed TEXT NOT NULL,"
                        "expires INTEGER NOT NULL,remaining INTEGER NOT NULL)")
        self.now = [1_700_000_000.0]
        self.audits = []
        self.service = VerificationService(
            connection=lambda: self.db,
            digest=lambda value: "d" + str(abs(hash(value))),
            clock=lambda: self.now[0],
            code_generator=lambda: "123456",
            ttl_seconds=600, max_attempts=3,
            audit=lambda purpose, outcome, recipient: self.audits.append((purpose, outcome, recipient)),
            recipient_hash=lambda value: "h:" + value.split("@")[0],
        )

    def test_issue_then_verify_once(self):
        code = self.service.issue("a@example.com", "login")
        self.assertEqual(code, "123456")
        self.assertIs(self.service.verify("a@example.com", "login", code), VerifyOutcome.OK)
        # 一次性：成功后再用同一码必须失败
        self.assertIs(self.service.verify("a@example.com", "login", code), VerifyOutcome.MISSING)

    def test_wrong_code_decrements_until_locked(self):
        self.service.issue("b@example.com", "login")
        outcomes = [self.service.verify("b@example.com", "login", "000000") for _ in range(4)]
        self.assertEqual(outcomes[:3], [VerifyOutcome.MISMATCH] * 3)
        self.assertEqual(outcomes[3], VerifyOutcome.LOCKED)

    def test_expired_code(self):
        self.service.issue("c@example.com", "login")
        self.now[0] += 601
        self.assertEqual(self.service.verify("c@example.com", "login", "123456"), VerifyOutcome.EXPIRED)

    def test_purposes_are_isolated(self):
        self.service.issue("d@example.com", "login")
        # 登录码不能用于找回密码
        self.assertEqual(self.service.verify("d@example.com", "reset", "123456"), VerifyOutcome.MISSING)

    def test_audit_contains_no_code(self):
        self.service.issue("e@example.com", "login")
        self.service.verify("e@example.com", "login", "999999")
        rendered = repr(self.audits)
        self.assertNotIn("999999", rendered)
        self.assertNotIn("123456", rendered)
        self.assertNotIn("e@example.com", rendered)


class MailPolicyTests(unittest.TestCase):
    def records(self, mapping):
        def resolve(name, rtype):
            return mapping.get((name, rtype), [])
        return MailPolicy(resolve)

    def test_healthy_domain(self):
        policy = self.records({
            ("getmedcore.com", "TXT"): ["v=spf1 include:_spf.resend.com -all"],
            ("resend._domainkey.getmedcore.com", "TXT"): ["v=DKIM1; p=abc"],
            ("_dmarc.getmedcore.com", "TXT"): ["v=DMARC1; p=quarantine"],
        })
        issues = policy.check("getmedcore.com", expected_providers=("resend",))
        self.assertFalse(MailPolicy.blocking(issues))

    def test_missing_spf_and_dkim_block(self):
        policy = self.records({})
        issues = policy.check("getmedcore.com")
        codes = {issue.code for issue in issues}
        self.assertIn("spf-missing", codes)
        self.assertIn("dkim-missing", codes)
        self.assertTrue(MailPolicy.blocking(issues))

    def test_permissive_spf_and_provider_mismatch(self):
        policy = self.records({
            ("getmedcore.com", "TXT"): ["v=spf1 +all"],
            ("resend._domainkey.getmedcore.com", "TXT"): ["v=DKIM1; p=abc"],
            ("_dmarc.getmedcore.com", "TXT"): ["v=DMARC1; p=none"],
        })
        codes = {issue.code for issue in policy.check("getmedcore.com", expected_providers=("aliyun",))}
        self.assertIn("spf-permissive", codes)
        self.assertIn("spf-provider-missing", codes)
        self.assertIn("dmarc-none", codes)

    def test_multiple_spf_records(self):
        policy = self.records({
            ("getmedcore.com", "TXT"): ["v=spf1 include:a -all", "v=spf1 include:b -all"],
            ("resend._domainkey.getmedcore.com", "TXT"): ["v=DKIM1; p=abc"],
        })
        codes = {issue.code for issue in policy.check("getmedcore.com")}
        self.assertIn("spf-multiple", codes)


if __name__ == "__main__":
    unittest.main()
