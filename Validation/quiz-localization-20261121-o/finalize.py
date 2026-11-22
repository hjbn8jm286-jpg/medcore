from pathlib import Path
import hashlib,json
p=Path(__file__).resolve().parent
n=p.with_name('quiz-localization-20261121-n')
name='ReviewedQuizLocalizations.candidate.json'
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
a=json.loads((n/name).read_text());b=json.loads((p/name).read_text())
assert b['items'][:476]==a['items'] and len(b['items'])==536
qa=(p/'qa-resolver.log').read_text()
assert '501 rows, 3475 exact field lookups' in qa and 'O: 60 moved-option controls; 480 exact O negative checks' in qa
v=dict(batch='O',stageOnly=True,candidate=name,sha256=sha(p/name),baseNSHA256=sha(n/name),priorItemsUnchanged=476,newItems=60,totalItems=536,questionIDs=[193,195,203,229,232,238],exactNativeLocators=8,cumulativeTestRows=501,cumulativeExactFieldLookups=3475,oNegativeChecks=480,oMovedOptionsChecks=60,qaLogSHA256=sha(p/'qa-resolver.log'))
(p/'candidate-manifest.json').write_text(json.dumps(v,indent=2)+'\n')
(p/'README.md').write_text('# Reviewed quiz localization candidate O\n\nStaging only; no installation. Six exact corrected legacy questions in ten target locales, extending the unchanged 476-entry N pack to 536 entries. Eight native runtime locator hashes matched the pinned sixth-edition book. Native resolver passed 501 cumulative staged rows, 3,475 exact field reads and 480 O-specific rejection checks, including 60 moved-option controls. See candidate-manifest.json and qa-resolver.log. No source resource or live data changed.\n')
print(v)
