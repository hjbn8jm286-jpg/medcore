"""Provision two disposable login identities only in the fixed loopback staging databases."""

import json
import os
import secrets
import sys
from pathlib import Path
from unittest.mock import patch

root = Path(__file__).resolve().parents[2]
state = root / "build" / "portal-stage"
out = state / "preview-accounts.json"
if out.exists():
    raise SystemExit(f"Existing preview identities are in {out}")
if not (state / "account-key").is_file():
    raise SystemExit(
        "Start the loopback staging service before provisioning preview accounts."
    )
os.umask(0o077)
sys.path.insert(0, str(root / "Server"))
with patch.dict(
    os.environ,
    {
        "MEDCORE_AUTH_DB": str(state / "accounts.sqlite"),
        "MEDCORE_AUTH_SECRET": (state / "account-key").read_text().strip(),
    },
    clear=True,
):
    import account

    client = account.app.test_client()
    identities = {}
    for role in ("member", "admin"):
        email = "medcore-preview-" + secrets.token_hex(6) + "@example.com"
        password = secrets.token_urlsafe(18)
        inbox = {}
        with patch.object(
            account, "send_mail", lambda addr, code: inbox.update({addr: code})
        ):
            if (
                client.post(
                    "/v1/auth/email/code/request", json={"email": email}
                ).status_code
                != 204
            ):
                raise RuntimeError("Isolated registration failed")
        result = client.post(
            "/v1/auth/email/code",
            json=dict(email=email, code=inbox[email], password=password),
        )
        if result.status_code != 200:
            raise RuntimeError("Isolated registration failed")
        identities[role] = {
            "email": email,
            "password": password,
            "userID": result.json["userID"],
        }
        client.post(
            "/v1/auth/logout",
            headers={"Authorization": "Bearer " + result.json["accessToken"]},
            json={},
        )
    with out.open("x") as f:
        json.dump(identities, f, ensure_ascii=False, indent=2)
print(
    f"Preview sign-in details saved privately in {out}. Restart the staging service to enable its test admin."
)
