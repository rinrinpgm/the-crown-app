/* Seasonal effects for MY CROWN. Shared by customer page and staff preview. */
(function (root) {
'use strict';
const themes = Object.freeze({
  newyear:{label:'お正月',glyphs:["✿","❀","◆","✧"],colors:["#ffd875","#f4a2ad","#fff2ba","#e65d6b"],glow:'#a3562544',motion:'fall',ornaments:["🎍","mochi","🪭","🧧"],corners:["🎍","mochi"],cornerGlow:["#b52d3b55","#28754a55"]},
  winter:{label:'冬・雪',glyphs:['❄','•','❅','·'],colors:['#f0f8ff','#c2dfff','#fff'],glow:'#6ba7f042',motion:'fall',ornaments:["☃️","🧣","❄️"],corners:["☃️","❄️"],cornerGlow:["#5c99c94d","#b8d5ef33"]},
  valentine:{label:'バレンタイン',glyphs:['♥','♡','❀'],colors:['#f98da5','#ffb5ca','#cc557a'],glow:'#b9406a44',motion:'fall',ornaments:["💝","🍫","💌"],corners:["💝","🍫"],cornerGlow:["#cb365e55","#914b7655"]},
  white:{label:'ホワイトデー',glyphs:['♡','✧','♥'],colors:['#fff','#d9e8ff','#e9d3ff'],glow:'#b7d5ff38',motion:'fall',ornaments:["🤍","🍬","🎁"],corners:["🍬","🤍"],cornerGlow:["#b1c3e744","#dcbce84d"]},
  sakura:{label:'桜',glyphs:['❀','✿','﹡'],colors:['#ffc0d7','#f58eb3','#ffedf6'],glow:'#be577544',motion:'fall',ornaments:["🌸","🌸","🍃"],corners:["🌸","🌸"],cornerGlow:["#e572a75a","#f5b4c83d"]},
  golden:{label:'ゴールデンウィーク',glyphs:['✦','✧','·'],colors:['#ffd064','#fff0aa','#d6a246'],glow:'#d2a53444',motion:'sparkle',ornaments:["🎏","☀️","🎈"],corners:["🎏","☀️"],cornerGlow:["#ebb03f55","#e7894850"]},
  green:{label:'新緑',glyphs:['❧','◆','✦'],colors:['#8dd59a','#c9ebb0','#58bc7b'],glow:'#3c975844',motion:'fall',ornaments:["🌿","🍃","🌱"],corners:["🌿","🌱"],cornerGlow:["#268d5b55","#86ba5144"]},
  rain:{label:'梅雨',glyphs:['│'],colors:['#9bd3ff','#739fd2','#d4efff'],glow:'#4782b744',motion:'rain',ornaments:["☔","💧","🐌"],corners:["☔","💧"],cornerGlow:["#4b86ba55","#7c8acc44"]},
  tanabata:{label:'七夕',glyphs:['✧','✦','★','·'],colors:['#ffe4a0','#bddaff','#fff'],glow:'#6b65c944',motion:'shoot',ornaments:["🎋","🌟","💫"],corners:["🎋","🌟"],cornerGlow:["#2c816c55","#7069c455"]},
  summer:{label:'夏祭り・花火',glyphs:['✺','✷','✹','✦'],colors:['#ffd66d','#ff858d','#9bd8ff','#cdb4ff'],glow:'#ac554244',motion:'burst',ornaments:["🏮","🎆","🎐","🍉"],corners:["🏮","🎆"],cornerGlow:["#ba493855","#594dab55"]},
  moon:{label:'お月見',glyphs:['☾','✧','·','✦'],colors:['#ffdd8e','#d1dcf6','#fff5c8'],glow:'#b59b6541',motion:'sparkle',ornaments:["🎑","🐇","🌕"],corners:["🎑","🌕"],cornerGlow:["#6267b055","#c5a64f55"]},
  halloween:{label:'ハロウィン',glyphs:['🎃','🦇','✦'],colors:['#ffa658','#c6a2fb','#fbc475'],glow:'#93512744',motion:'fall',ornaments:["🎃","🦇","👻"],corners:["🎃","🦇"],cornerGlow:["#d16b2155","#8752c455"]},
  autumn:{label:'紅葉',glyphs:['🍁','🍂','◆'],colors:['#f0a557','#d96850','#ffcf73'],glow:'#b55d3444',motion:'fall',ornaments:["🍁","🍂","🌰"],corners:["🍁","🍂"],cornerGlow:["#bf53264f","#dba84e55"]},
  christmas:{label:'クリスマス',glyphs:['❄','•','❅','✦'],colors:['#fff','#c8e7ff','#fff6c9','#ffd77b'],glow:'#9acbff44',motion:'fall',ornaments:["🎅","🧦","🎁","🎄"],corners:["🎄","🎁"],cornerGlow:["#a12d364d","#24854b55"]}
});
const defaultSchedule = [
  ['newyear','12-26','01-07'],['winter','01-08','01-31'],
  ['valentine','02-01','02-14'],['white','03-01','03-14'],
  ['sakura','03-15','04-15'],['golden','04-29','05-05'],
  ['green','05-06','05-31'],['rain','06-01','06-30'],
  ['tanabata','07-01','07-07'],['summer','07-20','08-31'],
  ['moon','09-16','09-30'],['halloween','10-15','10-31'],
  ['autumn','11-01','11-25'],['christmas','11-26','12-25']
].map(([theme,start,end])=>({theme,start,end}));
const defaults=()=>({enabled:true,automatic:true,manual_theme:'christmas',density:2,schedule:defaultSchedule.map(x=>({...x}))});
const themeExists=t=>Object.prototype.hasOwnProperty.call(themes,t);
function dayNumber(s){
 if(typeof s!=='string'||!/^\d{2}-\d{2}$/.test(s))return NaN;
 const [m,d]=s.split('-').map(Number),dt=new Date(Date.UTC(2000,m-1,d));
 return dt.getUTCMonth()===m-1&&dt.getUTCDate()===d ? Math.floor((dt-Date.UTC(2000,0,1))/86400000)+1 : NaN;
}
function matches(day,start,end){return start<=end?day>=start&&day<=end:day>=start||day<=end}
function validate(config){
 if(!config||typeof config.enabled!=='boolean'||typeof config.automatic!=='boolean'||(!themeExists(config.manual_theme)&&config.manual_theme!=='none')||![1,2,3].includes(config.density)||!Array.isArray(config.schedule)||config.schedule.length>30)throw Error('季節設定が正しくありません');
 const days=new Set;
 for(const row of config.schedule){
  if(!row||!themeExists(row.theme))throw Error('演出の種類を選択してください');
  const a=dayNumber(row.start),b=dayNumber(row.end);
  if(!a||!b)throw Error('日付は MM-DD 形式で正しく入力してください');
  for(let i=1;i<=366;i++)if(matches(i,a,b)){if(days.has(i))throw Error('演出の期間が重複しています');days.add(i)}
 }
 return config;
}
const jpFormatter=new Intl.DateTimeFormat('en-US',{timeZone:'Asia/Tokyo',month:'2-digit',day:'2-digit'});
function jpDay(date=new Date()){const p=jpFormatter.formatToParts(date);return p.find(x=>x.type==='month').value+'-'+p.find(x=>x.type==='day').value}
function resolve(config,date=new Date()){if(!config.enabled)return 'none';if(!config.automatic)return config.manual_theme;const day=dayNumber(typeof date==='string'?date:jpDay(date));return config.schedule.find(x=>matches(day,dayNumber(x.start),dayNumber(x.end)))?.theme||'none'}
const css=`
.crown-season-layer{position:absolute;inset:0;overflow:hidden;pointer-events:none;user-select:none;z-index:2;border-radius:inherit}
.crown-season-layer:before{content:"";position:absolute;inset:0;background:radial-gradient(ellipse at 0% 10%,var(--season-left,var(--season-glow)),transparent 55%),radial-gradient(ellipse at 100% 0%,var(--season-right,var(--season-glow)),transparent 48%);pointer-events:none}
.crown-season-layer.is-customer{position:fixed;inset:0;max-width:760px;margin-inline:auto;z-index:5;border-radius:0;mask-image:linear-gradient(90deg,#000 0%,#000 12%,transparent 36%,transparent 64%,#000 88%,#000 100%);-webkit-mask-image:linear-gradient(90deg,#000 0%,#000 12%,transparent 36%,transparent 64%,#000 88%,#000 100%)}
.crown-season-particle{position:absolute;top:-32px;left:var(--x);font-size:var(--size);color:var(--color);opacity:0;text-shadow:0 0 8px currentColor;line-height:1;will-change:transform,opacity;animation:season-fall var(--duration) var(--delay) linear infinite}
.crown-season-layer[data-motion="rain"] .crown-season-particle{animation-name:season-rain}
.crown-season-layer[data-motion="sparkle"] .crown-season-particle{top:var(--y);animation-name:season-sparkle}
.crown-season-layer[data-motion="shoot"] .crown-season-particle{top:var(--y);animation-name:season-shoot}
.crown-season-layer[data-motion="burst"] .crown-season-particle{top:var(--y);animation-name:season-burst}
.crown-season-layer .crown-season-particle.season-ornament{width:var(--size);height:var(--size);top:-44px;filter:drop-shadow(0 2px 4px #0008);animation-name:season-ornament-fall}
.crown-season-layer[data-theme="christmas"]:before{background:radial-gradient(ellipse at 0% 0%,#a12d364d,transparent 55%),radial-gradient(ellipse at 100% 0%,#24854b55,transparent 55%)}
.crown-season-layer .season-ornament{display:grid;place-items:center;font-family:"Apple Color Emoji","Noto Color Emoji","Segoe UI Emoji",sans-serif;line-height:1;text-shadow:none}
.crown-season-corner{position:absolute;top:14px;left:14px;font-size:clamp(32px,6vw,56px);opacity:.91;line-height:1;filter:drop-shadow(0 3px 6px #0008);pointer-events:none}
.crown-season-corner.is-right{left:auto;right:14px;top:auto;bottom:14px}
.crown-season-layer.is-customer .crown-season-corner{top:12%;left:3%;font-size:clamp(26px,7vw,44px);opacity:.78}
.crown-season-layer.is-customer .crown-season-corner.is-right{left:auto;right:3%;top:auto;bottom:16%}
.season-mochi{display:block;position:relative;width:1em;height:1em;filter:drop-shadow(0 2px 3px #0006)}
.season-mochi:before,.season-mochi:after{content:"";position:absolute;left:50%;transform:translateX(-50%);background:linear-gradient(#fffdf7,#e9dfce);border-radius:50%}
.season-mochi:before{width:.94em;height:.40em;bottom:.08em;box-shadow:0 .08em 0 #c0353c,0 .16em 0 #b89143}
.season-mochi:after{width:.67em;height:.35em;bottom:.39em}
.season-mochi i{position:absolute;width:.28em;height:.28em;background:#f2a33f;border-radius:50%;left:.36em;top:.04em;z-index:1;box-shadow:0 -.07em 0 -.035em #48884a}
@media(max-width:420px){.crown-season-corner{font-size:36px;left:8px;top:8px}.crown-season-corner.is-right{right:8px;bottom:8px}.crown-season-layer.is-customer .crown-season-corner{font-size:30px}}
@keyframes season-ornament-fall{0%{transform:translate3d(0,0,0) rotate(-18deg);opacity:0}10%{opacity:1}85%{opacity:.9}100%{transform:translate3d(var(--drift),calc(var(--season-height) + 70px),0) rotate(24deg);opacity:0}}
@keyframes season-fall{0%{transform:translate3d(0,0,0) rotate(0deg);opacity:0}10%{opacity:.88}80%{opacity:.72}100%{transform:translate3d(var(--drift),calc(var(--season-height) + 60px),0) rotate(300deg);opacity:0}}
@keyframes season-rain{0%{transform:translate3d(0,0,0) rotate(13deg);opacity:0}15%{opacity:.7}90%{opacity:.6}100%{transform:translate3d(-45px,calc(var(--season-height) + 60px),0) rotate(13deg);opacity:0}}
@keyframes season-sparkle{0%,100%{opacity:.1;transform:scale(.65)}50%{opacity:.95;transform:scale(1.12)}}
@keyframes season-shoot{0%,55%{opacity:0;transform:translate3d(22px,-24px,0) scale(.65)}60%{opacity:.9}85%,100%{opacity:0;transform:translate3d(-65px,65px,0) scale(1.1)}}
@keyframes season-burst{0%,45%{opacity:0;transform:scale(.1)}60%{opacity:.86;transform:scale(1.3)}90%,100%{opacity:0;transform:scale(1.75)}}
@media(prefers-reduced-motion:reduce){.crown-season-particle{animation:none!important;top:var(--y);opacity:.45;will-change:auto}}
`;
function seasonMotif(el,motif){if(motif==='mochi'){el.textContent='';const cake=document.createElement('span');cake.className='season-mochi';cake.append(document.createElement('i'));el.append(cake)}else el.textContent=motif}
function mount(target,theme,density,customer=false){
 if(!target)return;
 const old=target.querySelector(':scope > .crown-season-layer');
 if(old&&old.dataset.theme===theme&&old.dataset.density===String(density))return;
 old?.remove(); if(!themeExists(theme))return;
 if(!document.getElementById('crownSeasonCss')){const style=document.createElement('style');style.id='crownSeasonCss';style.textContent=css;document.head.append(style)}
 const t=themes[theme],layer=document.createElement('div');layer.className='crown-season-layer'+(customer?' is-customer':'');layer.setAttribute('aria-hidden','true');layer.dataset.theme=theme;layer.dataset.density=density;layer.dataset.motion=t.motion;layer.style.setProperty('--season-glow',t.glow);layer.style.setProperty('--season-left',t.cornerGlow[0]);layer.style.setProperty('--season-right',t.cornerGlow[1]);layer.style.setProperty('--season-height',customer?'100vh':target.clientHeight+'px');
 t.corners.forEach((motif,i)=>{const corner=document.createElement('span');corner.className='crown-season-corner season-ornament'+(i?' is-right':'');seasonMotif(corner,motif);layer.append(corner)});
 const count=[0,14,27,42][density];for(let i=0;i<count;i++){
  const p=document.createElement('span');p.className='crown-season-particle';p.textContent=t.glyphs[i%t.glyphs.length];
  const ornament=i%3===0;
  if(ornament&&theme==='christmas'){
   const icons=[
    '<path fill="#c62b3b" d="M4 22Q5 4 18 4Q27 4 29 17L22 12L23 23Z"/><rect x="3" y="21" width="23" height="7" rx="3" fill="#fff8ed"/><circle cx="29" cy="17" r="4" fill="#fff8ed"/>',
    '<path fill="#c62b3b" d="M10 5H23V19Q23 29 12 29H7Q2 29 2 24Q2 20 10 19Z"/><rect x="8" y="3" width="17" height="7" rx="2" fill="#fff8ed"/><path fill="#e5bd64" d="M10 14H23V17H10Z"/>',
    '<rect x="4" y="12" width="24" height="17" rx="2" fill="#b82d3b"/><rect x="2" y="9" width="28" height="6" rx="2" fill="#d94049"/><path stroke="#f8d477" stroke-width="4" d="M16 9V29"/><path fill="none" stroke="#f8d477" stroke-width="2.5" d="M16 9Q2 9 7 3Q12 0 16 9Q20 0 25 3Q30 9 16 9"/>',
    '<path fill="#21834e" d="M16 2L26 14H21L30 25H2L11 14H6Z"/><rect x="13" y="25" width="6" height="5" fill="#b98b55"/><path fill="#f8d477" d="M16 0L18 4L22 4L19 7L20 11L16 9L12 11L13 7L10 4L14 4Z"/><circle cx="12" cy="16" r="2" fill="#f5b75d"/><circle cx="21" cy="21" r="2" fill="#e95359"/>'
   ];
   p.innerHTML='<svg viewBox="0 0 32 32" width="100%" height="100%" aria-hidden="true">'+icons[Math.floor(i/3)%icons.length]+'</svg>';
   p.classList.add('season-ornament');
  }else if(ornament){seasonMotif(p,t.ornaments[Math.floor(i/3)%t.ornaments.length]);p.classList.add('season-ornament')}
  // Spread evenly across the perimeter so the QR and controls stay clear.
  const x=customer?(i%2===0?Math.random()*23:72+Math.random()*19):Math.random()*91;
  const duration=ornament?8+Math.random()*9:t.motion==='rain'?1.4+Math.random()*1.7:t.motion==='fall'?8+Math.random()*9:3+Math.random()*6;
  const props={'--x':x+'%','--y':(5+Math.random()*87)+'%','--size':(ornament?32+Math.random()*15:t.motion==='burst'?20+Math.random()*21:10+Math.random()*14)+'px','--color':t.colors[i%t.colors.length],'--duration':duration+'s','--delay':(-Math.random()*duration)+'s','--drift':(-34+Math.random()*68)+'px'};
  Object.entries(props).forEach(([k,v])=>p.style.setProperty(k,v));layer.append(p);
 }
 target.prepend(layer);
}
let ready=false,started=false,current=defaults(),clientGetter,fetching=false,lastFetch=0;
function refresh(){
 if(!started)return;const target=document.getElementById('my');if(!target)return;
 const active=ready&&target.classList.contains('active')&&!document.getElementById('myMember')?.classList.contains('hidden')&&!document.hidden;
 mount(target,active?resolve(current):'none',current.density,true);
}
async function sync(){
 refresh();if(!started||!ready||document.hidden||!document.getElementById('my')?.classList.contains('active')||fetching||Date.now()-lastFetch<45000)return;
 const client=clientGetter?.();if(!client)return;fetching=true;lastFetch=Date.now();
 try{
  const {data,error}=await client.from('crown_season_settings').select('config').eq('id',1).maybeSingle();
  if(!error&&data?.config){current=validate(data.config);refresh()}
 }catch(e){console.warn('Seasonal settings unavailable; retaining last valid schedule',e)}finally{fetching=false}
}
function startCustomer(getClient){
 if(started)return;started=true;clientGetter=getClient;
 const target=document.getElementById('my'),member=document.getElementById('myMember');if(!target||!member)return;
 const obs=new MutationObserver(()=>{refresh();if(target.classList.contains('active'))sync()});obs.observe(target,{attributes:true,attributeFilter:['class']});obs.observe(member,{attributes:true,attributeFilter:['class']});
 document.addEventListener('visibilitychange',sync);root.addEventListener('pageshow',sync);root.addEventListener('focus',sync);setInterval(sync,30000);sync();
}
const api={themes,defaults,validate,resolve,jpDay,mount,startCustomer,memberReady(value){ready=!!value;refresh();if(ready)sync()}};
root.CrownSeason=api;
if(typeof module!=='undefined'&&module.exports)module.exports=api;
})(typeof window!=='undefined'?window:globalThis);
