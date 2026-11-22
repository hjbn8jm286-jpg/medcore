import copy, hashlib, json, pathlib, re, sqlite3, sys
from urllib.parse import urlparse

out = pathlib.Path(__file__).resolve().parent
root = out.parents[1]
prior = out.with_name('quiz-localization-20261121-d')
app = pathlib.Path.home()/'Applications/MedCore.app/Contents/Resources'
support = pathlib.Path.home()/'Library/Containers/app.medcore.mac/Data/Library/Application Support'
db = support/'MedCore'
name = 'ReviewedQuizLocalizations'
edition = '9787524700302'
pkg = 'E1CB0001-0000-4000-8000-000000000001'
keys = {241:0,242:3,243:1,244:0,245:3,246:3,248:3}
want = {241:[99,99],242:[99,99],243:[100],244:[102],245:[103],246:[101],248:[99]}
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
assert sha(candidate)=='24fbb5adc772f3fdade42ce19c8ff31dda88a057cb5f2cdb6e5f79d3485f42ef'
pack = json.loads(candidate)
assert len(pack['items'])==78 and pack['items'][:35]==json.loads(baseline)['items']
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
raw = public.execute('select id,payload from questions where id in (241,242,243,244,245,246,248) order by id').fetchall()
assert [i for i,_ in raw]==list(keys)
sources = root/'Sources/MedCore'
anchor_source = '\n'.join((sources/f'{s}.swift').read_text() for s in ('Batch28TextbookLinks','ExpandedTextbookLinks','VerifiedTextbookLinks'))
added, fixtures = [], []
matched = 0
for i, data in raw:
    ident = f'{pkg}:{i}'
    q = dict(json.loads(data),localID=i,packageNamespace=pkg,developmentOnly=False,medicallyReviewed=False)
    assert q['answer']==keys[i] and len(q['options'])==5 and q['explanation']=='原文件未提供解析。'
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
    fixtures.append(q)

langs = sys.argv[1:]
assert langs and len(set(langs))==len(langs) and set(langs)<= {'ja','ko','ru','zh-Hant'}
for lang in langs:
    reviewed = read(out/f'reviewed-{lang}.json')
    assert len(reviewed) and set(map(int,reviewed))<=set(keys)
    for q in fixtures:
        ident, i = f"{pkg}:{q['localID']}", q['localID']
        if str(i) not in reviewed: continue
        v = reviewed[str(i)]
        assert v['answer']==keys[i] and len(v['options'])==5 and len(set(v['options']))==5
        assert all(x.strip() for x in [v['prompt'],v['explanation'],*v['options']])
        assert v['references'] and all(urlparse(u).scheme=='https' and urlparse(u).hostname for u in v['references'])
        if i in {241,244,246,248}:
            cue = {'ja':'第6版', 'ko':'제6판', 'ru':'6-', 'zh-Hant':'第六版'}[lang]
            assert cue in v['prompt'], (i,lang,'missing visible edition scope')
        if i==244:
            assert '102' in v['explanation']
        value = {k:v[k] for k in ('prompt','options','explanation','references')}
        value['sourceDigest'] = digest(q)
        added.append(dict(editionID=edition,language=lang,questionID=ident,questionFingerprint=fingerprint(q),value=value))

combined = copy.deepcopy(pack)
combined['items'] += added
assert len(combined['items']) == 78+len(added) == len({(r['questionID'],r['language']) for r in combined['items']})
coverage = {f'{pkg}:{i}':set() for i in keys}
for row in combined['items']:
    if row['questionID'] in coverage:
        coverage[row['questionID']].add(row['language'])
for ident, langs_found in coverage.items():
    assert {'en','ar','fr','de','es','pt'}<=langs_found
print('Exact locale coverage:', ' '.join(f'{i.rsplit(":",1)[-1]}:{len(l)}' for i,l in coverage.items()))
save(out/(name+'.candidate.json'), combined)
save(out/'new-rows.json', {'version':1,'items':read(prior/'new-rows.json')['items']+added})
prior_fixtures = read(prior/'source-fixture.json')
assert {(q['packageNamespace'],q['localID']):q for q in prior_fixtures if q['packageNamespace']==pkg} == {(pkg,q['localID']):q for q in fixtures}
save(out/'source-fixture.json',prior_fixtures)
print(f'{len(added)} new rows / {matched} exact source anchors; 78 previous rows retained; candidate SHA256 {sha((out/(name+".candidate.json")).read_bytes())}')
