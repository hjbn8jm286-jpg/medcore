from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-v')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==886 and len(b['items'])==898 and b['items'][:886]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '863 rows, 6009 exact field lookups' in qa and 'W: 12 moved-option controls; 96 exact W negative checks' in qa
v=dict(batch='W',stageOnly=True,candidate=name,sha256=sha(p/name),baseVSHA256=sha(base/name),unchangedVItems=886,newItems=12,totalItems=898,questionIDs=[197,199,202,209,226,230],exactNativeLocators=8,cumulativeTestRows=863,cumulativeExactFieldLookups=6009,wNegativeChecks=96,wMovedOptionsChecks=12,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.fresh.json',p/'native-locators.fresh.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==9
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
