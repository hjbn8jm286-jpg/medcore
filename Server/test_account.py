import os
import secrets
import tempfile
import unittest
from unittest.mock import patch

folder = tempfile.TemporaryDirectory()
os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=folder.name+"/accounts.sqlite")
import account


class LoginTest(unittest.TestCase):
    def test_mailboxes_and_replay(self):
        client = account.app.test_client()
        for address in ["Alice+exam@example.com", "医学@例子.中国", '"a@b"@example.com']:
            with patch.object(account, "send_mail") as mail:
                self.assertEqual(client.post("/v1/auth/email/code/request", json={"email":address}).status_code,204)
                code = mail.call_args.args[1]
            data = {"email":address,"code":code,"password":"practicePassword"}
            verified = client.post("/v1/auth/email/code",json=data)
            self.assertEqual(verified.status_code,200)
            self.assertEqual(client.post("/v1/auth/email/code",json=data).status_code,401)
            signed = client.post("/v1/auth/email/password",json=data)
            self.assertEqual(signed.json["userID"],verified.json["userID"])
            self.assertEqual(client.post("/v1/auth/logout",headers={"Authorization":"Bearer "+signed.json["accessToken"]}).status_code,204)

    def test_code_only_registration_reuses_verified_account(self):
        client = account.app.test_client()
        address = "registration@example.com"
        def send():
            with patch.object(account, "send_mail") as mail:
                self.assertEqual(client.post("/v1/auth/email/code/request", json={"email": address}).status_code, 204)
                return mail.call_args.args[1]

        def verify(code):
            return client.post("/v1/auth/email/code", json={"email": address, "code": code})

        def accounts():
            with account.app.app_context():
                return account.db().execute("SELECT id FROM accounts WHERE email=?", (address,)).fetchall()

        first = send()
        self.assertEqual(verify("111111" if first != "111111" else "222222").status_code, 401)
        self.assertFalse(accounts())
        created = verify(first)
        self.assertEqual(created.status_code, 200)
        self.assertEqual(verify(first).status_code, 401)
        with patch("account.time.time", return_value=account.time.time() + 61):
            existing = verify(send())
        self.assertEqual(existing.status_code, 200)
        self.assertEqual(existing.json["userID"], created.json["userID"])
        self.assertEqual([row["id"] for row in accounts()], [created.json["userID"]])

    def test_unauthorized_api_errors_are_json(self):
        client = account.app.test_client()
        response = client.get("/v1/auth/methods")
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.mimetype, "application/json")
        self.assertEqual(response.json["status"], 401)
        self.assertEqual(response.headers["X-Content-Type-Options"], "nosniff")
