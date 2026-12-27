const assert=require('node:assert/strict'),fs=require('fs'),vm=require('vm');
const s=fs.readFileSync('index.html','utf8');
const extract=(a,b)=>s.slice(s.indexOf(a),s.indexOf(b,s.indexOf(a)));
const ids=new Map();
class El{constructor(id){this.id=id;this.dataset={};this.classes=new Set();this.classList={toggle:(c,v)=>{if(v===undefined)v=!this.classes.has(c);v?this.classes.add(c):this.classes.delete(c);return v},contains:c=>this.classes.has(c)};this.attrs={};this.innerHTML='';this.value='';this.open=false;this.textContent=''}setAttribute(k,v){this.attrs[k]=v}}
const el=id=>{if(!ids.has(id))ids.set(id,new El(id));return ids.get(id)};
el('ranking').classes.add('active');el('crownWeeklyWeek').value='2027-01-04';
const token='synthetic-token',memberId='own-member';
let tokenValue=token,day='2027-01-10',year=2027,calls=[],delay=0,memberIndex=2;
const annualRows=[{member_id:'a',display_name:'Aさん',current_rating:1600,normal_rating:1590,bonus:10,games_played:6,current_rank:'GOLD'},{member_id:'b',display_name:'同名',current_rating:1585,normal_rating:1575,bonus:10,games_played:6,current_rank:'GOLD'},{member_id:memberId,display_name:'同名',current_rating:1585,normal_rating:1575,bonus:10,games_played:5,current_rank:'GOLD'},{member_id:'d',display_name:'<img onerror=bad>',current_rating:1490,normal_rating:1490,bonus:0,games_played:5,current_rank:'GOLD'}];
const weeklyRows=[{place:1,display_name:'Aさん',delta:85,normal_delta:80,gacha_bonus:5,play_count:3},{place:2,display_name:'同名',delta:42,normal_delta:38,gacha_bonus:4,play_count:3},{place:2,display_name:'同名',delta:42,normal_delta:38,gacha_bonus:4,play_count:3},{place:4,display_name:'Dさん',delta:-5,normal_delta:-10,gacha_bonus:5,play_count:1}];
let boardStatus='collecting';
const ctx=vm.createContext({
 console,Intl,Number,String,Date,Math,URLSearchParams,location:{search:''},localStorage:{getItem:()=>tokenValue},document:{getElementById:el},window:{addEventListener(){}},
 crownRatingYear:year,crownCurrentYear:()=>year,crownWeeklyDay:()=>day,crownWeeklyOptions:()=>['2027-01-04'],crownWeeklyLabel:x=>x,crownWeeklySigned:n=>(n>0?'+':'')+n,crownWeeklyStatus:x=>x,
 crownLaunchNotice:(t,m)=>t+' '+m,esc:v=>String(v??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])),
 ratingRank:p=>p.current_rank,init:()=>true,loadMyRatingAnalysis:()=>calls.push({n:'tourGraph'}),loadMyRingRatingAnalysis:()=>calls.push({n:'ringGraph'}),
 renderRingChart(){},renderTournamentRatingChart(){},setTimeout,
 sb:{rpc:async(n,p)=>{calls.push({n,p});if(delay)await new Promise(r=>setTimeout(r,delay));
  if(n==='get_member_by_qr')return {data:tokenValue?[{id:memberId}]:[]};if(n.includes('leaderboard'))return {data:annualRows};
  if(n==='crown_weekly_member_board')return {data:tokenValue?{status:boardStatus,week_start:p.p_week,rows:weeklyRows,my_index:memberIndex}:null};
  if(n==='crown_weekly_board')return {data:{status:boardStatus,week_start:p.p_week,rows:weeklyRows}};
  throw Error(n)}}
});
const code=extract("let crownRankingWeekly=false","function switchTournamentRatingView(view)")+
 extract("async function loadCompetitiveBoard(ring)","async function loadSharedRatingBoard()")+
 extract("function switchPublicRatingMode(mode)","async function loadSharedRingRatingBoard()")+
 extract("let crownWeeklyFormat='tournament',crownWeeklyRun=0;","const crownRewardMeta=");
vm.runInContext(code,ctx);
const run=code=>vm.runInContext(code,ctx);
let count=0;const check=(cond,why)=>{assert.ok(cond,why);count++;console.log('PASS',why)};
(async()=>{
 await run('loadCompetitiveBoard(false)');
 check(el('sharedRatingBoard').innerHTML.includes('#2'),'annual tied member shares rank 2');
 check(el('sharedRatingBoard').innerHTML.includes('ほか 1名（同順位）'),'annual podium preserves ties');
 check(el('crownAllAnnualTour').innerHTML.split('YOU').length===2,'annual exact member id marks one');
 check(!el('crownAllAnnualTour').innerHTML.includes('<img onerror')&&el('crownAllAnnualTour').innerHTML.includes('&lt;img'),'player names escaped');
 check(el('crownAllAnnualTour').innerHTML.includes('lbPlace">4'),'competition ranks not re-numbered');
 run('crownRankingWeekly=true');el('crownWeeklyWeek').value='2027-01-04';await run('crownWeeklyLoad()');
 check(el('crownWeeklyResults').innerHTML.includes('#2')&&el('crownWeeklyResults').innerHTML.includes('+42'),'weekly own index selects tie and signed delta');
 check(el('crownAllWeek').innerHTML.split('YOU').length===2,'same-name private index marks only one row');
 check(el('crownAllWeek').innerHTML.includes('rank-negative')&&el('crownAllWeek').innerHTML.includes('-5'),'weekly negative delta remains negative');
 memberIndex=null;await run('crownWeeklyLoad()');check(el('crownWeeklyResults').innerHTML.includes('参加資格がありません'),'unplayed member is not assigned rank');
 tokenValue='';calls=[];await run('crownWeeklyLoad()');check(!calls.some(x=>x.n==='crown_weekly_member_board'),'unregistered user no private RPC');check(!el('crownAllWeek').innerHTML.includes('YOU'),'no guessed identity');
 day='2026-12-28';calls=[];await run('crownWeeklyLoad()');check(el('crownWeeklyMeta').textContent.includes('開始前')&&calls.length===0,'future week does not query board');
 day='2027-01-10';tokenValue=token;memberIndex=0;boardStatus='confirmed';await run('crownWeeklyLoad()');check(el('crownWeeklyMeta').textContent.includes('confirmed'),'confirmed status retained');
 run('crownRankingFormat="ring";crownRankRefresh()');await new Promise(r=>setTimeout(r,5));check(el('publicRatingRingBtn').attrs['aria-pressed']==='true'&&calls.some(x=>x.n==='ringGraph'),'weekly format and graph connected');check(!el('crownAllPlayers').open,'list closed on selection');
 run('crownRankingWeekly=false;crownRankRefresh()');await new Promise(r=>setTimeout(r,5));check(el('publicRatingRingBtn').attrs['aria-pressed']==='true','format remains selected when switching annual');
 year=2026;run('crownRatingYear=2027');await run('loadCompetitiveBoard(false)');check(el('sharedRatingBoard').innerHTML.includes('開始前'),'future year not calculated');
 // Graph calculations remain independent of the weekly score; test the true ring opening value.
 const rr=vm.runInContext(extract('function crownRingCombinedRows(rows,dates)','function crownRingSetTotal(value)')+'\ncrownRingCombinedRows([{play_date:"2027-01-01",rating_after:1510},{play_date:"2027-02-01",rating_after:1500}],["2027-01-01"])',ctx);
 check(rr[2].rating_before===1511&&rr[2].rating_after===1501,'monthly opening value preserves bonus and prior rating');
 console.log('TOTAL',count);
})().catch(e=>{console.error(e);process.exitCode=1});
