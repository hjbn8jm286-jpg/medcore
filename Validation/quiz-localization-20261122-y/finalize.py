from pathlib import Path
import hashlib,json,collections
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261122-x')
n='ReviewedQuizLocalizations.candidate.json'
sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest()
j=lambda f:json.loads(f.read_bytes())
assert not (p/'candidate-manifest.json').exists()
assert sha(base/n)=='56d9a09979a2026a656f2082a4e4e83ccae840579fdd41b3d62235f07e4afa74'
x,y=j(base/n),j(p/n)
assert len(x['items'])==len(y['items'])==910
pairs={(a['questionID'],a['language']) for a,b in zip(x['items'],y['items']) if a!=b}
assert pairs=={(f'E1CB0001-0000-4000-8000-000000000001:{i}',l) for i in (201,215,222) for l in ('it','id')}
assert all((a['questionID'],a['language'])==(b['questionID'],b['language']) for a,b in zip(x['items'],y['items']))
a=Path.home()/'Applications/MedCore.app/Contents'
assert sha(a/'MacOS/MedCore')=='341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d'
assert sha(a/'Resources/ReviewedQuizLocalizations.json')=='704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847'
qa=(p/'qa-resolver.log').read_text()
assert '875 rows, 6093 exact field lookups' in qa
assert 'Y: 6 moved-option controls; 48 exact Y negative checks' in qa
assert 'X: 12 moved-option controls; 108 exact X negative checks' in qa
total=collections.Counter(r['language'] for r in y['items'])
assert total['id']==total['it']==22
loc=j(p/'native-locators.fresh.json')
assert sum(map(len,loc.values()))==5
m=dict(batch='Y',stageOnly=True,candidate=n,sha256=sha(p/n),baseXSHA256=sha(base/n),unchangedXItems=904,revisedItems=6,newItems=0,totalItems=910,questionIDs=[201,215,222],italian=22,indonesian=22,existingInstalledItalian=10,existingInstalledIndonesian=10,exactNativeLocators=5,cumulativeTestRows=875,cumulativeExactFieldLookups=6093,yNegativeChecks=48,yMovedOptionsChecks=6,qaLogSHA256=sha(p/'qa-resolver.log'),reviewHoldNotModified=[53])
files=sorted([*p.glob('reviewed-*.json'),p/'source-review.json',p/'native-rows.fresh.json',p/'native-locators.fresh.json',p/'native-rows.lock.json',p/'native-locators.json',p/'raw-vs-effective-batch.json',p/'source-fixture.json'])
m['inputSHA256']={f.name:sha(f) for f in files}
tmp=p/'candidate-manifest.tmp'
tmp.write_text(json.dumps(m,indent=2)+'\n')
tmp.replace(p/'candidate-manifest.json')
print(m)
