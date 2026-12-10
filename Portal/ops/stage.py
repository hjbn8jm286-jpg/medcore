"""Start the isolated portal and identity server on loopback with Gunicorn."""

import json
import os
import secrets
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STATE = ROOT / "build/portal-stage"
STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
os.umask(0o077)


def secret(name):
    path = STATE / name
    if not path.exists():
        with path.open("x") as file:
            file.write(secrets.token_urlsafe(48))
    return path.read_text().strip()


common = {
    key: os.environ[key]
    for key in ("HOME", "PATH", "LANG", "TMPDIR")
    if key in os.environ
}
common["PYTHONDONTWRITEBYTECODE"] = "1"
identities = STATE / "preview-accounts.json"
admin = (
    json.loads(identities.read_text())["admin"]["userID"] if identities.exists() else ""
)
services = [
    (
        "Server",
        51841,
        "account:app",
        dict(
            MEDCORE_AUTH_DB=str(STATE / "accounts.sqlite"),
            MEDCORE_AUTH_SECRET=secret("account-key"),
        ),
    ),
    (
        "Portal",
        51840,
        "app:create_app()",
        dict(
            PORTAL_LOCAL_REVIEW="1",
            PORTAL_RELEASES=str(ROOT / "Portal/ops/stage-releases.json"),
            PORTAL_ADMIN_IDS=admin,
            PORTAL_DB=str(STATE / "site.sqlite"),
            PORTAL_API="http://127.0.0.1:51841",
            PORTAL_ORIGIN="http://127.0.0.1:51840",
            PORTAL_SECRET=secret("site-key"),
        ),
    ),
]
children = []


def stop(signum, frame):
    raise SystemExit(128 + signum)


signal.signal(signal.SIGTERM, stop)
try:
    for directory, port, factory, settings in services:
        children.append(
            subprocess.Popen(
                [
                    sys.executable,
                    "-m",
                    "gunicorn",
                    "--no-control-socket",
                    "-b",
                    f"127.0.0.1:{port}",
                    "--threads",
                    "4",
                    factory,
                ],
                cwd=ROOT / directory,
                env={**common, **settings},
            )
        )
    while all(p.poll() is None for p in children):
        time.sleep(1)
    sys.exit(next((p.returncode for p in children if p.returncode), 1))
finally:
    for p in children:
        if p.poll() is None:
            p.terminate()
    for p in children:
        p.wait()
