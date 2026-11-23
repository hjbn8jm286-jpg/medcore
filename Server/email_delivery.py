"""统一邮件投递层：Provider 抽象、双通道故障切换、限流与审计。

设计要点（对应产品要求）：

1. 统一接口：`EmailProvider` 只有 `name` 与 `send(email)`，SMTP 与 HTTP API 都是它的实现。
2. 双通道：默认顺序「阿里云 DirectMail（国内优先）→ Resend（海外与兜底）」。
3. 故障切换：单个 Provider 内先按次数重试（指数退避），仍失败再切下一个；
   认证/配置类错误不重试，直接切走。
4. **不重新生成验证码**：服务只负责投递，验证码由调用方生成后作为纯文本传入；
   切换 Provider 不会触碰验证码。测试用「生成器只被调用一次」锁死这一点。
5. 限流：Provider 级别每分钟上限，超限时该通道被跳过而不是让用户拿 429。
6. 审计：每次尝试落一行，只记用途、Provider、结果、错误类别、耗时与**收件人哈希**，
   绝不记录验证码、密钥或明文邮箱。
"""

from __future__ import annotations

import http.client
import json
import smtplib
import ssl
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from email.message import EmailMessage
from typing import Callable, Iterable, Optional, Protocol


class ErrorKind:
    NETWORK = "network"
    AUTH = "auth"
    RATE_LIMITED = "rate_limited"
    PERMANENT = "permanent"
    CONFIG = "config"


class ProviderError(Exception):
    """Provider 投递失败。`kind` 决定是否值得重试。"""

    def __init__(self, kind: str, detail: str = ""):
        super().__init__(kind)
        self.kind = kind
        # detail 只用于服务端排障，绝不写入审计或日志（可能含服务器原文）。
        self.detail = detail


# 认证/配置错误重试没有意义，直接换通道。
NON_RETRYABLE = {ErrorKind.AUTH, ErrorKind.CONFIG, ErrorKind.PERMANENT}


@dataclass(frozen=True)
class OutgoingEmail:
    to: str
    subject: str
    text: str
    purpose: str
    correlation: str = ""


class EmailProvider(Protocol):
    name: str

    def send(self, email: OutgoingEmail, timeout: float = 12) -> None: ...


class SmtpProvider:
    """SMTP 通道。阿里云 DirectMail 与 Resend 的 SMTP 入口都可用它。"""

    def __init__(self, name: str, host: str, port: int, security: str, user: str,
                 password: str, from_addr: str, smtp_factory: Optional[Callable] = None):
        if security not in ("ssl", "starttls"):
            raise ProviderError(ErrorKind.CONFIG, "SMTP_SECURITY must be ssl or starttls")
        if not 1 <= port <= 65535:
            raise ProviderError(ErrorKind.CONFIG, "invalid SMTP_PORT")
        if not host or not user or not password or not from_addr:
            raise ProviderError(ErrorKind.CONFIG, "missing SMTP credentials")
        self.name = name
        self.host = host
        self.port = port
        self.security = security
        self.user = user
        self._password = password
        self.from_addr = from_addr
        self._smtp_factory = smtp_factory

    def send(self, email: OutgoingEmail, timeout: float = 12) -> None:
        # 表头注入（CR/LF）必须在构造消息时就拦住；email 库会抛 ValueError，
        # 这里统一映射成 CONFIG 错误，调用方按"不重试、换通道"处理。
        for value in (self.from_addr, email.to, email.subject):
            if "\r" in value or "\n" in value:
                raise ProviderError(ErrorKind.CONFIG, "header injection rejected")
        message = EmailMessage()
        message["From"], message["To"], message["Subject"] = self.from_addr, email.to, email.subject
        message.set_content(email.text)
        context = ssl.create_default_context()
        try:
            if self._smtp_factory is not None:
                connection = self._smtp_factory(self, context, timeout)
            elif self.security == "ssl":
                connection = smtplib.SMTP_SSL(self.host, self.port, timeout=timeout, context=context)
            else:
                connection = smtplib.SMTP(self.host, self.port, timeout=timeout)
            with connection as smtp:
                if self.security == "starttls":
                    smtp.ehlo()
                    smtp.starttls(context=context)
                    smtp.ehlo()
                smtp.login(self.user, self._password)
                smtp.send_message(message)
        except smtplib.SMTPAuthenticationError as exc:
            raise ProviderError(ErrorKind.AUTH, str(exc)) from exc
        except (smtplib.SMTPRecipientsRefused, smtplib.SMTPSenderRefused) as exc:
            raise ProviderError(ErrorKind.PERMANENT, str(exc)) from exc
        except (OSError, smtplib.SMTPException, http.client.HTTPException) as exc:
            raise ProviderError(ErrorKind.NETWORK, str(exc)) from exc


class ResendApiProvider:
    """Resend HTTP API 通道。API Key 只从安全配置注入，不落日志。"""

    def __init__(self, name: str, api_key: str, from_addr: str,
                 endpoint: str = "https://api.resend.com/emails",
                 opener: Optional[Callable] = None):
        if not api_key or not from_addr:
            raise ProviderError(ErrorKind.CONFIG, "missing Resend credentials")
        self.name = name
        self._api_key = api_key
        self.from_addr = from_addr
        self.endpoint = endpoint
        self._opener = opener or urllib.request.urlopen

    def send(self, email: OutgoingEmail, timeout: float = 12) -> None:
        body = json.dumps({
            "from": self.from_addr,
            "to": [email.to],
            "subject": email.subject,
            "text": email.text,
        }).encode("utf-8")
        request = urllib.request.Request(self.endpoint, data=body, method="POST", headers={
            "Authorization": "Bearer " + self._api_key,
            "Content-Type": "application/json",
        })
        try:
            with self._opener(request, timeout=timeout) as response:
                response.read()
        except urllib.error.HTTPError as exc:
            kind = {401: ErrorKind.AUTH, 403: ErrorKind.AUTH, 422: ErrorKind.PERMANENT,
                    429: ErrorKind.RATE_LIMITED}.get(exc.code, ErrorKind.NETWORK)
            raise ProviderError(kind, f"HTTP {exc.code}") from exc
        except (urllib.error.URLError, OSError, http.client.HTTPException) as exc:
            raise ProviderError(ErrorKind.NETWORK, str(exc)) from exc


class ProviderLimiter:
    """Provider 级每分钟上限。超限只影响该通道，不影响用户请求本身。"""

    def __init__(self, connection_factory, per_minute: int, clock: Callable[[], float] = time.time):
        self._connect = connection_factory
        self.per_minute = max(1, per_minute)
        self._clock = clock
        self._sent: dict[str, list[float]] = {}

    def allow(self, provider: str) -> bool:
        now = self._clock()
        window = [stamp for stamp in self._sent.get(provider, []) if now - stamp < 60]
        self._sent[provider] = window
        return len(window) < self.per_minute

    def record(self, provider: str) -> None:
        self._sent.setdefault(provider, []).append(self._clock())


@dataclass(frozen=True)
class AuditRow:
    purpose: str
    provider: str
    attempt: int
    outcome: str
    error_kind: str
    latency_ms: int
    recipient: str


@dataclass
class DeliveryResult:
    provider: str
    attempts: int
    latencies_ms: list[int] = field(default_factory=list)


class EmailDeliveryError(Exception):
    def __init__(self, failures: list[AuditRow]):
        super().__init__("all email providers failed")
        self.failures = failures


class EmailService:
    def __init__(self, providers: Iterable[EmailProvider],
                 audit: Callable[[AuditRow], None],
                 recipient_hash: Callable[[str], str],
                 limiter: Optional[ProviderLimiter] = None,
                 clock: Callable[[], float] = time.monotonic,
                 sleeper: Callable[[float], None] = time.sleep,
                 max_attempts_per_provider: int = 2,
                 backoff_seconds: tuple[float, ...] = (0.4, 1.2)):
        self.providers = list(providers)
        if not self.providers:
            raise ProviderError(ErrorKind.CONFIG, "no email provider configured")
        self.audit = audit
        self.recipient_hash = recipient_hash
        self.limiter = limiter
        self.clock = clock
        self.sleeper = sleeper
        self.max_attempts = max(1, max_attempts_per_provider)
        self.backoff = backoff_seconds

    def send(self, email: OutgoingEmail) -> DeliveryResult:
        failures: list[AuditRow] = []
        for provider in self.providers:
            if self.limiter is not None and not self.limiter.allow(provider.name):
                failures.append(self._row(email, provider.name, 0, "skipped", ErrorKind.RATE_LIMITED, 0))
                self.audit(failures[-1])
                continue
            for attempt in range(1, self.max_attempts + 1):
                started = self.clock()
                try:
                    provider.send(email)
                except ProviderError as error:
                    elapsed = int((self.clock() - started) * 1000)
                    row = self._row(email, provider.name, attempt, "failed", error.kind, elapsed)
                    self.audit(row)
                    failures.append(row)
                    if error.kind in NON_RETRYABLE:
                        break
                    if attempt < self.max_attempts:
                        delay = self.backoff[min(attempt - 1, len(self.backoff) - 1)]
                        self.sleeper(delay)
                except Exception:  # Provider 未按约定抛错时也要记审计，不把异常细节带出去
                    elapsed = int((self.clock() - started) * 1000)
                    row = self._row(email, provider.name, attempt, "failed", ErrorKind.NETWORK, elapsed)
                    self.audit(row)
                    failures.append(row)
                else:
                    elapsed = int((self.clock() - started) * 1000)
                    self.audit(self._row(email, provider.name, attempt, "sent", "", elapsed))
                    if self.limiter is not None:
                        self.limiter.record(provider.name)
                    return DeliveryResult(provider=provider.name, attempts=attempt, latencies_ms=[elapsed])
        raise EmailDeliveryError(failures)

    def _row(self, email: OutgoingEmail, provider: str, attempt: int,
             outcome: str, error_kind: str, latency_ms: int) -> AuditRow:
        return AuditRow(purpose=email.purpose, provider=provider, attempt=attempt,
                        outcome=outcome, error_kind=error_kind, latency_ms=latency_ms,
                        recipient=self.recipient_hash(email.to))


def _setting(name: str, default: Optional[str] = None) -> str:
    """与 smtp_delivery.setting 同语义：支持 *_FILE，拒绝换行与同时提供两种形式。"""
    import os
    from pathlib import Path
    filename = os.getenv(name + "_FILE")
    if filename and os.getenv(name):
        raise ProviderError(ErrorKind.CONFIG, "use either " + name + " or its _FILE variant")
    value = Path(filename).read_text().strip() if filename else os.getenv(name, default)
    if value is None or not value or "\r" in value or "\n" in value:
        raise ProviderError(ErrorKind.CONFIG, "missing or invalid " + name)
    return value


def _optional(name: str) -> Optional[str]:
    import os
    from pathlib import Path
    filename = os.getenv(name + "_FILE")
    if filename and os.getenv(name):
        raise ProviderError(ErrorKind.CONFIG, "use either " + name + " or its _FILE variant")
    if filename:
        value = Path(filename).read_text().strip()
    else:
        value = os.getenv(name, "")
    return value or None


def configured_providers(order: Optional[str] = None) -> list:
    """按环境变量装配 Provider。缺配置的通道直接跳过，不阻塞另一条通道。"""
    import os
    sequence = (order if order is not None else os.getenv("EMAIL_PROVIDERS", "aliyun,resend"))
    providers = []
    for raw in sequence.split(","):
        name = raw.strip().lower()
        if not name:
            continue
        try:
            if name == "aliyun":
                providers.append(SmtpProvider(
                    "aliyun",
                    _setting("ALIYUN_DM_SMTP_HOST", "smtpdm.aliyun.com"),
                    int(_setting("ALIYUN_DM_SMTP_PORT", "465")),
                    _setting("ALIYUN_DM_SMTP_SECURITY", "ssl"),
                    _setting("ALIYUN_DM_USER"),
                    _setting("ALIYUN_DM_PASSWORD"),
                    _setting("ALIYUN_DM_FROM"),
                ))
            elif name == "resend":
                providers.append(ResendApiProvider(
                    "resend",
                    _setting("RESEND_API_KEY"),
                    _setting("RESEND_FROM", _setting("SMTP_FROM", None)),
                ))
        except ProviderError:
            # 某条通道没配好时保持可用：另一条仍能发信。
            continue
    return providers


def build_email_service(audit, recipient_hash, verified_only: bool = True,
                        verified: Iterable[str] = (), limiter: Optional[ProviderLimiter] = None) -> EmailService:
    import os
    providers = configured_providers()
    if verified_only and os.getenv("EMAIL_REQUIRE_VERIFIED_PROVIDERS", "1") == "1":
        allowed = set(verified)
        providers = [provider for provider in providers if provider.name in allowed]
    per_minute = int(os.getenv("EMAIL_PROVIDER_PER_MINUTE", "30"))
    return EmailService(providers, audit=audit, recipient_hash=recipient_hash,
                        limiter=limiter or ProviderLimiter(None, per_minute=per_minute))
