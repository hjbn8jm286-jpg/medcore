import unittest
import uuid
from test_private_sync import PrivateSyncTest as Fixture, record
import account

class AccountData(unittest.TestCase):
    sign_in, auth, register, push = Fixture.sign_in, Fixture.auth, Fixture.register, Fixture.push
    def test_export_snapshot_and_delete_disposable_account(self):
        self.client = account.app.test_client()
        user, token = self.sign_in("export-qa@example.com")
        self.register(token)
        rows = [record(userID=user, id=str(uuid.uuid4())) for _ in range(3)]
        self.assertEqual(self.push(user,token,rows).status_code, 200)
        def export(cursor=""):
            return self.client.post("/v1/account/export", json=dict(userID=user,limit=1,cursor=cursor), headers=self.auth(token))
        page = export().json
        self.assertTrue(page["hasMore"])
        later = dict(rows[1],revision=str(uuid.uuid4()),syncVersion=2,payload="Yg==")
        self.assertEqual(self.push(user,token,[later]).status_code, 200)
        output = list(page["records"])
        while page["hasMore"]:
            page = export(page["cursor"]).json
            output.extend(page["records"])
        self.assertEqual([(r["id"],r["payload"]) for r in output], [(r["id"],r["payload"]) for r in rows])
        other, spare = self.sign_in("retained-qa@example.com")
        self.register(spare)
        def delete(confirm, password):
            return self.client.post("/v1/account/delete", json=dict(userID=user,confirm=confirm,password=password), headers=self.auth(token))
        self.assertEqual(delete("","practicePassword").status_code,400)
        self.assertEqual(delete("DELETE","wrong password").status_code,401)
        self.assertEqual(delete("DELETE","practicePassword").status_code,204)
        self.assertEqual(export().status_code,401)
        self.assertEqual(self.push(other,spare,[]).status_code,200)
        with account.app.app_context():
            for table in ("sessions","sync_records","sync_changes","sync_receipts","sync_devices"):
                self.assertEqual(account.db().execute(f"SELECT COUNT(*) FROM {table} WHERE account=?", (user,)).fetchone()[0], 0)

    def test_sync_quota_read_snapshot_and_push_device_deletion(self):
        import base64, os, time
        from unittest.mock import patch
        self.client = account.app.test_client()
        user, token = self.sign_in("quota-delete@example.com")
        self.register(token)
        # Seed push_devices + push_deliveries to verify delete_account cleans them up.
        with account.app.app_context():
            with account.transaction():
                account.db().execute(
                    "INSERT INTO push_devices VALUES(?,?,?,?)",
                    (user, "a" * 64, "production", time.time()),
                )
                account.db().execute(
                    "INSERT OR IGNORE INTO push_announcements VALUES(?,?,?,?)",
                    ("ann-test-del", "production", "{}", int(time.time()) + 3600),
                )
                account.db().execute(
                    "INSERT INTO push_deliveries VALUES(?,?,?,?,0,'')",
                    ("ann-test-del", user, "pending", time.time()),
                )
        # Enforce per-account quota (new write appends sync_changes + sync_records = 2x payload size).
        small = record(userID=user, id=str(uuid.uuid4()), payload=base64.b64encode(b"x" * 100).decode())
        large = record(userID=user, id=str(uuid.uuid4()), payload=base64.b64encode(b"y" * 500).decode())
        with patch.dict(os.environ, MEDCORE_SYNC_ACCOUNT_QUOTA_BYTES="300"):
            self.assertEqual(self.push(user, token, [small]).status_code, 200)
            # Idempotent retry at quota still succeeds.
            self.assertEqual(self.push(user, token, [small]).status_code, 200)
            # Oversized new record is rejected with 507.
            self.assertEqual(self.push(user, token, [large]).status_code, 507)
        # pull and export must close read transactions cleanly.
        pull_res = self.client.post(
            "/v1/private-sync/pull",
            json=dict(userID=user, deviceID="device-mac-a", cursor="", limit=10),
            headers=self.auth(token),
        )
        self.assertEqual(pull_res.status_code, 200)
        exp_res = self.client.post(
            "/v1/account/export",
            json=dict(userID=user, limit=10, cursor=""),
            headers=self.auth(token),
        )
        self.assertEqual(exp_res.status_code, 200)
        del_res = self.client.post(
            "/v1/account/delete",
            json=dict(userID=user, confirm="DELETE", password="practicePassword"),
            headers=self.auth(token),
        )
        self.assertEqual(del_res.status_code, 204)
        with account.app.app_context():
            self.assertEqual(account.db().execute("SELECT COUNT(*) FROM push_devices WHERE owner=?", (user,)).fetchone()[0], 0)
            self.assertEqual(account.db().execute("SELECT COUNT(*) FROM push_deliveries WHERE owner=?", (user,)).fetchone()[0], 0)
del Fixture
if __name__ == "__main__":
    unittest.main()
