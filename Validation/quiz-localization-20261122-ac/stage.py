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
z=p('../quiz-localization-20261122-ab')
pp=p('../quiz-localization-20261121-o')
name='ReviewedQuizLocalizations.candidate.json'
old=load(z/name)
assert sha((z/name).read_bytes())=='3e23fd090c3c4482ce55ade33d0e5d26f555688be07b15989899f87b5f4d1858'
rows={str(q['localID']):q for q in load('native-rows.fresh.json')}
anchors=load('native-locators.fresh.json')
assert anchors=={k:load(pp/'native-locators.json')[k] for k in rows}
assert {k:[a['page'] for a in v] for k,v in anchors.items()}=={'193':[82],'195':[80],'203':[78,78],'229':[94],'232':[90],'238':[97,97]}
edition='9787524700302'
book=(p.home()/f'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCoreTextbookOriginals/{edition}-clean-reading-final.txt').read_bytes()
assert sha(book)=='43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c'
chunks=re.split(r'^第([0-9]+)页(?:〔[^〕]*〕)?[ \t]*$',book.decode().replace('\r\n','\n').replace('\r','\n'),flags=re.M)
pages={int(k):v.strip() for k,v in zip(chunks[1::2],chunks[2::2])}
for group in anchors.values():
    for a in group:
        assert a['edition']==edition and sum(a['anchor'] in b and sha(b.encode())==a['paragraphHash'] for b in pages[a['page']].split('\n\n'))==1,a
keys={'193':[1],'195':[0],'203':[1],'229':[1],'232':[0],'238':[1]}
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
assert len({idkey(i) for i in merged})==len(merged)==944
fixture=load(z/'source-fixture.json')
for i,q in enumerate(fixture):
    n=str(q['localID'])
    if n in rows and q.get('packageNamespace')==rows[n]['packageNamespace']:
        assert all(q.get(k)==rows[n].get(k) for k in ('prompt','options','explanation','answerIndices','answer','kind','answerText'))
        fixture[i]=rows[n]
save('source-fixture.json',fixture)
save('new-rows.json',dict(version=1,items=load(z/'new-rows.json')['items']+new))
save(name,dict(version=1,items=merged))
assert load(name)['items'][:932]==old['items']
save('candidate-manifest.json',dict(batch='AC',installedBuild=115,priorUnchanged=932,total=944,italian=39,indonesian=39,new=12,stageOnly=True,questionIDs=[193,195,203,229,232,238],signedLocators=8,sha256=sha(p(name).read_bytes())))
