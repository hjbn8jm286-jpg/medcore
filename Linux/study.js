'use strict';
const knowledge=JSON.parse($('knowledge-data').textContent);
let syncedKnowledge=[],syncedPapers=[];
const resources=$('linux-resources');
const finder=element('input');finder.type='search';finder.placeholder='查找知识点';resources.append(finder);
const results=element('div');resources.append(results);
function showKnowledge(){
  const query=finder.value.trim().toLocaleLowerCase();
  const list=[...knowledge,...(cloud.session?syncedKnowledge:read('linux-knowledge',[]))].filter(k=>[k.title,k.body,k.chapter].join(' ').toLocaleLowerCase().includes(query));
  results.replaceChildren(element('p',list.length+' 个知识点'));
  for(const k of list.slice(0,80)){
    const d=element('details');d.append(element('summary',k.title),element('small',[k.textbook,k.chapter].join(' / ')),element('p',k.body));results.append(d);
  }
}
finder.oninput=showKnowledge;showKnowledge();
const readers=JSON.parse($('reader-index').textContent);
for(const book of readers){
  const d=element('details');d.append(element('summary',book.title));
  const link=element('a','打开教材原文');link.href=book.text;link.target='_blank';d.append(link);
  const select=element('select');select.add(new Option('选择教材插图',''));
  for(const f of book.figures)select.add(new Option('第 '+f.page+' 页 · '+f.caption,f.file));
  const img=element('img');img.hidden=true;img.width=400;
  select.onchange=()=>{img.hidden=!select.value;if(select.value){img.src=select.value;img.alt=select.selectedOptions[0].text}};
  d.append(select,img);$('reader').append(d);
}
const shelf=$('paper-shelf');
function showPapers(){
  shelf.replaceChildren();
  const papers=cloud.session?syncedPapers:read('linux-papers',[]);
  for(const p of papers)button(shelf,p.name,()=>openPaper(p));
}
function openPaper(p){
  clearExam();
  const panel=$('paper-preview');panel.replaceChildren(element('h3',p.name));
  button(panel,'开始考试 / 继续作答',()=>cloudAction(()=>startExam(p)));
  for (const [label,teacher] of [['导出学生卷',false],['导出含答案试卷',true]]) {
    button(panel,label,()=>cloudAction(()=>exportText(p.name+'.txt',paperText(p,teacher))));
  }
  for(const format of ['docx','pdf'])for(const teacher of [false,true]){
    const label=(teacher?'教师卷 ':'学生卷 ')+format.toUpperCase();
    button(panel,label,()=>cloudAction(()=>exportDocument(format,p.name+'-'+label,teacher?questionTemplate(p.items.map(i=>{const q=questions.get(i.reference);if(!q)throw Error('缺少试卷原题');return q}),true):paperText(p,false))));
  }
  const questions=new Map(bank.concat(privateRows).map(q=>[q.id,q]));
  for(const [n,item] of p.items.entries()){
    const q=questions.get(item.reference);
    if(!q){panel.append(element('p',(n+1)+'. 需安装该题所属题库'));continue}
    panel.append(element('p',(n+1)+'. '+q.prompt));
    q.options.forEach((o,i)=>panel.append(element('div',String.fromCharCode(65+i)+'. '+o)));
    const a=element('details');a.append(element('summary','参考答案与解析'),element('p',q.answerText||q.answerIndices.map(i=>String.fromCharCode(65+i)).join('、')),element('p',q.explanation));panel.append(a);
  }
}
$('generate').onclick=()=>cloudAction(async()=>{
  const pool=filtered().filter(q=>!q.id.startsWith('private-')||!cloud.session);
  const n=Number($('paper-size').value);
  if(!Number.isInteger(n)||n<1||n>pool.length){$('paper-preview').textContent='请输入 1 至 '+pool.length+' 之间的题数。';return}
  const items=[],counts={};
  for(let i=0;i<n;i++){
    const j=i+Math.floor(Math.random()*(pool.length-i));[pool[i],pool[j]]=[pool[j],pool[i]];
    items.push({reference:pool[i].id,points:1,chapter:pool[i].chapter});counts[pool[i].kind]=(counts[pool[i].kind]||0)+1;
  }
  const id=crypto.randomUUID().toUpperCase(),name=$('paper-name').value.trim()||'练习卷 '+new Date().toLocaleDateString();
  const minutes=Number($('paper-minutes').value);
  if(!Number.isInteger(minutes)||minutes<1||minutes>1440)throw Error('考试时长为 1 至 1440 分钟。');
  const p={name,id,items,minutes};
  if(cloud.session){
    const rules={id,name,minutes,strict:true,edition:'',book:'',chapters:[],section:'',mistakes:false,diversity:true,preferFresh:false,counts,points:{}};
    const r=makeRecord('customPaper','paper:'+id,{});r.payload=b64({schemaVersion:1,kind:'paper',id,rules:b64(rules),items});await stage([r]);await hydrate();
  }else{if(!save('linux-papers',read('linux-papers',[]).concat(p)))return;showPapers()}
  openPaper(p);
});
showPapers();
const editor=element('details');editor.append(element('summary','新增私人知识点'));
const titleInput=element('input'),bodyInput=element('textarea');
titleInput.placeholder='标题';bodyInput.placeholder='内容';editor.append(titleInput,bodyInput);
button(editor,'保存知识点',()=>cloudAction(async()=>{
  const title=titleInput.value.trim(),body=bodyInput.value.trim();
  if(!title||!body||title.length>500||body.length>100000)throw Error('请填写有效的知识点标题和内容。');
  const id=crypto.randomUUID().toUpperCase();
  const point={id,title,body,textbook:current?.textbook||'',chapter:current?.chapter||'',questionReferences:[],origin:'manual',isPublic:false};
  if(cloud.session){
    const r=makeRecord('privateKnowledge',id,{});r.payload=b64({schemaVersion:1,point});await stage([r]);await hydrate();
  }else if(!save('linux-knowledge',read('linux-knowledge',[]).concat(point)))return;
  titleInput.value='';bodyInput.value='';showKnowledge();
}));
resources.prepend(editor);
