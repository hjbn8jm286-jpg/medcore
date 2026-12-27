"""MedCore private-sync API. Payloads stay opaque; this module does not apply business tables."""
import base64
import binascii
from contextlib import contextmanager
import math
import os
import hashlib
import json
import re
import sqlite3
import time

from flask import abort, jsonify, request

from data_at_rest import decrypt, encrypt

ENTITIES = (
    "attempt",
    "mistake",
    "annotation",
    "privateQuestion",
    "privateKnowledge",
    "customPaper",
    "paperGeneration",
    "backupMetadata",
)
DEVICE_RE = re.compile(r"^[A-Za-z0-9._-]{8,128}$")
REVISION_RE = re.compile(
    r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
)
MAX_ID = 512
MAX_PAYLOAD = 1_000_000
MAX_BATCH = 100
MAX_BODY = 4_000_000
MAX_RESPONSE = 10_000_000
DEFAULT_ACCOUNT_QUOTA_BYTES = 256 * 1024 * 1024
INT64_MAX = 2**63 - 1

SCHEMA = """
CREATE TABLE IF NOT EXISTS sync_devices(
    account TEXT NOT NULL REFERENCES accounts(id),
    device TEXT NOT NULL,
    created INTEGER NOT NULL,
    PRIMARY KEY(account, device)
);
CREATE TABLE IF NOT EXISTS sync_v2_accounts(
    account TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS sync_v2_devices(
    account TEXT NOT NULL, device TEXT NOT NULL, PRIMARY KEY(account,device),
    FOREIGN KEY(account,device) REFERENCES sync_devices(account,device) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS sync_records(
    account TEXT NOT NULL,
    entity TEXT NOT NULL,
    id TEXT NOT NULL,
    device_id TEXT NOT NULL,
    modified_at REAL NOT NULL,
    server_version INTEGER NOT NULL,
    is_deleted INTEGER NOT NULL,
    payload BLOB NOT NULL,
    revision TEXT NOT NULL,
    PRIMARY KEY(account, entity, id)
);
CREATE TABLE IF NOT EXISTS sync_changes(
    account TEXT NOT NULL,
    seq INTEGER NOT NULL,
    entity TEXT NOT NULL,
    id TEXT NOT NULL,
    device_id TEXT NOT NULL,
    modified_at REAL NOT NULL,
    server_version INTEGER NOT NULL,
    is_deleted INTEGER NOT NULL,
    payload BLOB NOT NULL,
    revision TEXT NOT NULL,
    PRIMARY KEY(account, seq)
);
CREATE TABLE IF NOT EXISTS sync_receipts(
    account TEXT NOT NULL, entity TEXT NOT NULL, id TEXT NOT NULL,
    revision TEXT NOT NULL, fingerprint TEXT NOT NULL, server_version INTEGER NOT NULL,
    PRIMARY KEY(account, entity, id, revision)
);
CREATE INDEX IF NOT EXISTS sync_changes_account_seq ON sync_changes(account, seq);
CREATE INDEX IF NOT EXISTS sync_changes_receipt_lookup ON sync_changes(account,entity,id,revision);
CREATE INDEX IF NOT EXISTS sync_changes_record_history ON sync_changes(account,entity,id,seq);
"""


def register(app, db, transaction, digest, limit):
    with app.app_context():
        db().executescript(SCHEMA)

    @app.before_request
    def private_sync_size_limit():
        if request.path in ("/v1/private-sync/push", "/v1/private-sync/pull"):
            request.max_content_length = MAX_BODY

    def safe_json():
        try:
            value = request.get_json(silent=True)
        except (ValueError, RecursionError, OverflowError):
            abort(400)
        if not isinstance(value, dict):
            abort(400)
        return value

    def response_json(**fields):
        # Serialize once; the byte budget includes escaping, envelope and cursor.
        data = app.json.dumps(fields, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
        if len(data) > MAX_RESPONSE:
            abort(413)
        return app.response_class(data, mimetype="application/json")

    def current_user():
        auth = request.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            abort(401)
        row = db().execute(
            "SELECT account FROM sessions WHERE hashed=? AND expires>?",
            (digest(auth[7:]), time.time()),
        ).fetchone()
        if not row:
            abort(401)
        return row[0]

    def require_device(account, device):
        if not db().execute(
            "SELECT 1 FROM sync_devices WHERE account=? AND device=?",
            (account, device),
        ).fetchone():
            abort(403)

    def text_id(value, pattern=None, minimum=1, maximum=MAX_ID):
        if not isinstance(value, str) or not minimum <= len(value) <= maximum or "\x00" in value:
            abort(400)
        if pattern and not pattern.fullmatch(value):
            abort(400)
        return value

    def integer(value, minimum=0, maximum=INT64_MAX):
        if type(value) is not int or not minimum <= value <= maximum:
            abort(400)
        return value

    def parse_device(value):
        return text_id(value, DEVICE_RE, 8, 128)

    def record_payload(value):
        if not isinstance(value, str):
            abort(400)
        try:
            raw = base64.b64decode(value, validate=True)
        except (binascii.Error, ValueError):
            abort(400)
        if len(raw) > MAX_PAYLOAD:
            abort(400)
        return raw

    def parse_record(body, account, device, protocol):
        if not isinstance(body, dict) or set(body) != {
            "userID", "deviceID", "entity", "id", "modifiedAt",
            "syncVersion", "isDeleted", "payload", "revision", "clockTrusted",
        }:
            abort(400)
        if body["userID"] != account or body["deviceID"] != device:
            abort(403)
        if not isinstance(body["entity"], str) or body["entity"] not in supported_entities(protocol):
            abort(400)
        if type(body["isDeleted"]) is not bool or type(body["clockTrusted"]) is not bool:
            abort(400)
        if type(body["modifiedAt"]) not in (int, float) or isinstance(body["modifiedAt"], bool) or not -1e12 <= body["modifiedAt"] <= 1e12:
            abort(400)
        return {
            "account": account,
            "device_id": device,
            "entity": body["entity"],
            "id": text_id(body["id"]),
            "modified_at": float(body["modifiedAt"]),
            "sync_version": integer(body["syncVersion"]),
            "is_deleted": 1 if body["isDeleted"] else 0,
            "payload": record_payload(body["payload"]),
            "revision": text_id(body["revision"], REVISION_RE, 36, 36),
        }

    def public_record(row, account):
        return {
            "userID": account,
            "deviceID": row["device_id"],
            "entity": row["entity"],
            "id": row["id"],
            "modifiedAt": row["modified_at"],
            "syncVersion": row["server_version"],
            "isDeleted": bool(row["is_deleted"]),
            "payload": base64.b64encode(decrypt(row["payload"])).decode("ascii"),
            "revision": row["revision"],
            "clockTrusted": False,
        }

    def same_content(stored, incoming):
        return (
            decrypt(stored["payload"]) == incoming["payload"]
            and stored["is_deleted"] == incoming["is_deleted"]
            and stored["modified_at"] == incoming["modified_at"]
            and stored["device_id"] == incoming["device_id"]
        )

    def next_seq(account):
        current = db().execute(
            "SELECT IFNULL(MAX(seq), 0) FROM sync_changes WHERE account=?",
            (account,),
        ).fetchone()[0]
        if current >= INT64_MAX:
            abort(500)
        return current + 1

    def stored_payload(record):
        return encrypt(record["payload"])

    def write_change(account, record, version, seq):
        db().execute(
            """INSERT INTO sync_changes(
                account, seq, entity, id, device_id, modified_at, server_version, is_deleted, payload, revision
            ) VALUES(?,?,?,?,?,?,?,?,?,?)""",
            (
                account, seq, record["entity"], record["id"], record["device_id"],
                record["modified_at"], version, record["is_deleted"], stored_payload(record), record["revision"],
            ),
        )

    @contextmanager
    def read_snapshot():
        db().execute("BEGIN")
        try:
            yield
        finally:
            if db().in_transaction:
                db().execute("ROLLBACK")

    def table_exists(name):
        return bool(db().execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (name,)).fetchone())

    def account_quota_bytes():
        raw = os.environ.get("MEDCORE_SYNC_ACCOUNT_QUOTA_BYTES")
        if raw is None:
            return DEFAULT_ACCOUNT_QUOTA_BYTES
        try:
            return max(0, int(raw))
        except ValueError:
            return DEFAULT_ACCOUNT_QUOTA_BYTES

    def account_used_bytes(account):
        used = 0
        for table in ("sync_records", "sync_changes"):
            for (payload,) in db().execute(
                f"SELECT payload FROM {table} WHERE account=?", (account,)
            ):
                used += len(decrypt(payload))
        return used

    def apply_record(account, incoming, budget=None):
        key = (account, incoming["entity"], incoming["id"])
        stored = db().execute(
            "SELECT * FROM sync_records WHERE account=? AND entity=? AND id=?",
            key,
        ).fetchone()
        # Durable receipts are independent of the current revision. A retry of A
        # after B was accepted must ACK A, never resurrect A or conflict with B.
        fingerprint = hashlib.sha256(json.dumps({
            **{k: v for k, v in incoming.items() if k != "payload"},
            "payload": base64.b64encode(incoming["payload"]).decode("ascii"),
        }, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        receipt = db().execute(
            "SELECT * FROM sync_receipts WHERE account=? AND entity=? AND id=? AND revision=?",
            (*key, incoming["revision"]),
        ).fetchone()
        if receipt:
            if receipt["fingerprint"] != fingerprint:
                abort(400)
            return "ack", receipt["server_version"]
        # Compatibility for changes accepted before durable receipts existed.
        historical = db().execute(
            "SELECT * FROM sync_changes WHERE account=? AND entity=? AND id=? AND revision=?",
            (*key, incoming["revision"]),
        ).fetchone()
        if historical:
            previous = db().execute(
                "SELECT IFNULL(MAX(server_version),0) FROM sync_changes WHERE account=? AND entity=? AND id=? AND seq<?",
                (*key, historical["seq"]),
            ).fetchone()[0]
            if incoming["sync_version"] != previous or not same_content(historical, incoming):
                abort(400)
            return "ack", historical["server_version"]
        baseline = incoming["sync_version"]
        current = stored["server_version"] if stored else 0
        if stored and baseline < current:
            return "conflict", stored
        if baseline != current:
            abort(400)
        if current >= INT64_MAX:
            abort(500)
        if budget is not None:
            old_len = len(decrypt(stored["payload"])) if stored else 0
            new_len = len(incoming["payload"])
            # Each accepted write appends to sync_changes and updates sync_records.
            delta = new_len + (new_len - old_len)
            if delta > 0 and budget["used"] + delta > budget["quota"]:
                abort(app.response_class(status=507))
            budget["used"] += delta
        seq = next_seq(account)
        version = seq  # monotonic across this account, not just this record
        db().execute(
            """INSERT INTO sync_records(
                account, entity, id, device_id, modified_at, server_version, is_deleted, payload, revision
            ) VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(account, entity, id) DO UPDATE SET
                device_id=excluded.device_id,
                modified_at=excluded.modified_at,
                server_version=excluded.server_version,
                is_deleted=excluded.is_deleted,
                payload=excluded.payload,
                revision=excluded.revision""",
            (
                account, incoming["entity"], incoming["id"], incoming["device_id"],
                incoming["modified_at"], version, incoming["is_deleted"], stored_payload(incoming), incoming["revision"],
            ),
        )
        write_change(account, incoming, version, seq)
        db().execute("INSERT INTO sync_receipts VALUES(?,?,?,?,?,?)",
                     (*key, incoming["revision"], fingerprint, version))
        return "ack", version

    def encode_cursor(account, seq, domain):
        return f"{seq}.{digest(account + chr(0) + domain + chr(0) + str(seq))}"

    def decode_cursor(account, value, domain):
        if value == "":
            return 0
        if not isinstance(value, str) or len(value) > 84 or "." not in value:
            abort(410)
        seq_text, mac = value.split(".", 1)
        if not re.fullmatch(r"[0-9]{1,19}", seq_text) or not re.fullmatch(r"[0-9a-f]{64}", mac):
            abort(410)
        seq = int(seq_text)
        expected = digest(account + chr(0) + domain + chr(0) + seq_text)
        if seq < 0 or seq > INT64_MAX or not hmac_equal(mac, expected):
            abort(410)
        high = db().execute(
            "SELECT IFNULL(MAX(seq), 0) FROM sync_changes WHERE account=?",
            (account,),
        ).fetchone()[0]
        if seq > high:
            abort(410)
        return seq

    def hmac_equal(left, right):
        import hmac
        return hmac.compare_digest(left, right)

    def supported_entities(protocol):
        return ENTITIES if protocol == 1 else (*ENTITIES, "privateTextbook", "favorite")

    def active_protocol(account):
        return 2 if db().execute("SELECT 1 FROM sync_v2_accounts WHERE account=?", (account,)).fetchone() else 1

    def legacy_devices(account):
        return db().execute("""SELECT COUNT(*) FROM sync_devices d WHERE d.account=? AND NOT EXISTS
            (SELECT 1 FROM sync_v2_devices v WHERE v.account=d.account AND v.device=d.device)""", (account,)).fetchone()[0]

    def check_protocol(account, protocol):
        if protocol != active_protocol(account):
            if protocol == 1:
                abort(app.response_class(status=426))
            abort(409)

    @app.get("/v1/private-sync/capabilities")
    def capabilities():
        account = current_user()
        protocol = active_protocol(account)
        return jsonify(serverProtocols=[1, 2], activeProtocol=protocol, entities=supported_entities(protocol),
                       legacyDevices=legacy_devices(account), explicitUpgradeRequired=protocol == 1)

    @app.post("/v1/private-sync/upgrade")
    def upgrade():
        body = safe_json()
        device = parse_device(body.get("deviceID"))
        with transaction():
            account = current_user()
            require_device(account, device)
            if body.get("confirm") != "UPGRADE_SYNC_V2":
                abort(400)
            if legacy_devices(account):
                abort(409)
            db().execute("INSERT OR IGNORE INTO sync_v2_accounts VALUES(?)", (account,))
        return "", 204

    @app.post("/v1/account/export")
    def export_account():
        body = safe_json()
        account = current_user()
        if body.get("userID") != account:
            abort(403)
        limit("account-export:" + account, 120, 60)
        limit_count = integer(body.get("limit", 100), 1, MAX_BATCH)
        cursor = body.get("cursor", "")
        with read_snapshot():
            current_user()
            if cursor == "":
                high = db().execute("SELECT COALESCE(MAX(seq),0) FROM sync_changes WHERE account=?", (account,)).fetchone()[0]
                after = 0
            else:
                match = re.fullmatch(r"([0-9]{1,19})[.]([0-9]{1,19})[.]([a-f0-9]{64})", cursor) if isinstance(cursor, str) else None
                if not match:
                    abort(410)
                high, after = map(int, match.groups()[:2])
                if not 0 <= after <= high <= INT64_MAX or not hmac_equal(match[3], digest(f"export:{account}:{high}:{after}")):
                    abort(410)
            rows = db().execute("""SELECT r.* FROM sync_changes r WHERE r.account=? AND r.seq>? AND r.seq<=?
                AND r.is_deleted=0 AND NOT EXISTS (SELECT 1 FROM sync_changes newer WHERE newer.account=r.account
                  AND newer.entity=r.entity AND newer.id=r.id AND newer.seq>r.seq AND newer.seq<=?)
                ORDER BY r.seq LIMIT ?""", (account, after, high, high, limit_count + 1))
            selected, used, more = [], 1024, False
            try:
                for row in rows:
                    if len(selected) == limit_count:
                        more = True
                        break
                    item = public_record(row, account)
                    size = len(app.json.dumps(item, ensure_ascii=True).encode()) + 1
                    if selected and used + size > 3_800_000:
                        more = True
                        break
                    selected.append(item)
                    used += size
                    after = row["seq"]
            finally:
                rows.close()
            profile = db().execute("SELECT id,email,created FROM accounts WHERE id=?", (account,)).fetchone()
        token = f"{high}.{after}." + digest(f"export:{account}:{high}:{after}") if more else ""
        extra = {}
        if cursor == "" and os.environ.get("MEDCORE_PRIVATE_VOLUME"):
            extra["privateLibrary"] = {"manifest": "/v1/private-library",
                                       "downloadPrefix": "/v1/private-library/files/"}
        return response_json(userID=account, profile=dict(profile), records=selected, cursor=token, hasMore=more, **extra)

    @app.post("/v1/account/delete")
    def delete_account():
        from werkzeug.security import check_password_hash
        body = safe_json()
        account = current_user()
        if body.get("userID") != account:
            abort(403)
        if body.get("confirm") != "DELETE":
            abort(400)
        limit("account-delete:" + account, 8, 900)
        row = db().execute("SELECT password,email FROM accounts WHERE id=?", (account,)).fetchone()
        if not row:
            abort(401)
        if row["password"]:
            password = body.get("password")
            if not isinstance(password, str) or not 1 <= len(password) <= 256 or not check_password_hash(row["password"], password):
                abort(401)
        from private_library import retire_library
        with retire_library(account), transaction():
            current_user()
            fresh = db().execute("SELECT password,email FROM accounts WHERE id=?", (account,)).fetchone()
            if fresh is None or tuple(fresh) != tuple(row):
                abort(401)
            if not row["password"]:
                authenticated = db().execute("""SELECT COALESCE(r.authenticated_at,s.expires-2592000) FROM sessions s
                    LEFT JOIN session_renewals r ON r.session_hash=s.hashed WHERE s.hashed=?""",
                                      (digest(request.headers["Authorization"][7:]),)).fetchone()[0]
                if time.time() - authenticated > 600:
                    abort(401)
            for table in ("google_flows", "google_identities", "sync_v2_accounts", "sync_receipts", "sync_changes", "sync_records", "sync_devices", "sessions"):
                db().execute(f"DELETE FROM {table} WHERE account=?", (account,))
            if table_exists("push_devices"):
                db().execute("DELETE FROM push_devices WHERE owner=?", (account,))
            if table_exists("billing_legacy_accounts"):
                db().execute("DELETE FROM billing_legacy_accounts WHERE account=?", (account,))
            for billing_table in ("hosted_claims", "hosted_subs", "founder_paid"):
                if table_exists(billing_table):
                    db().execute(f"UPDATE {billing_table} SET account=NULL WHERE account=?", (account,))
            db().execute("DELETE FROM challenges WHERE instr(email,?)=1", ("method:"+account+":",))
            if row["email"]:
                db().execute("DELETE FROM challenges WHERE email IN (?,?)", (row["email"], "reset:" + row["email"]))
            db().execute("DELETE FROM submissions WHERE owner=?", (account,))
            db().execute("DELETE FROM accounts WHERE id=?", (account,))
        return "", 204

    @app.post("/v1/auth/device")
    def register_device():
        account = current_user()
        body = safe_json()
        if not isinstance(body, dict):
            abort(400)
        device = parse_device(body.get("deviceID"))
        protocol = integer(body.get("supportedSyncProtocol", 1), 1, 2)
        limit("sync-device:" + account, 20, 3600)
        with transaction():
            current_user()
            if protocol == 1 and active_protocol(account) == 2:
                abort(app.response_class(status=426))
            db().execute(
                "INSERT OR IGNORE INTO sync_devices VALUES(?,?,?)",
                (account, device, int(time.time())),
            )
            if protocol == 2:
                db().execute("INSERT OR IGNORE INTO sync_v2_devices VALUES(?,?)", (account, device))
            else:
                db().execute("DELETE FROM sync_v2_devices WHERE account=? AND device=?", (account, device))
        return "", 204

    @app.post("/v1/private-sync/push")
    def push():
        account = current_user()
        body = safe_json()
        if not isinstance(body, dict):
            abort(400)
        if not isinstance(body.get("userID"), str) or not isinstance(body.get("deviceID"), str):
            abort(400)
        if body["userID"] != account:
            abort(403)
        device = parse_device(body["deviceID"])
        require_device(account, device)
        records = body.get("records")
        if not isinstance(records, list) or len(records) > MAX_BATCH:
            abort(400)
        protocol = integer(body.get("syncProtocol", 1), 1, 2)
        parsed = [parse_record(item, account, device, protocol) for item in records]
        seen = set()
        for item in parsed:
            key = (item["entity"], item["id"])
            if key in seen:
                abort(400)
            seen.add(key)
        limit("sync-push:" + account, 60, 60)
        acknowledgments = []
        competing = []
        response_bytes = 512
        with transaction():
            current_user()
            check_protocol(account, protocol)
            budget = {"used": account_used_bytes(account), "quota": account_quota_bytes()}
            for item in parsed:
                kind, value = apply_record(account, item, budget=budget)
                if kind == "ack":
                    acknowledgments.append({
                        "entity": item["entity"], "id": item["id"],
                        "revision": item["revision"], "serverVersion": value,
                    })
                else:
                    remote = public_record(value, account)
                    response_bytes += len(app.json.dumps(remote, separators=(",", ":"), ensure_ascii=True).encode("utf-8")) + 1
                    if response_bytes > MAX_RESPONSE:
                        abort(413)
                    competing.append(remote)
            response = response_json(acknowledgments=acknowledgments, competingRecords=competing)
        return response

    @app.post("/v1/private-sync/pull")
    def pull():
        account = current_user()
        body = safe_json()
        if not isinstance(body, dict):
            abort(400)
        if not isinstance(body.get("userID"), str) or not isinstance(body.get("deviceID"), str):
            abort(400)
        if body["userID"] != account:
            abort(403)
        device = parse_device(body["deviceID"])
        require_device(account, device)
        if "cursor" not in body or not isinstance(body["cursor"], str):
            abort(400)
        limit_count = integer(body.get("limit"), 1, MAX_BATCH)
        limit("sync-pull:" + account, 120, 60)
        with read_snapshot():
            current_user()
            protocol = integer(body.get("syncProtocol", 1), 1, 2)
            check_protocol(account, protocol)
            domain = "cursor" if protocol == 1 else "cursor-v2"
            after = decode_cursor(account, body["cursor"], domain)
            # Do not materialize up to 100 MB of payloads before enforcing a limit.
            selected = []
            used = 512  # envelope, hasMore, signed cursor and separators
            cursor_seq = after
            high = db().execute(
                "SELECT IFNULL(MAX(seq), 0) FROM sync_changes WHERE account=?", (account,),
            ).fetchone()[0]
            rows = db().execute(
                "SELECT * FROM sync_changes WHERE account=? AND seq>? AND seq<=? ORDER BY seq LIMIT ?",
                (account, after, high, limit_count),
            )
            try:
                for row in rows:
                    item = public_record(row, account)
                    size = len(app.json.dumps(item, separators=(",", ":"), ensure_ascii=True).encode("utf-8")) + 1
                    if selected and used + size > MAX_RESPONSE:
                        break
                    if used + size > MAX_RESPONSE:
                        abort(413)
                    selected.append(item)
                    used += size
                    cursor_seq = row["seq"]
            finally:
                rows.close()
        return response_json(records=selected, cursor=encode_cursor(account, cursor_seq, domain), hasMore=cursor_seq < high)
