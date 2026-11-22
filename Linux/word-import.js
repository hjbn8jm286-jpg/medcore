'use strict';
async function legacyWord(data){
  await loadLibrary('cfb.min.js');
  const doc=CFB.read(data,{type:'array'}),stream=name=>{const content=CFB.find(doc,name)?.content;return content?Uint8Array.from(content):null};
  const word=stream('WordDocument');if(!word)throw Error('未找到 Word 正文。');
  if(/^\s*<(?:!doctype html|html)/i.test(new TextDecoder().decode(word.subarray(0,80)))){
    const text=new TextDecoder().decode(word).replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'')
      .replace(/<\/(?:p|div|tr|li|h[1-6])>|<br\s*\/?>/gi,'\n').replace(/<[^>]+>/g,'');
    return text.replace(/&(nbsp|lt|gt|quot|amp|#39);/g,(_,s)=>({nbsp:' ',lt:'<',gt:'>',quot:'"',amp:'&','#39':"'"}[s]));
  }
  const view=b=>new DataView(b.buffer,b.byteOffset,b.byteLength),wv=view(word);
  if(wv.getUint16(0,true)!==0xa5ec || (wv.getUint16(10,true)&0x100))throw Error('此 DOC 版本或加密方式无法读取，请转存 DOCX。');
  const tab=stream((wv.getUint16(10,true)&0x200)?'1Table':'0Table');if(!tab)throw Error('DOC 缺少文本索引。');
  const tv=view(tab),total=wv.getUint32(0x4c,true);let pos=wv.getUint32(0x1a2,true);
  while(tab[pos]===1)pos+=3+tv.getUint16(pos+1,true);
  if(tab[pos]!==2)throw Error('DOC 文本索引无效。');
  const length=tv.getUint32(pos+1,true),count=(length-4)/12;pos+=5;
  if(!Number.isInteger(count)||count<1||length>tab.length-pos)throw Error('DOC 文本索引超出范围。');
  const lines=[];
  for(let i=0;i<count;i++){
    const cp=tv.getUint32(pos+i*4,true);if(cp>=total)break;
    const chars=Math.min(total,tv.getUint32(pos+4+i*4,true))-cp;
    const packed=tv.getUint32(pos+(count+1)*4+i*8+2,true),compressed=!!(packed&0x40000000);
    const start=(packed&0x3fffffff)/(compressed?2:1),end=start+chars*(compressed?1:2);
    if(chars<0||end>word.length)throw Error('DOC 正文不完整。');
    lines.push(new TextDecoder(compressed?'windows-1252':'utf-16le').decode(word.subarray(start,end)));
  }
  return lines.join('').replace(/[\r\v\x07]/g,'\n').replace(/[\x00-\x08\x0e-\x1f]/g,'');
}
function numberedQuestions(text){
  const lines=text.split(/\r?\n/).map(l=>l.trim()).filter(Boolean);
  const title=lines[0]||'导入试卷',questions=[],keys=new Map();
  let active=null,section='单选',part='prompt',inKey=false,key=null;
  const number=/^(\d{1,5})\s*[、.．]\s*(.*)$/;
  const names=[['多选|多项','多选'],['单选|单项','单选'],['配伍','配伍'],['判断','判断'],['填空','填空'],['名词解释|名解','名词解释'],['简答','简答'],['论述','论述']];
  const kind=s=>names.find(([re])=>new RegExp(re).test(s))?.[1];
  for(const line of lines){
    if(/^参考答案(?:与解析|及解析)?$/.test(line)){inKey=true;active=null;continue}
    if(!inKey&&/^[一二三四五六七八九十]+[、．.]/.test(line)&&kind(line)){
      section=kind(line);active=null;continue;
    }
    const num=line.match(number);
    if(num){
      const [,n,body]=num;
      if(inKey){
        if(keys.has(n))throw Error('参考答案出现重复题号 '+n);
        const m=body.match(/^[（(]([^）)]+)[）)]\s*(.*)$/);
        key={key:m?m[2]:body,kind:m&&kind(m[1]),explanation:'',sourceReference:''};keys.set(n,key);
      }else{
        active={n,kind:section,prompt:body,options:[],key:'',explanation:'',textbook:title};questions.push(active);part='prompt';
      }
      continue;
    }
    if(inKey){
      if(!key)continue;
      if(/^解析[:：]/.test(line))key.explanation=line.replace(/^解析[:：]\s*/,'');
      else if(!key.key)key.key=line;else key.sourceReference+=(key.sourceReference?'\n':'')+line;
      continue;
    }
    if(!active)continue;
    const opt=line.match(/^([A-Z])[、.．]\s*(.*)$/);
    if(opt&&opt[1].charCodeAt(0)===65+active.options.length){
      active.options.push(opt[2]);part='option';continue;
    }
    if(/^(?:正确答案|参考答案|答案)[:：]/.test(line)){
      active.key=line.replace(/^(正确答案|参考答案|答案)[:：]\s*/,'');part='key';continue;
    }
    if(/^解析[:：]/.test(line)){active.explanation=line.replace(/^解析[:：]\s*/,'');part='explanation';continue}
    if(/^答[:：]\s*[_＿\s]*$/.test(line)){part='';continue}
    if(!part)continue;
    if(part==='option'){const i=active.options.length-1;active.options[i]+=(active.options[i]?'\n':'')+line}
    else active[part]+=(active[part]?'\n':'')+line;
  }
  if(!questions.length)throw Error('未识别出编号题目。');
  if(inKey&&(new Set(questions.map(q=>q.n)).size!==questions.length||keys.size!==questions.length))throw Error('题号与答案数量不匹配，请校正。');
  return questions.map(q=>{
    if(inKey){const a=keys.get(q.n);if(!a)throw Error('第 '+q.n+' 题缺少答案');Object.assign(q,{...a,kind:a.kind||q.kind})}
    if(!q.key.trim())throw Error('第 '+q.n+' 题缺少答案');
    if(['判断','多选','单选'].includes(q.kind)){
      if(q.kind==='判断'&&!q.options.length)q.options=['正确','错误'];
      const raw=q.key.replace(/[,，、\s]/g,'').toUpperCase();
      const exact=q.options.indexOf(q.key.trim());
      q.answerIndices=exact>=0?[exact]:/^[A-Z]+$/.test(raw)?Array.from(raw,c=>c.charCodeAt(0)-65):[];
      q.answer=q.answerIndices[0];
    }else{q.answer=-1;q.answerText=q.key}
    return importRow(q);
  });
}
