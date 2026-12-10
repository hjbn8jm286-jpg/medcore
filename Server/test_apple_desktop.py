"""Integration coverage for the real routes, without an Apple account or network."""
import hashlib
import secrets
import time
from concurrent.futures import ThreadPoolExecutor
from werkzeug.datastructures import MultiDict

import account
from apple_desktop import DesktopApple
from unittest import TestCase
from unittest.mock import patch


class DesktopAppleRoutes(TestCase):
    prepare = "/v1/auth/apple/desktop/prepare"
    claim = "/v1/auth/apple/desktop/claim"
    callback = "/v1/auth/apple/web/callback"
    status = "/v1/auth/apple/desktop/status"

    def configure(self):
        with patch.dict("os.environ", {"MEDCORE_APPLE_DESKTOP_ENABLED": "1"}), account.app.app_context():
            return DesktopApple(account.db, account.transaction, account.secret, account.limit)

    def broker_routes(self, broker):
        from contextlib import ExitStack
        stack = ExitStack()
        stack.enter_context(patch.object(account, "desktop_apple", broker))
        stack.enter_context(patch.dict(account.app.view_functions,
                            {"prepare": broker.prepare, "claim": broker.claim, "status": broker.status}))
        return stack

    def start(self, c):
        verifier = secrets.token_urlsafe(32)
        proof = hashlib.sha256(verifier.encode()).hexdigest()
        r = c.post(self.prepare, json={"challenge": proof})
        self.assertEqual(r.status_code, 201)
        return r.json["state"], {"transaction": r.json["transaction"], "verifier": verifier}

    def test_disabled_is_not_advertised(self):
        with patch.object(account.desktop_apple, "enabled", False):
            c = account.app.test_client()
            self.assertEqual(c.post("/v1/auth/apple/desktop/prepare", json={}).status_code, 404)
            self.assertEqual(c.post("/v1/auth/apple/desktop/claim", json={}).status_code, 404)
            self.assertEqual(c.get(self.status).status_code, 404)

    def test_readiness(self):
        broker = self.configure()
        c = account.app.test_client()
        empty = {k: "" for k in ("APPLE_CLIENT_ID", "APPLE_PRIVATE_KEY_FILE", "APPLE_TEAM_ID", "APPLE_KEY_ID")}
        with self.broker_routes(broker), patch.dict("os.environ", empty):
            self.assertEqual(c.get(self.status).status_code, 503)
            with patch.dict("os.environ", {k: "fixture-not-used" for k in empty}):
                self.assertEqual(c.get(self.status).status_code, 204)

    def test_apple_cancel_and_fresh_retry(self):
        broker = self.configure()
        c = account.app.test_client()
        with self.broker_routes(broker):
            state, claim = self.start(c)
            self.assertEqual(c.post(self.callback, data={"state":state, "code":"unexpected",
                             "error":"user_cancelled_authorize"}).status_code, 400)
            self.assertEqual(c.post(self.callback, data=MultiDict([("state",state),("state",state),
                             ("code","synthetic")])).status_code, 400)
            error = c.post(self.callback, data={"state":state, "error":"user_cancelled_authorize"})
            self.assertEqual(error.status_code, 200)
            self.assertEqual(c.post(self.claim,json=claim).json, {"status":"denied"})
            self.assertEqual(c.post(self.claim,json=claim).status_code, 404)
            self.assertEqual(c.post(self.callback, data={"state":state,"code":"late"}).status_code, 404)
            successor, successor_claim = self.start(c)
            self.assertNotEqual(successor, state)
            self.assertEqual(c.post(self.claim,json=successor_claim).status_code, 202)

    def test_closed_tab_and_late_return_at_expiry(self):
        broker = self.configure()
        c = account.app.test_client()
        now = int(time.time())
        with self.broker_routes(broker), patch("apple_desktop.time.time", return_value=now):
            state, claim = self.start(c)
            self.assertEqual(c.post(self.claim,json=claim).status_code, 202)
        with self.broker_routes(broker), patch("apple_desktop.time.time", return_value=now+broker.ttl):
            self.assertEqual(c.post(self.claim,json=claim).status_code, 404)
            self.assertEqual(c.post(self.callback, data={"state":state,"code":"late"}).status_code, 404)
            successor, successor_claim = self.start(c)
            self.assertNotEqual(successor, state)
            self.assertEqual(c.post(self.claim,json=successor_claim).status_code, 202)

    def test_browser_return_and_one_time_claim(self):
        with patch.dict("os.environ", {"MEDCORE_APPLE_DESKTOP_ENABLED": "1"}), account.app.app_context():
            broker = DesktopApple(account.db, account.transaction, account.secret, account.limit)
        c = account.app.test_client()
        prepare_url = "/v1/auth/apple/desktop/prepare"
        claim_url = "/v1/auth/apple/desktop/claim"
        callback_url = "/v1/auth/apple/web/callback"
        verifier = secrets.token_urlsafe(32)
        proof = hashlib.sha256(verifier.encode()).hexdigest()
        code = "synthetic-do-not-log"
        with patch.object(account, "desktop_apple", broker), patch.dict(account.app.view_functions,
                   {"prepare": broker.prepare, "claim": broker.claim}):
            prepared = c.post(prepare_url, json={"challenge": proof})
            self.assertEqual(prepared.status_code, 201)
            tx = prepared.json["transaction"]
            state = prepared.json["state"]
            good = {"transaction": tx, "verifier": verifier}
            self.assertEqual(c.post(claim_url, json=good).status_code, 202)
            self.assertEqual(c.post(claim_url, json={**good, "verifier": secrets.token_urlsafe(32)}).status_code, 404)
            returned = c.post(callback_url, data={"state": state, "code": code})
            self.assertEqual(returned.status_code, 200)
            self.assertEqual(returned.headers["Cache-Control"], "no-store")
            self.assertNotIn("Location", returned.headers)
            for v in (tx, state, code):
                self.assertNotIn(v.encode(), returned.data)
            with account.app.app_context():
                sealed = account.db().execute("SELECT envelope FROM apple_desktop_flows WHERE id=?", (tx,)).fetchone()[0]
                self.assertNotIn(code.encode(), sealed)
            self.assertEqual(c.post(callback_url, data={"state": state, "code":"other"}).status_code, 404)
            with ThreadPoolExecutor(max_workers=2) as workers:
                results = list(workers.map(lambda _: account.app.test_client().post(claim_url, json=good), range(2)))
            self.assertEqual(sorted(r.status_code for r in results), [200, 404])
            ready = next(r for r in results if r.status_code == 200)
            self.assertEqual(ready.json, {"status": "ready", "authorizationCode": code})
