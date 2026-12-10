"""Exercise committed private data across independent server processes and a restored DB."""
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import unittest
from deploy.backup_sqlite import backup


class RestartRestore(unittest.TestCase):
    def test_process_restart_and_restore(self):
        server = Path(__file__).resolve().parent
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "source.sqlite"
            restored = Path(directory) / "restored.sqlite"
            env = dict(os.environ, MEDCORE_AUTH_DB=str(source), MEDCORE_AUTH_SECRET=secrets.token_hex(32))
            env.pop("MEDCORE_AUTH_SECRET_FILE", None)
            def run(script, data=None):
                output = subprocess.run([sys.executable, "-c", script], cwd=server, env=env,
                                        input=json.dumps(data), text=True, capture_output=True, check=True)
                return json.loads(output.stdout)
            session = run("""
import account, json, uuid
from unittest.mock import patch
c=account.app.test_client()
with patch.object(account,"send_mail") as mail:
    c.post("/v1/auth/email/code/request",json={"email":"restart@example.com"})
s=c.post("/v1/auth/email/code",json={"email":"restart@example.com","code":mail.call_args.args[1]}).json
h={"Authorization":"Bearer "+s["accessToken"]}
body=dict(userID=s["userID"],deviceID="restart-mac")
assert c.post("/v1/auth/device",json=body,headers=h).status_code==204
record=dict(**body,entity="annotation",id=str(uuid.uuid4()),revision=str(uuid.uuid4()),modifiedAt=1,syncVersion=0,isDeleted=False,clockTrusted=False,payload="bm90ZQ==")
r=c.post("/v1/private-sync/push",json=dict(**body,records=[record]),headers=h)
assert r.status_code==200 and len(r.json["acknowledgments"])==1
print(json.dumps(s))
""")
            read = """
import account, json, sys
s=json.load(sys.stdin)
c=account.app.test_client()
h={"Authorization":"Bearer "+s["accessToken"]}
body=dict(userID=s["userID"],deviceID="fresh-tablet")
assert c.post("/v1/auth/device",json=body,headers=h).status_code==204
r=c.post("/v1/private-sync/pull",json=dict(**body,cursor="",limit=100),headers=h)
assert r.status_code==200
print(json.dumps([x["payload"] for x in r.json["records"]]))
"""
            self.assertEqual(run(read,session),["bm90ZQ=="])
            backup(source,restored)
            env["MEDCORE_AUTH_DB"] = str(restored)
            self.assertEqual(run(read,session),["bm90ZQ=="])
            with self.assertRaises(FileExistsError):
                backup(source,restored)
