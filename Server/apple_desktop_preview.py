"""Short-lived opt-in Apple desktop preview on a private container network.

Its DB is separate and temporary. It never performs Apple token exchange. Legacy
callback requests are forwarded unchanged to the original account API.
"""
import hmac
import os
import sqlite3
import time
import urllib.error
import urllib.request
from contextlib import contextmanager

from flask import Flask, abort, g, make_response, request
from werkzeug.middleware.proxy_fix import ProxyFix
from apple_desktop import DesktopApple

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 16384
app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1)
key = bytes.fromhex(os.environ["MEDCORE_APPLE_PREVIEW_SEAL_KEY"])
assert len(key) == 32
DB = os.getenv("MEDCORE_APPLE_PREVIEW_DB", "/tmp/desktop-preview.sqlite")
if not DB.startswith("/tmp/") or ".." in DB.split("/"):
    raise ValueError("Preview data must remain in private temporary storage")

def db():
    if "db" not in g:
        g.db = sqlite3.connect(DB, timeout=6, isolation_level=None)
        g.db.row_factory = sqlite3.Row
    return g.db

@app.teardown_appcontext
def close(_error):
    if "db" in g:
        g.db.close()

@contextmanager
def transaction():
    sql = db()
    sql.execute("BEGIN IMMEDIATE")
    try:
        yield
        sql.execute("COMMIT")
    except BaseException:
        sql.execute("ROLLBACK")
        raise

def limit(scope, maximum, seconds):
    bucket = hmac.digest(key, scope.encode(), "sha256")
    now = int(time.time())
    with transaction():
        db().execute("DELETE FROM preview_limits WHERE expires<=?", (now,))
        db().execute("INSERT INTO preview_limits VALUES(?,1,?) ON CONFLICT(bucket) DO UPDATE SET n=n+1",
                     (bucket, now+seconds))
        count = db().execute("SELECT n FROM preview_limits WHERE bucket=?", (bucket,)).fetchone()[0]
    if count > maximum:
        abort(429)

class Preview(DesktopApple):
    def status(self):
        self.require_enabled()
        return "", 204

with app.app_context():
    db().execute("CREATE TABLE IF NOT EXISTS preview_limits(bucket BLOB PRIMARY KEY,n INTEGER,expires INTEGER)")
    preview = Preview(db, transaction, key, limit)
    if not preview.enabled or not preview.preview_hash or not preview.preview_until or not time.time() < preview.preview_until <= time.time()+3600:
        raise RuntimeError("This preview service requires an active key and expires within an hour.")

app.add_url_rule("/v1/auth/apple/desktop/prepare", view_func=preview.prepare, methods=["POST"])
app.add_url_rule("/v1/auth/apple/desktop/claim", view_func=preview.claim, methods=["POST"])
app.add_url_rule("/v1/auth/apple/desktop/status", view_func=preview.status, methods=["GET"])

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_args, **_kwargs):
        return None

relay = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

@app.post("/v1/auth/apple/web/callback")
def apple_return():
    raw = request.get_data(cache=True)
    if any(value.startswith("desktop.") for value in request.form.getlist("state")):
        return preview.browser_callback()
    headers = {h: request.headers[h] for h in ("Content-Type", "Accept") if h in request.headers}
    headers.update({"X-Forwarded-For": request.remote_addr or "127.0.0.1",
                    "X-Forwarded-Proto": "https", "X-Forwarded-Host": "api.getmedcore.com"})
    target = "http://api:8000/v1/auth/apple/web/callback"
    req = urllib.request.Request(target, data=raw, headers=headers, method="POST")
    try:
        upstream = relay.open(req, timeout=3)
    except urllib.error.HTTPError as exc:
        upstream = exc
    except (OSError, ValueError):
        abort(502)
    with upstream:
        payload = upstream.read(65537)
        if len(payload) > 65536:
            abort(502)
        reply = make_response(payload, upstream.code)
        for field in ("Location", "Content-Type", "Referrer-Policy"):
            if field in upstream.headers:
                reply.headers[field] = upstream.headers[field]
        return reply

@app.after_request
def protect(reply):
    reply.headers["Cache-Control"] = "no-store"
    reply.headers.setdefault("Referrer-Policy", "no-referrer")
    return reply

@app.get("/healthz")
def health():
    db().execute("SELECT 1")
    return "", 204
