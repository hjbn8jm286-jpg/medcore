import copy, hashlib, json, pathlib, sqlite3

out=pathlib.Path(__file__).resolve().parent
root=out.parents[1]
app=pathlib.Path.home()/'Applications/MedCore.app/Contents/Resources'
db=pathlib.Path.home()/'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore'
controls=sqlite3.connect((db/'private-v2.sqlite').as_uri()+'?mode=ro',uri=True)
tcm='E1CB0039-0000-4000-8000-000000000001'
zh='https://build.fhir.org/ig/nricmig/Nricm_TWCMIG/ValueSet-twcm-therapeuticprinciples.html'
ja='https://www.pharm.or.jp/words/post-60.html'
en='https://www.who.int/publications/i/item/9789240042322'
fr='https://horizon.documentation.ird.fr/exl-doc/pleins_textes/divers10-12/010049941.pdf'
def hash_(s): return hashlib.sha256(s.encode()).hexdigest()
def fingerprint(q):
    return hash_('\x1e'.join((q['prompt'],'\x1f'.join(q['options']),q['kind'],str(q['answer']),','.join(map(str,q.get('answerIndices') or [])),q.get('answerText') or '')))
def digest(q):
    return hash_(''.join(f'{len(v.encode())}:{v}' for v in [q['prompt'],*q['options'],q['explanation'],q.get('answerText') or '']))
def getq(pkg, ids):
    row=controls.execute('select filename from installed_packages where package_id=?',(pkg,)).fetchone()
    assert row and pathlib.Path(row[0]).name==row[0]
    c=sqlite3.connect((db/row[0]).as_uri()+'?mode=ro',uri=True)
    res=[dict(json.loads(p),localID=i,packageNamespace=pkg) for i,p in c.execute(f'select id,payload from questions where id in ({",".join("?"*len(ids))}) order by id',ids)]
    assert [q['localID'] for q in res]==sorted(ids)
    return res
def entry(q,lang,prompt,ans,explanation,refs,opts=()):
    assert len(opts)==len(q['options']) and all(u.startswith('https://') for u in refs)
    value={'sourceDigest':digest(q),'prompt':prompt,'options':list(opts),'explanation':explanation,'references':list(refs)}
    if ans: value['answerText']=ans
    return {'editionID':q['catalogEditionID'],'language':lang,'questionID':f"{q['packageNamespace']}:{q['localID']}",'questionFingerprint':fingerprint(q),'value':value}
base=json.loads((app/'ReviewedQuizLocalizations.json').read_bytes())
assert (root/'Resources/ReviewedQuizLocalizations.json').read_bytes()==(app/'ReviewedQuizLocalizations.json').read_bytes()
assert len(base['items'])==35
q573,q575=getq(tcm,[573,575])
assert [q['prompt'] for q in (q573,q575)]==['同病异治','异病同治']
assert all(q['catalogEditionID']=='9787524703235' and '第11页' in q['sourceReference'] and not q['options'] and q['answer']==-1 and not q.get('scoringPoints') for q in (q573,q575))
rows=[
entry(q573,'en','Different treatments for the same disease','The same disease may present with different patterns because the time of onset, region, disease stage or type, or the patient’s constitution differs. Treatment therefore differs.','The disease is the same, but the patterns and methods of treatment differ. Conversely, in treating different diseases alike, the disease names differ but the pathogenesis and patterns are similar.',[en]),
entry(q575,'en','Same treatment for different diseases','As different diseases evolve, they can develop broadly similar pathogenesis and present with broadly similar patterns. The same treatment methods and medicinal formulas are therefore used.','What matters is whether the current pathogenesis and patterns are broadly similar, not whether the diseases have the same name. Conversely, the same disease can present with different patterns at different stages or in different people, making treatment differ.',[en]),
entry(q573,'fr','Une même maladie, des traitements différents','Une même maladie peut se manifester par des syndromes différents selon le moment de survenue, la région, le stade ou le type de la maladie, ou encore la constitution du patient. Le traitement diffère en conséquence.','La maladie est la même, mais le syndrome et la méthode thérapeutique diffèrent. À l’inverse, des maladies de noms différents peuvent recevoir le même traitement si les mécanismes pathogéniques et les syndromes sont proches.',[fr,en]),
entry(q575,'fr','Des maladies différentes, un même traitement','Des maladies différentes peuvent, au cours de leur évolution, présenter des mécanismes pathogéniques et des syndromes globalement similaires. On emploie alors les mêmes méthodes thérapeutiques et les mêmes formules médicinales.','Le critère est la similitude des mécanismes pathogéniques et des syndromes au moment considéré, et non celle des noms des maladies. À l’inverse, une même maladie peut présenter des syndromes différents selon le stade ou la personne, ce qui conduit à des traitements différents.',[fr,en]),
entry(q573,'ja','同病異治','同じ病気でも、発症時期や地域、病期や病型、患者の体質などの違いによって現れる証（しょう）が異なるため、治法も異なる。','病気は同じでも証が異なり、治法も異なる。これに対し、異病同治では病名は異なるが、病機と証が近い。',[ja,en]),
entry(q575,'ja','異病同治','異なる病気でも、その経過のなかで病機が概ね共通し、同様の証（しょう）を呈する場合には、同じ治法と方薬を用いる。','判断の基準は、その時点の病機と証が概ね共通しているかどうかであり、病名が同じかどうかではない。対して同病異治では、同じ病気でも、病期や患者によって異なる証を呈するため、治療も異なる。',[ja,en]),
entry(q573,'zh-Hant','同病異治','同一種疾病，因發病時間、地域、病程階段或疾病類型，以及患者體質等有所不同，可呈現不同的證候，因此採取不同的治法。','關鍵是疾病相同、證候不同、治法也不同。相對地，異病同治的病名不同，但病機與證候相近。',[zh,en]),
entry(q575,'zh-Hant','異病同治','不同疾病在發展變化過程中，可能出現大致相同的病機，呈現大致相同的證候，因此可採用相同的治法與方藥。','判斷的關鍵是當下的病機與證候是否大致相同，而不是病名是否相同。相對地，同病異治是同一種疾病在不同階段或不同個體呈現不同的證候，因此治療不同。',[zh,en])]
arq=getq('E1CB0001-0000-4000-8000-000000000001',[242,243,245])
ar=json.loads((out/'urinary-ar-reviewed-input.json').read_text())['questions']
ar['243']['proposedTextbookBasedRationaleAr']='أغلفة الكلية من الداخل إلى الخارج هي المحفظة الليفية، ثم المحفظة الشحمية، ثم اللفافة الكلوية.'
ar['245']['proposedTextbookBasedRationaleAr']+=' ذكر فوهة الإحليل وحدها لا يكفي لتحديد حدود المثلث.'
refs={
 242:['https://arab-ency.com.sy/details/15455','https://spu.edu.sy/downloads/files/1557946668_Lecture%206.pdf'],
 243:['https://arab-ency.com.sy/details/4873','https://manara.edu.sy/downloads/files/1645521590_11and12Done.pdf'],
 245:['https://spu.edu.sy/downloads/files/1535982315_Pelvic%20Pain.pdf','https://cdn.dal.ca/content/dam/dalhousie/pdf/library/FIPAT/TA2/FIPAT-TA2-Part-3.pdf']}
for q in arq:
    i=q['localID']; v=ar[str(i)]
    assert q['explanation']=='原文件未提供解析。' and q['answer']==v['lockedAnswerIndex']
    # Distinguish supplemental textbook reasoning from translation of a missing original explanation.
    row=entry(dict(q,catalogEditionID='9787524700302'),'ar',v['promptAr'],None,
              'شرح إضافي وفق الكتاب المقرّر: '+v['proposedTextbookBasedRationaleAr'],refs[i],v['optionsAr'])
    old=[x for x in base['items'] if x['questionID']==row['questionID'] and x['language']=='en']
    assert len(old)==1 and old[0]['questionFingerprint']==row['questionFingerprint'] and old[0]['value']['sourceDigest']==row['value']['sourceDigest']
    rows.append(row)
def save(p,v): p.write_text(json.dumps(v,ensure_ascii=False,indent=2,sort_keys=True)+'\n')
pack=copy.deepcopy(base); pack['items']+=rows
assert len({(v['questionID'],v['language']) for v in pack['items']})==len(pack['items'])
save(out/'ReviewedQuizLocalizations.candidate.json',pack)
save(out/'new-rows.json',{'version':1,'items':rows})
save(out/'source-fixture.json',[dict(q,developmentOnly=False,medicallyReviewed=False) for q in [q573,q575,*arq]])
print(len(rows),len(pack['items']),hashlib.sha256((out/'ReviewedQuizLocalizations.candidate.json').read_bytes()).hexdigest())
