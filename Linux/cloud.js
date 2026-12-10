'use strict';
const cloud = {session:null, db:null, protocol:1, busy:false, release:null};
const bytes = new TextEncoder();
function b64(object) {
  const raw=bytes.encode(JSON.stringify(object));
  let binary='';
  for(let i=0;i<raw.length;i+=8192) binary+=String.fromCharCode(...raw.subarray(i,i+8192));
  return btoa(binary);
}
function unpack(record) {
  return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(record.payload),c=>c.charCodeAt(0))));
}
const idKey = r => r.entity+'|'+r.id;
async function api(name, data={}) {
  const headers={'Content-Type':'application/json'};
  if(cloud.session) headers.Authorization='Bearer '+cloud.session.accessToken;
  const response=await fetch('/api/'+name,{method:'POST',headers,body:JSON.stringify(data)});
  if(!response.ok) throw Error('服务返回 '+response.status+' · '+({'401':'登录信息错误或会话已过期','409':'账号状态或协议已变化','429':'请稍后重试','502':'无法连接账号服务器'}[response.status]||'请求失败'));
  const text=await response.text();
  return text?JSON.parse(text):null;
}
const req = r => new Promise((resolve,reject)=>{r.onsuccess=()=>resolve(r.result);r.onerror=()=>reject(r.error)});
async function openAccount(name) {
  const r=indexedDB.open(name,1);
  r.onupgradeneeded=()=>{r.result.createObjectStore('rows');r.result.createObjectStore('meta')};
  return req(r);
}
async function tx(stores,mode,work) {
  const t=cloud.db.transaction(stores,mode);
  const done=new Promise((resolve,reject)=>{t.oncomplete=resolve;t.onabort=()=>reject(t.error||Error('写入已取消'))});
  try {const result=await work(t);await done;return result}
  catch(e){try{t.abort()}catch{} await done.catch(()=>{});throw e}
}
async function metadata(key){
  return tx(['meta'],'readonly',t=>req(t.objectStore('meta').get(key)));
}
async function allRows(){
  return tx(['rows'],'readonly',t=>req(t.objectStore('rows').getAll()));
}
function makeRecord(entity,id,values,deleted=false){
  return {entity,id,isDeleted:deleted,payload:b64({schemaVersion:1,values}),revision:crypto.randomUUID().toUpperCase(),
    userID:cloud.session.userID,deviceID:cloud.device,clockTrusted:false,modifiedAt:Date.now()/1000-978307200,syncVersion:0};
}
async function stage(records){
  await tx(['rows'],'readwrite',async t=>{
    const store=t.objectStore('rows');
    for(const record of records){
      const key=idKey(record), old=await req(store.get(key))||{};
      record.syncVersion=old.remote?.syncVersion||0;
      store.put({...old,local:record},key);
    }
  });
}
async function mergeRemote(t,remote){
  const key=idKey(remote),store=t.objectStore('rows'),old=await req(store.get(key))||{};
  if(remote.userID!==cloud.session.userID || !Number.isSafeInteger(remote.syncVersion)||remote.syncVersion<1)throw Error('同步记录无效');
  if(old.remote && old.remote.syncVersion>=remote.syncVersion)return;
  old.remote=remote;
  if(old.local?.revision===remote.revision){delete old.local;delete old.conflict}
  else if(old.local){old.conflict=true}
  store.put(old,key);
}
async function synchronize(){
  const base={userID:cloud.session.userID,deviceID:cloud.device,syncProtocol:cloud.protocol};
  let cursor=await metadata('cursor')||'';
  for(;;){
    const page=await api('private-sync/pull',{...base,cursor,limit:80});
    if(!Array.isArray(page.records)||typeof page.cursor!=='string'||page.hasMore&&cursor===page.cursor)throw Error('同步游标无效');
    await tx(['rows','meta'],'readwrite',async t=>{
      for(const r of page.records) await mergeRemote(t,r);
      t.objectStore('meta').put(page.cursor,'cursor');
    });
    cursor=page.cursor;if(!page.hasMore)break;
  }
  const pending=(await allRows()).filter(x=>x.local&&!x.conflict);
  for(const item of pending){
    const record=item.local;
    const result=await api('private-sync/push',{...base,records:[record]});
    await tx(['rows'],'readwrite',async t=>{
      if(result.competingRecords.length){await mergeRemote(t,result.competingRecords[0]);return}
      const ack=result.acknowledgments[0];
      if(ack?.revision!==record.revision||ack.id!==record.id||ack.entity!==record.entity||!(ack.serverVersion>0))throw Error('同步确认不匹配');
      await mergeRemote(t,{...record,syncVersion:ack.serverVersion});
    });
  }
  await hydrate();
}
async function hydrate(){
  const rows=await allRows();
  const next={},privateBank=[];syncedKnowledge=[];syncedPapers=[];
  const conflicts=$('conflicts');conflicts.replaceChildren();
  for(const item of rows){
    const r=item.local||item.remote;
    if(item.conflict){
      const box=element('p','版本冲突 · '+r.entity+' '+r.id+' ');
      for(const [label,keep] of [['保留本机',true],['使用云端',false]])button(box,label,()=>cloudAction(async()=>{
        await tx(['rows'],'readwrite',t=>{
          const resolved={remote:item.remote};
          if(keep)resolved.local={...item.local,syncVersion:item.remote.syncVersion,revision:crypto.randomUUID().toUpperCase()};
          t.objectStore('rows').put(resolved,idKey(r));
        });
        await synchronize();
      }));
      conflicts.append(box);
    }
    if(r.isDeleted)continue;
    if(r.entity==='privateKnowledge'){syncedKnowledge.push(unpack(r).point);continue}
    if(r.entity==='customPaper'){
      const paper=unpack(r);if(paper.kind==='paper'){
        const rules=unpack({payload:paper.rules});syncedPapers.push({name:rules.name,minutes:rules.minutes,id:paper.id,items:paper.items});
      }continue
    }
    if(!['privateQuestion','attempt','annotation','favorite','mistake'].includes(r.entity))continue;
    const v=unpack(r).values;
    if(r.entity==='privateQuestion'){
      const q=JSON.parse(v.payload);q.id=r.id;q.answerIndices=q.answerIndices||[q.answer];privateBank.push(q);continue;
    }
    const s=next[v.question_id] ||= {attempts:[],streak:0};
    if(r.entity==='attempt'){
      const response=v.response?JSON.parse(v.response):null;
      s.attempts.push({id:r.id,at:Number(v.created)*1000,correct:v.correct==='1',choice:Number(v.choice),
        elapsed:Number(v.elapsed)||0,originalResponse:response,picked:response?.selectedIndices??(Number(v.choice)>=0?[Number(v.choice)]:[]),response:response?.text||''});
    }
    if(r.entity==='mistake')s.mistake=true;
    if(r.entity==='favorite')s.favorite=true;
    if(r.entity==='annotation'){s.note=v.note;s.mastered=v.mastered==='1';if(cloud.protocol===1)s.favorite=v.favorite==='1'}
  }
  const archived=await metadata('archives')||{};
  for(const [id,value] of Object.entries(archived))if(value)(next[id]||={attempts:[]}).archived=true;
  for(const s of Object.values(next)){
    s.attempts.sort((a,b)=>a.at-b.at);s.streak=0;
    for(const a of s.attempts)s.streak=a.correct?s.streak+1:0;
  }
  states=next;privateRows=privateBank;refreshTypes();render();showKnowledge();showPapers();
}
async function cloudAction(fn){
  if(cloud.busy)return;
  cloud.busy=true;const section=document.querySelector('main');section.inert=true;
  try{await fn()}catch(e){$('cloud-status').textContent=e.message;$('cloud').open=true}
  finally{section.inert=false;cloud.busy=false}
}
function saveStudy(old,next,id){
  return cloudAction(async()=>{
    const records=[],v={question_id:id};
    const annotation=(next.note||'')!==(old.note||'') || (cloud.protocol===1&&!!next.favorite!==!!old.favorite);
    if(annotation){
      const values={...v,note:next.note||'',mastered:next.mastered?'1':'0'};
      if(cloud.protocol===1)values.favorite=next.favorite?'1':'0';
      records.push(makeRecord('annotation',id,values));
    }
    if(cloud.protocol===2&&!!next.favorite!==!!old.favorite)records.push(makeRecord('favorite',id,{...v,favorite:'1'},!next.favorite));
    if(!!next.mistake!==!!old.mistake)records.push(makeRecord('mistake',id,{...v,updated:String(Date.now()/1000)},!next.mistake));
    if(next.attempts.length>(old.attempts||[]).length){
      const a=next.attempts.at(-1),aid=crypto.randomUUID().toUpperCase();
      records.push(makeRecord('attempt',aid,{...v,id:aid,choice:String(a.picked?.[0]??-1),correct:a.correct?'1':'0',
        created:String(a.at/1000),elapsed:'0',response:JSON.stringify({selectedIndices:a.picked||[],text:a.response||'',grading:a.picked?'automatic_exact_set':'self_review'})}));
    }
    if(next.archived!==old.archived)await tx(['meta'],'readwrite',async t=>{
      const s=t.objectStore('meta'),a=await req(s.get('archives'))||{};a[id]=!!next.archived;s.put(a,'archives');
    });
    await stage(records);await hydrate();
    $('cloud-status').textContent='已保存在本机。点击同步可上传并接收其他设备的更改。';
  });
}
async function digest(text){
  return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes.encode(text))),x=>x.toString(16).padStart(2,'0')).join('');
}
async function importCloud(rows){
  const records=[];
  for(const q of rows){
    const book='私人 · '+q.textbook.replace(/^私人 · /,'');
    const normalized=s=>s.normalize('NFKC').trim();
    const parts=[q.kind,normalized(q.prompt),...q.options.map(normalized).sort()];
    const stem=await digest(parts.map(x=>bytes.encode(x).length+':'+x).join(''));
    const id='private:'+await digest(book)+':'+stem;
    if(records.some(r=>r.id===id)||privateRows.some(r=>r.id===id))continue;
    const {id:ignored,...fields}=q;
    fields.textbook=book;
    records.push(makeRecord('privateQuestion',id,{textbook:book,prompt:q.prompt,options:JSON.stringify(q.options),
      answer:String(fields.answer),explanation:q.explanation,stem_hash:stem,payload:JSON.stringify(fields)}));
  }
  await stage(records);await hydrate();return records.length;
}
async function leave(){
  const session=cloud.session;
  try{if(session)await api('auth/logout')}finally{
    cloud.db?.close();cloud.release?.();Object.assign(cloud,{db:null,session:null,release:null});
    $('credentials').hidden=false;$('connected').hidden=true;$('identity').textContent='';$('conflicts').replaceChildren();
    syncedKnowledge=[];syncedPapers=[];showKnowledge();showPapers();clearExam();resetClassroom();clearReview();$('doc-preview').value='';$('doc-status').textContent='';
    states=read('records',{});privateRows=read('questions',[]);current=null;feedback=null;tab=tabs[0];refreshTypes();render();
  }
}
async function login(method){
  const email=$('mail').value.trim();
  const credentials=method==='password'?{email,password:$('pw').value}:{email,code:$('otp').value};
  const session=await api('auth/email/'+method,credentials);
  $('pw').value='';$('otp').value='';
  await startSession(session,email);
}
async function startSession(session,label){
  clearExam();clearReview();resetClassroom();$('doc-preview').value='';$('doc-status').textContent='';cloud.session=session;
  try {
    const config=await fetch('/configuration').then(r=>r.json());
    const scope=config.endpoint+'|'+session.userID;
    const acquired=await new Promise((resolve,reject)=>navigator.locks.request('medcore:'+scope,{ifAvailable:true},lock=>{
      resolve(!!lock);return lock?new Promise(done=>{cloud.release=done}):undefined;
    }).catch(reject));
    if(!acquired)throw Error('此账号已在另一个窗口打开。');
    const caps=await api('private-sync/capabilities');cloud.protocol=caps.activeProtocol;
    if(![1,2].includes(cloud.protocol))throw Error('同步协议不兼容');
    cloud.db=await openAccount('medcore-sync:'+scope+':'+cloud.protocol);
    cloud.device=await metadata('device')||crypto.randomUUID();
    await tx(['meta'],'readwrite',t=>t.objectStore('meta').put(cloud.device,'device'));
    await api('auth/device',{deviceID:cloud.device,supportedSyncProtocol:2});
    current=null;feedback=null;tab=tabs[0];
    await hydrate();
  } catch(e){await leave();throw e}
  $('credentials').hidden=true;$('connected').hidden=false;$('identity').textContent=label;
  await synchronize();$('cloud-status').textContent='已登录，学习记录已同步。';
}
if(location.protocol==='file:'){
  $('cloud').hidden=true;
}else{
  $('login-password').onclick=()=>cloudAction(()=>login('password'));
  $('login-code').onclick=()=>cloudAction(()=>login('code'));
  $('send-code').onclick=()=>cloudAction(async()=>{await api('auth/email/code/request',{email:$('mail').value.trim()});$('cloud-status').textContent='请查收验证码。'});
  $('sign-out').onclick=()=>cloudAction(async()=>{await leave();$('cloud-status').textContent='已退出账号。'});
  $('sync-now').onclick=()=>cloudAction(async()=>{await synchronize();$('cloud-status').textContent='同步完成。'});
}
if(location.protocol==='http:'){
  const flowKey='medcore.oauth.pending';
  const base64url=b=>btoa(String.fromCharCode(...b)).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
  const random=()=>base64url(crypto.getRandomValues(new Uint8Array(32)));
  const config=()=>fetch('/configuration').then(r=>r.json());
  $('google').onclick=()=>cloudAction(async()=>{
    const verifier=random(),challenge=base64url(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes.encode(verifier))));
    const redirect=location.origin+'/';
    const flow=await api('auth/google/start',{redirectURI:redirect,codeChallenge:challenge});
    const url=new URL(flow.authorizationURL),q=url.searchParams;
    if(url.origin!=='https://accounts.google.com'||url.username||url.password||url.hash||url.pathname!=='/o/oauth2/v2/auth'||
      new Set(q.keys()).size!==[...q.keys()].length||q.get('redirect_uri')!==redirect||q.get('state')!==flow.state||
      flow.state.length<32||q.get('code_challenge')!==challenge||q.get('code_challenge_method')!=='S256'||
      q.get('scope')!=='openid'||q.get('response_type')!=='code'||!/^\d+-[\w-]+\.apps\.googleusercontent\.com$/.test(q.get('client_id')))
      throw Error('Google 授权参数无效');
    sessionStorage.setItem(flowKey,JSON.stringify({method:'google',verifier,flowID:flow.flowID,state:flow.state,time:Date.now(),endpoint:(await config()).endpoint}));
    location.assign(url.href);
  });
  $('apple').onclick=()=>cloudAction(async()=>{
    const {endpoint}=await config();
    if(endpoint!=='https://api.getmedcore.com')throw Error('Apple 登录需要 MedCore 正式服务。');
    const nonce=random(),state=crypto.randomUUID();
    localStorage.setItem(flowKey,JSON.stringify({method:'apple',nonce,state,endpoint,time:Date.now()}));
    const params=new URLSearchParams({client_id:'app.medcore.web',redirect_uri:endpoint+'/v1/auth/apple/web/callback',
      response_type:'code',response_mode:'form_post',nonce:await digest(nonce),state});
    location.assign('https://appleid.apple.com/auth/authorize?'+params);
  });
  if(location.search||location.hash.startsWith('#apple?')) cloudAction(async()=>{
    const apple=location.hash.startsWith('#apple?'),storage=apple?localStorage:sessionStorage;
    const query=new URLSearchParams(apple?location.hash.slice(7):location.search);
    history.replaceState(null,'','/');
    const flow=JSON.parse(storage.getItem(flowKey)||'null');
    if(!flow||flow.time<Date.now()-300000||flow.endpoint!==(await config()).endpoint||
       flow.method!==(apple?'apple':'google')||query.getAll('state').length!==1||flow.state!==query.get('state'))throw Error('登录已过期，请重新开始。');
    storage.removeItem(flowKey);
    const code=query.get('code');
    if(query.has('error')||query.getAll('code').length!==1||!code||code.length>4096)throw Error('授权未完成。');
    const session=apple?await api('auth/apple',{flow:'web',authorizationCode:code,nonce:flow.nonce}):
      await api('auth/google/complete',{flowID:flow.flowID,state:flow.state,code,codeVerifier:flow.verifier});
    $('cloud').open=true;await startSession(session,apple?'Apple 账号':'Google 账号');
  });
  $('reset-request').onclick=()=>cloudAction(async()=>{
    await api('auth/email/password/reset/request',{email:$('mail').value.trim()});$('cloud-status').textContent='请查收重置验证码。';
  });
  $('reset-confirm').onclick=()=>cloudAction(async()=>{
    await api('auth/email/password/reset',{email:$('mail').value.trim(),code:$('otp').value.trim(),password:$('new-password').value});
    $('otp').value='';$('new-password').value='';$('cloud-status').textContent='密码已重置，请重新登录。';
  });
}
