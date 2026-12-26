(() => {
"use strict";
let token = null;
const params = new URLSearchParams(location.search);
const selectedPlan = params.get("plan");
const returnedFromCheckout = params.has("return");
const $ = id => document.getElementById(id);
const summaries={
  quarterly:["MedCore Plus 季付","$2.99","/ 3 个月","每三个月续费，可取消。"],
  annual:["MedCore Plus 年付","$7.99","/ 年","每年续费，可取消。"],
  founder:["MedCore Plus 创始终身版","$14.99","/ 买断","首批 25 个绑定账号名额，不自动续费。"],
  jchat:["J-Chat Mac","$3.99","/ 买断","一次性购买，不自动续费。"]
};
if(Object.hasOwn(summaries,selectedPlan)){
  const [title,price,period,description]=summaries[selectedPlan];
  $("summary-title").textContent=title;
  const small=document.createElement("small");
  small.textContent=period;
  $("summary-price").replaceChildren(document.createTextNode(price+" "),small);
  $("summary-description").textContent=description;
}
const notice = s => { $("notice").textContent=s; };
const api=async(path,body,auth=false)=>{
  const headers={"Accept":"application/json"};
  if(body!==undefined)headers["Content-Type"]="application/json";
  if(auth){if(!token)throw Error("Sign in first");headers.Authorization="Bearer "+token;}
  const r=await fetch(path,{method:body===undefined?"GET":"POST",headers,body:body===undefined?undefined:JSON.stringify(body),cache:"no-store",credentials:"omit",redirect:"error"});
  if(!r.ok)throw Error(r.status===401?"登录已失效 / Sign in again":r.status===409?"已有待处理订单 / Existing checkout pending":r.status===503?"购买尚未开放 / Billing unavailable":"请求失败 / Request failed");
  return r.status===204?{}:r.json();
};
const report=e=>notice(e.message||"Request failed");
function safeRedirect(url){
  const u=new URL(url);
  if(u.protocol!=="https:"||!["creem.io","www.creem.io","checkout.creem.io","test-checkout.creem.io"].includes(u.hostname)||u.username||u.password)throw Error("Checkout address invalid");
  window.location.assign(u.href);
}
async function refresh(){
  const status=await api("/v1/billing/status",undefined,true);
  $("status").textContent=(status.plus?"Plus "+status.plan:"Free")+(status.paidThrough?" · "+new Date(status.paidThrough*1000).toLocaleDateString():"")+(status.jchat?" · J-Chat purchased":" · J-Chat not purchased");
  $("founder-remaining").textContent="剩余可购买名额 / Available places: "+status.founderRemaining;
  document.querySelectorAll("[data-plan]").forEach(b=>{
    const plan=b.dataset.plan;
    const open=(status.checkoutEnabled||status.hostedCheckoutPlans?.includes(plan))&&status.availablePlans.includes(plan);
    const owned=plan==="jchat"?status.jchat:(status.plus&&status.plan===plan);
    const ineligible=plan==="jchat"?status.jchat:status.plus;
    const full=plan==="founder"&&status.founderRemaining===0&&!status.founderReservedByYou;
    b.disabled=!open||ineligible||full;
    const card=b.closest("article");
    const badge=card.querySelector(".plan-state");
    const available=!b.disabled;
    card.classList.toggle("available",available);
    badge.textContent=owned?"已拥有":full?"名额已满":!open?"尚未开放":ineligible?"已有会员":"可购买";
    b.textContent=owned?"已购买 / Owned":full?"名额已满 / Full":!open?"尚未开放 / Unavailable":ineligible?"已有会员 / Active membership":plan==="jchat"||plan==="founder"?"立即购买 / Buy":"立即订阅 / Subscribe";
  });
  $("manage").disabled=!status.plus||status.plan==="founder";
  $("claim-form").hidden=!status.jchatClaimEnabled&&!status.hostedSubscriptionClaimEnabled&&!status.founderClaimEnabled;
  [...$("claim-plan").options].forEach(opt=>{opt.disabled=opt.value==="jchat"?!status.jchatClaimEnabled:opt.value==="founder"?!status.founderClaimEnabled:!status.hostedCheckoutPlans?.includes(opt.value)});
  if(selectedPlan){
    const preferred=[...$("claim-plan").options].find(o=>o.value===selectedPlan && !o.disabled);
    if(preferred)$("claim-plan").value=preferred.value;
  }
  if($("claim-plan").selectedOptions[0]?.disabled){const first=[...$("claim-plan").options].find(o=>!o.disabled);if(first)$("claim-plan").value=first.value;}
  if(returnedFromCheckout && !$("claim-form").hidden && !status.plus){
    notice("已从 CREEM 返回：请粘贴收据或客户门户中的购买码以绑定权益。 / Returned from CREEM: paste your purchase code below to activate.");
    $("purchase-code").focus();
  } else if(selectedPlan && ["quarterly","annual","founder","jchat"].includes(selectedPlan)){
    const target=document.querySelector('[data-plan="'+selectedPlan+'"]');
    if(target){target.closest("article").classList.add("selected");target.focus();}
  }
}
async function login(path,body){
  const r=await api(path,body);
  if(typeof r.accessToken!=="string")throw Error("Sign in failed");
  token=r.accessToken;$("password").value="";$("code").value="";
  $("login").hidden=true;$("plans").hidden=false;
  await refresh();
}
$("login-form").addEventListener("submit",e=>{e.preventDefault();login("/v1/auth/email/password",{email:$("email").value,password:$("password").value}).catch(report);});
$("send-code").addEventListener("click",()=>{if(!$("email").reportValidity())return;api("/v1/auth/email/code/request",{email:$("email").value}).then(()=>notice("请查收验证码 / Check your inbox")).catch(report);});
$("code-form").addEventListener("submit",e=>{e.preventDefault();if(!$("email").reportValidity())return;login("/v1/auth/email/code",{email:$("email").value,code:$("code").value}).catch(report);});
$("refresh").addEventListener("click",()=>refresh().catch(report));
$("signout").addEventListener("click",async()=>{try{await api("/v1/auth/logout",{},true)}catch{}token=null;$("login").hidden=false;$("plans").hidden=true;notice("");});
document.querySelectorAll("[data-plan]").forEach(b=>b.addEventListener("click",async()=>{b.disabled=true;try{const r=await api("/v1/billing/checkout",{plan:b.dataset.plan,lang:"zh"},true);safeRedirect(r.checkoutUrl)}catch(e){report(e);await refresh().catch(report)}}));
$("claim-form").addEventListener("submit",async e=>{
  e.preventDefault();const field=$("purchase-code"),code=field.value.replace(/[\u2010-\u2015\u2212]/g,"-").replace(/\s+/g,"").toUpperCase();field.value="";
  try{await api("/v1/billing/claim",{code,plan:$("claim-plan").value},true);await refresh();notice("权益已绑定 / Purchase activated");}catch(e){notice("购买码暂不可用。请核对 CREEM 收据或稍后重试。 / Code unavailable; check receipt or try later.");}
});
$("manage").addEventListener("click",()=>api("/v1/billing/manage",{},true).then(r=>safeRedirect(r.portalUrl)).catch(report));
// Return URL is only a navigation convenience. Always sign in and query server-side status.
// Do not retain checkout query params or session secrets in localStorage.
if(location.search){history.replaceState(null,"",location.pathname);if(!selectedPlan)notice("如已付款，请登录后刷新权益。 / If paid, sign in and refresh access.");}
})();
