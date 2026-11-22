"""Exercise the macOS sync engine against a real temporary server, keeping passwords in RAM."""
import json, os, pathlib, secrets, sqlite3, subprocess, sys, tempfile, threading, time
from unittest.mock import patch
from urllib.request import Request, ProxyHandler, build_opener
from werkzeug.serving import make_server, WSGIRequestHandler
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "Server"))
class Quiet(WSGIRequestHandler):
    def log(self,*args): pass
with tempfile.TemporaryDirectory() as temp:
    root = pathlib.Path(temp)
    os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=str(root/"service.sqlite"))
    import account
    service = make_server("127.0.0.1",0,account.app,threaded=True,request_handler=Quiet)
    threading.Thread(target=service.serve_forever,daemon=True).start()
    origin = f"http://127.0.0.1:{service.server_port}"
    def post(route, fields, token=""):
        req = Request(origin+"/v1/"+route, data=json.dumps(fields).encode(),headers={"Content-Type":"application/json","Authorization":"Bearer "+token})
        with build_opener(ProxyHandler({})).open(req,timeout=8) as r:
            return json.loads(r.read() or b"{}")
    email,password="qa-reinstall@example.com",secrets.token_urlsafe(24)
    with patch.object(account,"send_mail") as mail:
        post("auth/email/code/request",{"email":email})
    post("auth/email/code",dict(email=email,code=mail.call_args.args[1],password=password))
    for mode in ("original","reinstalled"):
        session=post("auth/email/password",dict(email=email,password=password))
        token=session["accessToken"]
        dev="device-"+mode
        post("auth/device",dict(deviceID=dev,supportedSyncProtocol=2),token)
        if mode=="original":
            post("private-sync/upgrade",dict(deviceID=dev,confirm="UPGRADE_SYNC_V2"),token)
        with tempfile.TemporaryDirectory(dir=root) as install:
            p=subprocess.run([sys.argv[1],mode,install,origin],input=json.dumps(session).encode(),stdout=subprocess.PIPE)
            if p.returncode: raise SystemExit(f"Native {mode} exit {p.returncode}")
            print(p.stdout.decode().strip())
        post("auth/logout",{},token)
    service.shutdown()
    stamp=time.perf_counter()
    with sqlite3.connect(root/"service.sqlite") as src, sqlite3.connect(root/"restored.sqlite") as dst:
        src.backup(dst)
        assert dst.execute("PRAGMA integrity_check").fetchone()[0]=="ok"
        assert list(src.iterdump())==list(dst.iterdump())
        print("Isolated SQLite backup restore with identical logical contents, elapsed_s",round(time.perf_counter()-stamp,4))
        print("Restored entity counts",dst.execute("select entity,count(*) from sync_records group by entity").fetchall())
