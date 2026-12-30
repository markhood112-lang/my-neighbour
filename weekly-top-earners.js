
(function(){
 "use strict";
 const CACHE_PREFIX="myNeighbour:weekly-top-earners:v1:";
 const state={uid:null,data:null,index:0,refreshTimer:null,rotateTimer:null,countdownTimer:null,fadeTimer:null,loading:false,bound:false};
 const byId=id=>document.getElementById(id);
 const money=value=>"₦"+Number(value||0).toLocaleString("en-NG",{maximumFractionDigits:2});
 const emptyData=()=>({top_earners:[],viewer_rank:null,viewer_amount_ngn:0,top50_entry_amount_ngn:100,real_earner_count:0,week_end:null});
 function safeCacheKey(){return CACHE_PREFIX+String(state.uid||"anonymous");}
 function readCache(){
  try{const raw=localStorage.getItem(safeCacheKey());if(!raw)return null;const parsed=JSON.parse(raw);return parsed&&Array.isArray(parsed.top_earners)?parsed:null;}catch(_){return null;}
 }
 function writeCache(data){try{localStorage.setItem(safeCacheKey(),JSON.stringify(data));}catch(_){}}
 function currentRows(){return Array.isArray(state.data?.top_earners)?state.data.top_earners:[];}
 function safeDisplayName(item){const value=String(item?.display_name||"").trim();return value.includes(" ")?value:"Member";}
 function entryAmount(){return Math.max(0,Number(state.data?.top50_entry_amount_ngn||100));}
 function makeAvatar(name,extraClass){
  const avatar=document.createElement("span");avatar.className=extraClass;
  const first=String(name||"Your Name Here").trim().charAt(0).toUpperCase()||"Y";
  avatar.textContent=first;avatar.setAttribute("aria-hidden","true");return avatar;
 }
 function makeHomeRow(item,index){
  const real=!!item;
  const row=document.createElement("div");row.className="weekly-top-earners-home-row"+(real?"":" is-placeholder");
  const rank=document.createElement("span");rank.className="weekly-top-earners-home-rank";rank.textContent="#"+(index+1);
  const avatar=makeAvatar(real?safeDisplayName(item):"Your Name Here","weekly-top-earners-avatar");
  const name=document.createElement("span");name.className="weekly-top-earners-home-name";name.textContent=real?safeDisplayName(item):"Your Name Here";
  const amount=document.createElement("span");amount.className="weekly-top-earners-home-amount";amount.textContent=real?money(item.amount_ngn):"—";
  row.append(rank,avatar,name,amount);return row;
 }
 function renderTopFive(){
  const host=byId("weeklyTopEarnersTop5");if(!host)return;
  const rows=currentRows();const fragment=document.createDocumentFragment();
  for(let i=0;i<5;i++)fragment.append(makeHomeRow(rows[i]||null,i));
  host.replaceChildren(fragment);
 }
 function renderRotator(){
  const slide=byId("weeklyTopEarnersRotatorSlide");if(!slide)return;
  const rows=currentRows(),index=((state.index%50)+50)%50,item=rows[index]||null;
  const build=()=>{
   const fragment=document.createDocumentFragment();
   const rank=document.createElement("span");rank.className="weekly-top-earners-rotator-rank"+(index===0?" is-first":"");
   rank.textContent="#"+(index+1)+(index===0?" 🏆":"");
   const person=document.createElement("span");person.className="weekly-top-earners-rotator-person";
   person.append(makeAvatar(item?safeDisplayName(item):"Your Name Here","weekly-top-earners-avatar"));
   const copy=document.createElement("span");copy.className="weekly-top-earners-rotator-copy";
   const name=document.createElement("strong");name.textContent=item?safeDisplayName(item):"Your Name Here 👑";
   const amount=document.createElement("small");amount.textContent=item?money(item.amount_ngn)+" this week":"Earn "+money(entryAmount())+" to enter Top 50";
   copy.append(name,amount);person.append(copy);
   const label=document.createElement("span");label.className="weekly-top-earners-rotator-label";label.textContent="Top Earners";
   fragment.append(rank,person,label);slide.replaceChildren(fragment);slide.classList.remove("is-fading");
  };
  slide.classList.add("is-fading");
  if(state.fadeTimer)clearTimeout(state.fadeTimer);
  state.fadeTimer=setTimeout(build,140);
 }
 function medal(rank){return rank===1?"🥇":rank===2?"🥈":rank===3?"🥉":"#"+rank;}
 function makeLeaderboardRow(item,index){
  const rankNumber=index+1,real=!!item;
  const row=document.createElement("article");row.className="weekly-leaderboard-row"+(real&&item.member_id===state.uid?" is-viewer":"")+(real?"":" is-placeholder");
  const rank=document.createElement("span");rank.className="weekly-leaderboard-rank"+(rankNumber===1?" is-first":"");rank.textContent=medal(rankNumber);
  const name=real?safeDisplayName(item):"Your Name Here";
  const avatar=makeAvatar(name,"weekly-leaderboard-avatar");
  const copy=document.createElement("span");copy.className="weekly-leaderboard-copy";
  const strong=document.createElement("strong");strong.textContent=name+(real&&item.member_id===state.uid?" · You":"");
  const small=document.createElement("small");small.textContent=real?"Weekly approved task earnings":"Waiting for a real earner";
  copy.append(strong,small);
  const amount=document.createElement("span");amount.className="weekly-leaderboard-amount";amount.textContent=real?money(item.amount_ngn):"—";
  row.append(rank,avatar,copy,amount);return row;
 }
 function renderViewerPin(){
  const host=byId("weeklyTopEarnersViewer");if(!host)return;
  const rank=Number(state.data?.viewer_rank||0),amount=Number(state.data?.viewer_amount_ngn||0);
  if(rank>0&&rank<=50){host.replaceChildren();return;}
  const card=document.createElement("section");card.className="weekly-top-earners-viewer-card";
  const heading=document.createElement("strong");
  heading.textContent=rank>50?"You: #"+rank+" · "+money(amount):"You: Not ranked · "+money(amount);
  const detail=document.createElement("p");
  detail.textContent="Earn "+money(Math.max(0,entryAmount()-amount))+" more to enter Top 50.";
  card.append(heading,detail);host.replaceChildren(card);
 }
 function updateCountdown(){
  const node=byId("weeklyTopEarnersCountdown");if(!node)return;
  const end=Date.parse(state.data?.week_end||"");
  if(!Number.isFinite(end)){node.textContent="Ends Sunday 11:59pm";return;}
  const remaining=Math.max(0,end-Date.now());
  const totalSeconds=Math.floor(remaining/1000);
  const days=Math.floor(totalSeconds/86400),hours=Math.floor(totalSeconds%86400/3600),minutes=Math.floor(totalSeconds%3600/60),seconds=totalSeconds%60;
  const clock=[hours,minutes,seconds].map(value=>String(value).padStart(2,"0")).join(":");
  node.textContent=remaining>0?"Ends Sunday 11:59pm · "+(days?days+"d ":"")+clock:"Week ended · refreshing leaderboard";
 }
 function renderLeaderboard(){
  const host=byId("weeklyTopEarnersList");if(!host)return;
  const rows=currentRows(),fragment=document.createDocumentFragment();
  for(let i=0;i<50;i++)fragment.append(makeLeaderboardRow(rows[i]||null,i));
  host.replaceChildren(fragment);renderViewerPin();updateCountdown();
 }
 function renderAll(){renderRotator();renderTopFive();renderLeaderboard();}
 async function refresh(){
  if(!state.uid||state.loading||typeof supabaseClient==="undefined")return;
  state.loading=true;let timeoutId=null;
  try{
   const request=supabaseClient.rpc("get_weekly_top_earners");
   const result=await Promise.race([request,new Promise((_,reject)=>{timeoutId=setTimeout(()=>reject(new Error("Weekly leaderboard timed out")),5000);})]);
   if(result?.error||!result?.data||!Array.isArray(result.data.top_earners))return;
   state.data=result.data;state.index=state.index%50;writeCache(state.data);renderAll();
  }catch(_){/* Display-only feature: background failures never affect the dashboard. */}
  finally{if(timeoutId)clearTimeout(timeoutId);state.loading=false;}
 }
 function bind(){
  if(state.bound)return;state.bound=true;
  byId("weeklyTopEarnersRotator")?.addEventListener("click",()=>{if(typeof showPage==="function")showPage("top-earners");});
  byId("weeklyTopEarnersSeeAll")?.addEventListener("click",()=>{if(typeof showPage==="function")showPage("top-earners");});
 }
 function initWeeklyTopEarners(userId){
  if(!userId)return;
  if(state.uid!==userId){
   if(state.refreshTimer)clearInterval(state.refreshTimer);
   if(state.rotateTimer)clearInterval(state.rotateTimer);
   if(state.countdownTimer)clearInterval(state.countdownTimer);
   if(state.fadeTimer)clearTimeout(state.fadeTimer);
   state.refreshTimer=null;state.rotateTimer=null;state.countdownTimer=null;state.fadeTimer=null;
   state.uid=userId;state.data=readCache()||emptyData();state.index=0;state.loading=false;
  }
  bind();renderAll();
  if(!state.refreshTimer)state.refreshTimer=setInterval(refresh,60000);
  if(!state.rotateTimer)state.rotateTimer=setInterval(()=>{state.index=(state.index+1)%50;renderRotator();},3000);
  if(!state.countdownTimer)state.countdownTimer=setInterval(updateCountdown,1000);
  refresh();
 }
 window.initWeeklyTopEarners=initWeeklyTopEarners;
})();
