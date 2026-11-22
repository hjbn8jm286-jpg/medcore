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
del Fixture
if __name__ == "__main__":
    unittest.main()
