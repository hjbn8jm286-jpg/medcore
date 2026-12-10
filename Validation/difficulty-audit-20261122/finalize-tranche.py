#!/usr/bin/env python3
"""Validate and seal a staged batch; never accesses or writes an installed catalog."""
from collections import Counter
from hashlib import sha256
from pathlib import Path
import json
import sys

ROOT = Path(__file__).resolve().parent
batch = int(sys.argv[1])
B = ROOT / f'batch-{batch:03}'
result = ROOT / f'decisions-{batch:03}.json'
assert not result.exists(), result
J=lambda p:json.loads(p.read_bytes())
H=lambda p:sha256(p.read_bytes()).hexdigest()
def save(p,obj):
    tmp=p.with_suffix('.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2)+'\n')
    tmp.replace(p)
inv=J(ROOT/'inventory-manifest.json')
for p,h in inv['sha256'].items():
    assert H(ROOT/p)==h,p
def keyed(rs):
    d={r['id']:r for r in rs}
    assert len(d)==len(rs), 'duplicate full identity'
    return d
canon=keyed(J(ROOT/'public-reviewer-input.json'))
old=J(ROOT/'public-effective-difficulty-before.json')
inputs=keyed([r for f in sorted(B.glob('input-*.json')) for r in J(f)])
drafts=keyed([r for f in sorted(B.glob('draft-*.json')) for r in J(f)])
peer=keyed(J(B/'peer-fixed.json'))
adjud=J(B/'adjudication.json') 
assert inputs and set(inputs)==set(drafts) and set(peer)<=set(drafts) and set(adjud)<=set(drafts)
assert set(inputs)<=set(canon)
p=J(ROOT/'progress.json')
paths=sorted(ROOT.glob('decisions-*.json'))
prior=keyed([r for f in paths for r in J(f)])
assert len(prior)==p['reviewed'] and set(prior).isdisjoint(inputs)
assert all(r['effectiveContentHash']==canon[i]['effectiveContentHash'] for i,r in prior.items())
out=[]
for i,q in inputs.items():
    assert q==canon[i]
    d=drafts[i]
    other=peer.get(i)
    decision=adjud.get(i)
    v=d['level']
    needs=(v is None or v>=4 or d['confidence']=='medium' or (other is not None and other['level']!=v))
    assert not needs or decision is not None,(i,'missing independent review')
    assert i in old and d['effectiveContentHash']==q['effectiveContentHash'] and d['basis'] and d['reason'].strip()
    assert d['confidence'] in ('high','medium','hold')
    if other is not None:
        assert other['effectiveContentHash']==q['effectiveContentHash'] and other['basis'] and other['reason'].strip()
    if decision is not None:
        assert decision['reason'].strip() and decision.get('review')
    level=decision['level'] if decision is not None else v
    assert level is None or type(level) is int and 1<=level<=5
    row=dict(d,level=level,reason=decision['reason'] if decision else d['reason'],confidence='hold' if level is None else 'medium' if decision else d['confidence'],officialBefore=old[i],reviewerLevels=[v]+([other['level']] if other else []),adjudicated=decision is not None)
    if decision:
        row['review']=decision['review']
    out.append(row)
allr=list(prior.values())+out
assert len(keyed(allr))==len(allr)
hist=Counter(r['level'] for r in allr);cur=Counter(r['level'] for r in out)
save(result,out)
oldb=p.get('batches',[])
assert len(oldb)==len(paths)
save(ROOT/'progress.json',dict(build=inv['build'],total=len(canon),reviewed=len(allr),preciselyGraded=len(allr)-hist[None],held=hist[None],remaining=len(canon)-len(allr),distribution={str(k):v for k,v in hist.items()},batches=oldb+[dict(file=result.name,sha256=H(result),dispositioned=len(out),graded=len(out)-cur[None],held=cur[None],independentDispersedSample=len(peer),initialExactAgreement=sum(drafts[i]['level']==v['level'] for i,v in peer.items()),targetedAdjudications=len(adjud))],desktopUnchanged=True))
print((ROOT/'progress.json').read_text())
