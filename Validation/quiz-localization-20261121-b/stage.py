import copy, hashlib, json, pathlib, re, sqlite3

out = pathlib.Path(__file__).resolve().parent
root = out.parents[1]
prior = out.with_name('quiz-localization-20261121')
app = pathlib.Path.home()/'Applications/MedCore.app/Contents/Resources'
support = pathlib.Path.home()/'Library/Containers/app.medcore.mac/Data/Library/Application Support'
db = support/'MedCore'
name = 'ReviewedQuizLocalizations'
edition = '9787524700302'
pkg = 'E1CB0001-0000-4000-8000-000000000001'
keys = {241: 0, 244: 0, 246: 3, 248: 3}
want = {241:[99,99],244:[102],246:[101],248:[99]}
def sha(data): return hashlib.sha256(data).hexdigest()
def read(path): return json.loads(path.read_bytes())
def save(path, value): path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True)+'\n')
def fingerprint(q):
    parts = [q['prompt'], '\x1f'.join(q['options']), q['kind'], str(q['answer']), ','.join(map(str,q.get('answerIndices') or [])), q.get('answerText') or '']
    return sha('\x1e'.join(parts).encode())
def digest(q):
    return sha(''.join(f'{len(v.encode())}:{v}' for v in [q['prompt'],*q['options'],q['explanation'],q.get('answerText') or '']).encode())

baseline = (app/(name+'.json')).read_bytes()
assert sha(baseline)=='430811808cd441d4794d7843e5d7a13f086ab2c73542df380aa7ed5461975397'
assert baseline==(root/'Resources'/(name+'.json')).read_bytes()
candidate = (prior/(name+'.candidate.json')).read_bytes()
assert sha(candidate)=='769913f598da94b8c86689b9de8553276230b9605ad37a2a62088f399ea47b86'
pack = json.loads(candidate)
assert len(pack['items'])==46 and pack['items'][:35]==json.loads(baseline)['items']
corrections = read(app/'ReviewedPublicCorrections.json')
assert not any(f'{pkg}:{i}' in json.dumps(corrections) for i in keys)
book = (support/'MedCoreTextbookOriginals'/(edition+'-clean-reading-final.txt')).read_bytes()
assert sha(book)=='43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c'
chunks = re.split(r'^第([0-9]+)页(?:〔[^〕]*〕)?[ \t]*$', book.decode().replace('\r\n','\n').replace('\r','\n'), flags=re.M)
pages = {int(k):p.strip() for k,p in zip(chunks[1::2],chunks[2::2])}
assert set(pages)==set(range(1,245))
controls = sqlite3.connect((db/'private-v2.sqlite').as_uri()+'?mode=ro',uri=True)
filename, = controls.execute('select filename from installed_packages where package_id=?',(pkg,)).fetchone()
assert pathlib.Path(filename).name == filename
public = sqlite3.connect((db/filename).as_uri()+'?mode=ro',uri=True)
raw = public.execute('select id,payload from questions where id in (241,244,246,248) order by id').fetchall()
assert [i for i,_ in raw]==list(keys)
draft = read(out/'review-input.json')
assert (draft['editionID'],draft['questionPackageID'],draft['language'])==(edition,pkg,'ar')
sources = root/'Sources/MedCore'
anchor_source = '\n'.join((sources/f'{s}.swift').read_text() for s in ('Batch28TextbookLinks','ExpandedTextbookLinks','VerifiedTextbookLinks'))
spu = 'https://spu.edu.sy/downloads/files/1557946668_Lecture%206.pdf'
manara = 'https://manara.edu.sy/downloads/files/1645521590_11and12Done.pdf'
benha = 'https://bu.edu.eg/portal/uploads/discussed_thesis/10794095/10794095_A.pdf'
marrakech = 'https://wd.fmpm.uca.ma/biblio/theses/annee-htm/FT/2021/these28-21.pdf'
terms = {241:[spu,manara],244:[manara,spu],246:[benha,manara],248:[marrakech,spu]}
added, fixtures = [], []
matched = 0
for i, data in raw:
    ident = f'{pkg}:{i}'
    q = dict(json.loads(data),localID=i,packageNamespace=pkg,developmentOnly=False,medicallyReviewed=False)
    v = draft['questions'][str(i)]
    assert q['answer']==v['lockedAnswerIndex']==keys[i] and len(q['options'])==len(v['optionsAr'])==5 and q['explanation']=='原文件未提供解析。'
    fp, dg = fingerprint(q), digest(q)
    old_en = [x for x in pack['items'] if x['questionID']==ident and x['language']=='en']
    assert len(old_en)==1 and old_en[0]['questionFingerprint']==fp and old_en[0]['value']['sourceDigest']==dg
    found = re.findall(fr'questionID:"{ident}",questionHash:"([0-9a-f]+)",edition:"{edition}",page:(\d+),heading:"([^"]+)",anchor:"([^"]+)",paragraphHash:"([0-9a-f]+)"',anchor_source)
    assert [int(p) for _,p,*_ in found] == want[i]
    for h,p,heading,anchor,paragraph_hash in found:
        body = pages[int(p)]
        assert h==fp and heading in body
        assert len([item for item in body.split('\n\n') if anchor in item and sha(item.encode())==paragraph_hash])==1, (i,p)
        matched += 1
    rationale = v['proposedTextbookBasedRationaleAr']
    if i==244:
        rationale = rationale.removesuffix(' ولا يدلّ هذا التقسيم بحدّ ذاته على شيوع انحشار الحصيات في موضع بعينه.')
    prompt = 'وفقًا للطبعة السادسة من كتاب التشريح البشري: '+v['promptAr']
    value = dict(sourceDigest=dg,prompt=prompt,options=v['optionsAr'],explanation=rationale,references=terms[i])
    added.append(dict(editionID=edition,language='ar',questionID=ident,questionFingerprint=fp,value=value))
    fixtures.append(q)
combined = copy.deepcopy(pack)
combined['items'] += added
assert len(combined['items']) == 50 == len({(r['questionID'],r['language']) for r in combined['items']})
save(out/(name+'.candidate.json'), combined)
save(out/'new-rows.json', {'version':1,'items':read(prior/'new-rows.json')['items']+added})
save(out/'source-fixture.json',read(prior/'source-fixture.json')+fixtures)
print(f'{len(added)} new Arabic rows / {matched} exact anchors; 46 previous rows retained; candidate SHA256 {sha((out/(name+".candidate.json")).read_bytes())}')
