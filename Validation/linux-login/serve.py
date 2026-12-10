"""An isolated MedCore QA service on the Mac's UTM interface. Never deploy it publicly."""
from datetime import datetime, timedelta, timezone
import ipaddress
import os
from pathlib import Path
import secrets
import sys
from unittest.mock import patch

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from flask import abort, request
from werkzeug.serving import make_server

os.umask(0o077)
root = Path.home() / 'Library/Application Support/MedCore Linux QA'
root.mkdir(mode=0o700, exist_ok=True)
ip = '10.211.55.2'
port = 19445
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'Server'))
secret = root / 'auth.secret'
if not secret.exists():
    secret.write_text(secrets.token_hex(32))
os.environ.update(MEDCORE_AUTH_DB=str(root / 'qa.sqlite'), MEDCORE_AUTH_SECRET=secret.read_text())
import account

cert, keyfile = root / 'qa.pem', root / 'qa.key'
if not cert.exists():
    key = rsa.generate_private_key(public_exponent=65537,key_size=2048)
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,'MedCore Linux QA')])
    now = datetime.now(timezone.utc)
    certificate = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
                   .serial_number(x509.random_serial_number()).not_valid_before(now-timedelta(minutes=5))
                   .not_valid_after(now+timedelta(days=365)).add_extension(x509.SubjectAlternativeName(
                       [x509.IPAddress(ipaddress.ip_address(ip))]),critical=False)
                   .sign(key,hashes.SHA256()))
    keyfile.write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,
                                           serialization.NoEncryption()))
    cert.write_bytes(certificate.public_bytes(serialization.Encoding.PEM))
@account.app.before_request
def limit_to_qa():
    if account.app.testing and request.remote_addr=='127.0.0.1':
        return
    if request.remote_addr not in {ip,'10.211.55.4','10.211.55.5','10.211.55.6','10.211.55.7'}:
        abort(403)
    if request.path not in {'/v1/auth/email/password','/v1/auth/logout','/v1/auth/device','/v1/auth/methods',
                            '/v1/private-sync/capabilities','/v1/private-sync/pull','/v1/private-sync/push'}:
        abort(404)

credentials = root / '测试账号.txt'
if not credentials.exists():
    email, password = 'medcore-linux-qa@example.org', secrets.token_urlsafe(24)
    account.app.testing=True
    http = account.app.test_client()
    with patch.object(account,'send_mail') as mail:
        result = http.post('/v1/auth/email/code/request',json=dict(email=email))
        if result.status_code!=204:
            raise RuntimeError('测试账号无法创建')
        code = mail.call_args.args[1]
    created=http.post('/v1/auth/email/code',json=dict(email=email,password=password,code=code))
    if created.status_code!=200:
        raise RuntimeError('测试账号注册失败')
    http.post('/v1/auth/logout',headers={'Authorization':'Bearer '+created.json['accessToken']})
    account.app.testing=False
    credentials.write_text(f'仅供本机四台 Linux 虚拟机测试\n测试邮箱 {email}\n测试密码 {password}\n测试页面 http://127.0.0.1:18738/\n测试服务 https://{ip}:{port}\n')

make_server(ip,port,account.app,threaded=True,ssl_context=(str(cert),str(keyfile))).serve_forever()
