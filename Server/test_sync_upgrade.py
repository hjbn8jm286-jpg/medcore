import unittest
from test_private_sync import PrivateSyncTest as _Fixture, record
import account

class ProtocolUpgrade(unittest.TestCase):
    sign_in = _Fixture.sign_in
    auth = _Fixture.auth
    def test_two_devices_upgrade_and_restore(self):
        self.client = account.app.test_client()
        user, token = self.sign_in("upgrade@example.com")
        headers = self.auth(token)
        def call(path, **fields):
            return self.client.post("/v1/"+path, headers=headers, json=fields)
        def device(name, protocol):
            return call("auth/device", deviceID=name, supportedSyncProtocol=protocol)
        mac, tablet = "device-mac-a", "device-tablet-b"
        self.assertEqual(device(mac, 2).status_code, 204)
        self.assertEqual(device(tablet, 1).status_code, 204)
        def read(version, cursor=""):
            return call("private-sync/pull", userID=user, deviceID=tablet, syncProtocol=version, cursor=cursor, limit=100)
        cursor = read(1).json["cursor"]
        def upgrade():
            return call("private-sync/upgrade", deviceID=mac, confirm="UPGRADE_SYNC_V2")
        self.assertEqual(upgrade().status_code, 409)
        self.assertEqual(device(tablet, 2).status_code, 204)
        self.assertEqual(upgrade().status_code, 204)
        self.assertEqual(upgrade().status_code, 204)
        self.assertEqual(read(1).status_code, 426)
        self.assertEqual(read(2,cursor).status_code, 410)
        self.assertEqual(device(tablet, 1).status_code, 426)
        caps = self.client.get("/v1/private-sync/capabilities",headers=headers).json
        self.assertEqual(caps["activeProtocol"], 2)
        rows = [record(userID=user,entity=kind,payload="dGVzdA==") for kind in ("privateTextbook","favorite")]
        self.assertEqual(call("private-sync/push",userID=user,deviceID=mac,syncProtocol=2,records=rows).status_code,200)
        self.assertEqual([(r["entity"],r["payload"]) for r in read(2).json["records"]], [(r["entity"],r["payload"]) for r in rows])
del _Fixture
if __name__ == "__main__":
    unittest.main()
