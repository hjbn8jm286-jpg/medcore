import os
import secrets
import tempfile
import unittest
import uuid
from unittest.mock import patch

import sys
if "account" not in sys.modules:
    folder = tempfile.TemporaryDirectory()
    os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=folder.name+"/accounts.sqlite")
import account


def record(**fields):
    body = {
        "userID": "pending",
        "deviceID": "device-mac-a",
        "entity": "privateKnowledge",
        "id": "32f79145-cc41-4d34-8144-f969c94ff34d",
        "modifiedAt": 816048000,
        "syncVersion": 0,
        "isDeleted": False,
        "payload": "e30=",
        "revision": "ACB14E1A-2536-4A49-A97B-53088EA5F736",
        "clockTrusted": False,
    }
    body.update(fields)
    return body


class PrivateSyncTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = account.app.test_client()

    def sign_in(self, email):
        with patch.object(account, "send_mail") as mail:
            self.assertEqual(self.client.post("/v1/auth/email/code/request", json={"email": email}).status_code, 204)
            code = mail.call_args.args[1]
        response = self.client.post("/v1/auth/email/code", json={"email": email, "code": code, "password": "practicePassword"})
        self.assertEqual(response.status_code, 200)
        return response.json["userID"], response.json["accessToken"]

    def auth(self, token):
        return {"Authorization": "Bearer " + token}

    def register(self, token, device="device-mac-a"):
        response = self.client.post("/v1/auth/device", json={"deviceID": device}, headers=self.auth(token))
        self.assertEqual(response.status_code, 204)

    def push(self, user, token, records, device="device-mac-a"):
        return self.client.post(
            "/v1/private-sync/push",
            json={"userID": user, "deviceID": device, "records": records},
            headers=self.auth(token),
        )

    def pull(self, user, token, cursor="", limit=100, device="device-mac-a"):
        return self.client.post(
            "/v1/private-sync/pull",
            json={"userID": user, "deviceID": device, "cursor": cursor, "limit": limit},
            headers=self.auth(token),
        )

    def test_requires_session_and_device(self):
        user, token = self.sign_in("sync-auth@example.com")
        self.assertEqual(self.push(user, "invalid", []).status_code, 401)
        self.assertEqual(self.push(user, token, []).status_code, 403)
        self.register(token)
        self.assertEqual(self.push("other-user", token, []).status_code, 403)
        empty = self.push(user, token, [])
        self.assertEqual(empty.status_code, 200)
        self.assertEqual(empty.json, {"acknowledgments": [], "competingRecords": []})

    def test_push_ack_idempotent_conflict_and_isolation(self):
        alice, alice_token = self.sign_in("sync-alice@example.com")
        bob, bob_token = self.sign_in("sync-bob@example.com")
        self.register(alice_token)
        self.register(bob_token, "device-mac-b")
        first = record(userID=alice)
        created = self.push(alice, alice_token, [first])
        self.assertEqual(created.status_code, 200)
        self.assertEqual(created.json["acknowledgments"], [{
            "entity": "privateKnowledge",
            "id": first["id"],
            "revision": first["revision"],
            "serverVersion": 1,
        }])
        self.assertEqual(created.json["competingRecords"], [])
        replay = self.push(alice, alice_token, [first])
        self.assertEqual(replay.json, created.json)
        changed = dict(first, payload="e30h")
        self.assertEqual(self.push(alice, alice_token, [changed]).status_code, 400)
        competing = self.push(alice, alice_token, [dict(first, revision=str(uuid.uuid4()), payload="eyJ4IjoxfQ==", deviceID="device-mac-a")], device="device-mac-a")
        # Wait, same device with new revision but syncVersion 0 should conflict
        self.assertEqual(competing.status_code, 200)
        self.assertEqual(competing.json["acknowledgments"], [])
        remote = competing.json["competingRecords"]
        self.assertEqual(len(remote), 1)
        self.assertEqual(remote[0]["syncVersion"], 1)
        self.assertEqual(remote[0]["payload"], "e30=")
        self.assertFalse(remote[0]["clockTrusted"])
        ahead = dict(first, syncVersion=2, revision=str(uuid.uuid4()))
        self.assertEqual(self.push(alice, alice_token, [ahead]).status_code, 400)
        update = dict(first, syncVersion=1, revision=str(uuid.uuid4()), payload="eyJ4IjoxfQ==", clockTrusted=True)
        updated = self.push(alice, alice_token, [update])
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(updated.json["acknowledgments"][0]["serverVersion"], 2)
        foreign = self.push(bob, bob_token, [record(userID=bob, deviceID="device-mac-b")], device="device-mac-b")
        self.assertEqual(foreign.status_code, 200)
        alice_page = self.pull(alice, alice_token)
        bob_page = self.pull(bob, bob_token, device="device-mac-b")
        self.assertEqual({row["userID"] for row in alice_page.json["records"]}, {alice})
        self.assertEqual({row["userID"] for row in bob_page.json["records"]}, {bob})
        self.assertTrue(all(row["syncVersion"] >= 1 for row in alice_page.json["records"]))

    def test_each_supported_namespace_is_independent_through_deletion(self):
        from private_sync import ENTITIES
        a, ta = self.sign_in("owner-a@example.com")
        b, tb = self.sign_in("owner-b@example.com")
        for user, token, payload in [(a, ta, "QQ=="), (b, tb, "Qg==")]:
            self.register(token)
            rows = [record(userID=user, entity=e, payload=payload, revision=str(uuid.uuid4())) for e in ENTITIES]
            response = self.push(user, token, rows)
            self.assertEqual(len(response.json["acknowledgments"]), len(rows))
        before = self.pull(b, tb).json["records"]
        rows = self.pull(a, ta).json["records"]
        for deleted in [False, True]:
            changes = [dict(r, isDeleted=deleted, payload="" if deleted else "Qw==", revision=str(uuid.uuid4())) for r in rows]
            response = self.push(a, ta, changes)
            self.assertEqual(len(response.json["acknowledgments"]), len(rows))
            history = self.pull(a, ta).json["records"]
            rows = list({r["entity"]: r for r in sorted(history, key=lambda row: row["syncVersion"])}.values())
            self.assertTrue(all(r["isDeleted"] == deleted for r in rows))
            self.assertEqual(self.pull(b, tb).json["records"], before)

    def test_duplicate_entity_and_unknown_type(self):
        user, token = self.sign_in("sync-format@example.com")
        self.register(token)
        first = record(userID=user)
        second = dict(first, revision=str(uuid.uuid4()))
        self.assertEqual(self.push(user, token, [first, second]).status_code, 400)
        self.assertEqual(self.push(user, token, [dict(first, entity="publicKnowledge")]).status_code, 400)

    def test_tombstone_and_pull_cursor(self):
        user, token = self.sign_in("sync-cursor@example.com")
        self.register(token)
        rows = []
        for index in range(3):
            item = record(
                userID=user,
                id=str(uuid.uuid4()),
                revision=str(uuid.uuid4()),
                isDeleted=index == 2,
            )
            rows.append(item)
            self.assertEqual(self.push(user, token, [item]).status_code, 200)
        first = self.pull(user, token, cursor="", limit=2)
        self.assertEqual(first.status_code, 200)
        self.assertEqual(len(first.json["records"]), 2)
        self.assertTrue(first.json["hasMore"])
        self.assertTrue(first.json["cursor"])
        second = self.pull(user, token, cursor=first.json["cursor"], limit=2)
        self.assertEqual(len(second.json["records"]), 1)
        self.assertFalse(second.json["hasMore"])
        self.assertTrue(second.json["records"][0]["isDeleted"])
        self.assertNotEqual(second.json["cursor"], first.json["cursor"])
        self.assertEqual(self.pull(user, token, cursor="not-a-cursor").status_code, 410)
        self.assertEqual(self.pull(user, token, cursor="999999." + "0"*64).status_code, 410)
        replay = self.pull(user, token, cursor=first.json["cursor"], limit=2)
        self.assertEqual(replay.json["records"][0]["id"], second.json["records"][0]["id"])

    def test_partial_success_conflict_and_ack(self):
        user, token = self.sign_in("sync-partial@example.com")
        self.register(token)
        original = record(userID=user)
        self.assertEqual(self.push(user, token, [original]).status_code, 200)
        fresh = record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()))
        stale = dict(original, revision=str(uuid.uuid4()), payload="eyJhIjoxfQ==")
        reply = self.push(user, token, [fresh, stale])
        self.assertEqual(reply.status_code, 200)
        self.assertEqual(len(reply.json["acknowledgments"]), 1)
        self.assertEqual(reply.json["acknowledgments"][0]["id"], fresh["id"])
        self.assertEqual(len(reply.json["competingRecords"]), 1)
        self.assertEqual(reply.json["competingRecords"][0]["id"], original["id"])

    def test_encrypted_payloads_roundtrip_and_legacy_plaintext(self):
        user, token = self.sign_in("sync-encrypt@example.com")
        self.register(token)
        item = record(userID=user, payload="cHJpdmF0ZQ==")
        self.assertEqual(self.push(user, token, [item]).status_code, 200)
        with patch.dict(os.environ, {"MEDCORE_DATA_KEY": "33" * 32}):
            nxt = record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()), payload="bmV3LWVuYw==")
            self.assertEqual(self.push(user, token, [nxt]).status_code, 200)
            pulled = self.pull(user, token)
            payloads = {row["id"]: row["payload"] for row in pulled.json["records"]}
            self.assertEqual(payloads[item["id"]], item["payload"])
            self.assertEqual(payloads[nxt["id"]], nxt["payload"])
            with account.app.app_context():
                stored = account.db().execute(
                    "SELECT payload FROM sync_records WHERE account=? AND id=?",
                    (user, nxt["id"]),
                ).fetchone()[0]
            self.assertTrue(bytes(stored).startswith(b"MCENC1"))
            self.assertGreater(len(stored), len(b"new-enc"))
