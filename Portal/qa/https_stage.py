"""Exercise HTTPS and cookie flags through an isolated Caddy reverse proxy on this Mac."""

import os
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path

import httpx

ROOT = Path(__file__).resolve().parents[2]


def port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def main():
    caddy = os.environ.get("CADDY_BIN") or shutil.which("caddy")
    if not caddy:
        raise SystemExit("Provide the path to Caddy in CADDY_BIN.")
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        scratch = Path(tmp)
        backend, frontend = port(), port()
        site = "https://localhost:" + str(frontend)
        env = {
            **os.environ,
            "XDG_CONFIG_HOME": tmp,
            "XDG_DATA_HOME": tmp,
            "PORTAL_DB": str(scratch / "web.sqlite"),
            "PORTAL_ORIGIN": site,
            "PORTAL_SECRET": secrets.token_urlsafe(48),
            "PORTAL_API": "http://127.0.0.1:51841",
        }
        env.pop("PORTAL_SECRET_FILE", None)

        def serve(command, cwd):
            proc = subprocess.Popen(
                command,
                cwd=cwd,
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

            def stop():
                proc.terminate()
                proc.wait(timeout=10)

            stack.callback(stop)

        subprocess.run(
            [
                "openssl",
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-days",
                "1",
                "-subj",
                "/CN=localhost",
                "-addext",
                "subjectAltName=DNS:localhost",
                "-keyout",
                "key.pem",
                "-out",
                "cert.pem",
            ],
            cwd=tmp,
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        config = scratch / "Caddyfile"
        config.write_text(
            "{\n admin off\n auto_https disable_redirects\n}\n"
            + site
            + " {\n bind 127.0.0.1\n tls "
            + str(scratch / "cert.pem")
            + " "
            + str(scratch / "key.pem")
            + "\n reverse_proxy 127.0.0.1:"
            + str(backend)
            + "\n}\n"
        )
        serve(
            [
                sys.executable,
                "-m",
                "gunicorn",
                "--no-control-socket",
                "--bind",
                f"127.0.0.1:{backend}",
                "app:create_app()",
            ],
            ROOT / "Portal",
        )
        serve([caddy, "run", "--config", str(config)], scratch)
        import ssl

        trust = ssl.create_default_context(cafile=str(scratch / "cert.pem"))
        with httpx.Client(
            base_url=site, verify=trust, trust_env=False, timeout=4
        ) as client:
            for _ in range(60):
                try:
                    if client.get("/healthz").status_code == 200:
                        break
                except httpx.TransportError:
                    pass
                time.sleep(0.1)
            response = client.get("/en/account")
            response.raise_for_status()
            flags = response.headers["set-cookie"].lower()
            assert all(x in flags for x in ("; secure", "httponly", "samesite=lax"))
            assert "no-store" in response.headers["cache-control"]
            assert response.headers["strict-transport-security"] == "max-age=31536000"
            assert client.get("/zh/admin").is_redirect
            print(
                "Trusted temporary TLS certificate, reverse proxy, health, secure cookies, private caching, HSTS and signed-out admin redirect: passed."
            )


if __name__ == "__main__":
    main()
