"""Exercise the checkout's account and portal services using temporary databases.

Run in a fresh interpreter with the packages from Server/requirements.lock.
Both servers bind loopback. Only mail delivery is replaced by an in-memory inbox.
"""

import json
import logging
import os
import secrets
import sqlite3
import sys
import tempfile
import threading
import time
import uuid
from contextlib import ExitStack, closing, contextmanager
from html.parser import HTMLParser
from pathlib import Path
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

import httpx
from werkzeug.serving import make_server

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "Portal"), str(ROOT / "Server")]


def check(condition, description):
    if not condition:
        raise AssertionError(description)
    print("PASS", description, flush=True)


class Forms(HTMLParser):
    def __init__(self):
        super().__init__()
        self.current = None
        self.forms = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form":
            self.current = (attrs.get("action", ""), {})
            self.forms.append(self.current)
        if self.current and tag == "input" and "name" in attrs:
            self.current[1][attrs["name"]] = attrs.get("value", "")

    def handle_endtag(self, tag):
        if tag == "form":
            self.current = None


class Browser:
    def __init__(self, client, lang):
        self.client = client
        self.lang = lang

    def page(self, name):
        result = self.client.get(f"/{self.lang}/{name}")
        result.raise_for_status()
        return result

    def submit(self, action, page="account", **fields):
        document = Forms()
        document.feed(self.page(page).text)
        path = f"/{self.lang}/action/{action}"
        form = next((values for href, values in document.forms if href == path), None)
        if not form or not form.get("csrf"):
            raise AssertionError(
                f"{page} is missing the {action} form or its CSRF field"
            )
        result = self.client.post(
            path,
            data={**form, **fields},
            headers={"Origin": str(self.client.base_url).rstrip("/")},
        )
        if result.is_error:
            result.raise_for_status()
        if action != "export" and result.status_code != 303:
            raise AssertionError(
                f"{action} returned HTTP {result.status_code}, expected 303"
            )
        return result


@contextmanager
def loopback(create_app):
    server = make_server("127.0.0.1", 0, lambda environ, start: (), threaded=True)
    origin = f"http://127.0.0.1:{server.server_port}"
    try:
        server.app = create_app(origin)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield origin
        finally:
            server.shutdown()
            thread.join()
    finally:
        server.server_close()


def seed_records(api, user, headers):
    device = "portal-qa-mac"
    api.post(
        "/v1/auth/device", json={"deviceID": device}, headers=headers
    ).raise_for_status()
    records = [
        dict(
            userID=user,
            deviceID=device,
            entity="privateKnowledge",
            id=str(uuid.uuid4()),
            modifiedAt=816048000,
            syncVersion=0,
            isDeleted=False,
            payload="e30=",
            revision=str(uuid.uuid4()),
            clockTrusted=False,
        )
        for _ in range(101)
    ]
    for offset in range(0, len(records), 10):
        batch = records[offset : offset + 10]
        result = api.post(
            "/v1/private-sync/push",
            headers=headers,
            json=dict(userID=user, deviceID=device, records=batch),
        )
        result.raise_for_status()
        if len(result.json()["acknowledgments"]) != len(batch):
            raise AssertionError("Fixture sync failed")
    return {row["id"] for row in records}


def run(tmp, stack):
    os.environ.update(
        MEDCORE_AUTH_DB=str(tmp / "account.sqlite"),
        MEDCORE_AUTH_SECRET=secrets.token_hex(40),
        PORTAL_DB=str(tmp / "portal.sqlite"),
        PORTAL_SECRET=secrets.token_hex(40),
    )
    import account
    import app as portal

    mail = {}
    stack.enter_context(
        patch.object(
            account, "send_mail", lambda email, code, **options: mail.update({email: code})
        )
    )
    account_service = stack.enter_context(ExitStack())
    api_url = account_service.enter_context(loopback(lambda origin: account.app))

    def client(url):
        return stack.enter_context(
            httpx.Client(base_url=url, trust_env=False, timeout=10)
        )

    api = client(api_url)
    admin_address, ordinary_address = (
        "portal-qa-admin@example.com",
        "portal-qa-user@example.com",
    )
    password = secrets.token_urlsafe(24)
    api.post(
        "/v1/auth/email/code/request", json={"email": admin_address}
    ).raise_for_status()
    reg = api.post(
        "/v1/auth/email/code",
        json=dict(email=admin_address, code=mail.pop(admin_address), password=password),
    )
    reg.raise_for_status()
    admin_id = reg.json()["userID"]
    token = reg.json()["accessToken"]
    headers = {"Authorization": "Bearer " + token}
    ids = seed_records(api, admin_id, headers)
    overview = api.get("/v1/account/overview", headers=headers)
    overview.raise_for_status()
    original_session = next(
        s["id"] for s in overview.json()["sessions"] if s["current"]
    )
    check(
        overview.json()["sync"]["records"] == len(ids),
        "account API committed 101 sync records and registered a device",
    )

    def web_app(origin):
        os.environ.update(
            PORTAL_API=api_url, PORTAL_ORIGIN=origin, PORTAL_ADMIN_IDS=admin_id
        )
        return portal.create_app()

    portal_service = stack.enter_context(ExitStack())
    site = portal_service.enter_context(loopback(web_app))
    ordinary = Browser(client(site), "zh")
    admin = Browser(client(site), "en")
    anonymous = client(site)

    def rows(db, query, args=()):
        with closing(sqlite3.connect(tmp / (db + ".sqlite"))) as conn:
            return conn.execute(query, args).fetchall()

    start = Browser(anonymous, "en").submit("apple")
    authorize = urlsplit(start.headers["location"])
    apple_params = parse_qs(authorize.query)
    check(
        authorize.scheme == "https"
        and authorize.hostname == "appleid.apple.com"
        and apple_params["redirect_uri"]
        == ["https://api.getmedcore.com/v1/auth/apple/web/callback"]
        and apple_params["client_id"] == ["app.medcore.web"]
        and bool(apple_params["nonce"][0]),
        "Apple button prepares the configured official authorization URL without contacting Apple",
    )
    canceled = api.post(
        "/v1/auth/apple/web/callback",
        data={"error": "user_cancelled_authorize", "state": apple_params["state"][0]},
    )
    finish = urlsplit(canceled.headers["location"])
    if (finish.scheme, finish.hostname, finish.path) != (
        "https",
        "getmedcore.com",
        "/auth/apple/finish",
    ):
        raise AssertionError(
            "website cancellation redirected to an unexpected destination"
        )
    returned = anonymous.get(finish.path + "?" + finish.query)
    legacy = api.post(
        "/v1/auth/apple/web/callback",
        data={"error": "user_cancelled_authorize", "state": str(uuid.uuid4())},
    )
    check(
        canceled.status_code == 303
        and returned.status_code == 303
        and returned.headers["location"] == "/en/account"
        and rows("portal", "SELECT count(*) FROM flows") == [(0,)]
        and legacy.headers["location"].startswith("medcore://apple-login?"),
        "local cancellation handshake consumes the web flow and keeps the native callback destination",
    )
    fresh = Browser(anonymous, "en").submit("apple")
    web_state = parse_qs(urlsplit(fresh.headers["location"]).query)["state"][0]
    for state, expected in [
        (web_state, "https://getmedcore.com/auth/apple/finish"),
        (str(uuid.uuid4()), "medcore://apple-login"),
    ]:
        response = api.post(
            "/v1/auth/apple/web/callback",
            data={"state": state, "code": "local-routing-check"},
        )
        destination = urlsplit(response.headers["location"])
        returned_params = parse_qs(destination.query)
        if (
            response.status_code != 303
            or destination._replace(query="").geturl() != expected
        ):
            raise AssertionError(
                "Successful callback carrier selected an unexpected destination"
            )
        if returned_params != {"state": [state], "code": ["local-routing-check"]}:
            raise AssertionError("Callback did not carry the original state and code")
    check(
        rows("account", "SELECT count(*) FROM accounts") == [(1,)],
        "web and native callback code envelopes preserve state and code without issuing a login",
    )
    login = admin.submit("login", email=admin_address, password=password)
    cookie_flags = login.headers["set-cookie"].lower()
    check(
        "httponly" in cookie_flags and "samesite=lax" in cookie_flags,
        "website session cookie applies HttpOnly and SameSite=Lax",
    )
    signed_in = admin.page("account").text
    check(
        admin_id in signed_in and admin_address in signed_in,
        "password sign-in retains the existing account ID",
    )
    check(
        rows("account", "SELECT count(*) FROM sessions WHERE account=?", (admin_id,))
        == [(2,)],
        "website and existing native-style login have distinct active server sessions",
    )
    check(
        "portal-qa-mac" in signed_in, "account page displays the registered sync device"
    )
    admin.submit("revoke", id=original_session)
    check(
        api.get("/v1/auth/methods", headers=headers).status_code == 401
        and admin_id in admin.page("account").text,
        "revoking the other session invalidates its bearer and keeps the current web session",
    )
    ordinary.submit("send-code", email=ordinary_address)
    ordinary.submit(
        "login-code", email=ordinary_address, code=mail.pop(ordinary_address)
    )
    ordinary_id = rows(
        "account", "SELECT id FROM accounts WHERE email=?", (ordinary_address,)
    )[0][0]
    check(
        ordinary_id != admin_id and ordinary_id in ordinary.page("account").text,
        "verification-code login creates a distinct account",
    )
    check(
        ordinary.client.get("/zh/admin").status_code == 403
        and anonymous.get("/en/admin").is_redirect,
        "ordinary and signed-out visitors cannot open the administration page",
    )

    def downloaded(browser):
        resp = browser.submit("export")
        if resp.status_code != 200 or "attachment" not in resp.headers.get(
            "content-disposition", ""
        ):
            raise AssertionError("account export was not downloadable")
        return [json.loads(line) for line in resp.text.splitlines()]

    exported = downloaded(admin)
    check(
        exported[0]["userID"] == admin_id
        and exported[-1] == {"type": "end"}
        and {x["record"]["id"] for x in exported[1:-1]} == ids
        and len(exported) == 103,
        "export downloads both pages of 101 distinct records and the completion marker",
    )
    own = downloaded(ordinary)
    check(
        len(own) == 2
        and own[0]["userID"] == ordinary_id
        and own[0]["profile"]["email"] == ordinary_address,
        "ordinary account export contains only its own profile and zero private records",
    )
    message = "Integration feedback about chapter navigation"
    ordinary.submit("feedback", message=message)
    ordinary.submit("deletion")
    ordinary.submit("deletion")
    req = rows(
        "portal",
        "SELECT kind,id FROM requests WHERE owner=? ORDER BY kind",
        (ordinary_id,),
    )
    check(
        [r[0] for r in req] == ["deletion", "feedback"]
        and ordinary_id in ordinary.page("account").text,
        "feedback is saved and repeated deletion requests create one pending review without deleting the account",
    )
    feedback_id = next(i for kind, i in req if kind == "feedback")
    check(
        message in admin.page("admin").text,
        "administrator receives the submitted feedback",
    )
    admin.submit("review", "admin", id=str(feedback_id), status="reviewing")
    check(
        rows("portal", "SELECT state FROM requests WHERE id=?", (feedback_id,))
        == [("reviewing",)],
        "review saves the new feedback status",
    )
    check(
        message not in admin.page("account").text,
        "administrator's personal account view excludes another user's request",
    )

    catalog = json.loads((ROOT / "Portal/ops/stage-releases.json").read_text())
    release = max(
        (r for r in catalog if r.get("public", True)), key=lambda r: r["build"]
    )
    build = str(release["build"])
    name = f"MedCore-{release['version']}-{build}-{release['architectures']}.{release['format']}"
    name = release.get("url", name).rsplit("/", 1)[-1]
    location = "/downloads/" + name
    public = anonymous.get(location, headers={"Range": "bytes=0-23"})
    check(
        public.status_code == 206 and len(public.content) == 24,
        "listed official package supports anonymous range download",
    )
    fields = dict(
        build=build, notes_zh="隔离验收更新", notes_en="Isolated verification release"
    )
    admin.submit("release", "admin", visible="0", **fields)
    check(
        anonymous.get(location).status_code == 404
        and name not in anonymous.get("/en/download").text,
        "withdrawal removes the listed resource and its anonymous download",
    )
    admin.submit("release", "admin", visible="1", **fields)
    check(
        fields["notes_zh"] in anonymous.get("/zh/changelog").text
        and fields["notes_en"] in anonymous.get("/en/changelog").text
        and anonymous.get(location, headers={"Range": "bytes=0-0"}).status_code == 206,
        "restoring the release republishes both localized changelog entries and the same verified artifact",
    )
    audit = set(rows("portal", "SELECT actor,action,target FROM audit"))
    expected = {
        (admin_id, "publish", build),
        (admin_id, "withdraw", build),
        (admin_id, "request.reviewing", str(feedback_id)),
        (ordinary_id, "feedback", str(feedback_id)),
        (ordinary_id, "deletion", str(dict(req)["deletion"])),
    }
    check(
        expected <= audit and "request.reviewing" in admin.page("admin").text,
        "audit stores the actors and targets for five actions and exposes them in administration",
    )
    ordinary.submit("logout")
    admin.submit("logout")
    check(
        rows("account", "SELECT COUNT(*) FROM sessions") == [(0,)]
        and ordinary_id not in ordinary.page("account").text,
        "logging out invalidates both web sessions at the account service",
    )
    check(
        rows("account", "SELECT COUNT(*) FROM accounts") == [(2,)],
        "two account identities remain intact",
    )

    portal_service.close()
    restarted = Browser(client(stack.enter_context(loopback(web_app))), "en")
    restarted.submit("login", email=admin_address, password=password)
    history = restarted.page("admin").text
    check(
        message in history
        and "request.reviewing" in history
        and fields["notes_en"] in restarted.page("changelog").text,
        "a fresh portal process state reads the saved requests, audit and release notes",
    )
    account_service.close()
    offline = restarted.client.get("/en/account")
    check(
        offline.status_code == 503
        and rows(
            "portal",
            "SELECT count FROM errors WHERE source='account-service' AND status=503",
        )[0][0]
        > 0,
        "stopping the isolated account service gives HTTP 503 and increments the portal error counter",
    )


if __name__ == "__main__":
    logging.getLogger("werkzeug").setLevel(logging.ERROR)
    start = time.monotonic()
    with (
        tempfile.TemporaryDirectory(prefix="medcore-portal-integration-") as tmp,
        ExitStack() as stack,
    ):
        # The isolated services must never inherit real SMTP, Apple or storage settings.
        stack.enter_context(patch.dict(os.environ, {}, clear=True))
        run(Path(tmp), stack)
    print(f"Finished in {time.monotonic() - start:.2f} s")
