import hashlib,json,pathlib,re,subprocess,sys
p=pathlib.Path(__file__).resolve().parent
app=pathlib.Path.home()/'Applications/MedCore.app/Contents'
root=app/'Resources'
def sha(f): return hashlib.sha256(f.read_bytes()).hexdigest()
def load(f): return json.loads(f.read_bytes())
def save(f,x): f.write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
assert sha(app/'MacOS/MedCore')=='d4ff8859b6e2e1d40ce663e60e6eb5dbbb33194cc72f178e22c38dfd1f2df2d2'
edition='9787524703235'
editionfile=root/'EditionContents.json'
assert sha(editionfile)=='b1009169f01e19f9855a99c19ef58ee7c2427d3d0b2bd7d83f021671817d3f31'
chapters=load(editionfile)[edition]
keys = list(dict.fromkeys(s for row in chapters for s in (row['title'],*row['sections'])))
assert set(keys)==load(p/'reference-en.json').keys() and len(keys)==49
langs=sys.argv[1:] or ['ar','it','id']
assert set(langs)<= {'ar','it','id'}
output={}
for lang in langs:
    held=load(p/'ar-audit-notes.json')['holds'] if lang=='ar' else []
    scope=[key for key in keys if key not in held]
    m=load(p/('ar-reviewed.json' if lang=='ar' else f'{lang}-draft.json'))
    assert m.keys()==set(scope),(lang,'missing exact source key',set(scope)-m.keys(),m.keys()-set(scope))
    assert len(m)==len(set(m.values()))==len(scope)
    assert all(v.strip()==v and v.strip() for v in m.values())
    if lang in ('ar','it','id'):
        assert not any(re.search('[\\u3400-\\u9fff]',v) for v in m.values())
    if lang=='ar':
        assert all(re.search(r'[؀-ۿ]',v) and not re.search(r'[‪-‮⁦-⁩‎‏]',v) for v in m.values())
    basefile=root/f'{lang}.lproj/TextbookCatalog.strings'
    before=load(p/f'base-{lang}.json')
    prior_ui=load(p/f'base-{lang}-ui.json')
    assert not before.keys()&m.keys(),(lang,before.keys()&m.keys())
    assert all(m[k]==prior_ui[k] for k in m.keys()&prior_ui.keys())
    t=p/f'Resources/{lang}.lproj/TextbookCatalog.strings'
    t.parent.mkdir(parents=True,exist_ok=True)
    quote=lambda s:json.dumps(s,ensure_ascii=False)
    t.write_bytes((basefile.read_bytes() if basefile.exists() else b'')+ ('\n/* Reviewed title display keys: ISBN 9787524703235 */\n'+'\n'.join(f'{quote(k)} = {quote(m[k])};' for k in scope)+'\n').encode())
    subprocess.run(['plutil','-lint',str(t)],check=True)
    staged=json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',t]))
    assert staged==before|m
    output[lang]=dict(rows=len(m),holds=held,priorExplicit=sum(k in prior_ui or k in before for k in m),unrelatedCatalogEntriesPreserved=len(before),baseCatalogSHA=sha(basefile) if basefile.exists() else None,stagedSHA=sha(t))
path=p/'candidate-manifest.json'
manifest=load(path) if path.exists() else dict(edition=edition,chapters=10,uniqueLabels=49,sectionAppearances=sum(len(c['sections']) for c in chapters),stageOnly=True,editionDataSHA=sha(editionfile),installedBuild=115,locales={})
manifest['locales'].update(output)
save(path,manifest)
