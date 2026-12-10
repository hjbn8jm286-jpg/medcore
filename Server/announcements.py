"""Opt-in macOS announcements. Only the local operator CLI can create deliveries."""
import json
import os
import re
import sqlite3
import time
import uuid
from pathlib import Path

import click
import httpx
import jwt
from flask import abort, request

ENVIRONMENTS = {"development": "api.sandbox.push.apple.com", "production": "api.push.apple.com"}
SCHEMA = """
CREATE TABLE IF NOT EXISTS push_devices (
    owner TEXT PRIMARY KEY, token TEXT NOT NULL, environment TEXT NOT NULL,
    registered REAL NOT NULL, UNIQUE(environment, token)
);
CREATE TABLE IF NOT EXISTS push_announcements (
    id TEXT PRIMARY KEY, environment TEXT NOT NULL, payload TEXT NOT NULL, expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS push_deliveries (
    announcement TEXT NOT NULL REFERENCES push_announcements(id) ON DELETE CASCADE,
    owner TEXT NOT NULL REFERENCES push_devices(owner) ON DELETE CASCADE,
    state TEXT NOT NULL, available REAL NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
    reason TEXT NOT NULL DEFAULT '', PRIMARY KEY(announcement,owner)
);
CREATE INDEX IF NOT EXISTS push_ready ON push_deliveries(state,available);
"""


class AppleProvider:
    def __init__(self):
        self.key = Path(os.environ["MEDCORE_APNS_KEY_FILE"]).read_bytes()
        self.key_id = os.environ["MEDCORE_APNS_KEY_ID"]
        self.team = os.environ["MEDCORE_APNS_TEAM_ID"]
        self.bearer = None
        self.issued = 0
        self.client = httpx.Client(http2=True, http1=False, timeout=10, follow_redirects=False)

    def send(self, row):
        now = int(time.time())
        if not self.bearer or now - self.issued > 2700:
            self.bearer = jwt.encode({"iss": self.team, "iat": now}, self.key,
                                     algorithm="ES256", headers={"kid": self.key_id})
            self.issued = now
        response = self.client.post(f"https://{ENVIRONMENTS[row['environment']]}/3/device/{row['token']}",
            headers={"authorization": f"bearer {self.bearer}", "apns-topic": "app.medcore.mac",
                     "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": str(row["expires"]),
                     "apns-collapse-id": row["announcement"],
                     "apns-id": str(uuid.uuid5(uuid.UUID(row["announcement"]), row["owner"])),
                     "content-type": "application/json"}, content=row["payload"].encode())
        detail = response.json() if response.content else {}
        if detail.get("reason") == "ExpiredProviderToken":
            self.bearer = None
        return response.status_code, detail


def enqueue(db, campaign, environment, title, body):
    if not title.strip() or not body.strip():
        raise click.ClickException("标题和正文不能为空。")
    payload = json.dumps({"aps": {"alert": {"title": title, "body": body}, "sound": "default"},
                          "destination": "resources"}, ensure_ascii=False, separators=(",", ":"))
    if len(payload.encode()) > 4096:
        raise click.ClickException("公告超过 APNs 的 4096 字节限制。")
    previous = db.execute("SELECT environment,payload FROM push_announcements WHERE id=?", (campaign,)).fetchone()
    if previous:
        if tuple(previous) != (environment, payload):
            raise click.ClickException("此公告 ID 已用于其他内容。")
        return 0
    now = int(time.time())
    db.execute("INSERT INTO push_announcements VALUES(?,?,?,?)", (campaign, environment, payload, now + 86400))
    return db.execute("""INSERT INTO push_deliveries(announcement,owner,state,available)
                         SELECT ?,owner,'pending',? FROM push_devices WHERE environment=?""",
                      (campaign, now, environment)).rowcount


def deliver_one(db, transaction, provider):
    now = time.time()
    with transaction():
        db.execute("""UPDATE push_deliveries SET state='expired' WHERE state IN ('pending','sending')
                      AND announcement IN (SELECT id FROM push_announcements WHERE expires<=?)""", (now,))
        row = db.execute("""SELECT d.*,s.token,s.environment,s.registered,a.payload,a.expires
            FROM push_deliveries d JOIN push_devices s USING(owner)
            JOIN push_announcements a ON d.announcement=a.id AND a.environment=s.environment
            WHERE d.state IN ('pending','sending') AND d.available<=? ORDER BY d.available LIMIT 1""", (now,)).fetchone()
        if not row:
            return False
        db.execute("""UPDATE push_deliveries SET state='sending',attempts=attempts+1,available=?
                      WHERE announcement=? AND owner=?""", (now + 60, row["announcement"], row["owner"]))
    try:
        code, detail = provider.send(row)
    except (httpx.TransportError, ValueError):
        code, detail = 503, {"reason": "TransportError"}
    reason = detail.get("reason", "")
    again = code in (429, 500, 503) or code >= 500 or reason == "ExpiredProviderToken"
    state = "accepted" if code == 200 else "pending" if again else "rejected"
    with transaction():
        # Do not erase a token renewed after APNs declared the earlier registration inactive.
        if code == 410 and reason == "Unregistered":
            invalidated = detail.get("timestamp", 0)
            if isinstance(invalidated, (int, float)) and invalidated >= row["registered"] * 1000:
                db.execute("DELETE FROM push_devices WHERE owner=? AND token=? AND registered=?",
                           (row["owner"], row["token"], row["registered"]))
        delay = min(3600, 30 * 2 ** min(row["attempts"], 7))
        db.execute("""UPDATE push_deliveries SET state=?,reason=?,available=?
                      WHERE announcement=? AND owner=? AND state='sending' AND attempts=?""",
                   (state, reason[:80], time.time()+delay, row["announcement"], row["owner"], row["attempts"]+1))
    return True


def register(app, db, transaction, digest, limit):
    with app.app_context():
        db().executescript(SCHEMA)

    @app.route("/v1/announcements/subscription", methods=["PUT", "DELETE"])
    def subscription():
        match = re.fullmatch(r"Bearer ([0-9a-f]{64})", request.headers.get("Authorization", ""))
        if not match:
            abort(401)
        owner = digest("push-device:" + match[1])
        if request.method == "DELETE":
            db().execute("DELETE FROM push_devices WHERE owner=?", (owner,))
            return "", 204
        data = request.get_json(silent=True)
        if not isinstance(data, dict):
            abort(400)
        token, env = data.get("token"), data.get("environment")
        if not isinstance(env, str) or env not in ENVIRONMENTS or not isinstance(token, str) or not re.fullmatch(r"(?:[0-9a-f]{2}){1,256}", token):
            abort(400)
        limit("push-register:" + str(request.remote_addr), 240, 60)
        with transaction():
            try:
                db().execute("""INSERT INTO push_devices VALUES(?,?,?,?) ON CONFLICT(owner) DO UPDATE SET
                    token=excluded.token,environment=excluded.environment,registered=excluded.registered""",
                    (owner, token, env, time.time()))
                db().execute("""DELETE FROM push_deliveries WHERE owner=? AND announcement IN
                    (SELECT id FROM push_announcements WHERE environment!=?)""", (owner, env))
            except sqlite3.IntegrityError:
                abort(409)
        return "", 204

    @app.cli.command("announce")
    @click.option("--id", "campaign", type=click.UUID, required=True)
    @click.option("--environment", type=click.Choice(list(ENVIRONMENTS)), required=True)
    @click.option("--title", required=True)
    @click.option("--body", required=True)
    def announce(campaign, environment, title, body):
        with transaction():
            n = enqueue(db(), str(campaign), environment, title, body)
        click.echo(f"新增 {n} 条待投递记录。")

    @app.cli.command("deliver-announcements")
    @click.option("--batch", type=click.IntRange(1, 10000), default=200)
    def deliver(batch):
        provider = AppleProvider()
        try:
            count = 0
            while count < batch and deliver_one(db(), transaction, provider):
                count += 1
            click.echo(f"处理 {count} 条投递记录。")
        finally:
            provider.client.close()

    @app.cli.command("announcement-status")
    @click.argument("campaign", type=click.UUID)
    def report(campaign):
        for row in db().execute("SELECT state,reason,count(*) FROM push_deliveries WHERE announcement=? GROUP BY state,reason", (str(campaign),)):
            click.echo(" ".join(str(value) for value in row))
