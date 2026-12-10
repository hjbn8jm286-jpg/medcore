"""Local QA only. Export an exact Mac public knowledge overlay; do not ship it."""
import hashlib, json, pathlib, sqlite3, sys
package = "E1CB0039-0000-4000-8000-000000000001"
isbn = "9787524703235"
root = pathlib.Path(sys.argv[1]).resolve()
approved = []
for store in root.glob("*/private-v2.sqlite"):
    db = sqlite3.connect(store.as_uri()+"?mode=ro", uri=True)
    db.execute("pragma query_only=on")
    records = db.execute("select filename,manifest from installed_packages where package_id=?", (package,)).fetchall()
    for name, manifest in records:
        m = json.loads(manifest)
        if name!=pathlib.Path(name).name or m.get("packageID")!=package or m.get("title")!="中医基础理论" or m.get("catalogEditionID")!=isbn or m.get("developmentOnly") or m.get("knowledgeCount")!=362:
            continue
        path = store.parent/name
        if path.is_symlink() or not path.is_file() or not 0<path.stat().st_size<=16*1024*1024: continue
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if digest != str(m.get("sha256","")).lower(): raise ValueError("Public package hash mismatch")
        approved.append((path, digest, bool(m.get("medicallyReviewed"))))
if len(approved)!=1: raise ValueError("No unique registered TCM public source")
path,digest,reviewed=approved[0]
db=sqlite3.connect(path.as_uri()+"?mode=ro&immutable=1",uri=True)
db.execute("pragma query_only=on")
ordinals=json.loads(pathlib.Path(sys.argv[2]).read_text())
points=[]
for (pid,title,body,chapter) in db.execute("select id,title,body,chapter from knowledge_points order by id"):
    if not all(isinstance(field,str) and field.strip() for field in (pid,title,body,chapter)): raise ValueError("Invalid authored point")
    points.append(dict(id=pid,title=title,body=body,chapter=chapter,textbook="中医基础理论",
                      edition=isbn,ordinal=ordinals.get(pid,2147483647),reviewed=reviewed))
if len(points)!=362 or len(set(p['id'] for p in points))!=362: raise ValueError("Unexpected point count/dedup")
result=pathlib.Path(sys.argv[3]); result.write_text(json.dumps(points, ensure_ascii=False,separators=(",",":")))
print("Mac registered public source verified;",len(points),"points;",sum(x['ordinal']<2147483647 for x in points),"source ordinals; medicallyReviewed:",reviewed)
