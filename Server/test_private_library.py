import hashlib
import os
import shutil
from pathlib import Path
import tempfile
import unittest
from uuid import uuid4
from unittest.mock import patch
from test_private_sync import PrivateSyncTest as Fixture
import account


class Library(unittest.TestCase):
    sign_in, auth = Fixture.sign_in, Fixture.auth

    def test_restore_revision_conflict_and_private_bytes(self):
        self.client = account.app.test_client()
        with tempfile.TemporaryDirectory() as root, patch.dict(os.environ,MEDCORE_PRIVATE_VOLUME=root,MEDCORE_LIBRARY_TEST_VOLUME="1"):
            a,at = self.sign_in("library-a@example.com")
            b,bt = self.sign_in("library-b@example.com")
            headers = self.auth(at)
            file = b"private textbook"*300000
            digest=hashlib.sha256(file).hexdigest()
            files="/v1/private-library/files/"+digest
            entries="/v1/private-library/entries/"
            self.assertEqual(self.client.put(files,data=file,headers=headers).status_code,204)
            self.assertEqual(self.client.put(files,data=file,headers=headers).status_code,204)
            self.assertEqual(self.client.get(files,headers=self.auth(bt)).status_code,404)
            self.assertEqual(self.client.get(files).status_code,401)
            with self.client.get(files,headers=headers) as downloaded:
                self.assertEqual(downloaded.data,file)
            ranged=self.client.get(files,headers=dict(headers,Range="bytes=4-12"))
            self.assertEqual(ranged.status_code,206)
            self.assertEqual(ranged.data,file[4:13])
            ranged.close()
            key=str(uuid4())
            row=dict(name="私人教材",kind="pdf",version=0,value=1,digest=digest,operation=str(uuid4()))
            self.assertEqual(self.client.put(entries+key,json=row,headers=headers).json,dict(version=1))
            self.assertEqual(self.client.put(entries+key,json=row,headers=headers).json,dict(version=1))
            row.update(operation=str(uuid4()),value=3)
            self.assertEqual(self.client.put(entries+key,json=row,headers=headers).status_code,409)
            row.update(version=1)
            self.assertEqual(self.client.put(entries+key,json=row,headers=headers).json,dict(version=2))
            self.assertEqual(self.client.put(entries+key,json=dict(row,version=0),headers=self.auth(bt)).status_code,422)
            self.assertEqual(self.client.get("/v1/private-library",headers=self.auth(bt)).json["entries"],[])
            pref=dict(name="字号",kind="preference",version=0,value=22,operation=str(uuid4()))
            self.assertEqual(self.client.put(entries+"reader-font",json=pref,headers=headers).status_code,200)
            listing=self.client.get("/v1/private-library",headers=headers).json["entries"]
            self.assertEqual({r["value"] for r in listing},{3,22})
            for pref_key, pref_value in [("reader-appearance",2),("library-sort",1)]:
                payload = dict(pref,value=pref_value,operation=str(uuid4()))
                self.assertEqual(self.client.put(entries+pref_key,json=payload,headers=headers).status_code,200)
                self.assertEqual(self.client.put(entries+pref_key,json=dict(payload,value=99),headers=headers).status_code,400)
            from private_library import folder
            own, other = folder(a), folder(b)
            result = self.client.post("/v1/account/delete",headers=headers,json=dict(userID=a,confirm="DELETE",password="practicePassword"))
            self.assertEqual(result.status_code,204)
            self.assertFalse(own.exists())
            self.assertTrue(other.exists())

    def test_restore_quiescent_private_volume(self):
        self.client = account.app.test_client()
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "original"
            source.mkdir()
            saved = Path(directory) / "snapshot"
            restored = Path(directory) / "restored"
            with patch.dict(os.environ, MEDCORE_PRIVATE_VOLUME=str(source), MEDCORE_LIBRARY_TEST_VOLUME="1"):
                user, token = self.sign_in("restore-library@example.com")
                headers = self.auth(token)
                data = os.urandom(65536)
                digest = hashlib.sha256(data).hexdigest()
                file_url = "/v1/private-library/files/" + digest
                self.assertEqual(self.client.put(file_url, data=data, headers=headers).status_code, 204)
                row = dict(name="备份教材",kind="pdf",version=0,value=7,digest=digest,operation=str(uuid4()))
                self.assertEqual(self.client.put("/v1/private-library/entries/"+str(uuid4()),json=row,headers=headers).status_code,200)
                listing = self.client.get("/v1/private-library",headers=headers).json
                # All requests have closed their catalog connections before this offline snapshot.
                shutil.copytree(source, saved)
            shutil.copytree(saved, restored)
            with patch.dict(os.environ, MEDCORE_PRIVATE_VOLUME=str(restored), MEDCORE_LIBRARY_TEST_VOLUME="1"):
                self.assertEqual(self.client.get("/v1/private-library",headers=headers).json,listing)
                with self.client.get(file_url,headers=headers) as recovered:
                    self.assertEqual(hashlib.sha256(recovered.data).hexdigest(),digest)

del Fixture
