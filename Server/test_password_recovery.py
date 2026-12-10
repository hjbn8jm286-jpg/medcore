import time
import unittest
from unittest.mock import patch
from test_account import account


class Recovery(unittest.TestCase):
    def test_reset_expiry_purpose_and_session_revocation(self):
        c = account.app.test_client()
        address = 'recovery@example.com'
        def post(path, **fields):
            return c.post('/v1/auth/email/' + path, json=dict(email=address, **fields))
        def send(path, target):
            with patch.object(account, target) as delivery:
                self.assertEqual(post(path).status_code, 204)
                return delivery.call_args.args[1]

        now = time.time()
        login = send('code/request', 'send_mail')
        with patch('account.time.time', return_value=now+610):
            self.assertEqual(post('code', code=login).status_code, 401)
            regcode = send('code/request', 'send_mail')
            session = post('code', code=regcode, password='first-password').json
        auth = dict(Authorization='Bearer '+session['accessToken'])
        with patch('account.time.time', return_value=now+700):
            code = send('password/reset/request', 'send_code')
            self.assertEqual(post('code', code=code).status_code, 401)
            self.assertEqual(post('password/reset', code=code, password='second-password').status_code, 204)
            self.assertEqual(post('password/reset', code=code, password='second-password').status_code, 401)
            self.assertEqual(post('password', password='first-password').status_code, 401)
            self.assertEqual(post('password', password='second-password').json['userID'], session['userID'])
            self.assertEqual(c.get('/v1/contributions/mine', headers=auth).status_code, 401)

    def test_session_expiration_and_challenge_storage(self):
        c = account.app.test_client()
        address = "expiry@example.com"
        with patch.object(account, "send_mail") as mail:
            self.assertEqual(c.post("/v1/auth/email/code/request", json={"email": address}).status_code, 204)
            code = mail.call_args.args[1]
        with account.app.app_context():
            saved = account.db().execute("SELECT hashed FROM challenges WHERE email=?", (address,)).fetchone()[0]
            self.assertEqual(saved, account.digest(address + "\0" + code))
        self.assertEqual(c.post("/v1/auth/email/code/request", json={"email": address}).status_code, 429)
        session = c.post("/v1/auth/email/code", json={"email": address, "code": code}).json
        auth = {"Authorization": "Bearer " + session["accessToken"]}
        self.assertEqual(c.get("/v1/contributions/mine", headers=auth).status_code, 200)
        with patch("account.time.time", return_value=time.time() + 31*86400):
            self.assertEqual(c.get("/v1/contributions/mine", headers=auth).status_code, 401)

    def test_absent_account(self):
        c = account.app.test_client()
        self.assertEqual(c.post('/v1/auth/email/password',json={'email':'missing@example.com','password':'test-password'}).status_code,401)
        with patch.object(account,'send_code') as delivery:
            self.assertEqual(c.post('/v1/auth/email/password/reset/request',json={'email':'missing@example.com'}).status_code,204)
            delivery.assert_not_called()
