const reviewText=$('ai-text'), reviewResult=$('ai-result');
let reviewRequest=null;
function clearReview(){
  reviewRequest?.abort();reviewRequest=null;
  $('ai-key').value='';reviewText.value='';reviewResult.textContent='';$('ai-status').textContent='';
}
$('ai-prepare').onclick=()=>{
  if(!current)return;
  const q=current;
  reviewText.value=['请根据题干、参考答案和解析解释此题，指出易错点。',q.prompt,
    ...q.options.map((o,i)=>String.fromCharCode(65+i)+'. '+o),'参考答案：'+(q.answerText||q.answerIndices.map(i=>String.fromCharCode(65+i)).join('、')),
    q.explanation].join('\n');
};
$('ai-send').onclick=async()=>{
  if(reviewRequest)return;
  const key=$('ai-key').value.trim(),model=$('ai-model').value.trim(),content=reviewText.value.trim(),status=$('ai-status');
  if(!key||!model||!content){status.textContent='请填写 API Key、模型和要发送的内容。';return}
  const task=new AbortController();reviewRequest=task;status.textContent='正在请求 DeepSeek…';
  try{
    const response=await fetch('/ai/deepseek',{method:'POST',signal:task.signal,headers:{'Content-Type':'application/json','Authorization':'Bearer '+key},
      body:JSON.stringify({model,messages:[{role:'user',content}],stream:false})});
    if(!response.ok)throw Error('DeepSeek 请求失败，HTTP '+response.status);
    const payload=await response.json(),answer=payload.choices?.[0]?.message?.content;
    if(typeof answer!=='string'||!answer.trim())throw Error('服务未返回回答。');
    if(!task.signal.aborted){reviewResult.textContent=answer;status.textContent='回答已收到。'}
  }catch(e){if(!task.signal.aborted)status.textContent=e.message}
  finally{if(reviewRequest===task)reviewRequest=null}
};
$('ai-clear').onclick=clearReview;
window.addEventListener('pagehide',clearReview);
