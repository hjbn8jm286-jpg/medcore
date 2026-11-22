from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-r')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='dfc04918155d3fe3eee7709f277dc83f1de4ceb7622f0d8eeb0fa2e4a20d1569'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==706 and len(b['items'])==766 and b['items'][:706]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '731 rows, 5085 exact field lookups' in qa and 'S: 60 moved-option controls; 480 exact S negative checks' in qa
v=dict(batch='S',stageOnly=True,candidate=name,sha256=sha(p/name),baseRSHA256=sha(base/name),unchangedRItems=706,newItems=60,totalItems=766,questionIDs=[200,204,231,233,235,239],exactNativeLocators=6,cumulativeTestRows=731,cumulativeExactFieldLookups=5085,sNegativeChecks=480,sMovedOptionsChecks=60,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==16
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
