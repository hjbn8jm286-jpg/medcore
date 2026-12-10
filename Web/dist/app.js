'use strict';
const $ = id => document.getElementById(id);
const tabs = ['题库资源','错题本','收藏','私人题库','归档'];
let bank = [], privateRows = [], states = {}, tab = tabs[0], current, limit = 50, feedback = null;
function element(tag, text) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  return node;
}
function button(parent, label, action) {
  const b = element('button', label); b.onclick = action; parent.append(b); return b;
}
const recoveryLibrary=$('mac-open') && location.hash.match(/^#library=([0-9a-f-]{36})$/i)?.[1];
const studyStoragePrefix=recoveryLibrary?'medcore.library.'+recoveryLibrary+'.':'medcore.v1.';
function save(key, value) {
  try { localStorage.setItem(studyStoragePrefix + key, JSON.stringify(value)); return true; }
  catch { $('status').textContent = '浏览器存储不可用或空间已满，本次修改未保存。'; return false; }
}
function read(key, fallback) {
  const raw = localStorage.getItem(studyStoragePrefix + key);
  return raw ? JSON.parse(raw) : fallback;
}
function mutate(update) {
  const next = Object.assign({}, states);
  const old = next[current.id] || {attempts:[],streak:0};
  const record = Object.assign({},old);
  update(record);
  if(typeof cloud !== 'undefined' && cloud.session){saveStudy(old,record,current.id);return;}
  next[current.id] = record;
  if (save('records',next)) { states = next; render(); }
}
function filtered() {
  const query = $('query').value.trim().toLocaleLowerCase();
  return bank.concat(privateRows).filter(q => {
    const r = states[q.id] || {};
    if (tab === '归档' ? !r.archived : r.archived) return false;
    if (tab === '收藏' && !r.favorite || tab === '错题本' && !r.mistake || tab === '私人题库' && !/^private[-:]/.test(q.id)) return false;
    return (!$('type').value || q.kind === $('type').value) && [q.prompt,q.knowledge,q.chapter,q.textbook,q.sourceReference].join(' ').toLocaleLowerCase().includes(query);
  });
}
function recordAttempt(correct, answer) {
  mutate(record => {
    record.attempts = record.attempts.concat([{at:Date.now(), correct, ...answer}]);
    record.streak = correct ? record.streak + 1 : 0;
    if (!correct) record.mistake = true;
    if (record.streak >= 3) record.mistake = false;
  });
}
function shortAnswer(panel,q) {
  const field = element('textarea');
  field.setAttribute('aria-label','我的答案');
  field.placeholder = '写下你的答案';
  panel.append(field);
  if (feedback === null) {
    button(panel,'核对参考答案',() => {
      feedback = {response:field.value, reviewed:false};
      render();
    }).className = 'primary';
    return;
  }
  field.value = feedback.response;
  field.readOnly = true;
  panel.append(element('h3','参考答案'),element('p',q.answerText));
  const points = element('ul');
  for (const point of q.scoringPoints || []) points.append(element('li',point));
  panel.append(element('h3','采分点'),points,element('p',q.explanation));
  if (!feedback.reviewed) {
    for (const [label,correct] of [['答对了',true],['加入错题本',false]]) {
      button(panel,label,() => {
        feedback.reviewed = true;
        recordAttempt(correct,{response:feedback.response});
      });
    }
  }
}
function render() {
  $('heading').textContent = tab;
  for (const b of $('navigation').children) b.setAttribute('aria-pressed',String(b.textContent === tab));
  const rows = filtered(); $('count').textContent = rows.length + ' 道题';
  if (!rows.includes(current)) { current = rows[0]; feedback = null; }
  $('list').replaceChildren(); $('more').hidden = rows.length <= limit;
  rows.slice(0,limit).forEach(q => {
    const b = button($('list'), q.prompt.slice(0,24), () => { current = q; feedback = null; render(); });
    if (q === current) b.className = 'current';
  });
  const panel = $('detail'); panel.replaceChildren();
  if (!current) { panel.append(element('p','当前范围暂无题目')); return; }
  const q = current, r = states[q.id] || {};
  panel.append(element('small',[q.textbook,q.chapter,q.kind].filter(Boolean).join(' / ')),element('h2',q.prompt));
  if (['简答','论述','填空','名词解释','配伍'].includes(q.kind)) {
    for (const [i, text] of q.options.entries()) panel.append(element('p',String.fromCharCode(65+i)+'. '+text));
    shortAnswer(panel,q);
  } else if (!q.answerIndices.length) {
    panel.append(element('p','本题参考答案待核对。'));
  } else {
    const options = q.options.map((option,i) => {
      const label = element('label'), input = element('input');
      input.type = q.answerIndices.length > 1 || q.kind === '多选' ? 'checkbox' : 'radio'; input.name = 'answer';
      input.checked = feedback ? feedback.includes(i) : false; input.disabled = feedback !== null;
      label.append(input,document.createTextNode(String.fromCharCode(65+i)+'. '+option)); panel.append(label); return input;
    });
    if (feedback === null) button(panel,'提交答案',() => {
      const picked = options.flatMap((input,i) => input.checked ? [i] : []);
      if (!picked.length) return;
      const correct = picked.join() === q.answerIndices.join(); feedback = picked;
      recordAttempt(correct,{picked});
    }).className='primary';
    else panel.append(element('p','正确答案 '+q.answerIndices.map(i=>String.fromCharCode(65+i)).join('、')+'　'+q.explanation));
  }
  if (feedback !== null && q.sourceReference) panel.append(element('small',q.sourceReference));
  button(panel,'下一题',()=>{current=rows[(rows.indexOf(q)+1)%rows.length];feedback=null;render();});
  button(panel,r.favorite?'取消收藏':'收藏',()=>mutate(record=>record.favorite=!record.favorite));
  button(panel,r.archived?'恢复题目':'归档',()=>mutate(record=>record.archived=!record.archived));
  const notes=element('details'), summary=element('summary','个人备注'), field=element('textarea');
  field.value=r.note||''; field.setAttribute('aria-label','个人备注'); notes.append(summary,field);
  button(notes,'保存备注',()=>mutate(record=>record.note=field.value)); panel.append(notes);
}
document.addEventListener('keydown', event => {
  if (event.defaultPrevented || event.repeat || event.isComposing || event.metaKey || event.ctrlKey || event.altKey ||
      feedback !== null || !current || !/^[a-z1-9]$/i.test(event.key)) return;
  const target = event.target;
  if (target.isContentEditable || target.closest('textarea,select,[role="textbox"],[contenteditable="true"]') ||
      (target.closest('input') && !target.matches('#detail input[name="answer"]'))) return;
  const index = /^[1-9]$/.test(event.key) ? Number(event.key) - 1 : event.key.toUpperCase().charCodeAt(0) - 65;
  const option = $('detail').querySelectorAll('input[name="answer"]')[index];
  if (!option || option.disabled) return;
  event.preventDefault();
  option.click();
});
function refreshTypes(){
  const kinds=[...new Set(bank.concat(privateRows).map(q=>q.kind))];
  const select=$('type'); const previous=select.value; select.length=1;
  kinds.forEach(k=>select.add(new Option(k,k))); select.value=kinds.includes(previous)?previous:'';
}
function delimitedQuestions(text, separator) {
  const rows=[];
  let row=[],value='',quoted=false,closed=false;
  const endField=()=>{row.push(value);value='';closed=false};
  for(let i=0;i<text.length;i++){
    const c=text[i];
    if(quoted){
      if(c!=='"'){value+=c;continue}
      if(text[i+1]==='"'){value+='"';i++;continue}
      quoted=false;closed=true;continue;
    }
    if(c===separator)endField();
    else if(c==='\n'||c==='\r'){
      endField();rows.push(row);row=[];
      if(c==='\r'&&text[i+1]==='\n')i++;
    }else if(c==='"'&&!value&&!closed)quoted=true;
    else if(closed||c==='"')throw Error('引号格式错误');
    else value+=c;
  }
  if(quoted)throw Error('引号未闭合');
  if(value||row.length||closed){endField();rows.push(row)}
  if(JSON.stringify(rows.shift())!==JSON.stringify(['textbook','prompt','options','answer','explanation']))throw Error('需要 Mac 版五列表头');
  return rows.map(([textbook,prompt,options,answer,explanation,...extra],i)=>{
    if(extra.length||explanation===undefined||!/^\d+$/.test(answer))throw Error('第 '+(i+2)+' 行无效');
    return {textbook,prompt,options:JSON.parse(options),answer:Number(answer),explanation};
  });
}
function importIdentity(q) {
  const norm=x=>x.normalize('NFKC').trim();
  return JSON.stringify([norm(q.textbook.replace(/^私人 · /,'')),q.catalogEditionID||'',q.kind,norm(q.prompt),q.options.map(norm).sort()]);
}
function importRow(row) {
  if (!row || typeof row.prompt !== 'string' || !row.prompt.trim() ||
      !Array.isArray(row.options) || !row.options.every(x=>typeof x==='string')) throw Error('题干或选项无效');
  const kind=row.kind || (row.answerIndices?.length>1?'多选':'单选');
  const objective=['单选','判断','多选'].includes(kind);
  const indices=row.answerIndices ?? (objective?[row.answer]:[]);
  if (!Array.isArray(indices)) throw Error('答案索引无效');
  if (objective) {
    if(row.options.length<2 || row.options.length>26 || row.options.some(x=>!x.trim()) ||
       !indices.length || new Set(indices).size!==indices.length ||
       !indices.every(i=>Number.isInteger(i)&&i>=0&&i<row.options.length) ||
       (kind!=='多选' && indices.length!==1) ||
       (kind==='单选' && row.answer!=null && row.answer!==indices[0])) throw Error('选项或答案序号无效');
  } else if (!['配伍','填空','名词解释','简答','论述'].includes(kind) ||
             typeof row.answerText!=='string' || !row.answerText.trim()) throw Error('题型无效或缺少参考答案');
  if(row.scoringPoints!=null && !(Array.isArray(row.scoringPoints)&&row.scoringPoints.every(x=>typeof x==='string'))) throw Error('采分点无效');
  if(row.difficulty!=null && !(Number.isInteger(row.difficulty)&&row.difficulty>=1&&row.difficulty<=5)) throw Error('难度无效');
  const question={id:'private-'+crypto.randomUUID(),kind,prompt:row.prompt,options:row.options,
    textbook:String(row.textbook||'私人题库'),chapter:String(row.chapter||''),knowledge:String(row.knowledge||''),
    answerIndices:objective?[...indices].sort((a,b)=>a-b):[],answer:row.answer??indices[0]??-1,explanation:String(row.explanation||'')};
  for(const field of ['answerText','scoringPoints','catalogEditionID','sourceReference','difficulty','translations']){
    if(row[field]!=null)question[field]=row[field];
  }
  return question;
}
$('file').onchange=async e=>{
  try {
    const file=e.target.files[0]; if(!file)return;
    if(file.size>10000000)throw Error('文件超过 10 MB');
    const text=await file.text();
    const data=/\.[ct]sv$/i.test(file.name)?delimitedQuestions(text.replace(/^\uFEFF/,''),/\.tsv$/i.test(file.name)?'\t':','):/\.jsonl$/i.test(file.name)?text.split(/\r?\n/).filter(x=>x.trim()).map(x=>JSON.parse(x)):JSON.parse(text);
    const rows=Array.isArray(data)?data:data.questions;
    if(Array.isArray(rows)&&rows.length>10000)throw Error('单次最多导入 10000 题');
    if(!Array.isArray(rows))throw Error('需要题目数组');
    const seen=new Set(privateRows.map(importIdentity)), added=rows.map(importRow).filter(q=>{const k=importIdentity(q);if(seen.has(k))return false;seen.add(k);return true;});
    if(typeof cloud !== 'undefined' && cloud.session){
      await cloudAction(async()=>{const count=await importCloud(added);tab='私人题库';render();$('status').textContent='已导入 '+count+' 题';});return;
    }
    const next=privateRows.concat(added); if(!save('questions',next))return;
    privateRows=next;tab='私人题库';refreshTypes();render();$('status').textContent='已导入 '+added.length+' 题';
  }catch(error){$('status').textContent='导入失败 · '+error.message;}finally{e.target.value='';}
};
$('import').onclick=()=>$('file').click();
$('export').onclick=()=>{const url=URL.createObjectURL(new Blob([JSON.stringify(privateRows)],{type:'application/json'}));const a=element('a');a.href=url;a.download='MedCore-private.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),10000);};
$('print').onclick=()=>window.print();
$('query').oninput=$('type').onchange=()=>{limit=50;render();}; $('more').onclick=()=>{limit+=50;render();};
tabs.forEach(name=>button($('navigation'),name,()=>{tab=name;limit=50;feedback=null;render();}));
async function loadBank() {
  const embedded = document.getElementById('bundled-bank');
  if (embedded) return JSON.parse(embedded.textContent);
  const response = await fetch('bank.json');
  if (!response.ok) throw Error('公共题库加载失败');
  return response.json();
}
(async () => {
  try {
    privateRows = read('questions', []);
    states = read('records', {});
    bank = await loadBank();
    refreshTypes();
    render();
  } catch (error) { $('status').textContent = error.message; }
})();
