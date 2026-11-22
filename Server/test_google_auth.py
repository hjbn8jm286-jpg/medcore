"""Offline tests: real RSA/JWT validation, mocked Google token transport/JWKS only."""
import base64
import hashlib
import os
import io
import concurrent.futures
import threading
import secrets
import sys
import tempfile
import time
import types
import unittest
import urllib.error
import urllib.parse
from unittest.mock import patch

import jwt
from cryptography.hazmat.primitives.asymmetric import rsa

if "account" not in sys.modules:
    folder = tempfile.TemporaryDirectory()
    os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=folder.name+"/accounts.sqlite")
import account
import google_auth

# Synthetic test fixture only; no real OAuth credentials or production tokens.
CLIENT = "123456789-testfixture.apps.googleusercontent.com"
PRIVATE = rsa.generate_private_key(public_exponent=65537, key_size=2048)
OTHER_PRIVATE = rsa.generate_private_key(public_exponent=65537, key_size=2048)


class GoogleTest(unittest.TestCase):
    def setUp(self):
        self.client = account.app.test_client()
        self.env = patch.dict(os.environ, MEDCORE_GOOGLE_DESKTOP_CLIENT_ID=CLIENT)
        self.env.start(); self.addCleanup(self.env.stop)
        self.keys = patch.object(google_auth.GOOGLE_KEYS, "get_signing_key_from_jwt", return_value=types.SimpleNamespace(key=PRIVATE.public_key()))
        self.keys.start(); self.addCleanup(self.keys.stop)
        with account.app.app_context():
            account.db().execute("DELETE FROM limits")
        self.subject = secrets.token_hex(16)

    def start(self, token=None, **changes):
        verifier = secrets.token_urlsafe(32)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
        fields = dict(redirectURI="http://127.0.0.1:54321/", codeChallenge=challenge)
        fields.update(changes)
        response = self.client.post("/v1/auth/google/" + ("link/" if token else "") + "start", json=fields,
                                    headers=self.auth(token))
        return response, verifier

    def flow(self, token=None):
        response, verifier = self.start(token)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.headers["Cache-Control"], "no-store")
        data = response.json
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(data["authorizationURL"]).query)
        self.assertEqual(query["scope"], ["openid"])
        self.assertEqual(query["response_type"], ["code"])
        self.assertEqual(query["code_challenge_method"], ["S256"])
        data["nonce"] = query["nonce"][0]
        data["verifier"] = verifier
        return data

    def signed(self, flow, **changes):
        now = int(time.time())
        claims = dict(iss="https://accounts.google.com", aud=CLIENT, iat=now, exp=now+300, sub=self.subject, nonce=flow["nonce"])
        claims.update(changes)
        return jwt.encode(claims, PRIVATE, algorithm="RS256")

    def auth(self, token):
        return {"Authorization": "Bearer " + token} if token else {}

    def complete(self, flow, token=None, identity=None, **changes):
        fields = dict(flowID=flow["flowID"], state=flow["state"], code=secrets.token_urlsafe(32), codeVerifier=flow["verifier"])
        fields.update(changes)
        with patch.object(google_auth, "exchange_code", return_value=identity or self.signed(flow)) as exchange:
            response = self.client.post("/v1/auth/google/" + ("link/" if token else "") + "complete", json=fields, headers=self.auth(token))
        return response, exchange

    def email_session(self):
        email = secrets.token_hex(12) + "@example.com"
        with patch.object(account, "send_mail") as mail:
            self.assertEqual(self.client.post("/v1/auth/email/code/request", json=dict(email=email)).status_code, 204)
            code = mail.call_args.args[1]
        response = self.client.post("/v1/auth/email/code", json=dict(email=email, code=code))
        self.assertEqual(response.status_code, 200)
        return email, response.json

    def test_disabled_by_default_and_malformed_json(self):
        from deploy.preflight import validate
        from test_preflight import FIXTURE
        for value in ["", "not-an-oauth-client"]:
            with patch.dict(os.environ, MEDCORE_GOOGLE_DESKTOP_CLIENT_ID=value):
                self.assertEqual(self.start()[0].status_code, 503)
        with patch.dict(os.environ, {**FIXTURE, "MEDCORE_GOOGLE_DESKTOP_CLIENT_ID": "invalid"}, clear=True):
            self.assertTrue(any("Google" in error for error in validate()))
        with patch.dict(os.environ, {**FIXTURE, "MEDCORE_GOOGLE_DESKTOP_CLIENT_ID": CLIENT}, clear=True):
            self.assertEqual(validate(), [])
        self.assertEqual(self.client.post("/v1/auth/google/start", json=[]).status_code, 400)
        self.assertEqual(self.client.post("/v1/auth/google/complete", json={"email":"admin@example.com", "sub":"admin", "identityToken":"forged"}).status_code, 400)

    def test_hostile_completions_are_client_errors(self):
        flow = self.flow()
        fields = dict(flowID=flow["flowID"], state=flow["state"], code="code", codeVerifier=flow["verifier"])
        for name, value in [("flowID", "\ud800"), ("state", "\ud800"), ("code", "\ud800"),
                            ("code", "code\r\n"), ("code", "x"*4097), ("codeVerifier", []), ("state", None)]:
            with self.subTest(name=name):
                response = self.client.post("/v1/auth/google/complete", json=dict(fields, **{name:value}))
                self.assertEqual(response.status_code, 400)

    def test_redirect_rejections(self):
        for redirect in ["https://evil.example/", "http://localhost:54321/", "http://127.0.0.1:0/", "http://127.0.0.1:80/",
                         "http://127.0.0.1:99999/", "http://127.0.0.1:54321/callback", "http://127.0.0.1:54321/?x=y",
                         "http://127.0.0.1:54321/#x", "http://user@127.0.0.1:54321/"]:
            with self.subTest(redirect=redirect):
                self.assertEqual(self.start(redirectURI=redirect)[0].status_code, 400)
        self.assertEqual(self.start(codeChallenge="plain")[0].status_code, 400)

    def test_state_and_pkce_rejection_consumes_flow(self):
        for change in [dict(state="wrong-state"), dict(codeVerifier="x"*43)]:
            flow = self.flow()
            rejected, exchange = self.complete(flow, **change)
            self.assertEqual(rejected.status_code, 401); exchange.assert_not_called()
            self.assertEqual(self.complete(flow)[0].status_code, 401)

    def test_expired_flow_and_client_rotation(self):
        flow = self.flow()
        with account.app.app_context():
            account.db().execute("UPDATE google_flows SET expires=0 WHERE id=?", (account.digest(flow["flowID"]),))
        response, exchange = self.complete(flow)
        self.assertEqual(response.status_code, 401); exchange.assert_not_called()
        flow = self.flow()
        with patch.dict(os.environ, MEDCORE_GOOGLE_DESKTOP_CLIENT_ID="987654321-other.apps.googleusercontent.com"):
            self.assertEqual(self.complete(flow)[0].status_code, 401)

    def test_signed_claim_rejections(self):
        for change in [dict(iss="https://evil.example"), dict(aud="another-client"), dict(aud=[CLIENT,"other"]),
                       dict(exp=int(time.time())-1), dict(iat=int(time.time())+600), dict(sub=""), dict(sub=12),
                       dict(nonce="wrong"), dict(nonce=None), dict(azp="another-client")]:
            with self.subTest(change=change):
                flow = self.flow()
                self.assertEqual(self.complete(flow, identity=self.signed(flow, **change))[0].status_code, 401)

    def test_invalid_signature_and_algorithm_and_missing_claims(self):
        for mode in ["signature", "algorithm", "nonce", "exp", "sub", "iat", "aud", "iss"]:
            with self.subTest(mode=mode):
                flow = self.flow()
                claims = jwt.decode(self.signed(flow), options={"verify_signature":False})
                if mode in claims: del claims[mode]
                token = (jwt.encode(claims, OTHER_PRIVATE, algorithm="RS256") if mode == "signature" else
                         jwt.encode(claims, "sufficient-length-test-fixture-key", algorithm="HS256") if mode == "algorithm" else
                         jwt.encode(claims, PRIVATE, algorithm="RS256"))
                self.assertEqual(self.complete(flow, identity=token)[0].status_code, 401)

    def test_success_uses_current_sessions_sync_and_logout(self):
        flow = self.flow()
        response, exchange = self.complete(flow)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(set(response.json), {"userID", "accessToken"})
        args = exchange.call_args.args
        self.assertEqual(args[1:], (flow["verifier"], "http://127.0.0.1:54321/", CLIENT))
        user, token = response.json["userID"], response.json["accessToken"]
        self.assertEqual(self.complete(flow)[0].status_code, 401)
        again = self.complete(self.flow())[0]
        self.assertEqual(again.json["userID"], user)
        self.assertNotEqual(again.json["accessToken"], token)
        self.assertEqual(self.client.post("/v1/auth/device", json=dict(deviceID="google-mac"), headers=self.auth(token)).status_code, 204)
        pull = dict(userID=user, deviceID="google-mac", cursor="", limit=100)
        self.assertEqual(self.client.post("/v1/private-sync/pull", json=pull, headers=self.auth(token)).status_code, 200)
        self.assertEqual(self.client.post("/v1/private-sync/pull", json=dict(pull, userID="another"), headers=self.auth(token)).status_code, 403)
        self.assertEqual(self.client.post("/v1/auth/logout", headers=self.auth(token)).status_code, 204)
        self.assertEqual(self.client.post("/v1/private-sync/pull", json=pull, headers=self.auth(token)).status_code, 401)

    def test_same_email_never_links_and_explicit_link_preserves_account(self):
        email, current = self.email_session()
        flow = self.flow()
        response = self.complete(flow, identity=self.signed(flow, email=email, email_verified=True))[0]
        self.assertNotEqual(response.json["userID"], current["userID"])
        # Already bound to a different MedCore account: conflict, never merges.
        self.assertEqual(self.complete(self.flow(current["accessToken"]), token=current["accessToken"])[0].status_code, 409)
        self.subject = secrets.token_hex(16)
        flow = self.flow(current["accessToken"])
        linked = self.complete(flow, token=current["accessToken"])[0]
        self.assertEqual(linked.status_code, 200)
        self.assertEqual(linked.json["userID"], current["userID"])
        self.assertEqual(self.complete(self.flow())[0].json["userID"], current["userID"])
        self.subject = secrets.token_hex(16)
        self.assertEqual(self.complete(self.flow(current["accessToken"]), token=current["accessToken"])[0].status_code, 409)

    def test_link_requires_same_live_session_and_mode(self):
        _, current = self.email_session()
        _, other = self.email_session()
        flow = self.flow(current["accessToken"])
        self.assertEqual(self.complete(flow, token=other["accessToken"])[0].status_code, 401)
        self.assertEqual(self.complete(self.flow(current["accessToken"]))[0].status_code, 401)
        self.assertEqual(self.complete(self.flow(), token=current["accessToken"])[0].status_code, 401)
        flow = self.flow(current["accessToken"])
        self.client.post("/v1/auth/logout", headers=self.auth(current["accessToken"]))
        self.assertEqual(self.complete(flow, token=current["accessToken"])[0].status_code, 401)
        self.assertEqual(self.start("invalid")[0].status_code, 401)

    def test_revocation_during_exchange(self):
        _, current = self.email_session()
        flow = self.flow(current["accessToken"])
        def exchange(*args):
            with account.app.app_context():
                account.db().execute("DELETE FROM sessions WHERE hashed=?", (account.digest(current["accessToken"]),))
            return self.signed(flow)
        with patch.object(google_auth, "exchange_code", side_effect=exchange):
            fields = dict(flowID=flow["flowID"], state=flow["state"], code="revoked-code", codeVerifier=flow["verifier"])
            response = self.client.post("/v1/auth/google/link/complete", json=fields, headers=self.auth(current["accessToken"]))
        self.assertEqual(response.status_code, 401)

    def test_code_replay_across_flows(self):
        self.assertEqual(self.complete(self.flow(), code="same-code")[0].status_code, 200)
        self.assertEqual(self.complete(self.flow(), code="same-code")[0].status_code, 401)

    def test_provider_failure_closed(self):
        for error, status in [(urllib.error.URLError("offline"), 503), (ValueError("malformed token"), 401)]:
            flow = self.flow()
            with patch.object(google_auth, "exchange_code", side_effect=error):
                fields = dict(flowID=flow["flowID"], state=flow["state"], code="provider-failure", codeVerifier=flow["verifier"])
                response = self.client.post("/v1/auth/google/complete", json=fields)
            self.assertEqual(response.status_code, status)
            self.assertEqual(self.complete(flow)[0].status_code, 401)


    def test_apple_session_link_keeps_apple_and_sync_owner(self):
        user, apple_subject = secrets.token_hex(16), secrets.token_hex(16)
        with account.app.app_context():
            account.db().execute("INSERT INTO accounts(id,apple,created) VALUES(?,?,?)", (user, apple_subject, int(time.time())))
            token = account.session(user).json["accessToken"]
        linked = self.complete(self.flow(token), token=token)[0]
        self.assertEqual(linked.status_code, 200)
        self.assertEqual(linked.json["userID"], user)
        with account.app.app_context():
            self.assertEqual(account.db().execute("SELECT apple FROM accounts WHERE id=?", (user,)).fetchone()[0], apple_subject)
        google_token = self.complete(self.flow())[0].json["accessToken"]
        self.assertEqual(self.client.post("/v1/auth/device", json=dict(deviceID="apple-google-mac"), headers=self.auth(google_token)).status_code, 204)
        from test_private_sync import record
        body = dict(userID=user, deviceID="apple-google-mac", records=[record(userID=user, deviceID="apple-google-mac")])
        self.assertEqual(self.client.post("/v1/private-sync/push", json=body, headers=self.auth(google_token)).status_code, 200)
        # The original Apple-issued session can read the identical private account.
        pull = dict(userID=user, deviceID="apple-google-mac", cursor="", limit=100)
        result = self.client.post("/v1/private-sync/pull", json=pull, headers=self.auth(token))
        self.assertEqual(result.status_code, 200)
        self.assertEqual(len(result.json["records"]), 1)
        self.assertEqual(result.json["records"][0]["userID"], user)

    def test_concurrent_completion_exchanges_only_once(self):
        flow = self.flow()
        fields = dict(flowID=flow["flowID"], state=flow["state"], code="concurrent-code", codeVerifier=flow["verifier"])
        entered, release = threading.Event(), threading.Event()
        def exchange(*args):
            entered.set()
            if not release.wait(5): raise RuntimeError("test synchronization timeout")
            return self.signed(flow)
        def complete():
            return account.app.test_client().post("/v1/auth/google/complete", json=fields).status_code
        with patch.object(google_auth, "exchange_code", side_effect=exchange) as mocked:
            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
                first = executor.submit(complete)
                try:
                    self.assertTrue(entered.wait(5))
                    self.assertEqual(executor.submit(complete).result(timeout=5), 401)
                finally:
                    release.set()
                self.assertEqual(first.result(timeout=5), 200)
            self.assertEqual(mocked.call_count, 1)

    def test_token_transport_contract_and_size_limit(self):
        def fake_open(url, data, timeout):
            self.assertEqual(url, "https://oauth2.googleapis.com/token")
            self.assertEqual(timeout, 12)
            fields = urllib.parse.parse_qs(data.decode())
            self.assertEqual(fields, dict(client_id=[CLIENT], code=["authorization-code"], code_verifier=["verifier"],
                redirect_uri=["http://127.0.0.1:54321/"], grant_type=["authorization_code"]))
            return io.BytesIO(b'{"id_token":"signed-token"}')
        opener = types.SimpleNamespace(open=fake_open)
        with patch.object(google_auth.urllib.request, "build_opener", return_value=opener) as factory:
            self.assertEqual(google_auth.exchange_code("authorization-code", "verifier", "http://127.0.0.1:54321/", CLIENT), "signed-token")
            self.assertIsInstance(factory.call_args.args[0], google_auth.NoRedirect)
        for payload in [b"[]", b"{}", b"not-json", b"x"*65537, b'{"id_token":123}']:
            with self.subTest(payload_size=len(payload)):
                with patch.object(google_auth.urllib.request, "build_opener", return_value=types.SimpleNamespace(open=lambda *a, **kw: io.BytesIO(payload))):
                    with self.assertRaises((ValueError, AttributeError)):
                        google_auth.exchange_code("code", "verifier", "http://127.0.0.1:54321/", CLIENT)
        self.assertIsNone(google_auth.NoRedirect().redirect_request(None, None, 302, "redirect", {}, "https://evil.example"))

    def test_rate_limits(self):
        for _ in range(30): self.assertEqual(self.start()[0].status_code, 200)
        self.assertEqual(self.start()[0].status_code, 429)
