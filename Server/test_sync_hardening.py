"""Regression suite: no SMTP or external network requests are made."""
import base64
import concurrent.futures
import json
import uuid
from unittest.mock import patch
import unittest
import test_private_sync as fixtures
record, account = fixtures.record, fixtures.account


class HardeningTest(unittest.TestCase):
    setUpClass = classmethod(fixtures.PrivateSyncTest.setUpClass.__func__)
    sign_in = fixtures.PrivateSyncTest.sign_in
    auth = fixtures.PrivateSyncTest.auth
    register = fixtures.PrivateSyncTest.register
    push = fixtures.PrivateSyncTest.push
    pull = fixtures.PrivateSyncTest.pull
    # Reuse fixture helpers only, not inherited tests.
    def setup_account(self):
        user, token = self.sign_in(str(uuid.uuid4()) + '@example.com')
        self.register(token)
        return user, token

    def test_historical_receipt_and_monotonic_account_sequence(self):
        user, token = self.setup_account()
        a = record(userID=user)
        reply_a = self.push(user, token, [a]).json
        b = dict(a, syncVersion=1, revision=str(uuid.uuid4()), payload='e3g=')
        self.assertEqual(self.push(user, token, [b]).json['acknowledgments'][0]['serverVersion'], 2)
        c = record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()))
        self.assertEqual(self.push(user, token, [c]).json['acknowledgments'][0]['serverVersion'], 3)
        self.assertEqual(self.push(user, token, [a]).json, reply_a)
        self.assertEqual(self.push(user, token, [dict(a, payload='eHh4')]).status_code, 400)
        self.assertEqual(self.push(user, token, [dict(a, syncVersion=1)]).status_code, 400)
        self.assertEqual(len(self.pull(user, token).json['records']), 3)

    def test_hostile_inputs_are_client_errors(self):
        user, token = self.setup_account()
        for field, values in {
            'entity': [[], {}, True, None], 'modifiedAt': [10**1000, {}, [], 'a', True],
            'syncVersion': [True, -1, 2**80, [], {}], 'revision': [[], {}, '\u00e9'*36],
            'id': [[], {}, '\x00', 'x'*513], 'payload': [[], {}, '!', None],
        }.items():
            for value in values:
                with self.subTest(field=field, value=str(value)[:50]):
                    self.assertEqual(self.push(user, token, [record(userID=user, **{field:value})]).status_code, 400)
        for cursor in ['9'*5000+'.'+'0'*64, '1.'+'\u00e9'*64, '\u0661.'+'0'*64, '1.\x00']:
            self.assertEqual(self.pull(user, token, cursor=cursor).status_code, 410)
        for data in ['[1]', '"string"', '1', 'null', '{', '['*2000+']'*2000]:
            r = self.client.post('/v1/private-sync/push', data=data, content_type='application/json', headers=self.auth(token))
            self.assertEqual(r.status_code, 400)
        for data in ['[1]', '"string"', '1', 'null']:
            r = self.client.post('/v1/auth/email/code/request', data=data, content_type='application/json')
            self.assertEqual(r.status_code, 400)

    def test_pull_byte_bounded_and_exactly_once_pagination(self):
        user, token = self.setup_account()
        payload = base64.b64encode(b'x'*900_000).decode()
        expected = []
        for _ in range(12):
            item = record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()), payload=payload)
            expected.append(item['id'])
            self.assertEqual(self.push(user, token, [item]).status_code, 200)
        cursor, seen, sizes = '', [], []
        while True:
            response = self.pull(user, token, cursor=cursor)
            self.assertEqual(response.status_code, 200)
            sizes.append(len(response.data)); self.assertLessEqual(len(response.data), 10_000_000)
            page = response.json
            self.assertTrue(page['records'])
            seen.extend(row['id'] for row in page['records'])
            self.assertNotEqual(cursor, page['cursor'])
            cursor = page['cursor']
            if not page['hasMore']: break
        self.assertEqual(seen, expected)
        self.assertGreater(len(sizes), 1)
        self.assertEqual(self.pull(user, token, cursor=cursor).json['records'], [])

    def test_concurrent_writers_and_receipt_retries(self):
        user, token = self.setup_account()
        items = [record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4())) for _ in range(12)]
        def send(item):
            with account.app.test_client() as client:
                return client.post('/v1/private-sync/push', json={'userID':user, 'deviceID':'device-mac-a','records':[item]}, headers=self.auth(token))
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            replies = list(pool.map(send, items))
        self.assertTrue(all(r.status_code == 200 for r in replies))
        versions = sorted(r.json['acknowledgments'][0]['serverVersion'] for r in replies)
        self.assertEqual(versions, list(range(1, 13)))
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            replay = list(pool.map(send, [items[0]]*6))
        self.assertEqual({r.json['acknowledgments'][0]['serverVersion'] for r in replay}, {replies[0].json['acknowledgments'][0]['serverVersion']})
        self.assertEqual(len(self.pull(user, token).json['records']), 12)

    def test_oversized_conflict_batch_rolls_back_new_writes(self):
        user, token = self.setup_account()
        payload = base64.b64encode(b'x'*900_000).decode()
        initial = [record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()), payload=payload) for _ in range(9)]
        for item in initial: self.assertEqual(self.push(user, token, [item]).status_code, 200)
        fresh = record(userID=user, id=str(uuid.uuid4()), revision=str(uuid.uuid4()))
        stale = [dict(i, revision=str(uuid.uuid4()), payload='e30=') for i in initial]
        self.assertEqual(self.push(user, token, [fresh]+stale).status_code, 413)
        self.assertEqual(len(self.pull(user, token, limit=1).json['records']), 1)
        with account.app.app_context():
            self.assertIsNone(account.db().execute('SELECT 1 FROM sync_records WHERE account=? AND id=?',(user,fresh['id'])).fetchone())
