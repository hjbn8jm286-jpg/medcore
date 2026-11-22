from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-u')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='e2c77df6290281ea5204e50306e004e529d2a7154f92de4f81f59e251f0e8f6c'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==874 and len(b['items'])==886 and b['items'][:874]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '851 rows, 5925 exact field lookups' in qa and 'V: 12 moved-option controls; 96 exact V negative checks' in qa
v=dict(batch='V',stageOnly=True,candidate=name,sha256=sha(p/name),baseUSHA256=sha(base/name),unchangedUItems=874,newItems=12,totalItems=886,questionIDs=[200,204,231,233,235,239],exactNativeLocators=6,cumulativeTestRows=851,cumulativeExactFieldLookups=5925,vNegativeChecks=96,vMovedOptionsChecks=12,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==8
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
