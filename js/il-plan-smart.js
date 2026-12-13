/* InfraLink 3.3.18 — route-aware planning. No AI service required. */
let IL_ROUTE={owner:null,rows:new Map(),pending:new Set(),unavailable:false},IL_PLAN_PROPOSALS=[];
function ilRouteState(){if(IL_ROUTE.owner!==AUTH.id)IL_ROUTE={owner:AUTH.id,rows:new Map(),pending:new Set(),unavailable:false};return IL_ROUTE}
function ilPlanDuration(i){const n=i?.ilPlanDuration;return Number.isInteger(n)&&n>=15&&n<=720?n:Math.round(60*(Number(i?.uren)>0?Number(i.uren):1))}
function ilPlanClock(n){if(!Number.isFinite(n))return '—';n=Math.round(n);return String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0')}
function ilPlanTimeLabel(i){const a=ilPlanMinutes(i.uur);return a===null?'':i.uur+' – '+ilPlanClock(a+ilPlanDuration(i))}
function ilPlanLocation(i,arrival=false){if(!i||i.kind!=='vak')return null;const p=arrival&&ilTransportOrder(i)?{lat:i.ilPickupLat,lng:i.ilPickupLng,adres:i.ilPickup}:i;return ilLocation(p)||String(p.adres||'').trim()?{lat:p.lat,lng:p.lng,adres:String(p.adres||'').trim()}:null}
function ilPlanGeoKey(p){return p?JSON.stringify([p.lat??null,p.lng??null,p.adres.trim().toLowerCase()]):''}
function ilPlanRouteKey(a,b){return JSON.stringify([a.id,b.id,ilPlanGeoKey(ilPlanLocation(a)),ilPlanGeoKey(ilPlanLocation(b,true))])}
function ilPlanDistance(a,b){if(!ilLocation(a)||!ilLocation(b))return null;const rad=x=>x*Math.PI/180,dl=rad(b.lat-a.lat),dg=rad(b.lng-a.lng);const q=Math.sin(dl/2)**2+Math.cos(rad(a.lat))*Math.cos(rad(b.lat))*Math.sin(dg/2)**2;return 12742*Math.asin(Math.sqrt(Math.min(1,q)))}
function ilPlanLeg(a,b,lookup=true){
 const p=ilPlanLocation(a),q=ilPlanLocation(b,true);if(!p||!q)return {minutes:null,source:'missing'};
 if(ilPlanGeoKey(p)===ilPlanGeoKey(q)||(ilLocation(p)&&ilLocation(q)&&p.lat===q.lat&&p.lng===q.lng)||((!ilLocation(p)||!ilLocation(q))&&p.adres&&p.adres.toLowerCase()===q.adres.toLowerCase()))return {minutes:0,source:'same'};
 const st=ilRouteState(),key=ilPlanRouteKey(a,b),cached=st.rows.get(key);if(cached&&Date.now()-cached.at<15*60000&&cached.source==='road')return cached;
 if(lookup&&!st.unavailable&&!st.pending.has(key)&&(!cached||Date.now()-cached.at>=15*60000)&&st.pending.size<8){st.pending.add(key);ilPlanFetchLeg(st,key,a.id,b.id)}
 const km=ilPlanDistance(p,q);return km===null?{minutes:null,source:'missing'}:{minutes:Math.max(5,Math.ceil((km*1.35/45*60+5)/5)*5),source:'estimate'};
}
async function ilPlanFetchLeg(st,key,from,to){
 try{
  const {data}=await SB.auth.getSession();if(!data?.session?.access_token||ilRouteState()!==st)return;
  const r=await fetch('/api/planning-route',{method:'POST',headers:{'Content-Type':'application/json','Authorization':'Bearer '+data.session.access_token},body:JSON.stringify({from,to}),signal:AbortSignal.timeout(12000)});
  if(r.status===503||r.status===404||r.status===429){st.unavailable=true;return}
  if(!r.ok){st.rows.set(key,{minutes:null,source:'unavailable',at:Date.now()});return}
  const v=await r.json();if(!Number.isFinite(v.minutes)||v.minutes<0||v.minutes>1440)throw Error('Ongeldige route');
  if(ilRouteState()===st){st.rows.set(key,{minutes:Math.ceil(v.minutes),source:'road',at:Date.now()});if(st.rows.size>300)st.rows.delete(st.rows.keys().next().value)}
 }catch(e){if(ilRouteState()===st)st.unavailable=true}
 finally{st.pending.delete(key);if(ilRouteState()===st&&['planning','home','todo'].includes(V.tab)){clearTimeout(st.refresh);st.refresh=setTimeout(()=>softRender(),200)}}
}
function ilPlanRouteReset(){const s=ilRouteState();s.unavailable=false;s.rows.clear();render()}
function ilPlanDayStats(items,lookup=true){
 const sorted=items.slice().sort((a,b)=>(ilPlanMinutes(a.uur)??9999)-(ilPlanMinutes(b.uur)??9999)||(a.volg??1e9)-(b.volg??1e9)||String(a.id).localeCompare(String(b.id)));
 const tasks=sorted.filter(i=>i.kind==='vak'),timed=tasks.filter(i=>ilPlanMinutes(i.uur)!==null),untimed=tasks.filter(i=>ilPlanMinutes(i.uur)===null),legs=[];
 const order=[...timed,...untimed];
 for(let k=1;k<order.length;k++){
  const a=order[k-1],b=order[k],leg=ilPlanLeg(a,b,lookup),start=ilPlanMinutes(a.uur),next=ilPlanMinutes(b.uur),end=start===null?null:start+ilPlanDuration(a);
  legs.push({...leg,from:a,to:b,start:end,conflict:end!==null&&next!==null&&next>=end&&leg.minutes>0&&end+leg.minutes>next});
 }
 const work=sorted.reduce((a,i)=>a+ilPlanDuration(i),0),travel=legs.reduce((a,l)=>a+(l.minutes??0),0),unknown=legs.filter(l=>l.minutes===null).length,estimate=legs.some(l=>l.source==='estimate');
 const first=sorted.find(i=>ilPlanMinutes(i.uur)!==null),allTimed=sorted.filter(i=>ilPlanMinutes(i.uur)!==null),finish=allTimed.length?Math.max(...allTimed.map(i=>ilPlanMinutes(i.uur)+ilPlanDuration(i))):null;
 return {work,travel,total:work+travel,unknown,estimate,legs,first,finish,untimed:untimed.length};
}
function ilPlanTravelText(s){return hourText(s.travel/60)+' u reistijd'+(s.estimate?' (raming)':'')+(s.unknown?' · '+s.unknown+' onbekend':'')+(s.legs.some(l=>l.source==='road')?' · Google Maps':'')}
function ilPlanRowLoad(list){return ilPlanDayStats(list,false).total/60}
function ilPlanDropTime(e,k,d,start,span){e.preventDefault();const id=e.dataTransfer.getData('text/plain'),i=qsPlanItem(id),rect=e.currentTarget.getBoundingClientRect();if(!i||!ilPlanCanMove(i)||i.kind!=='vak')return;const min=Math.max(0,Math.min(1425,Math.round((start+(e.clientX-rect.left)/rect.width*span)/15)*15));V.ilPlanTarget={k,d,h:ilPlanClock(min)};toewijzen(id)}
function ilPlanTapTime(e,k,d,start,span){if(e.target!==e.currentTarget)return;const rect=e.currentTarget.getBoundingClientRect(),min=Math.max(0,Math.min(1425,Math.round((start+(e.clientX-rect.left)/rect.width*span)/15)*15));assignPick({k,d,h:ilPlanClock(min)})}
function ilPlanTaskMenu(id){const i=qsPlanItem(id);if(!i)return;if(i.kind==='plan')return wbOpen(id);
 modal('<h3>'+esc(ilPlanTitle(i))+'</h3><div class="mut">'+esc(proj(i.pid)?.naam||'')+'</div><p>'+esc(i.adres||'Geen adres')+'</p>'+ilPlanDue(i,i.gepland)+'<p>'+esc(ilPlanTimeLabel(i)||'Zonder startuur')+' · '+hourText(ilPlanDuration(i)/60)+' u</p><button class="btn big" onclick="opsWorkDetail('+ilArg(id)+')">Opdracht bekijken</button>'+(ilPlanCanMove(i)?'<button class="btn sec big" onclick="wbOpen('+ilArg(id)+')">Planning aanpassen</button>'+(i.genomen?'<button class="btn sec big" onclick="ilPlanUnassign('+ilArg(id)+')">Uit planning halen</button>':''):'')+'<button class="btn sec big" onclick="closeModal()">Sluiten</button>');
}
async function ilPlanUnassign(id){if(!isBeheer()||!ilPlanCanMove(qsPlanItem(id)))return;if(!await ask('Deze opdracht opnieuw bij In te plannen zetten?','Uit planning halen'))return;try{await qsStage(id,clearAssignment());closeModal();toast('Opdracht terug bij In te plannen')}catch(e){planError(e)}}
function ilPlanDurationInput(v){return '<label>Geplande duur</label><select onchange="ASG.duration=Number(this.value);asgRender()">'+Array.from({length:48},(_,k)=>(k+1)*15).map(n=>'<option value="'+n+'" '+(n===ASG.duration?'selected':'')+'>'+hourText(n/60)+' u</option>').join('')+'</select><div class="mut">Geschatte werkduur van de werfleider blijft behouden.</div>'}
function ilPlanWorkerDay(items,day){if(!items.length)return '';const s=ilPlanDayStats(items),first=s.first,road=s.legs.filter(l=>l.minutes!==null&&l.minutes>0),unknown=s.unknown;
 return '<section class="card il-day-start"><div class="mut">Jouw werkdag · '+esc(fmtDay(day))+'</div><h3>'+(first?(s.untimed?'Eerste vastgelegde start om ':'Start om ')+esc(first.uur):'Startuur nog niet vastgelegd')+'</h3><div class="mut">'+items.length+' opdrachten · '+hourText(s.work/60)+' u gepland werk'+(s.travel?' · '+esc(ilPlanTravelText(s)):'')+'</div>'+(s.untimed?'<div class="mut">'+s.untimed+' opdracht(en) zonder startuur</div>':'')+(s.finish!==null?'<div>Laatste gepland einde: '+ilPlanClock(s.finish)+'</div>':'')+road.map(l=>'<div class="il-worker-leg"><span>Rit naar '+esc(l.to.adres||ilPlanTitle(l.to))+'</span><b>'+l.minutes+' min'+(l.source==='estimate'?' (raming)':'')+'</b></div>').join('')+(unknown?'<div class="mut">Niet alle rijtijden konden worden berekend.</div>':'')+'</section>';
}
/* Deterministic suggestions: conservative, never changes sent work, only stage after acceptance.
   Use actual assigned machine, date, work type, dependency and free capacity; GPS fallback is labelled. */
function ilPlanSkillMatch(i,j){return i.taak===j.taak&&String(i.ilDrillType||'')===String(j.ilDrillType||'')&&String(i.zaagType||'')===String(j.zaagType||'')&&String(i.ilMachineId||i.qsMachine||'')===String(j.ilMachineId||j.qsMachine||'')}
function ilPlanAssistantEligible(i,day,fleet){return i.kind==='vak'&&i.taak&&!i.gedaan&&!i.genomen&&!i.gepland&&!i.qsHold&&!i.qsReplanRequested&&ilPlanCanMove(i)&&proj(i.pid)?.status==='open'&&!sigWacht(i)&&!i.ilPlaceId&&!i.ilRemoveId&&!i.ilSignalFor&&i.taak!=='Signalisatie'&&i.taak!=='Transport'&&!ilMachineProblem(i,day,fleet)&&ilPlanLocation(i)}
function ilPlanSuggest(items,rows,days,fleet,lookup=true){
 const suggestions=[],taken=new Set(),machineDays=new Set();
 const pool=items.filter(i=>i.kind==='vak'&&ilPlanFiltered(i)).sort(ilPlanSort);
 for(const day of days.filter(d=>d>=todayISO()))for(const r of rows.filter(r=>['uitvoerder','zelfstandige'].includes(r.role)&&r.status==='approved')){
  if(suggestions.length>=8)break;const cap=opsCapacityFor(r.ids,day)*60;if(cap<60)continue;
  const existing=items.filter(i=>(i.kind==='vak'&&i.gepland===day&&ilAssignedAny(i,r.ids))||(i.kind==='plan'&&i.datum===day&&r.ids.includes(i.voor||i.door)));
  // Never invent a start time or place work around an uncertain existing schedule.
  if(existing.some(i=>ilPlanMinutes(i.uur)===null)||existing.some(i=>i.kind==='plan'))continue;
  const stat=ilPlanDayStats(existing,lookup);if(stat.unknown||stat.total>=cap)continue;
  const ordered=existing.slice().sort((a,b)=>ilPlanMinutes(a.uur)-ilPlanMinutes(b.uur)),last=ordered[ordered.length-1],base=last?Math.max(...ordered.map(i=>ilPlanMinutes(i.uur)+ilPlanDuration(i))):null;
  let left=cap-stat.total,prev=last,start=base,work=0,travel=0,estimate=stat.estimate,group=[];
  const candidates=pool.filter(i=>!taken.has(i.id)&&ilPlanAssistantEligible(i,day,fleet)&&(!i.qsDesiredDate||i.qsDesiredDate<=ilFleetDateAdd(day,7)));
  const seed=last?candidates.find(i=>ilPlanSkillMatch(i,last)):candidates[0];if(!seed)continue;
  const machine=seed.ilMachineId||seed.qsMachine||'';
  if(machine&&(machineDays.has(machine+'|'+day)||items.some(i=>i.gepland===day&&i.genomen&&!ilAssignedAny(i,r.ids)&&(i.ilMachineId||i.qsMachine||i.ilTransportMachineId)===machine)))continue;
  const compatible=candidates.filter(i=>ilPlanSkillMatch(i,seed));
  while(compatible.length&&group.length<12){
   const ranked=compatible.map(i=>({i,leg:prev?ilPlanLeg(prev,i,lookup):{minutes:0,source:'same'}})).filter(x=>x.leg.minutes!==null&&ilPlanDuration(x.i)+x.leg.minutes<=left).sort((a,b)=>Number(!!b.i.spoed)-Number(!!a.i.spoed)||a.leg.minutes-b.leg.minutes||ilPlanSort(a.i,b.i));
   if(!ranked.length)break;const {i,leg}=ranked[0];if(start!==null&&start+leg.minutes+ilPlanDuration(i)>1440)break;
   if(start!==null)start+=Math.ceil(leg.minutes/15)*15;
   if(start!==null&&start+ilPlanDuration(i)>1440)break;
   const allocated=ilPlanDuration(i)+(start===null?leg.minutes:Math.ceil(leg.minutes/15)*15);if(allocated>left)break;
   group.push({id:i.id,h:start===null?null:ilPlanClock(start),duration:ilPlanDuration(i),travel:leg.minutes});if(start!==null)start+=ilPlanDuration(i);left-=allocated;work+=ilPlanDuration(i);travel+=leg.minutes;estimate=estimate||leg.source==='estimate';prev=i;compatible.splice(compatible.indexOf(i),1);
  }
  if(group.length<2&&!(last&&group.length))continue;
  group.forEach(x=>taken.add(x.id));if(machine)machineDays.add(machine+'|'+day);
  suggestions.push({day,person:r.k,name:r.naam,items:group,work,travel,estimate,title:ilPlanTitle(seed),existing:existing.length});
 }
 return suggestions;
}
function ilPlanAssistantPanel(items,rows,days,fleet){
 const upcoming=items.filter(i=>i.kind==='vak'&&!i.gedaan&&(!i.genomen||!i.gepland)&&ilPlanFiltered(i)&&ilDesiredDateValid(i.qsDesiredDate)&&i.qsDesiredDate<=ilFleetDateAdd(todayISO(),7)).length;
 const count=items.filter(i=>i.kind==='vak'&&!i.gedaan&&(!i.genomen||!i.gepland)&&ilPlanFiltered(i)).length;
 return '<div class="card il-assistant"><div class="row"><div class="col"><b>✦ InfraLink Assistent</b><div class="mut">'+count+' openstaande opdrachten · '+upcoming+' met gewenste datum binnen 7 dagen of verstreken</div></div><button class="btn sec sm" onclick="ilPlanAssistantOpen()">Slim plannen</button></div><div class="mut">Bundelt gelijksoortig werk, houdt rekening met reistijd en kijkt vooruit. Jij beslist.</div></div>';
}
function ilPlanAssistantOpen(){
 if(!isBeheer())return;const d=V.ilPlanDate||todayISO(),days=ilPlanDates(d,V.ilPlanMode==='day'?'day':'week').filter(x=>V.ilPlanMode==='day'||V.ilPlanWeekend||new Date(x+'T12:00:00Z').getUTCDay()%6!==0),rows=wbRows().filter(r=>!V.ilPlanPerson||r.k===V.ilPlanPerson);
 IL_PLAN_PROPOSALS=ilPlanSuggest(qsPlanItems(),rows,days,ilFleetData(),true);
 modal('<h3>✦ Slim plannen</h3><p class="mut">Voorstellen voor '+esc(fmtDay(days[0]||d))+' – '+esc(fmtDay(days[days.length-1]||d))+'. Alleen nog niet ingeplande opdrachten; controleer competenties en eventuele noodzakelijke extra uitvoerders. Reistijden tussen opdrachten, exclusief depot en pauzes.</p>'+IL_PLAN_PROPOSALS.map((p,n)=>'<section class="card"><b>'+esc(p.title)+' · '+esc(p.name)+'</b><div class="mut">'+esc(fmtDay(p.day))+' · '+p.items.length+' opdrachten · '+hourText(p.work/60)+' u werk + '+p.travel+' min rijtijd'+(p.estimate?' (raming)':'')+'</div>'+p.items.map(x=>{const i=qsPlanItem(x.id);return '<div class="il-assist-order">'+esc(x.h||'Zonder startuur')+' · '+esc(proj(i.pid)?.naam||'')+' · '+esc(i.adres||'GPS')+' · '+hourText(x.duration/60)+' u</div>'}).join('')+'<button class="btn ok big" onclick="ilPlanAccept('+n+')">Voorstel inplannen</button></section>').join('')+(!IL_PLAN_PROPOSALS.length?'<p>Geen veilige combinatie gevonden met de beschikbare gegevens. Controleer locatie, machines en vrije uren of kies een andere week.</p>':'')+'<button class="btn sec big" onclick="ilPlanAssistantOpen()">Voorstellen vernieuwen</button><button class="btn sec big" onclick="closeModal()">Sluiten</button>');
}
async function ilPlanAccept(n){
 const p=IL_PLAN_PROPOSALS[n],st=qsPlanState();if(!p||!isBeheer()||st.busy||st.state!=='ready')return;
 const r=wbRows().find(x=>x.k===p.person);if(!r)return toast('Medewerker niet beschikbaar');
 const wanted=new Set(p.items.map(x=>x.id)),fresh=ilPlanSuggest(qsPlanItems().filter(i=>i.genomen||i.gepland||i.kind!=='vak'||wanted.has(i.id)),[r],[p.day],ilFleetData(),false).find(x=>JSON.stringify(x.items)===JSON.stringify(p.items));if(!fresh)return toast('Voorstel gewijzigd. Vernieuw eerst.');
 const owner=AUTH.id;if(!await ask(p.items.length+' opdrachten inplannen bij '+p.name+' op '+fmtDay(p.day)+'? Deze worden nog niet verstuurd.','Inplannen'))return;if(AUTH.id!==owner||!isBeheer())return;
 let nDone=0;
 for(const x of p.items){try{const i=qsPlanItem(x.id);if(!i||i.genomen||i.gepland||!ilPlanAssistantEligible(i,p.day,ilFleetData()))throw Error('Opdracht gewijzigd');await qsStage(x.id,{genomen:r.ids[0],genomenNaam:r.naam,genomenOp:Date.now(),gepland:p.day,uur:x.h,ilPlanDuration:x.duration,toegewezenDoor:AUTH.id,toegewezenNaam:myName(),volg:1000+nDone,ingeschreven:null,inschrGezien:null});nDone++}catch(e){break}}
 closeModal();toast(nDone+' van '+p.items.length+' opdrachten ingepland. Controleer de kalender. Nog niet verstuurd.');
}

function ilPlanUpdateEnd(){const e=document.getElementById('il-plan-end');if(e&&ASG)e.textContent=ASG.h&&ilPlanMinutes(ASG.h)!==null?'Gepland einde: '+ilPlanClock(ilPlanMinutes(ASG.h)+ASG.duration):''}
/* Explain conflicts and propose another slot without automatically moving other work. */
function ilPlanSignalTimeIssues(items,ids){
 const selected=new Set(ids),out=[];
 for(const {work,signal,action} of ilSignalEdges(items)){
  if(!selected.has(work.id)&&!selected.has(signal.id))continue;
  const before=action==='plaatsen'?signal:work,after=action==='plaatsen'?work:signal;
  if(before.gedaan||after.gedaan)continue;
  const d=before.gepland,e=after.gepland;
  if(!d||!e)continue;
  const a=ilPlanMinutes(before.uur),b=ilPlanMinutes(after.uur);
  if(d>e||(d===e&&a!==null&&b!==null&&a+ilPlanDuration(before)>b)){
   out.push({before,after,message:ilPlanTitle(before)+' moet klaar zijn vóór '+ilPlanTitle(after)+'.'});
  }
 }
 return out;
}
function ilPlanAssignmentIssues(st,g,team,day,h=st.h,lookup=true,context=null){
 const ids=st.ids,add=ids.map(id=>({...qsPlanItem(id),genomen:g.ids[g.ids.length-1],gepland:day,...(ids.length===1?{uur:h||null,ilPlanDuration:st.duration}:{uur:null})})),selected=new Set(ids);
 const all=context?.all||qsPlanItems(),lists=context?.lists||[g,...team].map(r=>({r,base:dagItems(r.ids,r.naam,day,ids),cap:opsCapacityFor(r.ids,day)}));
 const issues=[],push=(kind,name,message,items=[])=>issues.push({kind,name,message,items});
 for(const {r,base,cap} of lists){
  if(!cap){push('absence',r.naam,'Niet beschikbaar op '+fmtDay(day));continue}
  const list=[...base,...add],s=ilPlanDayStats(list,lookup);
  if(s.total>cap*60)push('capacity',r.naam,hourText(s.total/60)+' / '+cap+' u ingepland inclusief rijtijd');
  for(const a of add){
   const start=ilPlanMinutes(a.uur);if(start===null)continue;
   for(const b of base){const bs=ilPlanMinutes(b.uur);if(bs!==null&&start<bs+ilPlanDuration(b)&&start+ilPlanDuration(a)>bs)push('overlap',r.naam,'Er staat al een opdracht op dit tijdstip.',[b])}
  }
  for(const l of s.legs.filter(l=>selected.has(l.from.id)||selected.has(l.to.id))){
   if(l.conflict)push('travel',r.naam,'Er is '+l.minutes+' min reistijd nodig, maar slechts '+(ilPlanMinutes(l.to.uur)-l.start)+' min vrij'+(l.source==='estimate'?' (raming).':'.'),[l.from,l.to]);
   if(l.minutes===null)push('unknown',r.naam,'Reistijd tussen deze opdrachten is onbekend.',[l.from,l.to]);
  }
 }
 const effective=[...all.filter(i=>!selected.has(i.id)),...add];
 const dateProblem=ilSignalPlanningProblem(effective,ids);
 if(dateProblem)push('signal','',''+dateProblem);
 for(const x of ilPlanSignalTimeIssues(effective,ids))push('signal','',x.message,[x.before,x.after]);
 // Existing same-machine jobs on another crew must also be considered when proposing an alternative.
 for(const a of add){
  const machine=a.ilTransportMachineId||a.ilMachineId;if(!machine)continue;
  for(const b of effective){if(b.id===a.id||b.gedaan||!b.genomen||b.gepland!==day||(b.ilTransportMachineId||b.ilMachineId)!==machine)continue;
   const x=ilPlanMinutes(a.uur),y=ilPlanMinutes(b.uur);
   if(x===null||y===null||x<y+ilPlanDuration(b)&&x+ilPlanDuration(a)>y)push('machine','','Mogelijke dubbele machineplanning.',[b]);
  }
 }
 const unique=new Map(issues.map(x=>[JSON.stringify([x.kind,x.name,x.message,x.items.map(i=>i.id)]),x]));
 return [...unique.values()];
}
function ilPlanAlternative(st,g,team,day,context){
 if(st.ids.length!==1||ilPlanMinutes(st.h)===null)return null;
 const start=ilPlanMinutes(st.h),last=1440-st.duration;
 // Prefer next available slot. Earlier free slots are a fallback, never move other work.
 const times=[];for(let t=Math.ceil((start+1)/15)*15;t<=last;t+=15)times.push(t);for(let t=Math.floor((start-1)/15)*15;t>=0;t-=15)times.push(t);
 for(const t of times){
  // Do not suggest starting before 05:00, unless the planner originally selected an earlier time.
  if(t<Math.min(300,start))continue;
  const h=ilPlanClock(t),issues=ilPlanAssignmentIssues(st,g,team,day,h,false,context);
  if(!issues.length)return h;
 }
 return null;
}
function ilPlanIssueSignature(issues){return JSON.stringify(issues.map(x=>[x.kind,x.name,x.message,x.items.map(i=>[i.id,i.uur,i.gepland,ilPlanDuration(i)])]))}
function ilPlanConflictDialog(st,issues,alternative){
 const hard=issues.some(x=>x.kind==='signal'||x.kind==='absence'),first=issues.some(x=>x.kind==='overlap')?'Tijdsoverlapping':issues.some(x=>x.kind==='signal')?'Volgorde van opdrachten':issues.some(x=>x.kind==='travel')?'Onvoldoende reistijd':'Planning controleren';
 const i=st.ids.length===1?qsPlanItem(st.ids[0]):null;
 const details=issues.map(x=>'<div class="il-plan-conflict-item"><b>'+esc(x.name?x.name+' · ':'')+esc(({overlap:'Tijdsoverlap',travel:'Reistijd',unknown:'Onbekende rijtijd',capacity:'Capaciteit',absence:'Afwezig',signal:'Signalisatie',machine:'Machine'})[x.kind])+'</b><div>'+esc(x.message)+'</div>'+x.items.map(v=>'<div class="mut">'+esc(ilPlanTitle(v)||v.titel||'Opdracht')+' · '+esc(proj(v.pid)?.naam||'')+' · '+esc(ilPlanTimeLabel(v)||'Zonder startuur')+'</div>').join('')+'</div>').join('');
 modal('<h3>'+first+'</h3>'+details+(alternative?'<div class="card il-plan-alternative"><b>✦ Voorgesteld tijdstip</b><div class="mut">'+esc(i?ilPlanTitle(i):'Opdracht')+' · '+esc(fmtDay(st.d))+'</div><h2>'+esc(alternative)+' – '+ilPlanClock(ilPlanMinutes(alternative)+st.duration)+'</h2><div class="mut">Beschikbaar voor het volledige team, rekening houdend met bekende of geraamde rijtijd en gekoppelde opdrachten.</div></div><button class="btn ok big" id="il-use-alternative">Voorgesteld tijdstip gebruiken</button>':'<p class="mut">Geen passend alternatief gevonden op deze dag. Pas de datum, uitvoerder of tijd aan.</p>')+(!hard?'<button class="btn sec big" id="il-keep-time">Toch inplannen</button>':'')+'<button class="btn sec big" id="il-edit-time">Planning aanpassen</button>','nobg');
 const signature=ilPlanIssueSignature(issues);
 if(alternative)document.getElementById('il-use-alternative').onclick=()=>{if(ASG!==st||st.busy)return;st.h=alternative;asgGo()};
 if(!hard)document.getElementById('il-keep-time').onclick=()=>{if(ASG!==st||st.busy)return;asgGo(signature)};
 document.getElementById('il-edit-time').onclick=()=>{if(ASG===st&&!st.busy)asgRender()};
}
function ilPlanCheckAssignment(st,g,team,day,accepted=null){
 const context={all:qsPlanItems(),lists:[g,...team].map(r=>({r,base:dagItems(r.ids,r.naam,day,st.ids),cap:opsCapacityFor(r.ids,day)}))};
 const issues=ilPlanAssignmentIssues(st,g,team,day,st.h,true,context);
 if(!issues.length)return true;
 const hard=issues.some(x=>x.kind==='signal'||x.kind==='absence');
 if(!hard&&accepted===ilPlanIssueSignature(issues))return true;
 const alternative=ilPlanAlternative(st,g,team,day,context);ilPlanConflictDialog(st,issues,alternative);return false;
}
