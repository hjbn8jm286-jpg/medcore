// Preserve each account's records separately. Sync credentials and server cursors
// are issued by the service and must never travel in the backup.
function localStudyKeys() {
  const prefix=studyStoragePrefix, exams='exam:'+examScope()+':';
  return Object.keys(localStorage).filter(key=>{
    if(!key.startsWith(prefix))return false;
    const name=key.slice(prefix.length);
    return name.startsWith(exams)||(!cloud.session&&['records','questions','linux-papers','linux-knowledge'].includes(name));
  }).map(key=>key.slice(prefix.length));
}
async function studyBackup() {
  const local=Object.fromEntries(localStudyKeys().map(key=>[key,read(key,null)]));
  const scope=examScope();
  return {format:'MedCore-Linux',version:1,scope,local,rows:cloud.session?await allRows():[],archives:cloud.session?await metadata('archives')||{}:{}};
}
async function restoreStudy(archive) {
  if(archive?.format!=='MedCore-Linux'||archive.version!==1||archive.scope!==examScope())throw Error('请选择当前账号或访客对应的 Linux 备份。');
  const object=x=>x&&typeof x==='object'&&!Array.isArray(x);
  if(!object(archive.local)||!object(archive.archives)||!Array.isArray(archive.rows))throw Error('备份结构无效。');
  const entries=Object.entries(archive.local),examPrefix='exam:'+examScope()+':';
  for(const [key,value] of entries){
    if(key.startsWith(examPrefix)){
      if(!object(value)||!Array.isArray(value.items)||!object(value.answers)||!object(value.marks)||!Number.isFinite(value.deadline))throw Error('考试快照无效');
    }else if(cloud.session||!['questions','records','linux-knowledge','linux-papers'].includes(key)||(key==='records'?!object(value):!Array.isArray(value)))throw Error('本地资料无效');
  }
  if(!cloud.session&&(archive.rows.length||Object.keys(archive.archives).length))throw Error('访客备份含账号资料');
  const existing=cloud.session?await allRows():[],byKey=new Map(existing.map(x=>[idKey(x.local||x.remote),x]));
  const additions=[];
  for(const item of archive.rows){
    if(!object(item)||(!item.remote&&!item.local))throw Error('同步记录缺失');
    for(const r of [item.remote,item.local].filter(Boolean)){
      if(r.userID!==cloud.session.userID||typeof r.id!=='string'||!r.id||typeof r.entity!=='string'||!r.revision||!Number.isSafeInteger(r.syncVersion))throw Error('备份含无效账号记录');
      unpack(r);
    }
    const r=item.local||item.remote,key=idKey(r);
    if(item.remote&&idKey(item.remote)!==key)throw Error('备份记录不匹配');
    const old=byKey.get(key);
    if(old){
      if(!item.local)continue;
      if(old.local?.revision===item.local.revision||old.remote?.revision===item.local.revision)continue;
      if(old.local)throw Error('目标已有待同步的修改，请先同步，再恢复备份。');
      additions.push([key,{...old,local:{...item.local,deviceID:cloud.device},conflict:old.remote.syncVersion!==item.local.syncVersion}]);
    }else additions.push([key,{...item,...(item.local?{local:{...item.local,deviceID:cloud.device}}:{})}]);
  }
  const added=[];
  try{
    for(const [key,value] of entries){
      const storageKey=studyStoragePrefix+key,encoded=JSON.stringify(value),old=localStorage.getItem(storageKey);
      if(old===encoded)continue;
      if(old!==null)throw Error('目标已有不同的本地资料；请在空白浏览器资料中恢复。');
      localStorage.setItem(storageKey,encoded);added.push(storageKey);
    }
    if(cloud.session)await tx(['rows','meta'],'readwrite',async t=>{
      for(const [k,v] of additions)t.objectStore('rows').put(v,k);
      const meta=t.objectStore('meta'),old=await req(meta.get('archives'))||{};
      meta.put({...archive.archives,...old},'archives');
    });
  }catch(e){for(const k of added)localStorage.removeItem(k);throw e}
  clearExam();
  if(cloud.session)await hydrate();
  else{states=read('records',{});privateRows=read('questions',[]);current=null;feedback=null;refreshTypes();render();showKnowledge();showPapers()}
}
$('backup-save').onclick=()=>cloudAction(async()=>exportText('MedCore-Linux-学习备份.json',JSON.stringify(await studyBackup())));
$('backup-open').onchange=e=>cloudAction(async()=>{
  const input=e.target,file=input.files[0];input.value='';if(!file)return;
  if(!confirm('将备份中的学习资料恢复到当前浏览器？'))return;
  await restoreStudy(JSON.parse(await file.text()));$('backup-status').textContent='学习资料已恢复。';
});
