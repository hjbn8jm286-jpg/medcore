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

    def test_upload_streams_without_holding_lock_and_rate_limits(self):
        import fcntl, io
        from private_library import folder
        self.client = account.app.test_client()
        with tempfile.TemporaryDirectory() as root, patch.dict(os.environ, MEDCORE_PRIVATE_VOLUME=root, MEDCORE_LIBRARY_TEST_VOLUME="1"):
            user, token = self.sign_in("library-stream@example.com")
            headers = self.auth(token)
            payload = b"chunk-stream-check" * 2048
            digest = hashlib.sha256(payload).hexdigest()
            lock_free_during_stream = []

            class ProbingStream:
                def __init__(self, data, lock_path):
                    self._buf = io.BytesIO(data)
                    self._lock_path = lock_path
                    self._checked = False

                def tell(self):
                    return self._buf.tell()

                def seek(self, offset, whence=0):
                    return self._buf.seek(offset, whence)

                def read(self, n=-1):
                    if not self._checked:
                        self._checked = True
                        with open(self._lock_path, "a") as fh:
                            try:
                                fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
                                lock_free_during_stream.append(True)
                                fcntl.flock(fh, fcntl.LOCK_UN)
                            except BlockingIOError:
                                lock_free_during_stream.append(False)
                    return self._buf.read(n)

            user_root = folder(user)
            lock_path = user_root.parent / (user_root.name + ".lock")
            res = self.client.put(
                "/v1/private-library/files/" + digest,
                input_stream=ProbingStream(payload, lock_path),
                content_length=len(payload),
                headers=headers,
            )
            self.assertEqual(res.status_code, 204)
            self.assertEqual(lock_free_during_stream, [True])
            # Verify upload rate limit triggers after 30 requests in window.
            statuses = []
            for i in range(30):
                b = f"rate-{i}".encode()
                d = hashlib.sha256(b).hexdigest()
                statuses.append(self.client.put("/v1/private-library/files/" + d, data=b, headers=headers).status_code)
            self.assertIn(429, statuses)

    def test_encrypted_library_roundtrip_and_range(self):
        self.client = account.app.test_client()
        with tempfile.TemporaryDirectory() as root, patch.dict(os.environ, MEDCORE_PRIVATE_VOLUME=root, MEDCORE_LIBRARY_TEST_VOLUME="1", MEDCORE_DATA_KEY="44"*32):
            user, token = self.sign_in("library-encrypt@example.com")
            headers = self.auth(token)
            payload = b"encrypted-library-bytes"*20
            digest = hashlib.sha256(payload).hexdigest()
            url = "/v1/private-library/files/" + digest
            self.assertEqual(self.client.put(url, data=payload, headers=headers).status_code, 204)
            from private_library import folder
            stored = (folder(user) / digest).read_bytes()
            self.assertTrue(stored.startswith(b"MCENC1"))
            self.assertNotEqual(stored, payload)
            with self.client.get(url, headers=headers) as downloaded:
                self.assertEqual(downloaded.data, payload)
            ranged = self.client.get(url, headers=dict(headers, Range="bytes=2-8"))
            self.assertEqual(ranged.status_code, 206)
            self.assertEqual(ranged.data, payload[2:9])
            ranged.close()

del Fixture
