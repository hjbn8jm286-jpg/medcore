"""Sign, verify and authorize an app-only swap, with rollback on any failure."""
from pathlib import Path
import ctypes,fcntl,hashlib,json,os,plistlib,re,shutil,subprocess,sys,tempfile
R=Path(__file__).resolve().parent; H=Path.home()
live=H/'Applications/MedCore.app'; alias=H/'Desktop/MedCore.app'
prior=H/'Documents/ChatGPT/MedCore-Work/localization-install-v-20261122'
backup=H/'Applications/MedCore-backups/build114-before-difficulty-20261122/MedCore.app'; raw=R/'unsigned-review'
oldbin='341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d'
rawbin='4db2a72120cec99baa880035e486e94a31dbc3736fe549abc6f31d3dfabb0d5a'
overlay='Contents/Resources/MedCore_MedCoreCore.bundle/ReviewedDifficultyOverlay.json'
sigfile='Contents/_CodeSignature/CodeResources'
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def run(*args):
 try: return subprocess.check_output(args,text=True,stderr=subprocess.STDOUT,timeout=90).strip()
 except subprocess.CalledProcessError as e:
  print(e.output, file=sys.stderr, flush=True); raise
def contents(p):
 return {f.relative_to(p).as_posix():['link',os.readlink(f)] if f.is_symlink() else ['file',sha(f)] for f in (p/'Contents').rglob('*') if f.is_symlink() or f.is_file()}
def info(p): return plistlib.loads((p/'Contents/Info.plist').read_bytes())
def verify(p): run('/usr/bin/codesign','--verify','--deep','--strict',p)
def desc(p): return run('/usr/bin/codesign','-dv',p)
def requirement(p): return run('/usr/bin/codesign','-d','-r-',p).split('designated =>',1)[1].strip()
def entitlements(p): return subprocess.check_output(['/usr/bin/codesign','-d','--xml','--entitlements','-',p],stderr=subprocess.DEVNULL,timeout=20)
def app_identity(p):
 s=desc(p); assert 'Identifier=app.medcore.mac' in s and 'TeamIdentifier=3P3Y8A46T6' in s and re.search(r'flags=.*\bruntime\b',s),s
def alias_id():
 assert alias.is_file() and not alias.is_symlink()
 return (live.stat().st_ino,alias.stat().st_ino,sha(alias))
def copy(a,b): shutil.copyfile(a,b);shutil.copymode(a,b);return b
def changes(a,b): return {k for k in a.keys()|b.keys() if a.get(k)!=b.get(k)}
def save(fn,value): (R/fn).write_text(json.dumps(value,indent=2)+'\n')
assert sys.argv[1:] in (['--sign'],['--commit'])
lock=(R/'replacement115.lock').open('a');fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
assert sha(prior/'release-qa.json')=='0dac42b9578d51c3278d7b3ef246559270db55ed03767a867f2c12cb5da6baff'
assert sha(R/'unsigned-review-receipt.json')=='da8c3fd7bf01371e19cb83cfa3bac2642ab4fbbf811382c35a7a831ca6f75ae4'
before=json.loads((prior/'release-qa.json').read_bytes())['signedContents']
unsigned=json.loads((R/'unsigned-review-receipt.json').read_bytes())['artifactEntries']
assert all(k.is_dir() and not k.is_symlink() for k in (live,raw))
assert contents(live)==before
verify(live)
if not backup.exists():
 assert sys.argv[1]=='--sign' and not backup.parent.exists()
 assert backup.parent.parent.is_dir() and not backup.parent.parent.is_symlink()
 backup.parent.mkdir(mode=0o700)
 run('/usr/bin/ditto',live,backup)
assert backup.is_dir() and not backup.is_symlink()
assert contents(live)==contents(backup)==before and contents(raw)==unsigned
assert before['Contents/MacOS/MedCore']==['file',oldbin] and unsigned['Contents/MacOS/MedCore']==['file',rawbin]
assert unsigned[overlay][1]=='af16aec496eb0ac2b8d469425caaa2465aad5adb2f2e1b0dcb2b5cd3fcaecf3e'
assert changes(before,unsigned)=={'Contents/Info.plist','Contents/MacOS/MedCore',sigfile,overlay}
assert info(raw)==(info(live)|{'CFBundleShortVersionString':'0.2.98','CFBundleVersion':'115'})
verify(live);verify(backup);app_identity(live);app_identity(backup)
profile=live/'Contents/embedded.provisionprofile'
assert sha(profile)=='b86054131da0fb4c0a169017da0243f77d8537e6e1b6e912d4d0cfef019a5a02'
ent=entitlements(live); assert plistlib.loads(ent)==plistlib.loads(entitlements(backup))
assert requirement(live)==requirement(backup)
alias_before=alias_id()
helper=prior/'desktop-helper'
assert sha(helper)=='79d4462e4e018f5d9dfb3bae407d12bd7d56ff031767c6c7b2888a7270aa2841'
def desktop(mode):
 print(run(helper,mode,alias,live),flush=True)
desktop('alias')
def smoke(bundle,log):
 t=Path((prior/'qa-temp.path').read_text().strip())
 assert t.parent==H/'Library/Containers/app.medcore.mac/Data/tmp' and t.name.startswith('medcore-public-smoke.')
 q=t/'questions.json'
 assert sha(q)==sha(prior/'bundle-questions.json')
 exe=bundle/'Contents/MacOS/MedCore'
 a=run('/usr/bin/script','-q','/dev/null',exe,'--textbook-selection-ai-checks','--reviewed-bundle-checks',f'--reviewed-resources={bundle}/Contents/Resources',f'--reviewed-questions={q}')
 b=run(exe,'--new-locale-preview-checks')
 for cue in ('111 page-language rows verified; 886 quiz rows: matched 886, absent fixture 0, declined 0','17 synthetic request/native-selection/error checks passed'):
  assert cue in a,a[-1000:]
 assert 'Italian/Indonesian preview: picker, bundled strings, placeholder substitution and original fallback passed' in b
 (R/log).write_text(a+'\n'+b+'\n')
if sys.argv[1]=='--sign':
 assert not (R/'signed115-receipt.json').exists()
 parent=H/'Applications/MedCore-backups'
 assert parent.is_dir() and not parent.is_symlink()
 work=Path(tempfile.mkdtemp(prefix='.b115-stage.',dir=parent)); candidate=work/'MedCore.app'
 assert work.stat().st_dev==live.stat().st_dev
 shutil.copytree(raw/'Contents',candidate/'Contents',symlinks=True,copy_function=copy)
 assert contents(candidate)==unsigned
 run('/usr/bin/codesign','-d',f'--extract-certificates={work}/leaf-',live)
 leaf=work/'leaf-0'
 fingerprint=hashlib.sha1(leaf.read_bytes()).hexdigest().upper()
 identities=run('/usr/bin/security','find-identity','-v','-p','codesigning')
 assert sum(fingerprint in l and 'Apple Development:' in l for l in identities.splitlines())==1,'Original Apple Development signing identity unavailable'
 entpath=work/'entitlements.plist';entpath.write_bytes(ent)
 run('/usr/bin/codesign','--force','--options','runtime','--timestamp=none','--entitlements',entpath,'--sign',fingerprint,candidate)
 verify(candidate);app_identity(candidate)
 assert plistlib.loads(entitlements(candidate))==plistlib.loads(ent)
 assert requirement(candidate)==requirement(live)
 new=contents(candidate)
 assert changes(unsigned,new)=={'Contents/MacOS/MedCore',sigfile}
 assert changes(before,new)=={'Contents/Info.plist','Contents/MacOS/MedCore',sigfile,overlay}
 smoke(candidate,'signed115-smoke.log')
 assert contents(candidate)==new and contents(live)==before and alias_id()==alias_before
 save('signed115-receipt.json',dict(path=str(candidate),contents=new,aliasIdentity=alias_before,localizationCount=886,build=115,exeSHA=new['Contents/MacOS/MedCore'][1]))
 print('SIGNED_B115_AND_EXACT_SMOKE_PASSED',flush=True)
 sys.exit(0)
signed=json.loads((R/'signed115-receipt.json').read_bytes())
candidate=Path(signed['path']);new=signed['contents']
assert candidate.name=='MedCore.app' and candidate.parent.name.startswith('.b115-stage.') and candidate.parent.parent==H/'Applications/MedCore-backups'
assert candidate.is_dir() and not candidate.is_symlink() and candidate.stat().st_dev==live.stat().st_dev
assert tuple(signed['aliasIdentity'])==alias_before and contents(candidate)==new and signed['build']==115
assert changes(before,new)=={'Contents/Info.plist','Contents/MacOS/MedCore',sigfile,overlay}
verify(candidate);app_identity(candidate)
assert plistlib.loads(entitlements(candidate))==plistlib.loads(ent) and requirement(candidate)==requirement(live)
desktop('quit');desktop('stopped')
assert alias_id()==alias_before and contents(live)==before and contents(candidate)==new
f=ctypes.CDLL(None,use_errno=True).renameatx_np
f.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint];f.restype=ctypes.c_int
def swap():
 if f(-2,os.fsencode(live/'Contents'),-2,os.fsencode(candidate/'Contents'),2):
  n=ctypes.get_errno();raise OSError(n,os.strerror(n))
did_swap=False
try:
 swap();did_swap=True
 assert contents(live)==new and contents(candidate)==contents(backup)==before and alias_id()==alias_before
 verify(live);app_identity(live);desktop('alias');desktop('stopped')
 assert info(live)['CFBundleVersion']=='115'
 smoke(live,'installed115-smoke.log')
 assert contents(live)==new and alias_id()==alias_before
 save('installed115-receipt.json',dict(version='0.2.98',build=115,exeSHA=signed['exeSHA'],verifiedAlias=True,studyStoreChanged=False,qaSignedSmokePassed=True,rollbackVerifiedBuild=114))
except BaseException as error:
 if did_swap:
  swap()
  verify(live);assert contents(live)==before and alias_id()==alias_before
  print('ROLLED_BACK_TO_B114',flush=True)
 raise error
print('INSTALLED_MEDCORE_0.2.98_BUILD_115',flush=True)
