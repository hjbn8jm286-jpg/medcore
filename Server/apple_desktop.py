"""Opt-in Apple browser return for native clients which cannot register a URI handler."""
import hashlib
import hmac
import os
import re
import secrets
import time

from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from flask import abort, jsonify, make_response, request


class DesktopApple:
    selector = re.compile(r"[A-Za-z0-9_-]{43}")
    challenge = re.compile(r"[a-f0-9]{64}")
    ttl = 120
    capacity = 128

    def __init__(self, db, transaction, secret, limit):
        self.db, self.transaction, self.limit = db, transaction, limit
        self.enabled = os.getenv("MEDCORE_APPLE_DESKTOP_ENABLED") == "1"
        self.preview_hash = os.getenv("MEDCORE_APPLE_DESKTOP_PREVIEW_SHA256", "")
        raw_until = os.getenv("MEDCORE_APPLE_DESKTOP_PREVIEW_UNTIL", "")
        if bool(self.preview_hash) != bool(raw_until) or (self.preview_hash and
                (not self.challenge.fullmatch(self.preview_hash) or not re.fullmatch(r"[0-9]{10}", raw_until))):
            raise ValueError("Desktop Apple preview settings are invalid")
        self.preview_until = int(raw_until) if raw_until else None
        self.aead = AESGCM(hmac.digest(secret, b"MedCore/apple-desktop/v1", "sha256"))
        if self.enabled:
            self.db().execute("""CREATE TABLE IF NOT EXISTS apple_desktop_flows(
                id TEXT PRIMARY KEY, state TEXT UNIQUE NOT NULL, proof TEXT NOT NULL,
                expires INTEGER NOT NULL, status INTEGER NOT NULL DEFAULT 0, envelope BLOB)""")

    def require_enabled(self, browser=False):
        if not self.enabled or (self.preview_until and time.time() >= self.preview_until):
            abort(404)
        if self.preview_hash and not browser:
            header = request.headers.get("Authorization", "")
            if not header.startswith("Bearer ") or not self.challenge.fullmatch(header[7:]):
                abort(404)
            candidate = hashlib.sha256(header[7:].encode("ascii")).hexdigest()
            if not hmac.compare_digest(candidate, self.preview_hash):
                abort(404)

    def status(self):
        self.require_enabled()
        if not all(os.getenv(key) for key in ("APPLE_CLIENT_ID", "APPLE_PRIVATE_KEY_FILE", "APPLE_TEAM_ID", "APPLE_KEY_ID")):
            abort(503)
        return "", 204

    def prune(self, now):
        self.db().execute("DELETE FROM apple_desktop_flows WHERE expires<=?", (now,))

    @staticmethod
    def body(*fields):
        data = request.get_json(silent=True)
        if not isinstance(data, dict) or set(data) != set(fields) or not all(isinstance(v, str) for v in data.values()):
            abort(400)
        return data

    def prepare(self):
        self.require_enabled()
        data = self.body("challenge")
        if not self.challenge.fullmatch(data["challenge"]):
            abort(400)
        self.limit("desktop-apple-prepare:" + str(request.remote_addr), 12, 120)
        now = int(time.time())
        transaction_id = secrets.token_urlsafe(32)
        state = "desktop." + secrets.token_urlsafe(32)
        with self.transaction():
            self.prune(now)
            if self.db().execute("SELECT count(*) FROM apple_desktop_flows").fetchone()[0] >= self.capacity:
                abort(429)
            self.db().execute("INSERT INTO apple_desktop_flows(id,state,proof,expires) VALUES(?,?,?,?)",
                              (transaction_id, state, data["challenge"], now + self.ttl))
        return jsonify(transaction=transaction_id, state=state, expiresIn=self.ttl), 201

    def browser_callback(self):
        self.require_enabled(browser=True)
        form = request.form
        if any(len(form.getlist(key)) > 1 for key in ("state", "code", "error")):
            abort(400)
        state = form.get("state", "")
        code, denied = form.get("code"), bool(form.get("error"))
        if not state.startswith("desktop.") or not self.selector.fullmatch(state[8:]):
            abort(400)
        if denied and code is not None:
            abort(400)
        if not denied and (not code or len(code) > 2048 or any(not 33 <= ord(c) <= 126 for c in code)):
            abort(400)
        self.limit("desktop-apple-return:" + str(request.remote_addr), 30, 120)
        now = int(time.time())
        with self.transaction():
            self.prune(now)
            row = self.db().execute("SELECT id FROM apple_desktop_flows WHERE state=? AND status=0", (state,)).fetchone()
            if not row:
                abort(404)
            sealed = None
            if not denied:
                iv = secrets.token_bytes(12)
                sealed = iv + self.aead.encrypt(iv, code.encode("ascii"), row["id"].encode("ascii"))
            self.db().execute("UPDATE apple_desktop_flows SET status=?,envelope=? WHERE id=?",
                              (2 if denied else 1, sealed, row["id"]))
        # Return no authorization result or flow identifiers to the browser page.
        response = make_response("""<!doctype html><meta charset="utf-8"><title>MedCore</title>
<p>Return to the MedCore app to finish.</p><p>请返回 MedCore 完成登录。</p>""")
        response.headers.update({"Referrer-Policy": "no-referrer", "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'"})
        return response

    def claim(self):
        self.require_enabled()
        data = self.body("transaction", "verifier")
        if not all(self.selector.fullmatch(v) for v in data.values()):
            abort(404)
        self.limit("desktop-apple-claim:" + str(request.remote_addr), 180, 120)
        tx = data["transaction"]
        proof = hashlib.sha256(data["verifier"].encode("ascii")).hexdigest()
        now = int(time.time())
        with self.transaction():
            self.prune(now)
            row = self.db().execute("SELECT proof,status,envelope FROM apple_desktop_flows WHERE id=?", (tx,)).fetchone()
            if not row or not hmac.compare_digest(proof, row["proof"]):
                abort(404)
            if row["status"] == 0:
                return "", 202, {"Retry-After": "2"}
            self.db().execute("DELETE FROM apple_desktop_flows WHERE id=?", (tx,))
        if row["status"] == 2:
            return jsonify(status="denied")
        sealed = row["envelope"]
        code = self.aead.decrypt(sealed[:12], sealed[12:], tx.encode("ascii")).decode("ascii")
        return jsonify(status="ready", authorizationCode=code)


def register(app, db, transaction, secret, limit):
    with app.app_context():
        broker = DesktopApple(db, transaction, secret, limit)
    app.add_url_rule("/v1/auth/apple/desktop/prepare", view_func=broker.prepare, methods=["POST"])
    app.add_url_rule("/v1/auth/apple/desktop/claim", view_func=broker.claim, methods=["POST"])
    app.add_url_rule("/v1/auth/apple/desktop/status", view_func=broker.status, methods=["GET"])
    return broker
