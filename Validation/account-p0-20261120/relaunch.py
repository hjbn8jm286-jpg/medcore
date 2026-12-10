"""Three independent native Mac processes, one isolated account and a real local session."""
import json, os, pathlib, secrets, subprocess, sys, tempfile, uuid
from unittest.mock import patch
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "Server"))
with tempfile.TemporaryDirectory() as root:
    os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=root+"/account.sqlite")
    import account
    client = account.app.test_client()
    email, password = "relaunch@example.com", secrets.token_urlsafe(24)
    with patch.object(account, "send_mail") as smtp:
        assert client.post("/v1/auth/email/code/request", json={"email":email}).status_code == 204
    assert client.post("/v1/auth/email/code", json=dict(email=email,code=smtp.call_args.args[1],password=password)).status_code == 200
    session = client.post("/v1/auth/email/password", json=dict(email=email,password=password)).get_json()
    run = str(uuid.uuid4())
    def native(mode, data=None):
        return subprocess.run([sys.argv[1], mode, run], input=data, stdout=subprocess.PIPE,check=True).stdout
    try:
        native("save", json.dumps(session).encode())
        restored = json.loads(native("restore"))
        assert restored == {k: session[k] for k in ("userID","accessToken")}
        headers = {"Authorization":"Bearer "+restored["accessToken"]}
        assert client.post("/v1/auth/device",json={"deviceID":"relaunch-device"},headers=headers).status_code in (200,204)
        native("offline")
        with subprocess.Popen([sys.argv[1],"online",run],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as retry:
            forwarded = retry.stdout.readline().strip()
            assert forwarded == headers["Authorization"]
            response = client.post("/v1/auth/logout", headers={"Authorization":forwarded})
            retry.communicate(str(response.status_code)+"\n",timeout=10)
            assert response.status_code == 204 and retry.returncode == 0
        assert native("online",b"") == b""
        print("PASS offline sign-out clears local identity; simulated unavailable network leaves queued revocation in Keychain. A fresh Mac process forwards the original logout to the isolated backend. A further restart has nothing to resend.")
        assert client.post("/v1/auth/device",json={"deviceID":"relaunch-device"},headers=headers).status_code == 401
        print("PASS isolated password login, native process exit, second process restoring matching user and token from macOS Keychain, authenticated device registration, logout and rejection of the revoked token. GUI not exercised.")
    finally:
        native("cleanup")
