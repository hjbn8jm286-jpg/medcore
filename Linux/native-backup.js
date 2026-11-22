'use strict';
async function openNative(bytes){
  await loadLibrary('sql-wasm.js');
  const SQL=await initSqlJs({locateFile:n=>'/vendor/'+n});
  const db=new SQL.Database(bytes);
  try{
    db.run('PRAGMA trusted_schema=OFF');
    if(db.exec('PRAGMA application_id')[0].values[0][0]!==1296256850||
       db.exec('PRAGMA user_version')[0].values[0][0]!==12||
       db.exec('PRAGMA quick_check')[0].values[0][0]!=='ok')throw Error('需要完整的 Mac 第 12 版私人 SQLite 备份。');
    if(db.exec("SELECT name FROM sqlite_master WHERE type IN ('trigger','view') OR upper(sql) LIKE 'CREATE VIRTUAL TABLE%'").length)throw Error('备份包含非标准数据库对象。');
    return db;
  }catch(e){db.close();throw e}
}
function dbRows(db,sql,args=[]){
  const s=db.prepare(sql),rows=[];try{s.bind(args);while(s.step())rows.push(s.getAsObject());return rows}finally{s.free()}
}
async function guestBase(mode,data){
  const db=await openAccount('medcore-native-backup-v1');
  try{return await new Promise((resolve,reject)=>{
    const tx=db.transaction('meta',mode),store=tx.objectStore('meta');
    const key=recoveryLibrary?'original:'+recoveryLibrary:'original';
    const op=mode==='readonly'?store.get(key):store.put(data,key);
    tx.oncomplete=()=>resolve(op.result);tx.onabort=()=>reject(tx.error);
  })}finally{db.close()}
}
async function importNative(bytes){
  if(cloud.session)throw Error('请退出云账号，在访客资料中恢复 Mac 备份。');
  if(localStudyKeys().length||await guestBase('readonly'))throw Error('请用空白浏览器资料恢复，当前学习资料已保留。');
  const db=await openNative(bytes),questions=[],records=Object.create(null),ids=new Map(),knowledge=[];
  const state=key=>records[ids.get(key)||key]??={attempts:[],streak:0};
  try{
    for(const row of dbRows(db,'SELECT * FROM private_questions')){
      const hash=await digest(row.textbook),id='private:'+hash+':'+row.stem_hash;
      ids.set(hash+':'+row.id,id);
      const payload=JSON.parse(row.payload||'{}');
      questions.push({...payload,id,textbook:row.textbook,prompt:row.prompt,options:JSON.parse(row.options),answer:row.answer,
        answerIndices:payload.answerIndices??(row.answer<0?[]:[row.answer]),explanation:row.explanation,kind:payload.kind||'单选'});
    }
    for(const r of dbRows(db,'SELECT * FROM attempts ORDER BY created,id')){
      const s=state(r.question_id),v=JSON.parse(r.response||'{}');
      s.attempts.push({id:r.id,at:r.created*1000,correct:!!r.correct,picked:v?.selectedIndices??(r.choice>=0?[r.choice]:[]),response:v?.text||''});
      s.streak=r.correct?s.streak+1:0;
    }
    for(const r of dbRows(db,'SELECT * FROM annotations'))Object.assign(state(r.question_id),{note:r.note,mastered:!!r.mastered,favorite:!!r.favorite});
    for(const r of dbRows(db,'SELECT * FROM mistakes'))state(r.question_id).mistake=true;
    for(const r of dbRows(db,'SELECT reference FROM question_archive'))state(r.reference).archived=true;
    for(const r of dbRows(db,'SELECT * FROM private_knowledge WHERE deleted=0'))knowledge.push({id:r.id,title:r.title,body:r.body,textbook:r.textbook,chapter:r.chapter,origin:r.origin,questionReferences:JSON.parse(r.question_refs).map(k=>ids.get(k)||k),catalogEditionID:r.edition_id});
    const papers=[],snapshots=new Map(),examLocal={};
    for(const r of dbRows(db,"SELECT payload FROM personal_exam_archive WHERE path LIKE 'papers/%'")){
      const p=JSON.parse(new TextDecoder().decode(r.payload));const items=[];
      for(const item of p.items){const q=item.question,key=(q.packageNamespace??await digest(q.textbook))+':'+q.localID;
        items.push({reference:ids.get(key)||key,points:item.points,chapter:item.catalogChapter||q.chapter})}
      papers.push({id:p.id,name:p.rules.name,minutes:p.rules.minutes,items});
      snapshots.set(p.id,{p,items});
    }
    for(const r of dbRows(db,"SELECT payload FROM personal_exam_archive WHERE path LIKE 'attempts/%'")){
      const a=JSON.parse(new TextDecoder().decode(r.payload)),paper=snapshots.get(a.paperID);
      if(!paper)throw Error('考试历史缺少试卷。');
      const key='exam:guest:'+a.paperID,previous=examLocal[key];
      if(previous&&previous.nativeAttempt.started>a.started)continue;
      const answers={},marks={};
      const items=paper.p.items.map(({question:q,points},i)=>{
        const ref=paper.items[i].reference,raw=q.packageNamespace?q.packageNamespace+':'+q.localID:[...ids].find(([,v])=>v===ref)?.[0];
        const answer=a.responses[raw||ref];if(answer){
          answers[i]=['单选','判断','多选'].includes(q.kind)?answer.selected:answer.text;
          if(answer.mark!=null)marks[i]=answer.mark;
        }
        return {q:{...q,id:ref,answerIndices:q.answerIndices??(q.answer>=0?[q.answer]:[])},points};
      });
      examLocal[key]={nativeAttempt:a,name:paper.p.rules.name,items,answers,marks,deadline:(a.deadline+978307200)*1000,submitted:a.submitted};
    }
    const local={...examLocal,questions,records,'linux-knowledge':knowledge,'linux-papers':papers};
    await guestBase('readwrite',bytes);
    try{await restoreStudy({format:'MedCore-Linux',version:1,scope:'guest',local,rows:[],archives:{}})}
    catch(e){await guestBase('readwrite',null);throw e}
  }finally{db.close()}
}
async function nativeBytes(){
  const source=cloud.session?null:await guestBase('readonly');
  const db=await openNative(source||new Uint8Array(await (await fetch('/vendor/private-v12.sqlite')).arrayBuffer()));
  const ids=new Map();
  try{
    db.run('BEGIN');
    for(const q of privateRows){
      const book='私人 · '+q.textbook.replace(/^私人 · /,''),norm=x=>x.normalize('NFKC').trim();
      const parts=[q.kind,norm(q.prompt),...q.options.map(norm).sort()];
      const stem=await digest(parts.map(x=>new TextEncoder().encode(x).length+':'+x).join(''));
      db.run('INSERT OR IGNORE INTO private_textbooks(id,title) VALUES(?,?)',[book,book]);
      db.run('INSERT OR IGNORE INTO private_questions(textbook,prompt,options,answer,explanation,stem_hash,payload) VALUES(?,?,?,?,?,?,?)',[book,q.prompt,JSON.stringify(q.options),q.answer??q.answerIndices[0]??-1,q.explanation,stem,JSON.stringify({...q,textbook:book})]);
      const row=dbRows(db,'SELECT id FROM private_questions WHERE textbook=? AND stem_hash=?',[book,stem])[0];
      ids.set(q.id,await digest(book)+':'+row.id);
    }
    const resolve=k=>ids.get(k)||k;
    for(const [key,s] of Object.entries(states)){
      const id=resolve(key);
      db.run('INSERT OR REPLACE INTO annotations(question_id,note,favorite,mastered) VALUES(?,?,?,?)',[id,s.note||'',Number(!!s.favorite),Number(!!s.mastered)]);
      if(s.mistake)db.run('INSERT OR IGNORE INTO mistakes VALUES(?,?)',[id,Date.now()/1000]);
      else db.run('DELETE FROM mistakes WHERE question_id=?',[id]);
      if(s.archived)db.run('INSERT OR IGNORE INTO question_archive VALUES(?,?)',[id,(privateRows.find(q=>q.id===key)||bank.find(q=>q.id===key))?.prompt||'']);
      else db.run('DELETE FROM question_archive WHERE reference=?',[id]);
      for(const a of s.attempts||[])db.run('INSERT OR IGNORE INTO attempts(id,question_id,choice,correct,created,elapsed,response) VALUES(?,?,?,?,?,?,?)',[
        a.id||crypto.randomUUID().toUpperCase(),id,a.choice??a.picked?.[0]??-1,Number(!!a.correct),a.at/1000,a.elapsed||0,JSON.stringify(a.originalResponse||{selectedIndices:a.picked||[],text:a.response||'',grading:a.response?'self_review':'automatic_exact_set'})]);
    }
    const points=cloud.session?syncedKnowledge:read('linux-knowledge',[]);
    for(const k of points)db.run('INSERT OR IGNORE INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) VALUES(?,?,?,?,?,?,?,?,0,1,?)',[
      k.id,k.title,k.body,k.textbook||'',k.chapter||'',JSON.stringify((k.questionReferences||[]).map(resolve)),k.origin||'manual',Date.now()/1000,k.catalogEditionID||null]);
    const papers=cloud.session?syncedPapers:read('linux-papers',[]),questions=new Map(bank.concat(privateRows).map(q=>[q.id,q]));
    for(const p of papers){
      const path='papers/'+p.id+'.json';
      const saved=dbRows(db,'SELECT payload FROM personal_exam_archive WHERE path=?',[path])[0];
      const session=read('exam:'+examScope()+':'+p.id,null);
      if(saved&&!session)continue;
      const items=saved?JSON.parse(new TextDecoder().decode(saved.payload)).items:p.items.map((item,i)=>{
        const q=questions.get(item.reference)||session?.items[i]?.q;if(!q)throw Error('试卷缺少原题，无法导出 '+p.name);
        const key=resolve(q.id),split=key.lastIndexOf(':');
        if(split<1||!/^\d+$/.test(key.slice(split+1)))throw Error('题目引用无效');
        return {points:item.points,catalogChapter:item.chapter,question:{developmentOnly:false,medicallyReviewed:false,chapter:'',knowledge:'',difficulty:1,...q,
          textbook:ids.has(q.id)?'私人 · '+q.textbook.replace(/^私人 · /,''):q.textbook,packageNamespace:key.slice(0,split),localID:Number(key.slice(split+1)),answer:q.answer??q.answerIndices[0]??-1}};
      });
      const rules={id:p.id,name:p.name,minutes:p.minutes||30,strict:true,edition:'',book:'',chapters:[],section:'',mistakes:false,diversity:true,preferFresh:false,counts:{},points:{}};
      if(!saved)db.run('INSERT INTO personal_exam_archive VALUES(?,?)',[path,new TextEncoder().encode(JSON.stringify({id:p.id,rules,items}))]);
      if(session){
        const deadline=session.deadline/1000-978307200;
        const a=session.nativeAttempt||{id:crypto.randomUUID().toUpperCase(),paperID:p.id,started:deadline-(p.minutes||30)*60,
          events:items.map(()=>crypto.randomUUID().toUpperCase()),departures:0,recorded:false,cursor:0,revision:0};
        const responses={};
        for(const [i,item] of items.entries()){
          const q=item.question,ref=(q.packageNamespace||await digest(q.textbook))+':'+q.localID,value=session.answers[i];
          if(value===undefined&&session.marks[i]===undefined)continue;
          responses[ref]={selected:Array.isArray(value)?value:[],text:typeof value==='string'?value:'',mark:session.marks[i]??null};
        }
        const attempt={...a,deadline,submitted:session.submitted,responses};
        db.run('INSERT OR REPLACE INTO personal_exam_archive VALUES(?,?)',['attempts/'+a.id+'.json',new TextEncoder().encode(JSON.stringify(attempt))]);
      }
    }
    db.run('COMMIT');return db.export();
  }finally{db.close()}
}
$('mac-save').onclick=()=>cloudAction(async()=>downloadBlob('MedCore-私人备份.sqlite',new Blob([await nativeBytes()])));
$('mac-open').onchange=e=>cloudAction(async()=>{
  const file=e.target.files[0];e.target.value='';if(!file)return;
  if(file.size>256*1024*1024)throw Error('此版本支持最大 256 MB 的备份。');
  if(confirm('将 Mac 私人备份恢复到当前空白访客资料？')){
    await importNative(new Uint8Array(await file.arrayBuffer()));$('backup-status').textContent='Mac 私人备份已恢复。';
  }
});

$('new-recovery').onclick=()=>window.open('/#library='+crypto.randomUUID(),'_blank','noopener');
if(recoveryLibrary)$('cloud').hidden=true;
