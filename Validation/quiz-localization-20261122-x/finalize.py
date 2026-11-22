from pathlib import Path
import hashlib,json,collections
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-w')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert not (p/'candidate-manifest.json').exists()
assert sha(base/name)=='e7d8c8fa5e4442d876603f25c4ca0d5a46d05fa1cddefd55efccbe63030b4e3e'
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==898 and len(b['items'])==910 and b['items'][:898]==a['items']
total=collections.Counter(r['language'] for r in b['items'])
assert total['id']==total['it']==22
qa=(p/'qa-resolver.log').read_text()
assert '875 rows, 6093 exact field lookups' in qa
assert 'W: 12 moved-option controls; 96 exact W negative checks' in qa
assert 'X: 12 moved-option controls; 108 exact X negative checks' in qa
app=Path.home()/'Applications/MedCore.app/Contents'
assert sha(app/'MacOS/MedCore')=='341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d'
assert sha(app/'Resources/ReviewedQuizLocalizations.json')=='704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847'
v=dict(batch='X',stageOnly=True,candidate=name,sha256=sha(p/name),baseWSHA256=sha(base/name),unchangedWItems=898,newItems=12,totalItems=910,questionIDs=[66,69,213,217,228,237],italian=22,indonesian=22,exactNativeLocators=15,cumulativeTestRows=875,cumulativeExactFieldLookups=6093,xNegativeChecks=108,xMovedOptionsChecks=12,qaLogSHA256=sha(p/'qa-resolver.log'))
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.fresh.json',p/'native-locators.fresh.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
assert len(files)==9
v['inputSHA256']={f.name:sha(f) for f in files}
tmp=p/'candidate-manifest.tmp'
tmp.write_text(json.dumps(v,indent=2)+'\n')
tmp.replace(p/'candidate-manifest.json')
print(v)
