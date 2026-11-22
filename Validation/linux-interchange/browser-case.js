// Run in a new, disposable recovery window. seed is a base64 macOS QA backup.
async function verifyInterchange(seed,documents=[]){
const bytes=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const base64=a=>{let s='';for(let i=0;i<a.length;i+=8192)s+=String.fromCharCode(...a.subarray(i,i+8192));return btoa(s)};
const stage=async(label,fn)=>{try{return await fn()}catch(e){throw Error(label+' · '+(e.stack||e.message||e))}};
if(!recoveryLibrary)throw Error('测试窗口缺少独立资料标识');
const originalGuest=localStorage.getItem('medcore.v1.records');
await stage('备份导入',()=>importNative(bytes(seed)));
if(states['fixture-question'].note!=='Mac 原始备注')throw Error('Mac 备注未显示');
states['fixture-question'].note='Linux 修改备注';save('records',states);
let backup=await stage('备份导出',()=>nativeBytes());
const q={kind:'单选',textbook:'测试教材',prompt:'哪项是测试答案？',options:['甲','乙'],answerIndices:[1],answer:1,explanation:'仅供验收'};
const template=questionTemplate([q],true);
const docx=await stage('DOCX 导出',()=>docxBytes(template));
const docText=await stage('DOCX 读取',()=>documentText(new File([docx],'case.docx')));
if(parseDocument(docText)[0].answer!==1)throw Error('Word 题目不一致');
$('doc-preview').value=docText;await $('doc-import').onclick();
if(privateRows.length!==1)throw Error('文档确认导入未入库');
const paperID='88A4D40A-E85B-45B3-8638-4A120E579105',privateID=privateRows[0].id;
const paper={name:'互导试卷',id:paperID,minutes:10,items:[{reference:privateID,points:3,chapter:''}]};
save('linux-papers',[paper]);
save('exam:guest:'+paperID,{name:paper.name,items:[{q:privateRows[0],points:3}],answers:{0:[1]},marks:{},deadline:Date.now()+60000,submitted:true});
states[privateID]={attempts:[{at:Date.now(),picked:[1],correct:true}],note:'Linux 私人题',favorite:true};save('records',states);
backup=await nativeBytes();
const pdf=await stage('PDF 导出',()=>pdfBytes(template));
const extracted=await stage('PDF 读取',()=>documentText(new File([pdf],'case.pdf')));
if(parseDocument(extracted)[0].prompt!==q.prompt)throw Error('PDF 中文不一致 '+extracted);
for(const {file,count} of documents) {
  if(parseDocument(await documentText(file)).length!==count)throw Error('原卷解析数量不符 '+file.name);
}
const canvas=document.createElement('canvas');canvas.width=950;canvas.height=145;
const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.fillStyle='#111';const face=await new FontFace('MedCoreFixture','url(/vendor/NotoSansCJKsc-Regular.otf)').load();document.fonts.add(face);ctx.font='52px MedCoreFixture';ctx.fillText('MedCore 2026 课堂学习',25,95);
const result=await stage('OCR',()=>imageText(canvas));
if(!result.includes('2026')||!result.replace(/\s/g,'').includes('课堂学习'))throw Error('OCR 内容 '+result);
const scan=await PDFLib.PDFDocument.create(),img=await scan.embedPng(canvas.toDataURL());
scan.addPage([950,145]).drawImage(img,{x:0,y:0,width:950,height:145});
const scanned=await documentText(new File([await scan.save()],'scan.pdf'));
if(!scanned.includes('2026'))throw Error('扫描 PDF 识别失败 '+scanned);
if(localStorage.getItem('medcore.v1.records')!==originalGuest)throw Error('原访客资料被改变');
return {backup:base64(backup),docx:base64(docx),pdf:base64(pdf),ocr:result};

}
