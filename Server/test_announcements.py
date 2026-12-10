import json
import os
import secrets
import tempfile
import time
import unittest
import uuid
from unittest.mock import Mock, patch

from flask import Flask
import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from pathlib import Path
import sqlite3
from contextlib import contextmanager
import hashlib
from announcements import AppleProvider, register, deliver_one


class AnnouncementTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.app = Flask(__name__)
        self.conn = sqlite3.connect(os.path.join(directory.name, "test.db"), isolation_level=None)
        self.addCleanup(self.conn.close)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA foreign_keys=ON")
        register(self.app, lambda: self.conn, self.transaction,
                 lambda s: hashlib.sha256(s.encode()).hexdigest(), lambda *args: None)
        self.client = self.app.test_client()
        self.runner = self.app.test_cli_runner()
        self.path = "/v1/announcements/subscription"
        self.id = str(uuid.uuid4())
        self.auth = {"Authorization": "Bearer " + secrets.token_hex(32)}
        self.mock = Mock()

    @contextmanager
    def transaction(self):
        self.conn.execute("BEGIN IMMEDIATE")
        try:
            yield
            self.conn.execute("COMMIT")
        except BaseException:
            self.conn.execute("ROLLBACK")
            raise

    def put(self, auth, token, env="development"):
        return self.client.put(self.path, json={"token": token, "environment": env}, headers=auth)

    def publish(self):
        result = self.runner.invoke(args=["announce", "--id", self.id, "--environment", "development",
                                          "--title", "测试", "--body", "仅测试"])
        self.assertEqual(result.exit_code, 0, result.output)

    def deliver(self, code=200, detail=None):
        self.mock.send.return_value = (code, detail or {})
        return deliver_one(self.conn, self.transaction, self.mock)

    def test_authorization_rotation_and_scope(self):
        token = secrets.token_hex(32)
        self.assertEqual(self.put({}, token).status_code, 401)
        self.assertEqual(self.put(self.auth, "bad-token").status_code, 400)
        self.assertEqual(self.put(self.auth, token).status_code, 204)
        self.assertEqual(self.put({"Authorization": "Bearer " + secrets.token_hex(32)}, token).status_code, 409)
        self.assertEqual(self.put(self.auth, "ab"*40).status_code, 204)
        self.assertEqual(self.put({"Authorization": "Bearer " + secrets.token_hex(32)}, "cd"*32, "production").status_code, 204)
        self.publish()
        self.publish()
        self.assertTrue(self.deliver())
        row = self.mock.send.call_args.args[0]
        self.assertEqual(row["token"], "ab"*40)
        self.assertEqual(json.loads(row["payload"])["destination"], "resources")
        self.assertFalse(self.deliver())
        self.assertEqual(self.mock.send.call_count, 1)

    def test_retry_unsubscribe_and_invalidation(self):
        self.put(self.auth, "aa"*32)
        self.publish()
        self.assertTrue(self.deliver(429, {"reason":"TooManyRequests"}))
        self.assertFalse(self.deliver())
        self.conn.execute("UPDATE push_deliveries SET available=0")
        self.assertTrue(self.deliver(410, {"reason":"Unregistered","timestamp":int(time.time()*1000)+1000}))
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM push_devices").fetchone()[0], 0)
        self.put(self.auth, "bb"*32)
        self.id = str(uuid.uuid4())
        self.publish()
        self.client.delete(self.path, headers=self.auth)
        self.assertFalse(self.deliver())

    def test_stale_invalidation_preserves_renewal(self):
        self.put(self.auth, "ac"*32)
        self.publish()
        self.assertTrue(self.deliver(410, {"reason":"Unregistered","timestamp":1}))
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM push_devices").fetchone()[0], 1)


    def test_provider_request_contract(self):
        private = ec.generate_private_key(ec.SECP256R1())
        def receive(req):
            self.assertEqual(req.url.host, "api.sandbox.push.apple.com")
            self.assertEqual(req.url.path, "/3/device/" + "aa"*32)
            self.assertEqual(req.headers["apns-topic"], "app.medcore.mac")
            self.assertEqual(req.headers["apns-push-type"], "alert")
            self.assertEqual(req.headers["apns-collapse-id"], self.id)
            token = req.headers["authorization"].split()[1]
            self.assertEqual(jwt.get_unverified_header(token)["kid"], "TEST")
            self.assertEqual(jwt.decode(token,private.public_key(),algorithms=["ES256"])["iss"], "TESTTEAM")
            self.assertEqual(json.loads(req.content)["aps"]["alert"]["title"], "测试")
            return httpx.Response(200)
        with tempfile.TemporaryDirectory() as folder:
            key_path = Path(folder) / "test.p8"
            key_path.write_bytes(private.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                       serialization.NoEncryption()))
            with patch.dict(os.environ, MEDCORE_APNS_KEY_FILE=str(key_path), MEDCORE_APNS_KEY_ID="TEST", MEDCORE_APNS_TEAM_ID="TESTTEAM"):
                provider = AppleProvider()
                provider.client.close()
                with httpx.Client(transport=httpx.MockTransport(receive)) as client:
                    provider.client = client
                    self.put(self.auth, "aa"*32)
                    self.publish()
                    self.assertTrue(deliver_one(self.conn, self.transaction, provider))
                    state = self.conn.execute("SELECT state FROM push_deliveries").fetchone()[0]
                    self.assertEqual(state, "accepted")
