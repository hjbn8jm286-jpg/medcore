#!/bin/zsh
set -eu
cd "$(dirname "$0")"
S="/Users/dangzihao/Documents/ChatGPT/MedCore/Validation/difficulty-audit-20261122/release-candidate-20261122/release-preflight.1dETC7yQ/exact-source"
R="$(cat "/Users/dangzihao/Documents/ChatGPT/MedCore/Validation/difficulty-audit-20261122/release-candidate-20261122/release-preflight.1dETC7yQ/clean-release-scratch.path")/arm64-apple-macosx/release"
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
printf '%s\n' 'import Foundation' 'import MedCoreCore' '_ = try Store(directory: URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))' >"$D/init.swift"
OBJ=("$R"/MedCoreCore.build/*.o)
swiftc -I "$S/Sources/CSQLite" -I "$R/Modules" "$D/init.swift" "${OBJ[@]}" -lsqlite3 -o "$D/init"
swiftc -parse-as-library -I "$S/Sources/CSQLite" -I "$R/Modules" Native.swift "${OBJ[@]}" -lsqlite3 -o "$D/native"
mkdir "$D/store"
ln -s "$HOME/Applications/MedCore.app/Contents/Resources/MedCore_MedCoreCore.bundle" "$D/MedCore_MedCoreCore.bundle"
cp "$HOME/Applications/MedCore.app/Contents/Resources/ReviewedPublicCorrections.json" "$D/ReviewedPublicCorrections.json"

"$D/init" "$D/store"
python3 - "$D/store" <<'PY'
import hashlib,json,pathlib,sqlite3,sys,shutil
p=pathlib.Path; h=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
app=p.home()/'Applications/MedCore.app/Contents'
for f,v in {'MacOS/MedCore':'d4ff8859b6e2e1d40ce663e60e6eb5dbbb33194cc72f178e22c38dfd1f2df2d2','Resources/ReviewedQuizLocalizations.json':'704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847','Resources/ReviewedPublicCorrections.json':'ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234'}.items(): assert h(app/f)==v,f
live=p.home()/'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore'
tmp=p(sys.argv[1]); assert (tmp/'private-v2.sqlite').exists()
with sqlite3.connect((live/'private-v2.sqlite').as_uri()+'?mode=ro',uri=True) as db:
 row=db.execute('select package_id,textbook_id,title,version,filename,manifest,chapter_id from installed_packages where package_id=?',('E1CB0001-0000-4000-8000-000000000001',)).fetchone()
assert row is not None and row[3]==3 and p(row[4]).name==row[4]
assert h(live/row[4])==json.loads(row[5])['sha256']=='73f3f558b9bdce376eb57c7e64e206957210a1b53f11ff03691ac6f08b8aa4eb'
shutil.copyfile(live/row[4],tmp/row[4])
with sqlite3.connect(tmp/'private-v2.sqlite') as db:
 db.execute('insert into installed_packages(package_id,textbook_id,title,version,filename,manifest,chapter_id) values (?,?,?,?,?,?,?)',row)
PY
"$D/native" "$D/store" native-locators.fresh.json >native-rows.fresh.json
python3 - <<'PY'
import json,pathlib
p=pathlib.Path
j=lambda f:json.loads(p(f).read_bytes())
old=[p('../quiz-localization-20261121-'+lane) for lane in 'hi']
ids=[251,254,257,258,259]
fresh=j('native-rows.fresh.json')
assert [r['localID'] for r in fresh]==ids
def compare(q): return {k:v for k,v in q.items() if k!='difficulty'}
assert [compare(r) for r in fresh]==[compare(r) for r in sorted((q for folder in old for q in j(folder/'native-rows.json') if q['localID'] in ids),key=lambda q:q['localID'])]
print('Five isolated B115 effective rows match H/I in all non-difficulty fields; exact signed anchors')
PY
