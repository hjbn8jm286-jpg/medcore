import time
import unittest
from unittest.mock import patch
from test_account import account


class Renewal(unittest.TestCase):
    def test_two_secrets_absolute_expiry_and_recent_login(self):
        c = account.app.test_client()
        email = "renew-session@example.com"
        start = int(time.time())
        with patch.object(account, "send_mail") as delivery:
            self.assertEqual(c.post("/v1/auth/email/code/request",json={"email":email}).status_code,204)
        session = c.post("/v1/auth/email/code",headers={"MedCore-Session-Renewal":"1"},json={"email":email,"code":delivery.call_args.args[1]}).json
        auth = {"Authorization":"Bearer "+session["accessToken"]}
        def renew(proof):
            return c.post("/v1/auth/session/renew",headers=auth,json={"renewalProof":proof})
        self.assertEqual(renew("invalid").status_code,401)
        for day in (29,58,87):
            with patch("account.time.time",return_value=start+day*86400):
                result = renew(session["renewalProof"])
                self.assertEqual(result.status_code,200)
                self.assertLessEqual(result.json["expires"],start+90*86400+1)
                self.assertEqual(c.post("/v1/auth/apple/link",headers=auth,json={}).status_code,401)
                self.assertEqual(c.post("/v1/account/delete",headers=auth,json={"userID":session["userID"],"confirm":"DELETE"}).status_code,401)
        with patch("account.time.time",return_value=start+91*86400):
            self.assertEqual(renew(session["renewalProof"]).status_code,401)
        c.post("/v1/auth/logout",headers=auth)
        self.assertEqual(renew(session["renewalProof"]).status_code,401)
