#!/bin/zsh
set -eu
cd "$(dirname "$0")"
S=~/Documents/ChatGPT/MedCore-Work/localization-install-v-20261122/clean-release-source
R="$S/.build/arm64-apple-macosx/release"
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
for f,v in {'MacOS/MedCore':'341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d','Resources/ReviewedQuizLocalizations.json':'704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847','Resources/ReviewedPublicCorrections.json':'ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234'}.items(): assert h(app/f)==v,f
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
p=pathlib.Path;j=lambda f:json.loads(p(f).read_bytes());u=p('../quiz-localization-20261122-u')
ids=[201,215,222]
assert j('native-rows.fresh.json')==[r for r in j(u/'native-rows.lock.json') if r['localID'] in ids]
assert j('native-locators.fresh.json')=={k:v for k,v in j(u/'native-locators.json').items() if int(k) in ids}
print('Three fresh effective native rows and all signed locators match U; installed V886 unchanged')
PY
