import hashlib,json,pathlib,re
p=pathlib.Path
def load(x): return json.loads(p(x).read_bytes())
def save(x,y): p(x).write_text(json.dumps(y,ensure_ascii=False,indent=2,sort_keys=True)+'\n')
def sha(x): return hashlib.sha256(x).hexdigest()
def fingerprint(q):
    parts=[q['prompt'],'\x1f'.join(q['options']),q['kind'],str(q['answer']),','.join(map(str,q['answerIndices'])),q.get('answerText') or '']
    return sha('\x1e'.join(parts).encode())
def digest(q):
    return sha(''.join(f'{len(v.encode())}:{v}' for v in [q['prompt'],*q['options'],q['explanation'],q.get('answerText') or '']).encode())
z=p('../quiz-localization-20261122-ae')
pp=[p('../quiz-localization-20261121-'+lane) for lane in 'lm']
name='ReviewedQuizLocalizations.candidate.json'
old=load(z/name)
assert sha((z/name).read_bytes())=='bd01d4f02e47fe68e7f61627ad64f7d9bc278eac7b0e7e8673421e9a8cda2ed8'
rows={str(q['localID']):q for q in load('native-rows.fresh.json')}
anchors=load('native-locators.fresh.json')
assert anchors=={k:v for folder in pp for k,v in load(folder/'native-locators.json').items() if k in rows}
assert {k:[a['page'] for a in v] for k,v in anchors.items()}=={'271':[78,78,85],'272':[80,80],'276':[70],'278':[79],'280':[96,95],'281':[92,92],'282':[95,128],'283':[90],'284':[94]}
edition='9787524700302'
book=(p.home()/f'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCoreTextbookOriginals/{edition}-clean-reading-final.txt').read_bytes()
assert sha(book)=='43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c'
chunks=re.split(r'^第([0-9]+)页(?:〔[^〕]*〕)?[ \t]*$',book.decode().replace('\r\n','\n').replace('\r','\n'),flags=re.M)
pages={int(k):v.strip() for k,v in zip(chunks[1::2],chunks[2::2])}
for group in anchors.values():
    for a in group:
        assert a['edition']==edition and sum(a['anchor'] in b and sha(b.encode())==a['paragraphHash'] for b in pages[a['page']].split('\n\n'))==1,a
keys={'271':[0,1,2,3],'272':[1,2,3],'276':[0,2,3,4],'278':[0,1,2,3,4],'280':[1,2,3,4],'281':[2,3,4],'282':[1,2,4],'283':[0,2,3,4],'284':[0,1,2,3]}
new=[]
idkey=lambda i:(i['questionID'],i['language'])
for lang in ('it','id'):
    local=load(f'{lang}-rows.json')
    assert set(local)==set(rows)
    for n,q in rows.items():
        v=local[n]
        assert v['answerIndices']==q['answerIndices']==keys[n] and v['answer']==q['answer']==keys[n][0]
        assert len(v['options'])==len(set(v['options']))==len(q['options'])==5
        assert v['prompt'] and v['explanation'] and v['references'] and all(s.startswith('https://') for s in v['references'])
        val={k:v[k] for k in ('prompt','options','explanation','references')}
        val['sourceDigest']=digest(q)
        new.append(dict(editionID=edition, language=lang, questionID=f"{q['packageNamespace']}:{n}", questionFingerprint=fingerprint(q), value=val))
merged=old['items']+new
assert len({idkey(i) for i in merged})==len(merged)==982
fixture=load(z/'source-fixture.json')
for i,q in enumerate(fixture):
    n=str(q['localID'])
    if n in rows and q.get('packageNamespace')==rows[n]['packageNamespace']:
        assert all(q.get(k)==rows[n].get(k) for k in ('prompt','options','explanation','answerIndices','answer','kind','answerText'))
        fixture[i]=rows[n]
save('source-fixture.json',fixture)
save('new-rows.json',dict(version=1,items=load(z/'new-rows.json')['items']+new))
save(name,dict(version=1,items=merged))
assert load(name)['items'][:964]==old['items']
save('candidate-manifest.json',dict(batch='AF',installedBuild=115,priorUnchanged=964,total=982,italian=58,indonesian=58,new=18,stageOnly=True,questionIDs=[271,272,276,278,280,281,282,283,284],signedLocators=15,sha256=sha(p(name).read_bytes())))
