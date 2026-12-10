"""Exercise the native Apple exchange offline using ephemeral signing keys."""
import hashlib
import io
import json
import os
import secrets
import tempfile
import time
import unittest
import urllib.parse
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import jwt
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, NoEncryption

from test_account import account


class NativeAppleLoginTest(unittest.TestCase):
    def test_signed_exchange_and_returning_user(self):
        issuer = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        signing = ec.generate_private_key(ec.SECP256R1())
        nonce = secrets.token_urlsafe()
        app_id = "app.medcore.mac"
        now = int(time.time())
        subject = secrets.token_hex(16)
        claims = dict(iss="https://appleid.apple.com", aud=app_id, iat=now, exp=now+300,
                      sub=subject, email="relay@privaterelay.appleid.com", is_private_email=True, nonce=hashlib.sha256(nonce.encode()).hexdigest())
        token = jwt.encode(claims, issuer, algorithm="RS256")
        def exchange(url, data, timeout):
            fields = urllib.parse.parse_qs(data.decode())
            self.assertEqual(url, "https://appleid.apple.com/auth/token")
            self.assertEqual(fields["client_id"], [app_id])
            secret = jwt.decode(fields["client_secret"][0], signing.public_key(), algorithms=["ES256"],
                                audience="https://appleid.apple.com", issuer="test-team")
            self.assertEqual(secret["sub"], app_id)
            return io.BytesIO(json.dumps({"id_token":token}).encode())
        with tempfile.TemporaryDirectory() as directory:
            key = Path(directory)/"key"
            key.write_bytes(signing.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()))
            settings = dict(APPLE_CLIENT_ID=app_id, APPLE_PRIVATE_KEY_FILE=str(key), APPLE_KEY_ID="test-key", APPLE_TEAM_ID="test-team")
            with patch.dict(os.environ, settings), patch.object(account.apple_keys, "get_signing_key_from_jwt", return_value=SimpleNamespace(key=issuer.public_key())), patch("urllib.request.urlopen", side_effect=exchange):
                http = account.app.test_client()
                def login():
                    return http.post("/v1/auth/apple",json=dict(identityToken=token, authorizationCode=secrets.token_hex(12), nonce=nonce))
                first = login()
                self.assertEqual(first.status_code, 200)
                self.assertTrue(first.json["accessToken"])
                self.assertEqual(login().json["userID"], first.json["userID"])
                self.assert_mail_binding(http, first.json, token, nonce)
                key.unlink()
                self.assertEqual(login().status_code, 503)

    def test_web_callback_and_exchange(self):
        http = account.app.test_client()
        state = "5DA450E2-F342-45B8-A151-3E0E1CF89B93"
        path = "/v1/auth/apple/web/callback"
        self.assertEqual(http.post(path, data={"code":"x"}).status_code, 400)
        back = http.post(path, data={"state":state,"code":"one+time","redirect_uri":"https://example.org"})
        self.assertEqual(back.status_code, 303)
        location = urllib.parse.urlsplit(back.headers["Location"])
        self.assertEqual((location.scheme, location.netloc), ("medcore", "apple-login"))
        self.assertEqual(urllib.parse.parse_qs(location.query), {"state":[state],"code":["one+time"]})
        self.assertEqual(back.headers["Cache-Control"], "no-store")
        issuer = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        signing = ec.generate_private_key(ec.SECP256R1())
        raw = secrets.token_urlsafe(32)
        subject = secrets.token_hex(16)
        now = int(time.time())
        claims = dict(iss="https://appleid.apple.com", aud=account.APPLE_WEB_CLIENT, sub=subject,
                      exp=now+300, iat=now, nonce=hashlib.sha256(raw.encode()).hexdigest())
        def exchange(url, data, timeout):
            fields = urllib.parse.parse_qs(data.decode())
            self.assertEqual(fields["client_id"], [account.APPLE_WEB_CLIENT])
            self.assertEqual(fields["redirect_uri"], [account.APPLE_WEB_CALLBACK])
            return io.BytesIO(json.dumps({"id_token":jwt.encode(claims,issuer,algorithm="RS256")}).encode())
        with tempfile.TemporaryDirectory() as directory:
            key = Path(directory)/"signing.pem"
            key.write_bytes(signing.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()))
            env = dict(APPLE_CLIENT_ID="app.medcore.mac", APPLE_PRIVATE_KEY_FILE=str(key), APPLE_KEY_ID="key", APPLE_TEAM_ID="team")
            with patch.dict(os.environ, env), patch.object(account.apple_keys, "get_signing_key_from_jwt", return_value=SimpleNamespace(key=issuer.public_key())), patch("urllib.request.urlopen", side_effect=exchange):
                def login(nonce, code):
                    return http.post("/v1/auth/apple",json=dict(flow="web",authorizationCode=code,nonce=nonce))
                self.assertEqual(login("wrong", "wrong-nonce").status_code, 401)
                email = "web-link@example.com"
                with patch.object(account, "send_mail") as mail:
                    issued = http.post("/v1/auth/email/code/request", json={"email": email})
                    self.assertEqual(issued.status_code, 204)
                    mailbox = http.post("/v1/auth/email/code", json={"email": email, "code": mail.call_args.args[1]})
                self.assertEqual(mailbox.status_code, 200)
                headers = {"Authorization": "Bearer " + mailbox.json["accessToken"]}
                linked = http.post("/v1/auth/apple/link", headers=headers,
                                   json=dict(flow="web", authorizationCode="web-link", nonce=raw))
                self.assertEqual(linked.status_code, 200)
                self.assertEqual(linked.json["userID"], mailbox.json["userID"])
                first = login(raw, "first-web-code")
                self.assertEqual(first.status_code, 200)
                self.assertEqual(first.json["userID"], mailbox.json["userID"])
                state = http.get("/v1/auth/methods", headers=headers)
                self.assertEqual(state.json, dict(userID=mailbox.json["userID"], email=email, apple=True))
                self.assertEqual(login(raw, "first-web-code").status_code, 401)
                self.assertEqual(login(raw, "next-web-code").json["userID"], first.json["userID"])
                removed = http.post("/v1/auth/email/unlink", headers=headers,
                                    json=dict(flow="web", authorizationCode="remove-email", nonce=raw))
                self.assertEqual(removed.status_code, 200)
                self.assertEqual(removed.json["userID"], first.json["userID"])
                self.assertEqual(http.get("/v1/auth/methods", headers=headers).status_code, 401)
                apple_headers = {"Authorization": "Bearer " + removed.json["accessToken"]}
                path = "/v1/auth/email/link"
                with patch("account.time.time", return_value=now + 61), patch.object(account, "send_mail") as mail:
                    self.assertEqual(http.post(path + "/request", headers=apple_headers, json={"email": email}).status_code, 204)
                    proof = {"email": email, "code": mail.call_args.args[1]}
                    self.assertEqual(http.post(path, headers=apple_headers, json=proof).status_code, 204)
                with patch("account.time.time", return_value=now + 122), patch.object(account, "send_mail") as mail:
                    self.assertEqual(http.post("/v1/auth/email/code/request", json={"email": email}).status_code, 204)
                    restored = http.post("/v1/auth/email/code", json={"email": email, "code": mail.call_args.args[1]})
                self.assertEqual(restored.status_code, 200)
                self.assertEqual(restored.json["userID"], first.json["userID"])
                claims["aud"] = env["APPLE_CLIENT_ID"]
                self.assertEqual(login(raw, "wrong-audience").status_code, 401)

    def assert_mail_binding(self, http, first, token, nonce):
        address = "binding-private@example.com"
        headers = {"Authorization": "Bearer " + first["accessToken"]}
        def call(path, fields=None, auth=None):
            return http.post("/v1/auth/" + path, json=fields or {}, headers=headers if auth is None else auth)
        def apple_fields():
            return dict(identityToken=token, authorizationCode=secrets.token_hex(12), nonce=nonce)
        def mail_code(path, email):
            with patch.object(account, "send_mail") as mail:
                self.assertEqual(call(path, {"email":email}).status_code, 204)
                return mail.call_args.args[1]
        state = http.get("/v1/auth/methods", headers=headers).json
        self.assertEqual(state, dict(userID=first["userID"], email=None, apple=True))
        self.assertEqual(call("email/unlink", apple_fields()).status_code, 409)
        # Register the address from the token as an independent mailbox account.
        relay = "relay@privaterelay.appleid.com"
        second = call("email/code", dict(email=relay, code=mail_code("email/code/request",relay))).json
        self.assertNotEqual(first["userID"], second["userID"])
        second_auth = {"Authorization":"Bearer "+second["accessToken"]}
        self.assertEqual(call("apple/link", apple_fields(), second_auth).status_code,409)
        code = mail_code("email/link/request",address)
        data = dict(email=address,code=code)
        self.assertEqual(call("email/code",data).status_code,401)
        self.assertEqual(call("email/link",data,{}).status_code,401)
        self.assertEqual(call("email/link",data).status_code,204)
        self.assertEqual(call("email/link",data).status_code,409)
        with patch("account.time.time", return_value=time.time()+61):
            signed = call("email/code",dict(email=address,code=mail_code("email/code/request",address))).json
        self.assertEqual(signed["userID"], first["userID"])
        from test_private_sync import record
        def data(path, fields, auth):
            return http.post("/v1/"+path, json=fields, headers=auth)
        email_auth = {"Authorization":"Bearer "+signed["accessToken"]}
        mac = dict(userID=first["userID"],deviceID="binding-mac")
        tablet = dict(userID=first["userID"],deviceID="binding-tablet")
        for device, credential in ((mac,headers),(tablet,email_auth)):
            self.assertEqual(data("auth/device",device,credential).status_code,204)
        note = record(**mac, entity="annotation", payload="bm90ZQ==")
        self.assertEqual(data("private-sync/push",dict(**mac,records=[note]),headers).status_code,200)
        pulled = data("private-sync/pull",dict(**tablet,cursor="",limit=10),email_auth)
        self.assertEqual([(r["id"],r["payload"]) for r in pulled.json["records"]],[(note["id"],note["payload"])])
        detached = call("email/unlink", apple_fields())
        self.assertEqual(detached.status_code,200)
        self.assertEqual(detached.json["userID"], first["userID"])
        self.assertEqual(http.get("/v1/auth/methods",headers=headers).status_code,401)
        headers["Authorization"] = "Bearer "+detached.json["accessToken"]
        with patch("account.time.time", return_value=time.time()+130):
            code = mail_code("email/link/request", address)
            self.assertEqual(call("email/link",dict(email=address,code=code)).status_code,204)
        with patch("account.time.time", return_value=time.time()+200):
            code = mail_code("apple/unlink/request", address)
            self.assertEqual(call("apple/unlink",dict(code=code)).status_code,204)
        self.assertFalse(http.get("/v1/auth/methods",headers=headers).json["apple"])
        self.assertEqual(call("apple/unlink/request").status_code,409)
        with patch("account.time.time", return_value=time.time()+601):
            self.assertEqual(call("apple/link",apple_fields()).status_code,401)
