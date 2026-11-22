from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-s')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(base/name)=='4468f1c42d1d0841cf94a7b21c2caa44b521cf9e60716489e12b473be0c13615'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==766 and len(b['items'])==826 and b['items'][:766]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '791 rows, 5505 exact field lookups' in qa and 'T: 60 moved-option controls; 540 exact T negative checks' in qa
v=dict(batch='T',stageOnly=True,candidate=name,sha256=sha(p/name),baseSSHA256=sha(base/name),unchangedSItems=766,newItems=60,totalItems=826,questionIDs=[66,69,213,217,228,237],exactNativeLocators=15,supplementalExactParagraphs=1,cumulativeTestRows=791,cumulativeExactFieldLookups=5505,tNegativeChecks=540,tMovedOptionsChecks=60,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==16
v['inputSHA256']={f.name:sha(f) for f in files}
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
print(v)
