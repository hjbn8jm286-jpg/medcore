from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261121-q')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='b03ec5bbc35c28d39821f41c4ba25dd2327802e6f95e9e43df9b27c56b6f9e72'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==646 and len(b['items'])==706 and b['items'][:646]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '671 rows, 4665 exact field lookups' in qa and 'R: 60 moved-option controls; 480 exact R negative checks' in qa
v=dict(batch='R',stageOnly=True,candidate=name,sha256=sha(p/name),baseQSHA256=sha(base/name),unchangedQItems=646,newItems=60,totalItems=706,questionIDs=[197,199,202,209,226,230],exactNativeLocators=8,cumulativeTestRows=671,cumulativeExactFieldLookups=4665,rNegativeChecks=480,rMovedOptionsChecks=60,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==15
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
