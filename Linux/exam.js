// Exam snapshots are local to the browser profile and the signed-in account.
const examPanel = $('paper-preview');
let examTimer = null;
function examScope() {
  return cloud.session ? cloud.db?.name : 'guest';
}
function clearExam() {
  clearInterval(examTimer);
  examTimer = null;
  examPanel.replaceChildren();
}
function exportText(filename, text) {
  const url = URL.createObjectURL(new Blob([text], {type:'text/plain;charset=utf-8'}));
  const link = element('a');
  link.href=url; link.download=filename; link.click();
  setTimeout(()=>URL.revokeObjectURL(url), 10000);
}
function paperText(paper, teacher) {
  const questions=new Map(bank.concat(privateRows).map(q=>[q.id,q]));
  const lines=[paper.name];
  paper.items.forEach((item,i)=>{
    const q=questions.get(item.reference);
    if(!q)throw Error('试卷中有尚未安装的题目。');
    lines.push('',(i+1)+'. ['+q.kind+' · '+item.points+' 分] '+q.prompt);
    q.options.forEach((opt,j)=>lines.push(String.fromCharCode(65+j)+'. '+opt));
    if(teacher)lines.push('参考答案　'+(q.answerText||q.answerIndices.map(j=>String.fromCharCode(65+j)).join('、')),q.explanation,...(q.scoringPoints||[]));
  });
  return lines.join('\n');
}
function startExam(paper) {
  const scope=examScope();
  const key='exam:'+scope+':'+paper.id;
  let exam=read(key,null);
  if(!exam){
    const questions=new Map(bank.concat(privateRows).map(q=>[q.id,q]));
    const items=paper.items.map(item=>{
      const q=questions.get(item.reference);
      if(!q)throw Error('请先安装试卷引用的题库。');
      if(['判断','单选','多选'].includes(q.kind)&&!q.answerIndices?.length)throw Error('卷内有客观题尚无参考答案。');
      return {q,points:item.points};
    });
    if(!items.length)throw Error('空试卷无法开考。');
    exam={name:paper.name,items,answers:{},marks:{},deadline:Date.now()+(paper.minutes||30)*60000,submitted:false};
    if(!save(key,exam))return;
  }
  clearExam();
  const commit=()=>{if(examScope()!==scope)throw Error('账号已切换');return save(key,exam)};
  function draw(){
    clearExam();
    if(examScope()!==scope)return;
    if(!exam.submitted && Date.now()>=exam.deadline){exam.submitted=true;commit()}
    const title=element('h3',exam.name), summary=element('p');
    examPanel.append(title,summary);
    let score=0,maximum=0,pending=0;
    const saveAnswer=(index,value)=>{
      if(Date.now()>=exam.deadline){draw();return}
      exam.answers[index]=value;commit();
    };
    exam.items.forEach(({q,points},index)=>{
      maximum+=points;
      const objective=['判断','单选','多选'].includes(q.kind);
      const value=exam.answers[index]??(objective?[]:'');
      const group=element('fieldset');
      group.append(element('legend',(index+1)+'. '+q.prompt+'（'+points+' 分）'));
      if(objective){
        const inputs=q.options.map((opt,i)=>{
          const label=element('label'),input=element('input');
          input.name='exam-'+index;input.type=q.kind==='多选'?'checkbox':'radio';
          input.checked=value.includes(i);input.disabled=exam.submitted;
          label.append(input,document.createTextNode(opt));group.append(label);return input;
        });
        inputs.forEach(input=>input.onchange=()=>saveAnswer(index,inputs.flatMap((el,i)=>el.checked?[i]:[])));
        if(exam.submitted && value.length===q.answerIndices.length && q.answerIndices.every(i=>value.includes(i)))score+=points;
      }else{
        for(const [i,opt] of q.options.entries())group.append(element('div',String.fromCharCode(65+i)+'. '+opt));
        const text=element('textarea');text.value=value;text.readOnly=exam.submitted;text.setAttribute('aria-label','第 '+(index+1)+' 题作答');
        text.oninput=()=>saveAnswer(index,text.value);group.append(text);
      }
      if(exam.submitted){
        group.append(element('p','参考答案　'+(q.answerText||q.answerIndices.map(i=>String.fromCharCode(65+i)).join('、'))),element('p',q.explanation));
        if(!objective){
          const mark=exam.marks[index];if(mark===undefined)pending++;else score+=mark;
          const label=element('label','自评分 '),input=element('input');input.type='number';input.min=0;input.max=points;input.value=mark??'';
          input.onchange=()=>{if(input.value===''){delete exam.marks[index]}else if(input.checkValidity()&&Number.isInteger(input.valueAsNumber)){exam.marks[index]=input.valueAsNumber}else{input.reportValidity();return}if(commit())draw()};
          label.append(input);group.append(label);
        }
      }
      examPanel.append(group);
    });
    if(exam.submitted){summary.textContent='已得 '+score+' / '+maximum+' 分，待自评 '+pending+' 题';return}
    const tick=()=>{
      if(!examPanel.contains(summary)||examScope()!==scope){clearInterval(examTimer);return}
      const seconds=Math.ceil((exam.deadline-Date.now())/1000);
      if(seconds<=0){draw();return}
      summary.textContent='剩余 '+Math.floor(seconds/60)+' 分 '+seconds%60+' 秒';
    };
    examTimer=setInterval(tick,500);tick();
    button(examPanel,'交卷并评分',()=>{exam.submitted=true;if(commit())draw()});
  }
  draw();
}
