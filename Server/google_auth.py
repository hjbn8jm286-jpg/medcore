"""Native Desktop OAuth code + S256 PKCE. No Google tokens are persisted.

Google identity is keyed only by verified issuer/subject, never by email. Linking
requires the same live MedCore session both when starting and finishing a flow.
"""
import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt
from flask import abort, jsonify, request

AUTHORIZATION_ENDPOINT = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token"
GOOGLE_KEYS = jwt.PyJWKClient("https://www.googleapis.com/oauth2/v3/certs", timeout=8)
CLIENT_ID_PATTERN = r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def configured_client():
    client = os.getenv("MEDCORE_GOOGLE_DESKTOP_CLIENT_ID", "")
    return client if re.fullmatch(CLIENT_ID_PATTERN, client) else None


def exchange_code(code, verifier, redirect, client):
    body = urllib.parse.urlencode(dict(client_id=client, code=code,
        code_verifier=verifier, redirect_uri=redirect, grant_type="authorization_code"))
    opener = urllib.request.build_opener(NoRedirect())
    with opener.open(TOKEN_ENDPOINT, data=body.encode(), timeout=12) as response:
        payload = response.read(65537)
    if len(payload) > 65536:
        raise ValueError("Oversized OAuth response")
    token = json.loads(payload).get("id_token")
    if not isinstance(token, str) or not 1 <= len(token) <= 16384:
        raise ValueError("Missing ID token")
    return token


def verify_identity(token, client):
    claims = jwt.decode(token, GOOGLE_KEYS.get_signing_key_from_jwt(token).key,
        algorithms=["RS256"], audience=client,
        issuer=["https://accounts.google.com", "accounts.google.com"],
        options={"require": ["exp", "iat", "iss", "aud", "sub", "nonce"], "strict_aud": True})
    if (not isinstance(claims["sub"], str) or not 1 <= len(claims["sub"]) <= 255
            or not isinstance(claims["nonce"], str)
            or claims.get("azp", client) != client):
        raise ValueError("Invalid Google identity")
    return claims


def register(app, db, transaction, digest, limit, field, session):
    with app.app_context():
        db().executescript("""
        CREATE TABLE IF NOT EXISTS google_identities(
            subject TEXT PRIMARY KEY, account TEXT NOT NULL UNIQUE REFERENCES accounts(id));
        CREATE TABLE IF NOT EXISTS google_flows(
            id TEXT PRIMARY KEY,state TEXT NOT NULL,nonce TEXT NOT NULL,challenge TEXT NOT NULL,
            redirect TEXT NOT NULL,client TEXT NOT NULL,expires INTEGER NOT NULL,
            account TEXT REFERENCES accounts(id),session TEXT);
        CREATE TABLE IF NOT EXISTS google_used(code TEXT PRIMARY KEY,expires INTEGER NOT NULL);
        """)

    def current_session():
        bearer = request.headers.get("Authorization", "")
        if not bearer.startswith("Bearer ") or len(bearer) > 512 or not bearer.isascii():
            abort(401)
        hashed = digest(bearer[7:])
        row = db().execute("""SELECT s.account FROM sessions s LEFT JOIN session_renewals r
                              ON r.session_hash=s.hashed WHERE s.hashed=? AND s.expires>?
                              AND COALESCE(r.authenticated_at,s.expires-2592000)>?""",
                           (hashed, time.time(), time.time()-600)).fetchone()
        if row is None:
            abort(401)
        return row["account"], hashed

    @app.after_request
    def private_auth_response(response):
        if request.path.startswith("/v1/auth/google"):
            response.headers["Cache-Control"] = "no-store"
            response.headers["Pragma"] = "no-cache"
        return response

    @app.post("/v1/auth/google/start")
    @app.post("/v1/auth/google/link/start")
    def google_start():
        client = configured_client()
        if client is None:
            abort(503)
        limit("google-start:"+str(request.remote_addr), 30, 600)
        redirect, challenge = field("redirectURI"), field("codeChallenge")
        # A Desktop app client permits an ephemeral loopback port. No remote,
        # localhost/DNS, arbitrary path, userinfo, fragments or extra queries.
        if not re.fullmatch(r"http://127\.0\.0\.1:[0-9]{1,5}/", redirect):
            abort(400)
        port = int(redirect.rsplit(":", 1)[1][:-1])
        if not port or not 1024 <= port <= 65535 or not re.fullmatch(r"[A-Za-z0-9_-]{43}", challenge):
            abort(400)
        account, bearer = current_session() if "/link/" in request.path else (None, None)
        flow, state, nonce = (secrets.token_urlsafe(32) for _ in range(3))
        now = int(time.time())
        with transaction():
            db().execute("DELETE FROM google_flows WHERE expires<=?", (now,))
            db().execute("INSERT INTO google_flows VALUES(?,?,?,?,?,?,?,?,?)",
                (digest(flow), digest(state), digest(nonce), challenge, redirect, client, now+300, account, bearer))
        url = AUTHORIZATION_ENDPOINT + "?" + urllib.parse.urlencode(dict(
            client_id=client, redirect_uri=redirect, response_type="code", scope="openid",
            state=state, nonce=nonce, code_challenge=challenge,
            code_challenge_method="S256", prompt="select_account"))
        return jsonify(flowID=flow, state=state, authorizationURL=url)

    @app.post("/v1/auth/google/complete")
    @app.post("/v1/auth/google/link/complete")
    def google_complete():
        client = configured_client()
        if client is None:
            abort(503)
        limit("google-complete:"+str(request.remote_addr), 60, 600)
        flow, state, code, verifier = (field(k) for k in ("flowID", "state", "code", "codeVerifier"))
        if (not re.fullmatch(r"[\x21-\x7e]{1,4096}", code)
                or not flow.isascii() or not state.isascii()
                or not 1 <= len(flow) <= 128 or not 1 <= len(state) <= 128
                or not re.fullmatch(r"[A-Za-z0-9._~-]{43,128}", verifier)):
            abort(400)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
        binding = "/link/" in request.path
        account, bearer = current_session() if binding else (None, None)
        now = int(time.time())
        # Consume before outbound I/O, including unsuccessful attempts. Concurrent
        # completion cannot redeem the same flow twice, even across workers.
        with transaction():
            row = db().execute("SELECT * FROM google_flows WHERE id=?", (digest(flow),)).fetchone()
            db().execute("DELETE FROM google_flows WHERE id=?", (digest(flow),))
        if (not row or row["expires"] <= now or row["client"] != client
                or row["account"] != account or row["session"] != bearer
                or not hmac.compare_digest(row["state"], digest(state))
                or not hmac.compare_digest(row["challenge"], challenge)):
            abort(401)
        try:
            claims = verify_identity(exchange_code(code, verifier, row["redirect"], client), client)
            if not hmac.compare_digest(row["nonce"], digest(claims["nonce"])):
                abort(401)
        except urllib.error.HTTPError as error:
            abort(401 if error.code == 400 else 503)
        except (jwt.PyJWKClientConnectionError, urllib.error.URLError, TimeoutError, OSError):
            abort(503)
        except (jwt.PyJWTError, ValueError, TypeError, KeyError, AttributeError):
            abort(401)
        with transaction():
            # Linking must still be authenticated after the network exchange.
            if binding and current_session() != (account, bearer):
                abort(401)
            db().execute("DELETE FROM google_used WHERE expires<=?", (now,))
            if not db().execute("INSERT OR IGNORE INTO google_used VALUES(?,?)", (digest(code), now+600)).rowcount:
                abort(401)
            other = db().execute("SELECT account FROM google_identities WHERE subject=?", (claims["sub"],)).fetchone()
            if binding:
                linked = db().execute("SELECT subject FROM google_identities WHERE account=?", (account,)).fetchone()
                if (other and other["account"] != account) or (linked and linked["subject"] != claims["sub"]):
                    abort(409)
                db().execute("INSERT OR IGNORE INTO google_identities VALUES(?,?)", (claims["sub"], account))
            elif other:
                account = other["account"]
            else:
                account = secrets.token_hex(16)
                db().execute("INSERT INTO accounts(id,created) VALUES(?,?)", (account, now))
                db().execute("INSERT INTO google_identities VALUES(?,?)", (claims["sub"], account))
            return session(account)
