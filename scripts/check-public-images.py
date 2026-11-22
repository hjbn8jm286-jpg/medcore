"""Validate the explicitly approved local artwork package; never fetch or modify it."""
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1])
expected={'manifest.json','arteries-en.pdf','veins-en.pdf','arteries-zh.pdf','veins-zh.pdf'}
assert not root.is_symlink() and root.is_dir(), 'Invalid image resource directory'
assert {p.name for p in root.iterdir()} == expected, 'Unexpected or missing image resource'
for p in root.iterdir():
 assert p.is_file() and not p.is_symlink() and 0<p.stat().st_size<=40_000_000, 'Unsafe image resource'
b=(root/'manifest.json').read_bytes()
assert hashlib.sha256(b).hexdigest()=='05544f1b9e19281ddd4775a1e542fd88cf6370aaa32fdb8c4b14f1032a28113b','Unapproved image manifest'
m=json.loads(b)
assert m['version']==1 and len(m['items'])==4
assert {(i['id'],i['language']) for i in m['items']}=={(i,l) for i in ['systemic-arteries','systemic-veins'] for l in ['en','zh-Hans']}
for i in m['items']:
 assert i['file'] in expected-{'manifest.json'}
 data=(root/i['file']).read_bytes()
 assert data.startswith(b'%PDF-') and hashlib.sha256(data).hexdigest()==i['sha256'],'Changed PDF'
print('Approved public images: manifest and all four PDF hashes verified')
