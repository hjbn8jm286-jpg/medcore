"""统一验证码服务：生成、校验、有效期、错误次数与审计。

登录、注册、找回密码共用同一套实现——差异只在 `purpose`（`login` / `reset`），
它同时参与 challenge 的键与审计记录，因此两类验证码互不串用。

约定：
- 有效期默认 10 分钟；错误次数默认 5 次，用尽即锁定（需重新申请）。
- 成功校验后 challenge 立即删除（一次性）。
- 审计只记用途、结果与**收件人哈希**，不记验证码本身。
"""

from __future__ import annotations

import hmac
from dataclasses import dataclass
from enum import Enum
import secrets
from typing import Callable, Optional


class VerifyOutcome(str, Enum):
    OK = "ok"
    MISMATCH = "mismatch"
    EXPIRED = "expired"
    LOCKED = "locked"
    MISSING = "missing"


@dataclass(frozen=True)
class ChallengeRow:
    identity: str
    hashed: str
    expires: int
    remaining: int


class VerificationService:
    def __init__(self, connection: Callable[[], object], digest: Callable[[str], str],
                 clock: Callable[[], float] = None,
                 code_generator: Callable[[], str] = None,
                 ttl_seconds: int = 600, max_attempts: int = 5,
                 audit: Optional[Callable[[str, str, str], None]] = None,
                 recipient_hash: Optional[Callable[[str], str]] = None):
        import time as _time
        self._connection = connection
        self._digest = digest
        self._clock = clock or (lambda: _time.time())
        self._generate = code_generator or (lambda: f"{secrets.randbelow(1000000):06d}")
        self.ttl_seconds = ttl_seconds
        self.max_attempts = max_attempts
        self._audit = audit or (lambda purpose, outcome, recipient: None)
        self._recipient_hash = recipient_hash or (lambda value: value)

    @staticmethod
    def identity(email: str, purpose: str) -> str:
        return (purpose + ":") + email if purpose != "login" else email

    def issue(self, email: str, purpose: str = "login") -> str:
        code = self._generate()
        identity = self.identity(email, purpose)
        hashed = self._digest(identity + "\0" + code)
        self._connection().execute(
            "INSERT OR REPLACE INTO challenges VALUES(?,?,?,?)",
            (identity, hashed, int(self._clock()) + self.ttl_seconds, self.max_attempts),
        )
        self._audit(purpose, "issued", self._recipient_hash(email))
        return code

    def verify(self, email: str, purpose: str, code: str) -> VerifyOutcome:
        identity = self.identity(email, purpose)
        connection = self._connection()
        row = connection.execute(
            "SELECT hashed,expires,remaining FROM challenges WHERE email=?",
            (identity,),
        ).fetchone()
        if row is None:
            self._audit(purpose, "missing", self._recipient_hash(email))
            return VerifyOutcome.MISSING
        hashed, expires, remaining = row[0], row[1], row[2]
        if int(self._clock()) >= expires:
            connection.execute("DELETE FROM challenges WHERE email=?", (identity,))
            self._audit(purpose, "expired", self._recipient_hash(email))
            return VerifyOutcome.EXPIRED
        if remaining <= 0:
            self._audit(purpose, "locked", self._recipient_hash(email))
            return VerifyOutcome.LOCKED
        if not hmac.compare_digest(hashed, self._digest(identity + "\0" + code)):
            connection.execute("UPDATE challenges SET remaining=remaining-1 WHERE email=?", (identity,))
            self._audit(purpose, "mismatch", self._recipient_hash(email))
            return VerifyOutcome.MISMATCH
        connection.execute("DELETE FROM challenges WHERE email=?", (identity,))
        self._audit(purpose, "verified", self._recipient_hash(email))
        return VerifyOutcome.OK

    def discard(self, email: str, purpose: str) -> None:
        """投递失败时丢弃验证码，行为与旧实现一致：用户可重新申请。"""
        self._connection().execute("DELETE FROM challenges WHERE email=?", (self.identity(email, purpose),))
