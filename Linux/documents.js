'use strict';
function downloadBlob(name,blob){
  const url=URL.createObjectURL(blob),a=element('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),10000);
}
const loadedScripts=new Map();
function loadLibrary(name){
  if(!loadedScripts.has(name))loadedScripts.set(name,new Promise((ok,fail)=>{
    const script=element('script');script.src='/vendor/'+name;
    script.onload=ok;script.onerror=()=>{loadedScripts.delete(name);fail(Error('组件加载失败 '+name))};document.head.append(script);
  }));
  return loadedScripts.get(name);
}
async function imageText(image){
  await loadLibrary('tesseract.min.js');
  const worker=await Tesseract.createWorker('chi_sim+eng',1,{workerPath:'/vendor/worker.min.js',
    corePath:location.origin+'/vendor/tesseract-core-lstm.wasm.js',langPath:location.origin+'/vendor',workerBlobURL:false});
  try{return (await worker.recognize(image)).data.text.trim()}finally{await worker.terminate()}
}
$('classroom-ocr').onclick=classroomAction(async()=>{
  const button=$('classroom-ocr'),stamp=cameraRequest;button.disabled=true;
  try{
    const blob=await classroomBlob();$('classroom-status').textContent='正在本机识别中英文…';
    const text=await imageText(blob);
    if(stamp!==cameraRequest)return;
    $('ocr-text').value=text;$('classroom-status').textContent=text?'识别完成，可校对或复制。':'未识别出文字。';
  }finally{button.disabled=false}
});
$('ocr-copy').onclick=classroomAction(()=>navigator.clipboard.writeText($('ocr-text').value));
function questionTemplate(rows,teacher){
  return rows.map(q=>[
    '教材：'+q.textbook,'题型：'+q.kind,'章节：'+(q.chapter||''),'知识点：'+(q.knowledge||''),'难度：'+(q.difficulty||1),
    '题干：'+q.prompt,...q.options.map(o=>'选项：'+o),
    ...(teacher?['答案：'+(q.answerText||q.answerIndices.map(i=>i+1).join(',')),'解析：'+q.explanation]:[]),'---'
  ].join('\n')).join('\n');
}
function parseDocument(text){
  if(!/^\s*教材\s*[:：]/m.test(text))return numberedQuestions(text);
  const rows=[];
  for(const block of text.trim().split(/^\s*---\s*$/m).filter(x=>x.trim())){
    const q={options:[],kind:'单选',explanation:'',answer:-1},names={教材:'textbook',题型:'kind',章节:'chapter',知识点:'knowledge',难度:'difficulty',题干:'prompt',选项:'option',答案:'key',解析:'explanation'};
    let last='';
    for(const line of block.trim().split(/\r?\n/)){
      const match=line.trim().match(/^(教材|题型|章节|知识点|难度|题干|选项|答案|解析)\s*[:：](.*)$/);
      if(match){
        last=names[match[1]];if(last==='option')q.options.push(match[2].trim());else q[last]=match[2].trim();
      }else if(line.trim()){
        if(!last)throw Error('请将识别稿校正为教材、题干、选项、答案等分行的模板。');
        if(last==='option')q.options[q.options.length-1]+='\n'+line;else q[last]+='\n'+line;
      }
    }
    if(!q.key)throw Error('第 '+(rows.length+1)+' 题缺少参考答案。');
    if(['单选','判断','多选'].includes(q.kind)){
      q.answerIndices=q.key.split(/[,，、]/).map(x=>/^\d+$/.test(x.trim())?Number(x)-1:NaN);q.answer=q.answerIndices[0];
    }else q.answerText=q.key;
    q.difficulty=Number(q.difficulty||1);rows.push(importRow(q));
  }
  if(!rows.length)throw Error('文档没有可导入的题目。');
  return rows;
}
async function docxBytes(text){
  await loadLibrary('jszip.min.js');
  const zip=new JSZip(),xml=s=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
  zip.file('[Content_Types].xml','<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>');
  zip.file('_rels/.rels','<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>');
  zip.file('word/document.xml','<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'+text.split('\n').map(l=>'<w:p><w:r><w:t xml:space="preserve">'+xml(l)+'</w:t></w:r></w:p>').join('')+'<w:sectPr/></w:body></w:document>');
  return zip.generateAsync({type:'uint8array',compression:'DEFLATE'});
}
async function pdfBytes(text){
  await Promise.all([loadLibrary('pdf-lib.min.js'),loadLibrary('fontkit.min.js')]);
  const pdf=await PDFLib.PDFDocument.create();pdf.registerFontkit(fontkit);
  const res=await fetch('/vendor/NotoSansCJKsc-Regular.otf');if(!res.ok)throw Error('未找到中文字体');
  const font=await pdf.embedFont(await res.arrayBuffer(),{subset:true});
  let page,y;const newline=()=>{if(!page||y<52){page=pdf.addPage([595,842]);y=792}};
  for(const original of text.split('\n')){
    let line='',width=0;
    const write=()=>{newline();if(line)page.drawText(line,{x:42,y,font,size:11});y-=17;line='';width=0};
    for(const c of original.replaceAll('\t','    ')){const w=font.widthOfTextAtSize(c,11);if(width+w>511)write();line+=c;width+=w}
    write();
  }
  return pdf.save();
}
async function documentText(file){
  if(file.size>64*1024*1024)throw Error('单个文件请控制在 64 MB 以内。');
  const data=new Uint8Array(await file.arrayBuffer());
  if(file.name.toLowerCase().endsWith('.doc'))return legacyWord(data);
  if(file.name.toLowerCase().endsWith('.docx')){
    await loadLibrary('jszip.min.js');const zip=await JSZip.loadAsync(data),part=zip.file('word/document.xml');
    if(!part||part._data.uncompressedSize>32000000)throw Error('Word 正文缺失或过大。');
    const doc=new DOMParser().parseFromString(await part.async('string'),'application/xml');
    if(doc.querySelector('parsererror'))throw Error('Word XML 无法读取。');
    const ns='http://schemas.openxmlformats.org/wordprocessingml/2006/main';
    return Array.from(doc.getElementsByTagNameNS(ns,'p'),p=>Array.from(p.getElementsByTagNameNS(ns,'t'),n=>n.textContent).join('')).join('\n');
  }
  const pdfjs=await import('/vendor/pdf.min.mjs');pdfjs.GlobalWorkerOptions.workerSrc='/vendor/pdf.worker.min.mjs';
  const pdf=await pdfjs.getDocument({data,isEvalSupported:false,useSystemFonts:true}).promise;
  const pages=[];
  try{
    for(let n=1;n<=pdf.numPages;n++){
      $('doc-status').textContent='读取第 '+n+' / '+pdf.numPages+' 页';
      const page=await pdf.getPage(n),content=await page.getTextContent();
      let text='',lastY=null;
      for(const item of content.items){if(typeof item.str!=='string')continue;
        const y=item.transform[5];if(lastY!==null&&Math.abs(y-lastY)>2&&!text.endsWith('\n'))text+='\n';
        text+=item.str+(item.hasEOL?'\n':'');lastY=y}
      if(!text.trim()){
        const base=page.getViewport({scale:1}),view=page.getViewport({scale:Math.min(2,2400/Math.max(base.width,base.height))});
        const canvas=element('canvas');canvas.width=Math.ceil(view.width);canvas.height=Math.ceil(view.height);
        await page.render({canvasContext:canvas.getContext('2d'),viewport:view}).promise;text=await imageText(canvas);
      }
      pages.push(text);page.cleanup();
    }
  }finally{await pdf.destroy()}
  return pages.join('\n');
}
async function exportDocument(format,name,text){
  const data=format==='docx'?await docxBytes(text):await pdfBytes(text);
  downloadBlob(name+'.'+format,new Blob([data],{type:format==='pdf'?'application/pdf':'application/vnd.openxmlformats-officedocument.wordprocessingml.document'}));
}
$('doc-file').onchange=e=>cloudAction(async()=>{
  const file=e.target.files[0];e.target.value='';if(!file)return;
  $('doc-preview').value='';$('doc-preview').value=await documentText(file);$('doc-status').textContent='请校对正文，再确认导入。';
});
$('doc-import').onclick=()=>cloudAction(async()=>{
  const seen=new Set(privateRows.map(importIdentity)),rows=parseDocument($('doc-preview').value).filter(q=>{
    const key=importIdentity(q);if(seen.has(key))return false;seen.add(key);return true});
  let count=rows.length;
  if(cloud.session)count=await importCloud(rows);
  else{const next=privateRows.concat(rows);if(!save('questions',next))return;privateRows=next;refreshTypes()}
  tab='私人题库';render();$('doc-status').textContent='已导入 '+count+' 题';
});
for(const format of ['docx','pdf'])$('doc-'+format).onclick=()=>cloudAction(()=>{
  if(!current)throw Error('请先选择题目');return exportDocument(format,'MedCore 题目',questionTemplate([current],true));
});
