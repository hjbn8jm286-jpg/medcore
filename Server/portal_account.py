"""Read the authenticated account's devices and sync summary without exporting private content."""

import hmac
import time

from flask import abort, jsonify, request


def register(app, db, current_account, digest, transaction):
    @app.get("/v1/account/overview")
    def portal_overview():
        account = current_account()
        uid = account["id"]
        current = digest(request.headers["Authorization"][7:])
        sessions = db().execute(
            """SELECT hashed,expires FROM sessions WHERE account=? AND expires>?
                                   ORDER BY expires DESC""",
            (uid, time.time()),
        )
        devices = db().execute(
            "SELECT device,created FROM sync_devices WHERE account=? ORDER BY created DESC",
            (uid,),
        )
        count = (
            db()
            .execute(
                "SELECT count(*) FROM sync_records WHERE account=? AND is_deleted=0",
                (uid,),
            )
            .fetchone()[0]
        )
        seq = (
            db()
            .execute(
                "SELECT coalesce(max(seq),0) FROM sync_changes WHERE account=?", (uid,)
            )
            .fetchone()[0]
        )
        v2 = (
            db()
            .execute("SELECT 1 FROM sync_v2_accounts WHERE account=?", (uid,))
            .fetchone()
        )
        return jsonify(
            userID=uid,
            created=account["created"],
            email=account["email"],
            apple=bool(account["apple"]),
            sessions=[
                dict(
                    id=digest("session-id:" + s["hashed"]),
                    current=s["hashed"] == current,
                    expires=s["expires"],
                )
                for s in sessions
            ],
            syncDevices=[
                dict(id=d["device"], registered=d["created"]) for d in devices
            ],
            sync=dict(records=count, revision=seq, protocol=2 if v2 else 1),
        )

    @app.post("/v1/account/sessions/revoke")
    def portal_revoke_session():
        with transaction():
            uid = current_account(fresh=True)["id"]
            body = request.get_json(silent=True)
            target = body.get("id") if isinstance(body, dict) else None
            if not isinstance(target, str) or not target.isascii() or len(target) != 64:
                abort(400)
            for row in db().execute(
                "SELECT hashed FROM sessions WHERE account=?", (uid,)
            ):
                if hmac.compare_digest(digest("session-id:" + row["hashed"]), target):
                    db().execute(
                        "DELETE FROM sessions WHERE account=? AND hashed=?",
                        (uid, row["hashed"]),
                    )
                    return "", 204
            abort(404)
