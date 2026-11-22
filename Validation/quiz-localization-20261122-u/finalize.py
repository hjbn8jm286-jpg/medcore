from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-t')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='b43f7738b916cf46392677556306f735905d5708ab9c44e7eefd4601cf58bbc6'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==826 and len(b['items'])==874 and b['items'][:826]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '839 rows, 5841 exact field lookups' in qa and 'U: 48 moved-option controls; 420 exact U negative checks' in qa
v=dict(batch='U',stageOnly=True,candidate=name,sha256=sha(p/name),baseTSHA256=sha(base/name),unchangedTItems=826,newItems=48,totalItems=874,questionIDs=[53,201,215,222],exactNativeLocators=11,supplementalExactParagraphs=2,cumulativeTestRows=839,cumulativeExactFieldLookups=5841,uNegativeChecks=420,uMovedOptionsChecks=48,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==18
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
