/* Seasonal effects for MY CROWN. Shared by customer page and staff preview. */
(function (root) {
'use strict';
const themes = Object.freeze({
  newyear:{label:'お正月',glyphs:['✦','❀','◆','✧'],colors:['#ffd875','#f6b97a','#fff2ba'],glow:'#a3562544',motion:'fall'},
  winter:{label:'冬・雪',glyphs:['❄','•','❅','·'],colors:['#f0f8ff','#c2dfff','#fff'],glow:'#6ba7f042',motion:'fall'},
  valentine:{label:'バレンタイン',glyphs:['♥','♡','❀'],colors:['#f98da5','#ffb5ca','#cc557a'],glow:'#b9406a44',motion:'fall'},
  white:{label:'ホワイトデー',glyphs:['♡','✧','♥'],colors:['#fff','#d9e8ff','#e9d3ff'],glow:'#b7d5ff38',motion:'fall'},
  sakura:{label:'桜',glyphs:['❀','✿','﹡'],colors:['#ffc0d7','#f58eb3','#ffedf6'],glow:'#be577544',motion:'fall'},
  golden:{label:'ゴールデンウィーク',glyphs:['✦','✧','·'],colors:['#ffd064','#fff0aa','#d6a246'],glow:'#d2a53444',motion:'sparkle'},
  green:{label:'新緑',glyphs:['❧','◆','✦'],colors:['#8dd59a','#c9ebb0','#58bc7b'],glow:'#3c975844',motion:'fall'},
  rain:{label:'梅雨',glyphs:['│'],colors:['#9bd3ff','#739fd2','#d4efff'],glow:'#4782b744',motion:'rain'},
  tanabata:{label:'七夕',glyphs:['✧','✦','★','·'],colors:['#ffe4a0','#bddaff','#fff'],glow:'#6b65c944',motion:'shoot'},
  summer:{label:'夏祭り・花火',glyphs:['✺','✷','✹','✦'],colors:['#ffd66d','#ff858d','#9bd8ff','#cdb4ff'],glow:'#ac554244',motion:'burst'},
  moon:{label:'お月見',glyphs:['☾','✧','·','✦'],colors:['#ffdd8e','#d1dcf6','#fff5c8'],glow:'#b59b6541',motion:'sparkle'},
  halloween:{label:'ハロウィン',glyphs:['🎃','🦇','✦'],colors:['#ffa658','#c6a2fb','#fbc475'],glow:'#93512744',motion:'fall'},
  autumn:{label:'紅葉',glyphs:['🍁','🍂','◆'],colors:['#f0a557','#d96850','#ffcf73'],glow:'#b55d3444',motion:'fall'},
  christmas:{label:'クリスマス',glyphs:['❄','•','❅','✦'],colors:['#fff','#c8e7ff','#fff6c9','#ffd77b'],glow:'#9acbff44',motion:'fall'}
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
.crown-season-layer:before{content:"";position:absolute;inset:0;background:radial-gradient(ellipse at 0% 10%,var(--season-glow),transparent 55%),radial-gradient(ellipse at 100% 0%,var(--season-glow),transparent 48%);pointer-events:none}
.crown-season-layer.is-customer{position:fixed;inset:0;max-width:760px;margin-inline:auto;z-index:5;border-radius:0;mask-image:linear-gradient(90deg,#000 0%,#000 12%,transparent 36%,transparent 64%,#000 88%,#000 100%);-webkit-mask-image:linear-gradient(90deg,#000 0%,#000 12%,transparent 36%,transparent 64%,#000 88%,#000 100%)}
.crown-season-particle{position:absolute;top:-32px;left:var(--x);font-size:var(--size);color:var(--color);opacity:0;text-shadow:0 0 8px currentColor;line-height:1;will-change:transform,opacity;animation:season-fall var(--duration) var(--delay) linear infinite}
.crown-season-layer[data-motion="rain"] .crown-season-particle{animation-name:season-rain}
.crown-season-layer[data-motion="sparkle"] .crown-season-particle{top:var(--y);animation-name:season-sparkle}
.crown-season-layer[data-motion="shoot"] .crown-season-particle{top:var(--y);animation-name:season-shoot}
.crown-season-layer[data-motion="burst"] .crown-season-particle{top:var(--y);animation-name:season-burst}
@keyframes season-fall{0%{transform:translate3d(0,0,0) rotate(0deg);opacity:0}10%{opacity:.88}80%{opacity:.72}100%{transform:translate3d(var(--drift),calc(var(--season-height) + 60px),0) rotate(300deg);opacity:0}}
@keyframes season-rain{0%{transform:translate3d(0,0,0) rotate(13deg);opacity:0}15%{opacity:.7}90%{opacity:.6}100%{transform:translate3d(-45px,calc(var(--season-height) + 60px),0) rotate(13deg);opacity:0}}
@keyframes season-sparkle{0%,100%{opacity:.1;transform:scale(.65)}50%{opacity:.95;transform:scale(1.12)}}
@keyframes season-shoot{0%,55%{opacity:0;transform:translate3d(22px,-24px,0) scale(.65)}60%{opacity:.9}85%,100%{opacity:0;transform:translate3d(-65px,65px,0) scale(1.1)}}
@keyframes season-burst{0%,45%{opacity:0;transform:scale(.1)}60%{opacity:.86;transform:scale(1.3)}90%,100%{opacity:0;transform:scale(1.75)}}
@media(prefers-reduced-motion:reduce){.crown-season-particle{animation:none!important;top:var(--y);opacity:.45;will-change:auto}}
`;
function mount(target,theme,density,customer=false){
 const old=target.querySelector(':scope > .crown-season-layer');
 if(old&&old.dataset.theme===theme&&old.dataset.density===String(density))return;
 old?.remove(); if(!themeExists(theme))return;
 if(!document.getElementById('crownSeasonCss')){const style=document.createElement('style');style.id='crownSeasonCss';style.textContent=css;document.head.append(style)}
 const t=themes[theme],layer=document.createElement('div');layer.className='crown-season-layer'+(customer?' is-customer':'');layer.setAttribute('aria-hidden','true');layer.dataset.theme=theme;layer.dataset.density=density;layer.dataset.motion=t.motion;layer.style.setProperty('--season-glow',t.glow);layer.style.setProperty('--season-height',customer?'100vh':target.clientHeight+'px');
 const count=[0,14,27,42][density];for(let i=0;i<count;i++){
  const p=document.createElement('span');p.className='crown-season-particle';p.textContent=t.glyphs[i%t.glyphs.length];
  // Spread evenly across the perimeter so the QR and controls stay clear.
  const x=customer?(i%2===0?Math.random()*31:69+Math.random()*31):Math.random()*100;
  const duration=t.motion==='rain'?1.4+Math.random()*1.7:t.motion==='fall'?8+Math.random()*9:3+Math.random()*6;
  const props={'--x':x+'%','--y':(5+Math.random()*87)+'%','--size':(t.motion==='burst'?20+Math.random()*21:10+Math.random()*14)+'px','--color':t.colors[i%t.colors.length],'--duration':duration+'s','--delay':(-Math.random()*duration)+'s','--drift':(-34+Math.random()*68)+'px'};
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
