import base64
import hashlib
import json
import os
from pathlib import Path
import secrets
import sqlite3
import tempfile
import unittest
import uuid

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, NoEncryption

folder=tempfile.TemporaryDirectory()
os.environ.setdefault('MEDCORE_AUTH_SECRET',secrets.token_hex(32))
os.environ.setdefault('MEDCORE_AUTH_DB',folder.name+'/accounts.sqlite')
import account


class CommunityTest(unittest.TestCase):
    def test_review_and_public_packages(self):
        app=account.app
        http=app.test_client()
        runner=app.test_cli_runner()
        with tempfile.TemporaryDirectory() as path:
            key=Ed25519PrivateKey.generate()
            secret=Path(path)/'key'
            secret.write_bytes(base64.b64encode(key.private_bytes(Encoding.Raw,PrivateFormat.Raw,NoEncryption())))
            os.environ.update(MEDCORE_RELEASE_DIR=path+'/public',MEDCORE_PUBLISHER_KEY_FILE=str(secret),MEDCORE_PUBLIC_BASE_URL='https://example.test')
            with app.app_context():
                user=uuid.uuid4().hex
                account.db().execute('INSERT INTO accounts(id,created) VALUES(?,0)',(user,))
                token=account.session(user).json['accessToken']
            headers={'Authorization':'Bearer '+token}
            subject=uuid.uuid4().hex
            edition=str(uuid.uuid4())
            data=dict(kind='knowledge',source='原创',rights=True,content=dict(title='测试',body='仅用于验收'+subject,textbook='教材',chapter='第一章'))
            url='/v1/contributions'
            self.assertEqual(http.post(url,json=data).status_code,401)
            def send():
                return http.post(url,json=data,headers=headers)
            data['rights']=False
            self.assertEqual(send().status_code,400)
            data['rights']=True
            first=send()
            self.assertEqual(first.status_code,201)
            def review(item,decision,revision=1):
                result=runner.invoke(args=['review-submission',item,decision,'--reviewer','测试审核员','--reason','逐条核对','--subject',subject,'--textbook-id',edition,'--revision',str(revision)])
                self.assertEqual(result.exit_code,0,str(result.exception))
            self.assertEqual(send().json,first.json)
            catalog='/v1/textbooks/'+subject+'/catalog'
            self.assertEqual(http.get(catalog).status_code,404)
            review(first.json['id'],'reject')
            second=send()
            self.assertNotEqual(first.json['id'],second.json['id'])
            review(second.json['id'],'approve')
            self.assertEqual(http.get(catalog).json['chapters'][0]['questionCount'],0)
            data.update(kind='question',content=dict(textbook='教材',chapter='第一章',prompt='测试题'+subject,options=['甲','乙'],answer=0,explanation='测试解析'))
            data['content'].update(answerIndices=[1])
            self.assertEqual(send().status_code,400)
            data['content'].update(answerIndices=[0],catalogEditionID='edition-test')
            submitted = send().json
            item_id = submitted['id']
            revise_url = url+'/'+item_id+'/revision'
            review(item_id,'request-changes')
            self.assertEqual(http.get(url+'/mine',headers=headers).json[0]['state'],'changes_requested')
            before = http.get(revise_url,headers=headers).json
            self.assertEqual(before['revision'],1)
            self.assertEqual(before['reason'],'逐条核对')
            self.assertEqual(http.get(catalog).json['chapters'][0]['questionCount'],0)
            new = dict(revision=1,source='原创，已补充定位',explanation='修订后的解析',rights=True)
            self.assertEqual(http.post(revise_url,headers=headers,json=dict(new,rights=False)).status_code,400)
            self.assertEqual(http.post(revise_url,headers=headers,json=dict(new,source=data['source'],explanation=data['content']['explanation'])).status_code,400)
            reply=http.post(revise_url,headers=headers,json=new)
            self.assertEqual(reply.json,dict(id=item_id,state='pending',revision=2))
            self.assertEqual(http.post(revise_url,headers=headers,json=new).status_code,409)
            stale=runner.invoke(args=['review-submission',item_id,'reject','--reviewer','审核员','--reason','过时的决定'])
            self.assertNotEqual(stale.exit_code,0)
            queued = [json.loads(line) for line in runner.invoke(args=['review-queue']).output.splitlines()]
            current = next(row for row in queued if row['id'] == item_id)
            self.assertEqual(current['revision'],2)
            self.assertEqual(current['prior_reviews'][0]['source'],data['source'])
            review(item_id,'approve',revision=2)
            self.assertEqual(http.get(url+'/mine',headers=headers).json[0]['state'],'published')
            item=http.get(catalog).json['chapters'][0]
            from urllib.parse import urlsplit
            def fetch(field):
                response=http.get(urlsplit(item[field]).path)
                try:return response.data
                finally:response.close()
            manifest=fetch('manifestURL')
            key.public_key().verify(fetch('signatureURL'),manifest)
            binary=fetch('databaseURL')
            self.assertEqual(hashlib.sha256(binary).hexdigest(),json.loads(manifest)['sha256'])
            package=Path(path)/'test.sqlite'
            package.write_bytes(binary)
            with sqlite3.connect(package) as conn:
                self.assertEqual(conn.execute('select count(*) from knowledge_points').fetchone()[0],1)
                self.assertEqual(conn.execute('select explanation from questions').fetchall(),[('修订后的解析',)])
            data['content']['options'].reverse()
            self.assertEqual(send().status_code,409)
