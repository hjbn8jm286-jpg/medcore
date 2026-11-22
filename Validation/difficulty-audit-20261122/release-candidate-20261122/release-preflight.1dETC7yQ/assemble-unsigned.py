"""Local release rehearsal: never sign, launch, or change the installed app."""
import hashlib, json, os, pathlib, plistlib, shutil, subprocess, sys
root=pathlib.Path(__file__).resolve().parent
target=root/'unsigned-review'
assert not target.exists()
base=root/'rollback-B114-app-only/MedCore.app'
live=pathlib.Path.home()/'Applications/MedCore.app'
alias=pathlib.Path.home()/'Desktop/MedCore.app'
assert (root/'arm64-release-clean.exit').read_text().strip()=='0'
binroot=pathlib.Path((root/'clean-release-scratch.path').read_text().strip())/'arm64-apple-macosx/release'
newbin=binroot/'MedCore'
overlay_name='ReviewedDifficultyOverlay.json'
core='Contents/Resources/MedCore_MedCoreCore.bundle'
expected_overlay='af16aec496eb0ac2b8d469425caaa2465aad5adb2f2e1b0dcb2b5cd3fcaecf3e'
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def entries(bundle):
    return {p.relative_to(bundle).as_posix():['link',os.readlink(p)] if p.is_symlink() else ['file',sha(p)] for p in (bundle/'Contents').rglob('*') if p.is_symlink() or p.is_file()}
def copy(a,b):
    shutil.copyfile(a,b); shutil.copymode(a,b); return b
def only_named(p,name):
    results=[x for x in p.rglob(name) if x.is_file() and not x.is_symlink()]
    assert len(results)==1
    return results[0]
assert subprocess.check_output(['/usr/bin/lipo','-archs',newbin],text=True).strip()=='arm64'
r=json.loads((root/'backup-and-rollback-preflight.json').read_text())
assert r['verifiedBundleEntries']==59
old=entries(base); live_before=entries(live)
assert old==live_before and old['Contents/MacOS/MedCore'][1]=='341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d'
alias_before=(alias.stat().st_ino,sha(alias))
module=binroot/'MedCore_MedCoreCore.bundle'
for name in ['AnatomyApplied.sqlite','AnatomyApplied.manifest','AnatomyApplied.sig']:
    assert sha(only_named(module,name))==sha(only_named(base/core,name))
overlay=only_named(module,overlay_name)
assert sha(overlay)==expected_overlay
# A deliberately non-app directory. Never register or launch this shell.
target.mkdir()
shutil.copytree(base/'Contents',target/'Contents',symlinks=True,copy_function=copy)
executable=target/'Contents/MacOS/MedCore'
copy(newbin,executable)
assert os.access(executable,os.X_OK)
copy(overlay,target/core/overlay_name)
info=target/'Contents/Info.plist'
original=plistlib.loads(info.read_bytes())
assert original['CFBundleIdentifier']=='app.medcore.mac' and original['CFBundleVersion']=='114'
metadata=original|{'CFBundleVersion':'115','CFBundleShortVersionString':'0.2.98'}
info.write_bytes(plistlib.dumps(metadata,sort_keys=False))
sig=target/'Contents/_CodeSignature/CodeResources'
sig.unlink()
after=entries(target)
changed={k for k in (set(old)|set(after)) if old.get(k)!=after.get(k)}
assert changed=={'Contents/Info.plist','Contents/MacOS/MedCore','Contents/_CodeSignature/CodeResources',core+'/'+overlay_name},changed
assert entries(live)==live_before and (alias.stat().st_ino,sha(alias))==alias_before
receipt=dict(provisionalVersion='0.2.98',provisionalBuild=115,architecture='arm64',installedBuild=114,overlaySHA256=expected_overlay,releaseExecutableSHA256=sha(executable),diff=sorted(changed),baselineResourcesPreserved=True,liveUnchanged=True,signed=False,launched=False,signingRequired=True,artifactEntries=after)
(root/'unsigned-review-receipt.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({k:v for k,v in receipt.items() if k!='artifactEntries'}))
