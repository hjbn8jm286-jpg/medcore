"""MedCore account API. Run behind an HTTPS reverse proxy with one shared SQLite store."""
import hashlib
import hmac
import os
import re
import urllib.parse
import secrets
import smtplib
import sqlite3
import ssl
import time
from contextlib import contextmanager
from email.message import EmailMessage

import jwt
from email_validator import EmailNotValidError, validate_email
from flask import Flask, abort, g, has_request_context, jsonify, redirect, request
from werkzeug.exceptions import HTTPException
from werkzeug.security import check_password_hash, generate_password_hash

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 16384
# Enable only behind the private Caddy service (API port must not be public).
if os.getenv("MEDCORE_BEHIND_PROXY") == "1":
    from werkzeug.middleware.proxy_fix import ProxyFix
    app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1)
from smtp_delivery import setting
from email_delivery import (EmailDeliveryError, OutgoingEmail, ProviderError,
                            build_email_service)
from verification import VerificationService, VerifyOutcome
secret = setting("MEDCORE_AUTH_SECRET").encode()
if len(secret) < 32:
    raise RuntimeError("MEDCORE_AUTH_SECRET must contain at least 32 bytes")
dummy = generate_password_hash(secrets.token_urlsafe(), method="pbkdf2:sha256:600000")
apple_keys = jwt.PyJWKClient("https://appleid.apple.com/auth/keys")


def digest(value):
    return hmac.new(secret, value.encode(), hashlib.sha256).hexdigest()


def db():
    if "db" not in g:
        g.db = sqlite3.connect(os.environ["MEDCORE_AUTH_DB"], isolation_level=None, timeout=10)
        g.db.row_factory = sqlite3.Row
        g.db.execute("PRAGMA foreign_keys=ON")
    return g.db


@app.teardown_appcontext
def close_db(error):
    if "db" in g:
        g.db.close()


from deploy.backup_sqlite import prepare_renewal_schema

with app.app_context():
    prepare_renewal_schema(db(), os.environ["MEDCORE_AUTH_DB"])
    db().executescript("""
    PRAGMA journal_mode=WAL;
    CREATE TABLE IF NOT EXISTS accounts(id TEXT PRIMARY KEY,email TEXT UNIQUE,password TEXT,apple TEXT UNIQUE,created INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS challenges(email TEXT PRIMARY KEY, hashed TEXT NOT NULL,expires INTEGER NOT NULL,remaining INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS sessions(hashed TEXT PRIMARY KEY,account TEXT NOT NULL REFERENCES accounts(id),expires INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS limits(bucket TEXT PRIMARY KEY,n INTEGER NOT NULL,expires INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS apple_used(code TEXT PRIMARY KEY,expires INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS email_audit(id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL,
        purpose TEXT NOT NULL, provider TEXT NOT NULL, attempt INTEGER NOT NULL, outcome TEXT NOT NULL,
        error_kind TEXT NOT NULL DEFAULT '', latency_ms INTEGER NOT NULL DEFAULT 0, recipient TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS verification_audit(id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL,
        purpose TEXT NOT NULL, outcome TEXT NOT NULL, recipient TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS email_provider_verification(provider TEXT PRIMARY KEY,
        verified_at INTEGER NOT NULL, recipient TEXT NOT NULL);
    """)


@contextmanager
def transaction():
    db().execute("BEGIN IMMEDIATE")
    try:
        yield
        db().execute("COMMIT")
    except BaseException:
        db().execute("ROLLBACK")
        raise


def field(name):
    try:
        body = request.get_json(silent=True)
    except (ValueError, RecursionError, OverflowError):
        abort(400)
    if not isinstance(body, dict):
        abort(400)
    value = body.get(name)
    if not isinstance(value, str) or not value:
        abort(400)
    return value


def mailbox():
    try:
        return validate_email(field("email").strip(), check_deliverability=False, allow_display_name=False,
                              allow_quoted_local=True, allow_domain_literal=True).normalized
    except EmailNotValidError:
        abort(400)


def limit(scope, maximum, seconds):
    now = int(time.time())
    key = digest(scope)
    with transaction():
        db().execute("DELETE FROM limits WHERE expires<=?", (now,))
        db().execute("INSERT INTO limits VALUES(?,1,?) ON CONFLICT(bucket) DO UPDATE SET n=n+1", (key, now+seconds))
        count = db().execute("SELECT n FROM limits WHERE bucket=?", (key,)).fetchone()[0]
    if count > maximum:
        abort(429)


def verification_service():
    """登录、注册、找回密码共用同一个验证码服务。"""
    return VerificationService(
        connection=db,
        digest=digest,
        audit=lambda purpose, outcome, recipient: db().execute(
            "INSERT INTO verification_audit(ts,purpose,outcome,recipient) VALUES(?,?,?,?)",
            (int(time.time()), purpose, outcome, recipient)),
        recipient_hash=lambda value: digest("audit:" + value),
    )


def verified_providers():
    return {row[0] for row in db().execute("SELECT provider FROM email_provider_verification")}


def record_email_audit(row):
    """审计只落用途/通道/结果/耗时/收件人哈希，绝不落验证码或密钥。"""
    db().execute(
        "INSERT INTO email_audit(ts,purpose,provider,attempt,outcome,error_kind,latency_ms,recipient)"
        " VALUES(?,?,?,?,?,?,?,?)",
        (int(time.time()), row.purpose, row.provider, row.attempt, row.outcome,
         row.error_kind, row.latency_ms, row.recipient))


def email_service():
    return build_email_service(
        audit=record_email_audit,
        recipient_hash=lambda value: digest("mail:" + value),
        verified=verified_providers(),
    )


def deliver(address, code, purpose):
    label = "密码重置" if purpose == "reset" else "登录"
    email_service().send(OutgoingEmail(
        to=address,
        subject=f"MedCore {label}验证码",
        text=f"本次{label}验证码为 {code}，十分钟内有效。非本人操作请忽略。",
        purpose=purpose,
    ))


def send_mail(address, code, **options):
    deliver(address, code, options.get("purpose") or ("reset" if options.get("reset") else "login"))


def send_code(address, code, **options):
    send_mail(address, code, **options)


@app.post("/v1/auth/email/code/request")
def request_code():
    return issue_code(reset=False)


@app.post("/v1/auth/email/password/reset/request")
def request_reset():
    return issue_code(reset=True)


def issue_code(reset):
    address = mailbox()
    limit("mail-ip:"+str(request.remote_addr), 20, 3600)
    limit("mail:"+address, 1, 60)
    if reset and not db().execute("SELECT 1 FROM accounts WHERE email=?", (address,)).fetchone():
        return "", 204
    purpose = "reset" if reset else "login"
    # 验证码只生成一次：后续无论切换多少条发信通道都不会重新生成。
    code = verification_service().issue(address, purpose)
    # 仅联测环境：不投递邮件，直接把验证码回显给调用方。
    # 生产部署绝不设置 MEDCORE_TEST_LOGIN，锁死外部不可用。
    if os.environ.get("MEDCORE_TEST_LOGIN") == "1":
        return jsonify(email=address, testCode=code), 200
    try:
        # 保留 reset 走 send_code 的既有分工，测试与监控依赖这个区分。
        if reset:
            send_code(address, code, reset=True, purpose=purpose)
        else:
            send_mail(address, code, purpose=purpose)
    except (EmailDeliveryError, ProviderError, OSError, smtplib.SMTPException, KeyError, ValueError):
        # 所有通道都失败：丢弃本次验证码，让用户可以重新申请（与旧行为一致）。
        verification_service().discard(address, purpose)
        abort(503)
    return "", 204


def session(account):
    token = secrets.token_urlsafe(32)
    now = int(time.time())
    db().execute("DELETE FROM sessions WHERE expires<=?", (now,))
    db().execute("INSERT INTO sessions VALUES(?,?,?)", (digest(token), account, now+30*86400))
    if not has_request_context() or request.headers.get("MedCore-Session-Renewal") != "1":
        return jsonify(userID=account, accessToken=token)
    proof = secrets.token_urlsafe(32)
    db().execute("INSERT INTO session_renewals VALUES(?,?,?)", (digest(token), digest(proof), now))
    return jsonify(userID=account, accessToken=token, renewalProof=proof)


@app.post("/v1/auth/session/renew")
def renew_session():
    proof = field("renewalProof")
    bearer = request.headers.get("Authorization", "")
    if not bearer.startswith("Bearer "):
        abort(401)
    hashed = digest(bearer[7:])
    with transaction():
        row = db().execute("""SELECT s.account,r.proof_hash,r.authenticated_at FROM sessions s
                              JOIN session_renewals r ON r.session_hash=s.hashed
                              WHERE s.hashed=? AND s.expires>?""", (hashed, time.time())).fetchone()
        if not row or not hmac.compare_digest(row["proof_hash"],digest(proof)):
            abort(401)
        expires = min(int(time.time())+30*86400, row["authenticated_at"]+90*86400)
        if expires <= time.time():
            abort(401)
        db().execute("UPDATE sessions SET expires=? WHERE hashed=?", (expires,hashed))
        return jsonify(userID=row["account"], expires=expires)


@app.post("/v1/auth/email/code")
def login_code():
    return verify_code(reset=False)


@app.post("/v1/auth/email/password/reset")
def reset_password():
    return verify_code(reset=True)


def verify_code(reset):
    address, code = mailbox(), field("code")
    if not (code.isascii() and code.isdecimal() and len(code) == 6):
        abort(400)
    password = request.json.get("password")
    if reset and password is None:
        abort(400)
    if password is not None and (not isinstance(password, str) or not 8 <= len(password) <= 256):
        abort(400)
    limit("code-ip:"+str(request.remote_addr), 50, 600)
    purpose = "reset" if reset else "login"
    with transaction():
        outcome = verification_service().verify(address, purpose, code)
        if outcome is VerifyOutcome.OK:
            existing = db().execute("SELECT id,password FROM accounts WHERE email=?", (address,)).fetchone()
            if reset and not existing:
                abort(401)
            if password is not None and existing and existing["password"] and not reset:
                abort(409)
            db().execute("INSERT INTO accounts(id,email,created) VALUES(?,?,?) ON CONFLICT(email) DO NOTHING", (secrets.token_hex(16),address,int(time.time())))
            if password is not None:
                db().execute("UPDATE accounts SET password=? WHERE email=?", (generate_password_hash(password, method="pbkdf2:sha256:600000"),address))
                db().execute("DELETE FROM sessions WHERE account=(SELECT id FROM accounts WHERE email=?)",(address,))
            if reset:
                db().execute("DELETE FROM challenges WHERE email=?", (address,))
                return "", 204
            return session(db().execute("SELECT id FROM accounts WHERE email=?", (address,)).fetchone()[0])
    abort(401)


@app.post("/v1/auth/email/password")
def login_password():
    address, password = mailbox(), field("password")
    limit("pw:"+address, 12, 900)
    limit("pw-ip:"+str(request.remote_addr), 40, 900)
    account = db().execute("SELECT * FROM accounts WHERE email=?", (address,)).fetchone()
    stored = (account["password"] if account else None) or dummy
    if len(password)>256 or not check_password_hash(stored,password) or not account or not account["password"]:
        abort(401)
    with transaction():
        current = db().execute("SELECT password FROM accounts WHERE id=?", (account["id"],)).fetchone()
        if not current or current["password"] != stored:
            abort(401)
        return session(account["id"])


@app.post("/v1/auth/logout")
def logout():
    token = request.headers.get("Authorization", "").removeprefix("Bearer ")
    db().execute("DELETE FROM sessions WHERE hashed=?", (digest(token),))
    return "", 204


def current_account(fresh=False):
    bearer = request.headers.get("Authorization", "")
    if not bearer.startswith("Bearer "):
        abort(401)
    now = time.time()
    row = db().execute("""SELECT a.* FROM accounts a JOIN sessions s ON a.id=s.account
                          LEFT JOIN session_renewals r ON r.session_hash=s.hashed
                          WHERE s.hashed=? AND s.expires>? AND
                          (?=0 OR COALESCE(r.authenticated_at,s.expires-2592000)>?)""",
                       (digest(bearer[7:]), now, int(fresh), now-600)).fetchone()
    if not row:
        abort(401)
    return row


@app.get("/v1/auth/methods")
def account_methods():
    row = current_account()
    return jsonify(userID=row["id"], email=row["email"], apple=bool(row["apple"]))


@app.post("/v1/auth/email/link/request")
@app.post("/v1/auth/email/link")
@app.post("/v1/auth/apple/unlink/request")
@app.post("/v1/auth/apple/unlink")
def configure_with_mail():
    current = current_account(fresh=True)
    attaching = "/email/link" in request.path
    address = mailbox() if attaching else current["email"]
    def eligible(row):
        if not row["apple"] or (attaching and row["email"]) or (not attaching and (not address or row["email"] != address)):
            abort(409)
    eligible(current)
    scope = digest(request.headers["Authorization"])
    identity = "method:" + current["id"] + ":" + digest(("bind" if attaching else "detach") + "\0" + scope + "\0" + address)
    if request.path.endswith("/request"):
        limit("mail-ip:"+str(request.remote_addr), 20, 3600)
        limit("mail:"+address, 1, 60)
        code = f"{secrets.randbelow(1000000):06d}"
        db().execute("DELETE FROM challenges WHERE expires<=?", (time.time(),))
        hashed = digest(identity+"\0"+code)
        db().execute("INSERT OR REPLACE INTO challenges VALUES(?,?,?,5)", (identity, hashed, int(time.time())+600))
        try:
            send_mail(address, code, purpose="绑定邮箱" if attaching else "解绑 Apple 登录")
        except (OSError, smtplib.SMTPException, KeyError, ValueError):
            db().execute("DELETE FROM challenges WHERE email=? AND hashed=?", (identity, hashed))
            abort(503)
        return "", 204
    code = field("code")
    with transaction():
        eligible(current_account(fresh=True))
        row = db().execute("SELECT hashed FROM challenges WHERE email=? AND expires>? AND remaining>0",
                           (identity, time.time())).fetchone()
        if row and hmac.compare_digest(row[0], digest(identity+"\0"+code)):
            if attaching:
                if db().execute("SELECT id FROM accounts WHERE email=?", (address,)).fetchone():
                    abort(409)
                db().execute("UPDATE accounts SET email=? WHERE id=?", (address, current["id"]))
            else:
                db().execute("UPDATE accounts SET apple=NULL WHERE id=?", (current["id"],))
            db().execute("DELETE FROM challenges WHERE email IN (?,?,?)", (identity,address,"reset:"+address))
            db().execute("DELETE FROM sessions WHERE account=? AND hashed<>?", (current["id"],digest(request.headers["Authorization"][7:])))
            return "", 204
        if row:
            db().execute("UPDATE challenges SET remaining=remaining-1 WHERE email=?", (identity,))
    abort(401)


APPLE_WEB_CLIENT = os.getenv("MEDCORE_APPLE_WEB_CLIENT", "app.medcore.web")
APPLE_WEB_CALLBACK = os.getenv("MEDCORE_APPLE_WEB_CALLBACK", "https://api.getmedcore.com/v1/auth/apple/web/callback")
APPLE_PORTAL_RETURN = os.getenv("MEDCORE_APPLE_PORTAL_RETURN", "https://getmedcore.com/auth/apple/finish")
for endpoint in (APPLE_WEB_CALLBACK, APPLE_PORTAL_RETURN):
    if not endpoint.startswith("https://") or not urllib.parse.urlsplit(endpoint).hostname:
        raise ValueError("Apple callback endpoints must use HTTPS")


@app.post("/v1/auth/apple/web/callback")
def apple_web_callback():
    # The app checks state before redeeming the single-use code. Only the
    # originating app holds the raw nonce required for the token exchange.
    state = request.form.get("state", "")
    if state.startswith("desktop."):
        return desktop_apple.browser_callback()
    website = re.fullmatch(r"site\.[A-Za-z0-9_-]{43}", state) is not None
    if not website and not re.fullmatch(r"[A-Fa-f0-9-]{36}", state):
        abort(400)
    params = {"state": state}
    code = request.form.get("code", "")
    if request.form.get("error"):
        params["error"] = "authorization_failed"
    elif code and len(code) <= 2048:
        params["code"] = code
    else:
        abort(400)
    destination = APPLE_PORTAL_RETURN if website else "medcore://apple-login"
    response = redirect(destination + "?" + urllib.parse.urlencode(params), code=303)
    response.headers["Cache-Control"] = "no-store"
    response.headers["Referrer-Policy"] = "no-referrer"
    return response


@app.post("/v1/auth/email/unlink")
@app.post("/v1/auth/apple/link")
@app.post("/v1/auth/apple")
def apple():
    import urllib.parse
    import urllib.request
    binding = request.path.endswith("/link")
    removing_email = request.path.endswith("/unlink")
    if binding or removing_email:
        current_account(fresh=True)
    code, nonce = field("authorizationCode"), field("nonce")
    browser = request.get_json().get("flow") == "web"
    token = None if browser else field("identityToken")
    limit("apple:"+str(request.remote_addr), 30, 600)
    if not all(os.getenv(key) for key in ("APPLE_CLIENT_ID","APPLE_PRIVATE_KEY_FILE","APPLE_TEAM_ID","APPLE_KEY_ID")):
        abort(503)
    client = APPLE_WEB_CLIENT if browser else os.environ["APPLE_CLIENT_ID"]
    def verify(value):
        return jwt.decode(value, apple_keys.get_signing_key_from_jwt(value).key, algorithms=["RS256"],
                          audience=client, issuer="https://appleid.apple.com", options={"require":["exp","iat","sub"]})
    try:
        claims = None if browser else verify(token)
        expected_nonce = hashlib.sha256(nonce.encode()).hexdigest()
        if claims is not None and not hmac.compare_digest(claims.get("nonce",""), expected_nonce):
            abort(401)
        now = int(time.time())
        with open(os.environ["APPLE_PRIVATE_KEY_FILE"]) as f:
            client_secret = jwt.encode({"iss":os.environ["APPLE_TEAM_ID"],"iat":now,"exp":now+300,
                                        "aud":"https://appleid.apple.com","sub":client},f.read(),
                                       algorithm="ES256",headers={"kid":os.environ["APPLE_KEY_ID"]})
        fields = dict(client_id=client,client_secret=client_secret,code=code,grant_type="authorization_code")
        if browser:
            fields["redirect_uri"] = APPLE_WEB_CALLBACK
        form = urllib.parse.urlencode(fields)
        with urllib.request.urlopen("https://appleid.apple.com/auth/token",data=form.encode(),timeout=12) as response:
            import json
            exchanged = verify(json.load(response)["id_token"])
        if browser:
            claims = exchanged
            if not hmac.compare_digest(claims.get("nonce",""), expected_nonce):
                abort(401)
        elif exchanged["sub"] != claims["sub"]:
            abort(401)
    except urllib.error.HTTPError as error:
        if error.code >= 500 or error.code == 429:
            abort(503)
        abort(401)
    except (jwt.exceptions.PyJWKClientConnectionError, jwt.exceptions.InvalidKeyError, OSError):
        abort(503)
    except (jwt.PyJWTError, ValueError):
        abort(401)
    with transaction():
        db().execute("DELETE FROM apple_used WHERE expires<=?", (now,))
        if not db().execute("INSERT OR IGNORE INTO apple_used VALUES(?,?)", (digest(code),claims["exp"])).rowcount:
            abort(401)
        if removing_email:
            current = current_account(fresh=True)
            if current["apple"] != claims["sub"] or not current["email"]:
                abort(409)
            db().execute("DELETE FROM challenges WHERE email IN (?,?)", (current["email"], "reset:"+current["email"]))
            db().execute("UPDATE accounts SET email=NULL,password=NULL WHERE id=?", (current["id"],))
            db().execute("DELETE FROM sessions WHERE account=?", (current["id"],))
            return session(current["id"])
        if binding:
            current = current_account(fresh=True)
            other = db().execute("SELECT id FROM accounts WHERE apple=?", (claims["sub"],)).fetchone()
            if current["apple"] not in (None,claims["sub"]) or (other and other["id"] != current["id"]):
                abort(409)
            db().execute("UPDATE accounts SET apple=? WHERE id=?", (claims["sub"],current["id"]))
            return session(current["id"])
        db().execute("INSERT INTO accounts(id,apple,created) VALUES(?,?,?) ON CONFLICT(apple) DO NOTHING",(secrets.token_hex(16),claims["sub"],now))
        return session(db().execute("SELECT id FROM accounts WHERE apple=?", (claims["sub"],)).fetchone()[0])

from apple_desktop import register as register_apple_desktop
desktop_apple = register_apple_desktop(app, db, transaction, secret, limit)

from google_auth import register as register_google
register_google(app, db, transaction, digest, limit, field, session)

from community import register as register_community
register_community(app, db, transaction, digest, limit)

from announcements import register as register_announcements
register_announcements(app, db, transaction, digest, limit)
from mail_admin import register as register_mail_admin
register_mail_admin(app, db, transaction, digest, limit)

from private_sync import register as register_private_sync
register_private_sync(app, db, transaction, digest, limit)

from private_library import register as register_private_library
register_private_library(app, current_account, transaction, limit=limit)


from portal_account import register as register_portal_account
register_portal_account(app, db, current_account, digest, transaction)


@app.errorhandler(HTTPException)
def json_api_error(err):
    if request.path.startswith("/v1/"):
        name = (err.name or "error").lower().replace(" ", "_")
        return jsonify(error=name, status=err.code), err.code
    return err.get_response()


@app.after_request
def protect_private_responses(response):
    if request.path.startswith(("/v1/auth/", "/v1/account/", "/v1/private-sync/", "/v1/private-library")):
        response.headers["Cache-Control"] = "no-store"
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "no-referrer")
    response.headers.setdefault("Cross-Origin-Opener-Policy", "same-origin")
    response.headers.setdefault("Cross-Origin-Resource-Policy", "same-site")
    if request.path.startswith("/v1/"):
        response.headers.setdefault("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'")
    return response


@app.get("/healthz")
def healthz():
    db().execute("SELECT 1").fetchone()
    return jsonify(status="ok")
