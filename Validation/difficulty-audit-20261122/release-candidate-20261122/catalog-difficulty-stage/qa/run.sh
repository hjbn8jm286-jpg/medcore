#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
audit="${here:h:h:h}"
source_root="${1:?candidate clean sources; can also use exact B114}"
objects="${2:?native Swift build release or debug output (contains Modules/)}"
live="${3:?public registry (.sqlite), only installed_packages is read}"
resource_app="${4:-$HOME/Applications/MedCore.app}"
mode="${5:-overlay}" # overlay | baseline | corrupt | version | filehash; corrupt/stale modifies temp only.
out="$(mktemp -d /tmp/medcore-difficulty-verify.XXXXXX)"
printf 'Independent QA scratch: %s\n' "$out" >&2
python3 "$here/fixture.py" "$audit" "$live" "$out/store"
app="$out/MedCoreDifficultyQA.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$resource_app/Contents/Info.plist" "$app/Contents/Info.plist"
plutil -replace CFBundleExecutable -string Acceptance "$app/Contents/Info.plist"
cp "$resource_app/Contents/Resources/ReviewedPublicCorrections.json" "$app/Contents/Resources/"
# Mirror the real release: MedCoreCore resource bundle is in Contents/Resources.
if [[ "$mode" != baseline ]]; then
  rb="$objects/MedCore_MedCoreCore.bundle"
  mkdir "$app/Contents/Resources/MedCore_MedCoreCore.bundle"
  cp "$rb/ReviewedDifficultyOverlay.json" "$app/Contents/Resources/MedCore_MedCoreCore.bundle/"
  if [[ -f "$rb/Info.plist" ]]; then cp "$rb/Info.plist" "$app/Contents/Resources/MedCore_MedCoreCore.bundle/"; fi
fi
if [[ "$mode" == corrupt ]]; then
  bad=("$app"/Contents/Resources/MedCore_MedCoreCore.bundle/ReviewedDifficultyOverlay.json)
  # Modify only the temporary bundle, not compiled sources or build resources.
  printf '\n' >>"$bad[1]"
fi
find "$objects/MedCoreCore.build" -maxdepth 1 -name '*.o' -type f ! -name '*.swiftmodule.o' | sort >"$out/objects.rsp"
[[ -s "$out/objects.rsp" ]]
swiftc -parse-as-library -I "$objects/Modules" -I "$objects/MedCoreCore.build/include" -I "$source_root/Sources/CSQLite" -lsqlite3 @"$out/objects.rsp" "$here/Acceptance.swift" -o "$app/Contents/MacOS/Acceptance"
"$app/Contents/MacOS/Acceptance" --initialize "$out/store"
python3 - "$out" <<'PY'
import base64,json,pathlib,sqlite3,sys
p=pathlib.Path(sys.argv[1])
with sqlite3.connect(p/'store/private-v2.sqlite') as db:
    r=json.loads((p/'packages-scratch-only.json').read_text())
    db.executemany('INSERT INTO installed_packages(package_id,textbook_id,title,version,filename,manifest,chapter_id) VALUES(?,?,?,?,?,?,?)',[list(x[:5])+[base64.b64decode(x[5]) if x[7] else x[5],x[6]] for x in r])
    assert db.execute('SELECT count(*) FROM installed_packages').fetchone()[0]==15
    assert all(db.execute('SELECT count(*) FROM '+t).fetchone()[0]==0 for t in ('attempts','private_questions','annotations','mistakes'))
PY
qa_fallback=0
case "$mode" in baseline|corrupt) qa_fallback=1;; esac
stale_namespace=""
if [[ "$mode" == version || "$mode" == filehash ]]; then
stale_namespace="$(python3 - "$out" "$mode" <<'PYINNER'
import pathlib,sqlite3,sys
p,mode=pathlib.Path(sys.argv[1]),sys.argv[2]
ns='E1CB0001-0000-4000-8000-000000000001'
with sqlite3.connect(p/'store/private-v2.sqlite') as db:
    row=db.execute('SELECT filename FROM installed_packages WHERE package_id=?',(ns,)).fetchone()
    assert row
    if mode=='version': db.execute('UPDATE installed_packages SET version=version+1 WHERE package_id=?',(ns,))
if mode=='filehash':
    package=p/'store'/row[0]
    package.chmod(0o644)
    with sqlite3.connect(package) as db:
        previous=db.execute('PRAGMA user_version').fetchone()[0]
        db.execute(f'PRAGMA user_version={previous+1}')
    package.chmod(0o444)
print(ns)
PYINNER
)"
fi
QA_FALLBACK_ALL="$qa_fallback" QA_FALLBACK_NAMESPACE="$stale_namespace" "$app/Contents/MacOS/Acceptance" "$out/store" "$audit/packages.json" "$audit/public-questions.native.json" "$out/decisions.json" | tee "$out/acceptance.json"
