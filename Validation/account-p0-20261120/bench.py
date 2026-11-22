"""Loopback integration benchmark. Uses an ephemeral backend, SMTP stub and generated accounts."""
import socket
from http.client import RemoteDisconnected
import base64, concurrent.futures, json, os, pathlib, resource, secrets, sqlite3, subprocess, sys, tempfile, time, uuid
from urllib.request import Request, build_opener, ProxyHandler
from unittest.mock import patch

server = pathlib.Path(__file__).resolve().parents[2] / 'Server'
sys.path.insert(0, str(server))
def worker():
    import account
    from werkzeug.serving import make_server
    def delay_response(environ, start_response):
        def start(status, headers, exc_info=None):
            if environ.get('HTTP_X_QA_DELAY') == 'yes':
                time.sleep(0.18)
            if environ.get('HTTP_X_QA_LINK') in ('drop', 'slow'):
                time.sleep(0.09)
                if environ['HTTP_X_QA_LINK'] == 'drop':
                    environ['werkzeug.socket'].shutdown(socket.SHUT_RDWR)
            return start_response(status, headers, exc_info)
        return account.app(environ, start)
    svc = make_server('127.0.0.1', 0, delay_response, threaded=True)
    print(svc.server_port, flush=True)
    svc.serve_forever()

if sys.argv[1:] == ['serve']:
    worker()
    sys.exit()

with tempfile.TemporaryDirectory() as tmp:
    root = pathlib.Path(tmp)
    db = root/'test.sqlite'
    os.environ.update(MEDCORE_AUTH_SECRET=secrets.token_hex(32), MEDCORE_AUTH_DB=str(db))
    import account
    from test_private_sync import record
    pwd = secrets.token_urlsafe(24)
    emails = [f'bench{i}@example.com' for i in range(8)]
    codes = []
    c = account.app.test_client()
    for email in emails:
        with patch.object(account, 'send_mail') as deliver:
            assert c.post('/v1/auth/email/code/request',json={'email':email}).status_code==204
            code = deliver.call_args.args[1]; codes.append(code)
        assert c.post('/v1/auth/email/code',json=dict(email=email,code=code,password=pwd)).status_code==200
    logfile = root/'http.log'
    def start():
        with logfile.open('ab') as log:
            p=subprocess.Popen([sys.executable,__file__,'serve'],stdout=subprocess.PIPE,stderr=log,text=True)
        return p, 'http://127.0.0.1:'+p.stdout.readline().strip()
    proc, origin = start()
    try:
        def post(path, data, token=None, delay=False, timeout=10, link=None):
            headers={'Content-Type':'application/json'}
            if link: headers['X-QA-Link'] = link
            if delay: headers['X-QA-Delay']='yes'
            if token: headers['Authorization']='Bearer '+token
            with build_opener(ProxyHandler({})).open(Request(origin+path,data=json.dumps(data).encode(),headers=headers),timeout=timeout) as r:
                return json.loads(r.read() or b'{}')
        t=time.monotonic()
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            sessions=list(pool.map(lambda e:post('/v1/auth/email/password',dict(email=e,password=pwd)),emails))
        print('parallel logins 8/8 elapsed_s',round(time.monotonic()-t,4))
        u=sessions[0]['userID']; token=sessions[0]['accessToken']; device='device-mac-a'
        post('/v1/auth/device',{'deviceID':device},token)
        def sync(path,**fields):return post('/v1/private-sync/'+path,dict(userID=u,deviceID=device,**fields),token)
        expected={}
        t=time.monotonic()
        for batch in range(10):
            group=[]
            for i in range(100):
                key=str(uuid.uuid4())
                data=base64.b64encode(json.dumps({'prompt':'test '+str(batch*100+i),'options':['A','B'],'answer':0}).encode()).decode()
                group.append(record(id=key,userID=u,entity='privateQuestion',revision=str(uuid.uuid4()),payload=data))
                expected[key]=data
            assert len(sync('push',records=group)['acknowledgments'])==100
        print('push 1000/1000 batches=10 elapsed_s',round(time.monotonic()-t,4))
        assert len(sync('push',records=group)['acknowledgments'])==100
        extra = record(id=str(uuid.uuid4()),userID=u,entity='privateQuestion',revision=str(uuid.uuid4()),payload="e30=")
        request = dict(userID=u,deviceID=device,records=[extra])
        t=time.monotonic()
        try:
            post('/v1/private-sync/push',request,token,delay=True,timeout=.035)
            raise AssertionError('expected a lost acknowledgment')
        except TimeoutError:
            print('expected timeout elapsed_s',round(time.monotonic()-t,4))
        time.sleep(.20)
        ack=sync('push',records=[extra])['acknowledgments']
        assert len(ack)==1 and ack==sync('push',records=[extra])['acknowledgments']
        expected[extra['id']]=extra['payload']
        print('PASS lost acknowledgment replay, final store includes exactly one extra record')
        def read_back():
            actual={}; cursor=''; pages=0
            while True:
                result=sync('pull',cursor=cursor,limit=100); pages+=1
                for row in result['records']:
                    assert row['id'] not in actual;actual[row['id']]=row['payload']
                cursor=result['cursor']
                if not result['hasMore']:break
            assert actual==expected and pages==11
        t=time.monotonic();read_back()
        print('pull 1001/1001 elapsed_s',round(time.monotonic()-t,4))
        # A committed request can lose the entire TCP response. The exact revision must
        # be replayable. Fixed schedule makes the fault injection reproducible.
        attempts = drops = 0
        latencies = []
        weak = []
        for i in range(20):
            item = record(id=str(uuid.uuid4()), userID=u, revision=str(uuid.uuid4()))
            fields = dict(userID=u, deviceID=device, records=[item])
            tick = time.monotonic()
            attempts += 1
            try:
                reply = post('/v1/private-sync/push', fields, token, link='drop' if i % 4 == 0 else 'slow')
            except (ConnectionResetError, RemoteDisconnected):
                assert i % 4 == 0
                drops += 1
                attempts += 1
                reply = post('/v1/private-sync/push', fields, token, link='slow')
            assert len(reply['acknowledgments']) == 1
            weak.append(item)
            latencies.append(time.monotonic()-tick)
        assert drops == 5
        for item in weak:
            expected[item['id']] = item['payload']
        read_back()
        print('weak network: logical writes=20, TCP attempts=', attempts, 'injected disconnects=', drops,
              'unrecovered=0, p50_s=', round(sorted(latencies)[9],3), 'p95_s=', round(sorted(latencies)[18],3))
        print('process RSS KiB at end',subprocess.check_output(['ps','-o','rss=','-p',str(proc.pid)],text=True).strip())
        print('sqlite incl WAL+SHM bytes',sum(f.stat().st_size for f in root.glob('test.sqlite*')))
        proc.terminate();proc.wait()
        print('worker CPU user_s/system_s',*[round(x,4) for x in resource.getrusage(resource.RUSAGE_CHILDREN)[:2]])
        proc, origin=start();read_back();print('PASS process restart: same session and 1021 payloads')
        with sqlite3.connect(db) as original, sqlite3.connect(root/'restored.sqlite') as restored:
            original.backup(restored)
            assert restored.execute('pragma integrity_check').fetchone()==('ok',)
            assert list(restored.iterdump())==list(original.iterdump())
            credentials=str(restored.execute('select password from accounts').fetchall())+str(restored.execute('select hashed from sessions').fetchall())
            assert pwd not in credentials and all(s['accessToken'] not in credentials for s in sessions)
        logs=logfile.read_text();assert all(value not in logs for value in [pwd,*codes,*[s['accessToken'] for s in sessions]])
        print('PASS backup integrity/content equality, credential storage and synthetic access log scan')
    finally:
        proc.terminate();proc.wait()
