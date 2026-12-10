#!/usr/bin/env python3
import argparse, hashlib, json, pathlib, re, shutil, sqlite3

def sha(p):
    with p.open('rb') as f:
        return hashlib.sha256(f.read()).hexdigest()

def main():
    a=argparse.ArgumentParser()
    for k in ('audit','public_registry','store'):
        a.add_argument(k,type=pathlib.Path)
    x=a.parse_args()
    ref=json.loads((x.audit/'inventory-manifest.json').read_text())
    for name,digest in ref['sha256'].items():
        if sha(x.audit/name)!=digest: raise ValueError(f'baseline digest drift {name}')
    expected={v['id']:v for v in json.loads((x.audit/'packages.json').read_text())}
    decisions=[]
    for i in range(20):
        decisions+=json.loads((x.audit/('decisions-000-calibration.json' if i==0 else f'decisions-{i:03d}.json')).read_text())
    hashes=json.loads((x.audit/'effective-content-hashes.json').read_text())
    assert len(decisions)==len(hashes)==len({r['id'] for r in decisions})==1870
    assert all(hashes[r['id']]==r['effectiveContentHash'] for r in decisions)
    assert all(r['level'] is None or type(r['level']) is int and r['level'] in range(1,6) for r in decisions)

    x.store.mkdir(parents=True,exist_ok=False)
    source=x.public_registry.resolve(strict=True)
    installed_columns='package_id,textbook_id,title,version,filename,manifest,chapter_id'
    with sqlite3.connect(source.as_uri()+'?mode=ro',uri=True) as live:
        live.execute('PRAGMA query_only=ON')
        rows=live.execute(f'SELECT {installed_columns} FROM installed_packages ORDER BY package_id').fetchall()
    assert len(rows)==len(expected)==15
    assert {r[0] for r in rows}==set(expected)
    for namespace,edition,title,version,name,manifest,chapter in rows:
        target=expected[namespace]
        assert target['title']==title and target['version']==version
        assert re.fullmatch(r'package-[A-Z0-9-]+\.sqlite',name)
        origin=source.parent/name
        assert origin.parent==origin.resolve().parent and origin.is_file() and not origin.is_symlink()
        shutil.copyfile(origin,x.store/name)
        (x.store/name).chmod(0o444)
        assert sha(x.store/name)==target['sha256'], f'physical public package drift: {namespace}'
    with sqlite3.connect(x.store/'private-v2.sqlite') as db:
        db.executescript("CREATE TABLE migration_log(name TEXT PRIMARY KEY); INSERT INTO migration_log VALUES('starter-items-promoted-v1');")
    # Registry schema is created by stock Store migrations; populate only this fresh synthetic DB.
    (x.store.parent/'decisions.json').write_text(json.dumps([{'id':r['id'],'level':r['level']} for r in decisions]))
    import base64
    (x.store.parent/'packages-scratch-only.json').write_text(json.dumps([list(r[:5])+[base64.b64encode(r[5]).decode() if isinstance(r[5],bytes) else r[5],r[6],isinstance(r[5],bytes)] for r in rows]))

if __name__=='__main__': main()
