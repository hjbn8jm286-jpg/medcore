from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
base=p.with_name('quiz-localization-20261121-p')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
a,b=[json.loads((r/name).read_bytes()) for r in (base,p)]
assert len(a['items'])==596 and len(b['items'])==646 and b['items'][:596]==a['items']
qa=(p/'qa-resolver.log').read_text()
assert '611 rows, 4245 exact field lookups' in qa and 'Q: 50 moved-option controls; 400 exact Q negative checks' in qa
v=dict(batch='Q',stageOnly=True,candidate=name,sha256=sha(p/name),basePSHA256=sha(base/name),unchangedPItems=596,newItems=50,totalItems=646,questionIDs=[208,216,218,221,227],exactNativeLocators=6,cumulativeTestRows=611,cumulativeExactFieldLookups=4245,qNegativeChecks=400,qMovedOptionsChecks=50,qaLogSHA256=sha(p/'qa-resolver.log'))
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
(p/'README.md').write_text('# Reviewed quiz localization candidate Q\n\nStaging only; not installed. Five public native-visible questions with six exact signed runtime locators in ten locales. Exact P 596 preserved, +50 to 646. Native resolver passed 611 staged rows, 4,245 fields and 400 Q rejection checks including 50 moved-option cases. Installed O or P resource accepted only by its exact SHA and decoded prefix. Q190 remains on hold: two alternatives are synonyms in the source book.\n')
print(v)
