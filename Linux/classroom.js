// Capture stays in the browser that opened the classroom panel.
const lens = $('classroom');
const video = $('classroom-video');
const still = $('classroom-still');
let camera = null, cameraRequest = 0;
function closeCamera() {
  cameraRequest++;
  $('ocr-text').value='';
  camera?.getTracks().forEach(track=>track.stop());
  camera=null;
  video.srcObject=null;
  video.hidden=true;
}
function resetClassroom() {
  $('ocr-text').value='';
  closeCamera();
  still.width=0; still.height=0; still.hidden=true;
  $('classroom-status').textContent='';
}
function classroomAction(action) {
  return async()=>{try{await action()}catch(error){$('classroom-status').textContent=error.message}};
}
$('classroom-start').onclick=classroomAction(async()=>{
  closeCamera();
  if(!navigator.mediaDevices?.getUserMedia)throw Error('此浏览器未提供摄像头访问。');
  const request=cameraRequest, stream=await navigator.mediaDevices.getUserMedia({video:true,audio:false});
  if(request!==cameraRequest){stream.getTracks().forEach(track=>track.stop());return}
  camera=stream;video.srcObject=stream;
  try{await video.play()}catch(error){closeCamera();throw error}
  if(request!==cameraRequest)return;
  still.hidden=true;video.hidden=false;$('classroom-status').textContent='摄像头已开启';
});
function captureFrame(){
  if(video.hidden || !video.videoWidth)throw Error('请先开启摄像头。');
  still.width=video.videoWidth;still.height=video.videoHeight;
  still.getContext('2d').drawImage(video,0,0);
}
$('classroom-freeze').onclick=classroomAction(()=>{
  if(!still.hidden&&camera){still.hidden=true;video.hidden=false;return}
  captureFrame();still.hidden=false;video.hidden=true;
});
$('classroom-image').onchange=classroomAction(async()=>{
  const input=$('classroom-image'),file=input.files[0];input.value='';
  if(!file)return;
  if(file.size>25*1024*1024)throw Error('请选择小于 25 MB 的图片。');
  const request=cameraRequest,image=await createImageBitmap(file);
  try{
    if(request!==cameraRequest || !lens.open)return;
    closeCamera();still.width=image.width;still.height=image.height;still.getContext('2d').drawImage(image,0,0);
    still.hidden=false;$('classroom-status').textContent='已打开图片';
  }finally{image.close()}
});
$('classroom-zoom').oninput=()=>{
  for(const surface of [video,still])surface.style.width=Number($('classroom-zoom').value)*100+'%';
};
function classroomBlob(){
  if(!video.hidden)captureFrame();
  if(!still.width || (video.hidden&&still.hidden))throw Error('请先打开画面。');
  return new Promise((resolve,reject)=>still.toBlob(blob=>blob?resolve(blob):reject(Error('无法生成图片')),'image/png'));
}
$('classroom-save').onclick=classroomAction(async()=>{
  const url=URL.createObjectURL(await classroomBlob()),a=element('a');a.href=url;a.download='MedCore-课堂.png';a.click();setTimeout(()=>URL.revokeObjectURL(url),10000);
});
$('classroom-copy').onclick=classroomAction(async()=>{
  if(!navigator.clipboard?.write||typeof ClipboardItem==='undefined')throw Error('此浏览器不支持复制图片，可保存 PNG。');
  await navigator.clipboard.write([new ClipboardItem({'image/png':classroomBlob()})]);
  $('classroom-status').textContent='已复制图片';
});
$('classroom-stop').onclick=resetClassroom;
lens.ontoggle=()=>{if(!lens.open)resetClassroom()};
window.addEventListener('pagehide',resetClassroom);
