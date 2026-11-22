import hashlib,json,pathlib,subprocess
p=pathlib.Path(__file__).parent
root=pathlib.Path.home()/'Applications/MedCore.app/Contents/Resources'
chapters=json.loads((root/'EditionContents.json').read_text())['9787524703235']
titles = [
 ['Introduction', '1. Formation and development of Chinese medical theory', '2. Key characteristics of Chinese medical theory', '3. Scope of the Foundations of Chinese Medicine course'],
 ['Philosophical Foundations of Chinese Medicine','Qi Monism','Yin–Yang Theory','Five Elements Theory'],
 ['Major Approaches to Reasoning in Chinese Medicine','Xiang Thinking (Image-Based Reasoning)','Systems Thinking','Bianyi Thinking (Reasoning about Change)'],
 ['Zang–Xiang Theory','Overview','Five Zang Organs','Six Fu Organs','Extraordinary Fu Organs','Relationships among the Zang and Fu Organs'],
 ['Essence, Qi, Blood, Body Fluids, and Spirit','Essence (Jing)','Qi','Blood','Body Fluids (Jin–Ye)','Spirit (Shen)','Relationships among Essence, Qi, Blood, Body Fluids, and Spirit'],
 ['Meridians and Collaterals','Overview','Twelve Regular Meridians','Eight Extraordinary Meridians','Meridian Divergences, Meridian Sinews, Cutaneous Regions, and Collateral Branches','Physiological Functions and Uses of Meridians and Collaterals'],
 ['Body Constitution','Definition and Components of Body Constitution','Physiological Basis and Factors Shaping Body Constitution','Classification of Body Constitutions','Applications of Constitution Theory'],
 ['Etiological Factors','External Causes','Internal Causes','Pathological By-products as Causes of Disease','Other Causes'],
 ['Pathogenesis','Disease Onset','Basic Mechanisms of Disease','Five Endogenous Pathogenic Factors','Disease Progression and Transmission'],
 ['Health Preservation and Principles of Prevention and Treatment','Health Preservation','Preventing Disease Before It Arises','Treatment Principles']
]
assert len(chapters)==len(titles)==10
m={}
for i,(row, labels) in enumerate(zip(chapters,titles)):
 keys=[row['title'],*row['sections']]
 assert len(keys)==len(labels),(i,keys,labels)
 for j,(k,v) in enumerate(zip(keys,labels)):
  v = v if i==0 else (f'Chapter {i} · ' if j==0 else f'Section {j} · ')+v
  assert k not in m or m[k]==v
  m[k]=v
assert len(m)==49
basefile=root/'en.lproj/TextbookCatalog.strings'
before=json.loads((p/'base-en.json').read_text())
known_english=json.loads((root/'CatalogEnglish.json').read_text())|json.loads((p/'base-en-ui.json').read_text())
current={k:v for k,v in known_english.items() if k in m}
assert len(current)==5 and all(m[k]==v for k,v in current.items())
assert not m.keys()&before.keys()
target=p/'Resources/en.lproj/TextbookCatalog.strings'
target.parent.mkdir(parents=True,exist_ok=True)
quote=lambda s:json.dumps(s,ensure_ascii=False)
target.write_bytes(basefile.read_bytes()+ ('\n/* Reviewed English directory: ISBN 9787524703235 */\n'+'\n'.join(f'{quote(k)} = {quote(v)};' for k,v in m.items())+'\n').encode())
subprocess.run(['plutil','-lint',str(target)],check=True)
t=json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',str(target)]))
assert t==before|m
def sha(x):return hashlib.sha256(x.read_bytes()).hexdigest()
(p/'catalog.json').write_text(json.dumps(m,ensure_ascii=False,indent=2)+'\n')
(p/'manifest.json').write_text(json.dumps(dict(edition='9787524703235',locale='en',chapters=10,distinctLabels=len(m),resolvedBefore=len(current),resolvedAfter=len(m),newCoverage=len(m)-len(current),unrelatedPreserved=len(before),installedEditionSHA=sha(root/'EditionContents.json'),originalCatalogSHA=sha(basefile),stagedCatalogSHA=sha(target),installed=False),indent=2)+'\n')
