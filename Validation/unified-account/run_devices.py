"""Run compiled probes against a disposable loopback service with two booted simulators."""
import argparse
import os
import sqlite3
import json
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import threading
from unittest.mock import patch

from werkzeug.serving import make_server

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("mac_probe", "sim_probe", "ipad", "iphone"):
        parser.add_argument(name)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        os.environ.pop("MEDCORE_AUTH_SECRET_FILE", None)
        os.environ.update(MEDCORE_AUTH_DB=directory+"/qa.sqlite",MEDCORE_AUTH_SECRET=secrets.token_hex(32))
        sys.path.insert(0, str(Path(__file__).resolve().parents[2]/"Server"))
        import account
        client = account.app.test_client()
        address = "three-devices@example.com"
        with patch.object(account, "send_mail") as mail:
            assert client.post("/v1/auth/email/code/request",json={"email":address}).status_code == 204
        login = client.post("/v1/auth/email/code",json={"email":address,"code":mail.call_args.args[1]}).json
        service = make_server("127.0.0.1",0,account.app,threaded=True)
        port = service.server_port
        thread = threading.Thread(target=service.serve_forever)
        thread.start()
        try:
            committed = 0
            for simulator,device,role in [(None,"probe-mac","create"),(args.ipad,"probe-ipad","annotate"),
                                          (args.iphone,"probe-iphone","practice"),(None,"probe-mac","verify"),
                                          (args.ipad,"probe-clean-install","verify"),(args.ipad,"probe-ipad","offline"),
                                          (args.ipad,"probe-ipad","recovered"),(None,"probe-mac","recovered")]:
                if role == "offline":
                    service.shutdown()
                    thread.join()
                    service.server_close()
                elif role == "recovered" and not thread.is_alive():
                    service = make_server("127.0.0.1",port,account.app,threaded=True)
                    thread = threading.Thread(target=service.serve_forever)
                    thread.start()
                command = ["xcrun","simctl","spawn",simulator,args.sim_probe] if simulator else [args.mac_probe]
                env = dict(os.environ)
                env[("SIMCTL_CHILD_" if simulator else "")+"MEDCORE_TEST_SESSION"] = login["accessToken"]
                subprocess.run(command+[str(port),login["userID"],device,role],env=env,check=True,timeout=90)
                with sqlite3.connect(os.environ["MEDCORE_AUTH_DB"]) as db:
                    history = db.execute("SELECT entity,id,payload FROM sync_changes ORDER BY seq").fetchall()
                    previous = {}
                    for kind,key,payload in history:
                        old = previous.get((kind,key))
                        if old and old != payload:
                            before,after = json.loads(old),json.loads(payload)
                            print("Changed fields",kind,[k for k in after.get("values",{}) if before["values"].get(k)!=after["values"].get(k)],flush=True)
                        previous[kind,key] = payload
                    print("Committed revisions",role, len(history),flush=True)
                    if role in ("verify","offline") or device == "probe-mac" and role == "recovered":
                        assert len(history) == committed, "Read-only verification uploaded a revision"
                    committed = len(history)
        finally:
            if thread.is_alive():
                service.shutdown()
                thread.join()
            service.server_close()

if __name__ == "__main__":
    main()
