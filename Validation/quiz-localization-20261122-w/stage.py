"""Candidate-only exact source intake for legacy anatomy 197,199,202,209,226,230, never write live content."""
import copy,hashlib,json,pathlib,re,sqlite3
from urllib.parse import urlsplit
out=pathlib.Path(__file__).resolve().parent
root=out.parents[1]
prior=out.with_name('quiz-localization-20261122-v')
app=pathlib.Path.home()/'Applications/MedCore.app/Contents/Resources'
support=pathlib.Path.home()/'Library/Containers/app.medcore.mac/Data/Library/Application Support'
db=support/'MedCore'
name='ReviewedQuizLocalizations'
edition='9787524700302'
pkg='E1CB0001-0000-4000-8000-000000000001'
want={197:[79],199:[76],202:[69],209:[83],226:[92,92],230:[97,97]}
keys={197:[4],199:[3],202:[0],209:[3],226:[4],230:[3]}
langs=['id','it']
def sha(data):return hashlib.sha256(data).hexdigest()
def read(path):return json.loads(path.read_bytes())
def save(path,value):path.write_text(json.dumps(value,ensure_ascii=False,indent=2,sort_keys=True)+'\n')
def ro(path):return sqlite3.connect(path.as_uri()+'?mode=ro',uri=True)
def fingerprint(q):
    parts=[q['prompt'],'\x1f'.join(q['options']),q['kind'],str(q['answer']),','.join(map(str,q.get('answerIndices') or [])),q.get('answerText') or '']
    return sha('\x1e'.join(parts).encode())
def digest(q):
    return sha(''.join(f'{len(v.encode())}:{v}' for v in [q['prompt'],*q['options'],q['explanation'],q.get('answerText') or '']).encode())
baseline=(app/(name+'.json')).read_bytes()
assert sha(baseline)=="704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847" and sha((app.parent/"MacOS/MedCore").read_bytes())=="341681903dcd1394052f2bfbd3fee6f13cab268b6a2c2512e6dece85df83436d"
candidate=(prior/(name+'.candidate.json')).read_bytes()
assert sha(candidate)=='704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847'
pack=json.loads(candidate)
assert len(pack['items'])==886 and pack['items'][:len(json.loads(baseline)['items'])]==json.loads(baseline)['items']
correction_bytes=(app/'ReviewedPublicCorrections.json').read_bytes()
assert sha(correction_bytes)=='ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234'
corrections={r['identity']['localID']:r for r in json.loads(correction_bytes) if r['identity']['namespace']==pkg and r['identity']['localID'] in want}
assert set(corrections)==set(want)
assert read(out/'native-rows.fresh.json')==read(out/'native-rows.lock.json')
assert read(out/'native-locators.fresh.json')==read(out/'native-locators.json')
native={q['localID']:q for q in read(out/'native-rows.lock.json')}
assert set(native)==set(want)
book=(support/'MedCoreTextbookOriginals'/(edition+'-clean-reading-final.txt')).read_bytes()
assert sha(book)=='43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c'
chunks=re.split(r'^第([0-9]+)页(?:〔[^〕]*〕)?[ \t]*$',book.decode().replace('\r\n','\n').replace('\r','\n'),flags=re.M)
pages={int(k):p.strip() for k,p in zip(chunks[1::2],chunks[2::2])}
assert set(pages)==set(range(1,245))
review=read(out/'source-review.json')
assert review['canonicalSHA256']==sha(book)
assert set(map(int,review['decisions']))==set(want)
for i,decision in review['decisions'].items():
    assert [ord(a)-ord('A') for a in decision['key']]==keys[int(i)]==native[int(i)]['answerIndices']
    assert read(out/'native-locators.json')[i]==decision['evidence']
    for loc in decision['evidence']+decision.get('supplementalEvidence',[]):
        assert sum(loc['anchor'] in b and sha(b.encode())==loc['paragraphHash'] for b in pages[loc['page']].split('\n\n'))==1

with ro(db/'private-v2.sqlite') as c:
    filename,pm=c.execute('select filename,manifest from installed_packages where package_id=?',(pkg,)).fetchone()
assert pathlib.Path(filename).name==filename and sha((db/filename).read_bytes())==json.loads(pm)['sha256']
with ro(db/filename) as c:
    raw=c.execute('select id,payload from questions where id in (197,199,202,209,226,230) order by id').fetchall()
assert [i for i,_ in raw]==list(want)
source='\n'.join((root/'Sources/MedCore'/p).read_text() for p in ('ExpandedTextbookLinks.swift','Batch30TextbookLinks.swift'))
fixtures={}
anchor_counts=0
for i,data in raw:
    ident=f'{pkg}:{i}'
    before=json.loads(data)
    q=native[i]
    assert q['kind']==('多选' if len(keys[i])>1 else '单选') and len(q['options'])==5 and q['answer']==keys[i][0] and q.get('answerIndices')==keys[i] and not q.get('answerText')
    assert q['packageNamespace']==pkg and q['developmentOnly'] and q['medicallyReviewed'] and q.get('catalogEditionID') is None
    assert q['explanation']!=before['explanation']
    if i!=53: assert before['explanation']=='原文件未提供解析。'
    c=corrections[i]
    for field in ('prompt','options','answer','answerIndices','sourceReference','explanation'):
        ck={'answerIndices':'indices'}.get(field,field)
        assert c['before'][ck]==before[field] and c['after'][ck]==q[field],(i,field)
        if field=='answerIndices':
            assert keys[i]==before[field] and keys[i]==q[field],(i,field)
    assert all(q[k]==c['identity'][k] for k in ('kind','chapter','knowledge','localID','developmentOnly','textbook'))
    assert [x['page'] for x in c['locators']]==want[i] and all(x['edition']==edition for x in c['locators'])
    for loc in c['locators']:
        body=pages[loc['page']]
        anchor=loc['anchor'].replace(r'\u3000','　')
        assert sum(anchor in b and sha(b.encode())==loc['paragraphHash'] for b in body.split('\n\n'))==1,(i,loc['page'])
        anchor_counts+=1
    fixtures[i]=q
prior_fixture=read(prior/'source-fixture.json')
assert len({(q['packageNamespace'],q['localID']) for q in prior_fixture})==len(prior_fixture)
assert all([q for q in prior_fixture if q['packageNamespace']==pkg and q['localID']==i]==[n] for i,n in native.items())
assert all(not any(row['questionID']==f'{pkg}:{i}' and row['language'] in langs for row in pack['items']) for i in native)
added=[]
for lang in langs:
    reviewed=read(out/f'reviewed-{lang}.json')
    assert set(map(int,reviewed))==set(want)
    for i,q in fixtures.items():
        v=reviewed[str(i)]
        assert v['answer']==q['answer'] and v.get('answerIndices')==keys[i] and len(v['options'])==5 and len(set(v['options']))==5
        assert all(isinstance(x,str) and x.strip() for x in [v['prompt'],v['explanation'],*v['options']])
        prompt=v['prompt'].casefold()
        alt={'ar':['السادسة','6'],'de':['sechsten auflage','6. auflage'],'en':['sixth edition','6th edition'],'es':['sexta edición','6.ª edición','6ª edición'],'fr':['6e édition','6ᵉ édition','sixième édition'],'id':['edisi keenam','edisi ke-6'],'it':['sesta edizione','6ª edizione','6a edizione'],'ja':['第6版','第６版','第六版'],'ko':['제6판','제 6판','제6 판'],'pt':['6ª edição','6.ª edição','sexta edição'],'ru':['6-му изданию','6-го издания','6-е издание','шестому изданию'],'zh-Hant':['第六版','第 6 版']}
        assert any(x in prompt for x in alt[lang]), (lang,i,'explicit source-edition scope')
        assert v['references'] and all(urlsplit(u).scheme=='https' and urlsplit(u).hostname for u in v['references'])
        val={k:v[k] for k in ('prompt','options','explanation','references')}
        val['sourceDigest']=digest(q)
        assert val['sourceDigest']!=digest(dict(q,explanation='原文件未提供解析。'))
        added.append(dict(editionID=edition,language=lang,questionID=f'{pkg}:{i}',questionFingerprint=fingerprint(q),value=val))
combined=copy.deepcopy(pack)
combined['items']+=added
assert len(combined['items'])==898==len({(r['questionID'],r['language']) for r in combined['items']})
assert len(added)==12 and not any(x['questionID'] in {f'{pkg}:{i}' for i in (190,206,219,224,240,256,270,285)} for x in combined['items'])
save(out/(name+'.candidate.json'),combined)
save(out/'resolver-correction-anchors.json',dict(read(prior/'resolver-correction-anchors.json'),**{f'{pkg}:{i}':[[fingerprint(fixtures[i]),x['edition']] for x in c['locators']] for i,c in corrections.items()}))
save(out/'new-rows.json',dict(version=1,items=read(prior/'new-rows.json')['items']+added))
save(out/'raw-vs-effective.json',{**read(prior/'raw-vs-effective.json'), **read(out/'raw-vs-effective-batch.json')})
save(out/'source-fixture.json',read(prior/'source-fixture.json'))
print(f'{len(added)} new rows / {anchor_counts} exact anchors; 886 prior rows unchanged; candidate SHA256 {sha((out/(name+".candidate.json")).read_bytes())}')
