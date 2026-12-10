"""Dedicated simulator test service. Data, CA and fixtures live only in the supplied scratch directory."""
import datetime
import hashlib
import io
import os
import secrets
import struct
import sys
import uuid
import zlib
from pathlib import Path
from unittest.mock import patch

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID
from werkzeug.serving import make_server


def certificates(root):
    key = rsa.generate_private_key(public_exponent=65537,key_size=2048)
    leaf = rsa.generate_private_key(public_exponent=65537,key_size=2048)
    now = datetime.datetime.now(datetime.timezone.utc)
    issuer = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,"MedCore disposable simulator CA")])
    def builder(name, k):
        return (x509.CertificateBuilder().subject_name(name).issuer_name(issuer).public_key(k.public_key())
                .serial_number(x509.random_serial_number()).not_valid_before(now-datetime.timedelta(minutes=5))
                .not_valid_after(now+datetime.timedelta(days=1)))
    ca = builder(issuer,key).add_extension(x509.BasicConstraints(ca=True,path_length=0),critical=True).sign(key,hashes.SHA256())
    cert = (builder(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,"localhost")]),leaf)
            .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost"),x509.DNSName("medcore-qa.local")]),False)
            .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]),False).sign(key,hashes.SHA256()))
    for name,item in [("ca",ca),("server",cert)]:
        (root/(name+".pem")).write_bytes(item.public_bytes(serialization.Encoding.PEM))
    (root/"server.key").write_bytes(leaf.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))


def pdf():
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>",b"<< /Type /Pages /Count 3 /Kids [3 0 R 4 0 R 5 0 R] >>"]
    objects.extend([b"<< /Type /Page /Parent 2 0 R /Resources << >> /MediaBox [0 0 200 300] >>"]*3)
    stream=io.BytesIO(b"");stream.write(b"%PDF-1.4\n");offsets=[]
    for i,obj in enumerate(objects,1):
        offsets.append(stream.tell());stream.write(f"{i} 0 obj\n".encode()+obj+b"\nendobj\n")
    start=stream.tell();stream.write(b"xref\n0 6\n0000000000 65535 f \n")
    for pos in offsets: stream.write(f"{pos:010} 00000 n \n".encode())
    stream.write(f"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n".encode())
    return stream.getvalue()


if __name__ == "__main__":
    root=Path(sys.argv[1]);root.mkdir(mode=0o700,exist_ok=True);os.umask(0o077)
    certificates(root)
    os.environ.update(MEDCORE_AUTH_DB=str(root/"qa.sqlite"),MEDCORE_AUTH_SECRET=secrets.token_hex(32),
                      MEDCORE_PRIVATE_VOLUME=str(root/"volume"),MEDCORE_LIBRARY_TEST_VOLUME="1")
    (root/"volume").mkdir(exist_ok=True)
    sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"Server"))
    import account
    c=account.app.test_client()
    with patch.object(account,"send_mail") as delivery:
        c.post("/v1/auth/email/code/request",json={"email":"simulator@example.com"})
    s=c.post("/v1/auth/email/code",json=dict(email="simulator@example.com",code=delivery.call_args.args[1],password="DisposableSimPassword1")).json
    headers={"Authorization":"Bearer "+s["accessToken"]}
    def chunk(kind,data):
        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data))
    png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",1,1,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"\x00\xff\x00\x00"))+chunk(b"IEND",b"")
    for kind,data,name,value in [("pdf",pdf(),"验收教材.pdf",2),("image",png,"验收图片.png",1),("preference",None,"书目字号",21)]:
        key="reader-font" if kind=="preference" else str(uuid.uuid4());digest=None
        if data:
            digest=hashlib.sha256(data).hexdigest()
            assert c.put("/v1/private-library/files/"+digest,data=data,headers=headers).status_code==204
        assert c.put("/v1/private-library/entries/"+key,json=dict(name=name,kind=kind,digest=digest,value=value,version=0,operation=str(uuid.uuid4())),headers=headers).status_code==200
    for key,name,value in [("reader-appearance","阅读外观",2),("library-sort","书目排序",1)]:
        assert c.put("/v1/private-library/entries/"+key,json=dict(name=name,kind="preference",value=value,version=0,operation=str(uuid.uuid4())),headers=headers).status_code==200
    service=make_server("127.0.0.1",54381,account.app,threaded=True,ssl_context=(str(root/"server.pem"),str(root/"server.key")))
    service.serve_forever()
