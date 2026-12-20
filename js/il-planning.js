/* InfraLink 3.3 — management planning, by day/week/month, touch and mouse. */
function ilPlanMonday(d){const a=new Date(d+'T12:00:00Z');return ilFleetDateAdd(d,-((a.getUTCDay()+6)%7))}
function ilPlanDates(d,mode){if(mode==='day')return [d];if(mode==='month'){const a=d.slice(0,7)+'-01',b=new Date(a+'T12:00:00Z');b.setUTCMonth(b.getUTCMonth()+1);const n=Math.round((b-Date.parse(a+'T12:00:00Z'))/86400000);return Array.from({length:n},(_,i)=>ilFleetDateAdd(a,i))}return Array.from({length:7},(_,i)=>ilFleetDateAdd(ilPlanMonday(d),i))}
function ilPlanMinutes(s){const m=/^([01]\d|2[0-3]):([0-5]\d)$/.exec(String(s||''));return m?Number(m[1])*60+Number(m[2]):null}
function ilPlanOverlap(items,start,hrs){const a=ilPlanMinutes(start),b=a+60*hrs;if(a===null)return false;return items.some(x=>{const t=ilPlanMinutes(x.uur);return !x.gedaan&&t!==null&&t<b&&t+60*urenVan(x)>a})}
function ilPlanStep(n){const mode=V.ilPlanMode||'week',d=V.ilPlanDate||todayISO();if(mode==='month'){const a=new Date(d.slice(0,7)+'-01T12:00:00Z');a.setUTCMonth(a.getUTCMonth()+n);V.ilPlanDate=a.toISOString().slice(0,10)}else V.ilPlanDate=ilFleetDateAdd(d,n*(mode==='day'?1:7));render()}
function ilPlanSelect(mode){V.ilPlanMode=mode;render()}
function ilPlanFocusToggle(){V.ilPlanFocus=!V.ilPlanFocus;render()}
function ilPlanBacklogInitiallyClosed(){return typeof window!=='undefined'&&window.matchMedia('(max-width:1050px)').matches}
function ilPlanFiltered(i){const q=String(V.ilPlanSearch||'').trim().toLowerCase();return (!V.ilPlanProject||i.pid===V.ilPlanProject)&&(!V.ilPlanType||i.taak===V.ilPlanType)&&(!q||[proj(i.pid)?.naam,i.adres,i.ilPickup,i.taak,ilPlanTitle(i),i.titel,i.qsDesiredDate].join(' ').toLowerCase().includes(q))}
function ilPlanDueState(i,today=todayISO()){const d=i.qsDesiredDate;return !ilDesiredDateValid(d)?'missing':d<today?'late':d===today?'today':'future'}
function ilPlanDue(i,day=null){if(i.kind!=='vak')return '';const state=ilPlanDueState(i),late=!i.gedaan&&state==='late',after=!i.gedaan&&day&&i.qsDesiredDate&&day>i.qsDesiredDate;return '<small class="il-plan-due '+(late||after?'il-plan-warning':'')+'">'+(state==='missing'?'Gewenste datum ontbreekt':'Gewenst: '+esc(fmtDay(i.qsDesiredDate)))+(late?' · Verstreken':after?' · Later gepland':state==='today'&&!i.gedaan?' · Vandaag':'')+'</small>'}
function ilPlanPoolMatch(i,filter,day,today=todayISO()){const d=i.qsDesiredDate,valid=ilDesiredDateValid(d),start=ilPlanMonday(day),end=ilFleetDateAdd(start,6);return filter==='urgent'?!!i.spoed:filter==='late'?valid&&d<today:filter==='week'?valid&&d>=start&&d<=end:filter==='later'?valid&&d>end:filter==='missing'?!valid:true}
function ilPlanSort(a,b){const rank=i=>i.spoed?0:ilPlanDueState(i)==='late'?1:2;return rank(a)-rank(b)||String(a.qsDesiredDate||'9999').localeCompare(String(b.qsDesiredDate||'9999'))}
function ilPlanTitle(i){return i.taak==='Voegvullen'&&i.zagen&&i.zaagType==='breed'?'Voegvullen + breedzagen':ilOrderTitle(i)}
function ilPlanState(i){return i.gedaan?'done':i.qsHold||i.qsReplanRequested||(i.kind==='vak'&&sigWacht(i))?'problem':i.startOp&&!i.eindOp||ilCrewActive(i).length?'active':'waiting'}
function ilPlanStateLabel(i){return ({done:'Afgewerkt',problem:'Probleem / wacht',active:'In uitvoering',waiting:'Nog te starten'})[ilPlanState(i)]}
function ilPlanCanMove(i){return !!i&&!i.gedaan&&!(i.startOp&&!i.eindOp)&&!ilCrewActive(i).length}
function ilPlanHours(i){return urenVan(i)*(i.kind==='vak'&&i.genomen?1+ilCrewIds(i).length:1)}
function ilPlanPersonLoad(g,day,ids,extra,selected){const base=dagItems(g.ids,g.naam,day,ids),used=ilPlanDayStats(base,false).total/60,cap=opsCapacityFor(g.ids,day),add=ids.map(id=>({...qsPlanItem(id),...(ids.length===1&&ASG?{uur:ASG.h||null,ilPlanDuration:ASG.duration}:{uur:null})})),stats=selected?ilPlanDayStats([...base,...add],false):null,after=selected?stats.total/60:used;return '<span class="il-plan-person-load '+(cap===0||after>cap?'overbooked':'')+'"><small>'+esc(cap===0?'Afwezig':hourText(Math.max(0,cap-used))+' u vrij')+' · '+hourText(after)+' / '+hourText(cap)+' u'+(selected?' na toewijzing':'')+(stats?.unknown?' · rit onbekend':stats?.estimate?' · rit geraamd':'')+'</small><span class="il-plan-meter"><i style="width:'+(cap?Math.min(100,100*after/cap):after?100:0)+'%"></i></span></span>'}
function ilPlanFollow(items,dates,rows){const ids=rows.flatMap(r=>r.ids),L=items.filter(i=>i.kind==='vak'&&i.genomen&&dates.includes(i.gepland)&&ilPlanFiltered(i)&&ilAssignedAny(i,ids)),count={done:0,active:0,waiting:0,problem:0};L.forEach(i=>count[ilPlanState(i)]++);return '<div class="card"><div class="row"><b class="col">Opvolging · '+L.length+' opdrachten</b><span class="mut">'+hourText(L.reduce((a,i)=>a+ilPlanHours(i),0))+' manuren</span></div><div class="il-plan-kpis">'+Object.entries(count).map(([k,n])=>'<div class="il-plan-kpi '+k+'"><b>'+n+'</b><small>'+({done:'Afgewerkt',active:'In uitvoering',waiting:'Nog te starten',problem:'Probleem / wacht'})[k]+'</small></div>').join('')+'</div>'+L.filter(i=>ilPlanState(i)==='problem').map(i=>'<div class="row il-plan-problem"><div class="col"><b>'+esc(ilPlanTitle(i))+'</b><div class="mut">'+esc(proj(i.pid)?.naam||'')+' · '+esc(i.qsHoldReason||i.terugReden||'Wacht op gekoppelde werkzaamheden')+'</div></div><button class="btn sec sm" onclick="opsWorkDetail('+ilArg(i.id)+')">Open</button></div>').join('')+'</div>'}

function ilPlanPool(items,filter=V.ilPlanPoolFilter||'all'){const q=String(V.wbq||'').toLowerCase().trim();return items.filter(i=>i.kind==='vak'&&i.taak&&!i.gedaan&&(!i.genomen||!i.gepland)&&proj(i.pid)?.status==='open'&&ilPlanFiltered(i)&&ilPlanPoolMatch(i,filter,V.ilPlanDate||todayISO())&&(!q||[proj(i.pid)?.naam,i.taak,i.adres,i.nota,ilPlanTitle(i),i.qsDesiredDate].join(' ').toLowerCase().includes(q))).sort(ilPlanSort)}
function ilMachineProblem(i,day,data){
 if(!i.ilMachineId||!day)return '';if(!data)return 'Machinecontrole niet beschikbaar';
 const m=data.machines.find(x=>x.id===i.ilMachineId);if(!m||m.state!=='available')return 'Machine niet beschikbaar';
 const rentals=data.rentals.filter(r=>r.machine_id===i.ilMachineId&&['reserved','active'].includes(r.status));
 if(rentals.some(r=>r.status==='active'&&r.end_date<(typeof todayISO==='function'?todayISO():day)&&r.project_id!==i.pid))return 'Machine nog bij ander project';
 const r=rentals.find(r=>r.project_id===i.pid&&(r.actual_start||r.start_date)<=day&&r.end_date>=day);if(!r)return 'Geen machineplanning voor dit project / deze dag';
 if(r.inbound_order_id&&typeof RAW!=='undefined'){
  const t=(typeof qsPlanItem==='function'?qsPlanItem(r.inbound_order_id):null)||RAW.items.find(x=>x.id===r.inbound_order_id);
  if(!t||t.qsDeletedAt||t.ilRetired)return 'Gekoppeld transport ontbreekt';
  if(!t.gedaan){if(!t.gepland||!t.genomen)return 'Machinetransport nog te plannen';if(t.gepland>day)return 'Machine komt pas na de opdracht aan';if(t.gepland===day){const a=ilPlanMinutes(t.uur),b=ilPlanMinutes(i.uur);if(a===null||b===null)return 'Controleer aankomsttijd machine';if(a+ilPlanDuration(t)>b)return 'Machine komt te laat aan';}}
 }else if(day<=(typeof todayISO==='function'?todayISO():day)&&r.status==='reserved'&&m.current_project_id!==i.pid)return 'Aankomst machine nog niet geregistreerd';
 return '';
}
function ilPlanCard(i,day,data,all=[]){
 const p=proj(i.pid),title=i.kind==='plan'?i.titel:ilPlanTitle(i),problem=ilMachineProblem(i,day,data),over=!!i.uur&&ilPlanOverlap(all.filter(x=>x.id!==i.id),i.uur,urenVan(i)),move=ilPlanCanMove(i),state=ilPlanState(i);
 return '<div class="il-plan-card-wrap"><button class="il-plan-task '+(i.qsConcept?'is-concept ':'')+(i.gedaan?'is-done ':'')+(i.taak==='Boren'?'is-boring':i.taak==='Signalisatie'?'is-signal':i.taak==='Voegvullen'?'is-fill':i.taak==='Zagen'?'is-saw':i.taak==='Transport'?'is-transport':i.taak==='Werfwerkzaamheden'?'is-site':'is-other')+'" data-id="'+esc(i.id)+'" draggable="'+move+'" ondragstart="event.dataTransfer.setData(\'text/plain\',this.dataset.id)" onclick="ilPlanTaskMenu(this.dataset.id)"><b>'+esc(title||'Agenda')+'</b><small>'+esc(p?.naam||'')+'</small>'+(i.adres?'<small>'+esc(i.adres)+'</small>':'')+(i.ilPickup?'<small>Ophalen: '+esc(i.ilPickup)+'</small>':'')+ilPlanDue(i,day)+'<small>'+esc(i.uur?ilPlanTimeLabel(i)+' · ':'')+esc(hourText(urenVan(i)))+' u'+(ilCrewIds(i).length?' · '+(1+ilCrewIds(i).length)+' pers.':'')+(i.qsConcept?' · Concept':i.ilDirectAt?' · Direct':'')+'</small>'+(day?'<small class="il-plan-state '+state+'">'+esc(ilPlanStateLabel(i))+'</small>':'')+(i.spoed?'<small class="il-plan-warning">Dringend</small>':'')+(problem?'<small class="il-plan-warning">'+esc(problem)+'</small>':'')+(over?'<small class="il-plan-warning">Tijdsoverlap</small>':'')+(i.qsMachine||i.ilTransportMachineLabel?'<small>'+esc(i.ilTransportMachineLabel||i.qsMachine)+'</small>':'')+'</button>'+(!day&&i.kind==='vak'?'<div class="il-plan-card-actions"><button class="btn sec sm" onclick="opsWorkDetail('+ilArg(i.id)+')">Fiche</button><button class="btn sec sm" onclick="wbOpen('+ilArg(i.id)+')">Inplannen</button></div>':'')+'</div>';
}
/* IL week time grid */
function ilPlanWeekRange(items){
 const timed=items.filter(i=>ilPlanMinutes(i.uur)!==null);
 return {start:Math.max(0,Math.floor(Math.min(5*60,...timed.map(i=>ilPlanMinutes(i.uur)))/60)*60),end:Math.min(1440,Math.ceil(Math.max(18*60,...timed.map(i=>ilPlanMinutes(i.uur)+ilPlanDuration(i)))/60)*60)};
}
function ilPlanWeekMinute(start,end,fraction){
 return Math.max(start,Math.min(end-15,Math.floor((start+Math.max(0,Math.min(1,fraction))*(end-start))/15)*15));
}
function ilPlanWeekDrop(e,k,d,start,end){
 e.preventDefault();e.stopPropagation();const id=e.dataTransfer.getData('text/plain'),i=qsPlanItem(id),rect=e.currentTarget.getBoundingClientRect();
 if(!isBeheer()||!i||i.kind!=='vak'||!ilPlanCanMove(i)||PLAN_BUSY.has(id)||!rect.height)return;
 const r=wbRows().find(x=>x.k===k);if(!r||opsCapacityFor(r.ids,d)===0)return toast('Medewerker is afwezig.');
 V.ilPlanTarget={k,d,h:ilPlanClock(ilPlanWeekMinute(start,end,(e.clientY-rect.top)/rect.height))};toewijzen(id);
}
function ilPlanWeekPick(k,d,h){if(!isBeheer())return;assignPick({k,d,h})}
function ilPlanWeekTrack(r,d,data,all,range){
 const {start,end}=range,span=end-start,step=34,slots=Array.from({length:span/60},(_,n)=>start+n*60);
 const known=all.filter(i=>ilPlanMinutes(i.uur)!==null).sort((a,b)=>ilPlanMinutes(a.uur)-ilPlanMinutes(b.uur)),visible=known.filter(ilPlanFiltered),lanes=[],placed=[];
 for(const i of known){const a=ilPlanMinutes(i.uur),b=Math.min(end,a+ilPlanDuration(i));let lane=lanes.findIndex(x=>x<=a);if(lane<0)lane=lanes.length;lanes[lane]=b;placed.push({i,a,b,lane})}
 const n=Math.max(1,lanes.length),stats=ilPlanDayStats(all),legs=stats.legs.filter(l=>l.start!==null&&l.minutes>0&&l.start<end&&l.start+l.minutes>start&&(ilPlanFiltered(l.from)||ilPlanFiltered(l.to)));
 const room=legs.length?82:100;
 const blocks=placed.filter(({i})=>visible.includes(i)).map(({i,a,b,lane})=>{
  const label=i.kind==='plan'?i.titel:ilPlanTitle(i),problem=ilMachineProblem(i,d,data),over=ilPlanOverlap(all.filter(x=>x.id!==i.id),i.uur,urenVan(i));
  const style='top:'+((a-start)/span*100)+'%;height:'+Math.max(0,(b-a)/span*100)+'%;left:'+lane*room/n+'%;width:'+room/n+'%';
  return '<button type="button" class="il-plan-task il-week-block '+(i.qsConcept?'is-concept ':'')+(i.gedaan?'is-done ':'')+(i.taak==='Boren'?'is-boring':i.taak==='Signalisatie'?'is-signal':i.taak==='Voegvullen'?'is-fill':i.taak==='Zagen'?'is-saw':i.taak==='Transport'?'is-transport':'is-site')+'" style="'+style+'" data-id="'+esc(i.id)+'" draggable="'+(i.kind==='vak'&&ilPlanCanMove(i))+'" ondragstart="event.dataTransfer.setData(\'text/plain\',this.dataset.id)" onclick="ilPlanTaskMenu(this.dataset.id)" title="'+esc([ilPlanTimeLabel(i),label,proj(i.pid)?.naam,i.adres,problem,over?'Tijdsoverlap':''].filter(Boolean).join(' · '))+'"><b>'+esc(ilPlanTimeLabel(i))+'</b><b>'+esc(label||'Agenda')+'</b><small>'+esc(proj(i.pid)?.naam||'')+'</small><small>'+esc(i.adres||'')+'</small></button>';
 }).join('');
 const travel=legs.map(l=>'<span class="il-week-ride '+(l.conflict?'conflict':'')+'" title="'+esc('Rit '+l.minutes+' min'+(l.source==='estimate'?' (raming)':'')+(l.conflict?' · onvoldoende tijd':''))+'" style="top:'+((Math.max(start,l.start)-start)/span*100)+'%;height:'+((Math.min(end,l.start+l.minutes)-Math.max(start,l.start))/span*100)+'%">Rit '+l.minutes+'m</span>').join('');
 const slotHtml=slots.map(t=>'<button type="button" class="il-week-slot" data-k="'+esc(r.k)+'" data-d="'+esc(d)+'" data-h="'+ilPlanClock(t)+'" onclick="ilPlanWeekPick(this.dataset.k,this.dataset.d,this.dataset.h)" aria-label="'+esc(r.naam+' '+d+' '+ilPlanClock(t))+'">'+ilPlanClock(t)+'</button>').join('');
 return '<div class="il-week-grid" style="height:'+(slots.length*step)+'px"><div class="il-week-hours">'+slotHtml+'</div><div class="il-week-track" data-k="'+esc(r.k)+'" data-d="'+esc(d)+'" ondragover="event.preventDefault()" ondrop="ilPlanWeekDrop(event,this.dataset.k,this.dataset.d,'+start+','+end+')" onclick="if(event.target===this){const r=this.getBoundingClientRect();ilPlanWeekPick(this.dataset.k,this.dataset.d,ilPlanClock(ilPlanWeekMinute('+start+','+end+', (event.clientY-r.top)/r.height)))}">'+blocks+travel+'</div></div>';
}
function ilPlanCell(r,d,data,range){
 const all=wbItems(r,d),L=all.filter(ilPlanFiltered),stats=ilPlanDayStats(all),used=stats.total/60,cap=opsCapacityFor(r.ids,d),unknown=L.filter(i=>ilPlanMinutes(i.uur)===null);
 return '<td class="cell il-week-cell '+(d===todayISO()?'today':'')+'"><div class="il-week-load '+(used>cap?'il-plan-warning':'')+'" title="'+esc(ilPlanTravelText(stats))+'">'+hourText(used)+' / '+cap+' u · '+(cap===0?'Afwezig':hourText(Math.max(0,cap-used))+' u vrij')+'<small>'+esc(ilPlanTravelText(stats))+'</small></div>'+ilPlanWeekTrack(r,d,data,all,range)+(unknown.length?'<div class="il-week-unknown"><small>Zonder startuur</small>'+unknown.map(i=>ilPlanCard(i,d,data,all)).join('')+'</div>':'')+'<button class="btn sec sm il-plan-add" data-k="'+esc(r.k)+'" data-d="'+esc(d)+'" onclick="ilPlanPick(this.dataset.k,this.dataset.d)">+ Opdracht</button></td>';
}
function ilPlanPick(k,d){assignPick({k,d})}
function ilDirectSummary(){if(!isBeheer())return '';const L=RAW.items.filter(i=>ilProjectVisible(i)&&i.ilDirectAt&&Date.now()-Number(i.ilDirectAt)<7*864e5).sort((a,b)=>b.ilDirectAt-a.ilDirectAt).slice(0,10);return L.length?'<div class="card"><b>Rechtstreeks ingepland door werfleiders</b><div class="mut">Laatste 7 dagen · reeds gepubliceerd</div>'+L.map(i=>'<div class="row" style="margin-top:8px"><div class="col"><b>'+esc(ilOrderTitle(i))+'</b><div class="mut">'+esc(proj(i.pid)?.naam||'')+' · '+esc(i.ilDirectAssigneeName||i.genomenNaam||'')+' · '+esc(i.ilDirectDay||i.gepland||'')+' · door '+esc(i.ilDirectName||i.toegewezenNaam||'')+'</div></div><button class="btn sec sm" onclick="opsWorkDetail('+ilArg(i.id)+')">Open</button></div>').join('')+'</div>':''}
function ilPlanningView(){
 if(!isBeheer())return '<div class="empty">Alleen management maakt de algemene planning.</div>';
 const mode=V.ilPlanMode||'week',d=V.ilPlanDate||todayISO(),fullDates=ilPlanDates(d,mode),dates=mode==='week'&&!V.ilPlanWeekend?fullDates.slice(0,5):fullDates,st=qsPlanState(),data=ilFleetData(),items=qsPlanItems(),pool=ilPlanPool(items);
 const allRows=wbRows(),rows=allRows.filter(r=>!V.ilPlanPerson||r.k===V.ilPlanPerson);
 const filters='<div class="il-plan-filters"><input type="search" aria-label="Zoek project of adres" placeholder="Zoek project, adres of opdracht" value="'+esc(V.ilPlanSearch||'')+'" onchange="V.ilPlanSearch=this.value;render()"><select aria-label="Projectfilter" onchange="V.ilPlanProject=this.value;render()"><option value="">Alle projecten</option>'+S.projects.filter(p=>p.status==='open').map(p=>'<option value="'+esc(p.id)+'" '+(V.ilPlanProject===p.id?'selected':'')+'>'+esc(p.naam)+'</option>').join('')+'</select><select aria-label="Personeelsfilter" onchange="V.ilPlanPerson=this.value;render()"><option value="">Alle medewerkers</option>'+allRows.map(r=>'<option value="'+esc(r.k)+'" '+(V.ilPlanPerson===r.k?'selected':'')+'>'+esc(r.naam)+'</option>').join('')+'</select><select aria-label="Opdrachttype" onchange="V.ilPlanType=this.value;render()"><option value="">Alle opdrachttypes</option>'+IL_ORDER_TYPES.map(t=>'<option value="'+esc(t)+'" '+(V.ilPlanType===t?'selected':'')+'>'+esc(t)+'</option>').join('')+'</select></div>';
 const modes='<div class="card il-plan-toolbar"><div class="row"><b class="col">Personeelsplanning</b><button class="btn sec sm" onclick="opsCapacityEdit()">Beschikbaarheid</button></div><div class="tabs">'+[['day','Dag'],['week','Week'],['month','Maand'],['list','Per persoon'],['fleet','Materieel']].map(([k,l])=>'<button class="'+(mode===k?'on':'')+'" onclick="ilPlanSelect(\''+k+'\')">'+l+'</button>').join('')+'</div></div>';
 const controls='<div class="card il-plan-calendar-controls"><div class="il-plan-datebar"><div class="il-plan-date-nav"><button class="btn sec sm" aria-label="Vorige periode" onclick="ilPlanStep(-1)">‹</button><button class="btn sec sm" onclick="V.ilPlanDate=todayISO();render()">Vandaag</button><button class="btn sec sm" aria-label="Volgende periode" onclick="ilPlanStep(1)">›</button></div><label class="il-plan-date-field"><span class="mut">Datum</span><input type="date" aria-label="Kies datum" value="'+esc(d)+'" onchange="V.ilPlanDate=this.value||todayISO();render()"></label><b class="il-plan-period">'+esc(dates[0])+(dates.length>1?' – '+esc(dates[dates.length-1]):'')+'</b>'+(mode==='week'?'<label class="row il-plan-weekend"><input type="checkbox" '+(V.ilPlanWeekend?'checked':'')+' onchange="V.ilPlanWeekend=this.checked;render()"> Weekend tonen</label>':'')+'</div>'+filters+'</div>';
 const top=qsPlanBanner()+modes;
 const dateOnly=mode==='fleet'?controls.replace(filters,''):controls;
 if(V.ilPlanPoolClosed===undefined)V.ilPlanPoolClosed=ilPlanBacklogInitiallyClosed();

 if(mode==='list')return top+vPlanning0()+ilDirectSummary()+ilPlanBottomBar(st);
 if(mode==='fleet'){V.ilFleetWeek=ilPlanMonday(d);return top+dateOnly+(data?ilFleetCalendar(data,true):ilFleetUnavailable())+'<button class="btn sec big" onclick="ilFleetOpenCalendar()">Machinepark openen</button>'+ilPlanBottomBar(st)}
 if(st.state!=='ready')return top+controls+'<div class="card mut">Conceptplanning nog niet beschikbaar. Vernieuw of voer de vereiste migratie uit.</div>';
 const grouped=new Map();for(const i of pool){if(!grouped.has(i.pid))grouped.set(i.pid,[]);grouped.get(i.pid).push(i)}
 const poolAll=ilPlanPool(items,'all'),late=poolAll.filter(i=>ilPlanDueState(i)==='late').length;
 const backlog=V.ilPlanFocus?'':'<details class="card il-plan-pool" '+(V.ilPlanPoolClosed?'':'open')+' ontoggle="V.ilPlanPoolClosed=!this.open"><summary>In te plannen · '+pool.length+(late?' <span class="il-plan-warning"> · '+late+' verstreken</span>':'')+'</summary><div ondragover="event.preventDefault()" ondrop="wbDrop(event,\'\',\'\')"><button class="btn sec sm big" onclick="V.ilPlanTarget=null;assignPick()">Selecteer meerdere</button><div class="il-plan-pool-filters">'+[['all','Alles'],['urgent','Dringend'],['late','Verstreken'],['week','Deze week'],['later','Later'],['missing','Zonder datum']].map(([k,l])=>'<button class="chip '+((V.ilPlanPoolFilter||'all')===k?'on':'')+'" onclick="V.ilPlanPoolFilter=\''+k+'\';render()">'+l+'</button>').join('')+'</div><input type="search" value="'+esc(V.wbq||'')+'" placeholder="Zoek opdracht, locatie of datum" onchange="V.wbq=this.value;render()">'+[...grouped].map(([pid,L])=>'<details open><summary>'+esc(proj(pid)?.naam||'Project')+' · '+L.length+'</summary>'+L.map(i=>ilPlanCard(i,null,data)).join('')+'</details>').join('')+(pool.length?'':'<div class="mut">Geen open planbare opdrachten voor deze filter.</div>')+'</div></details>';
 const dayHeader=dates.map(x=>'<th class="'+(x===todayISO()?'today':'')+'">'+esc(new Date(x+'T12:00:00Z').toLocaleDateString('nl-BE',{weekday:'short',day:'numeric',month:'numeric',timeZone:'UTC'}))+'</th>').join('');
 let board;
 if(mode==='month'){board='<div class="card il-plan-month"><div class="il-plan-month-grid">'+Array.from({length:(new Date(dates[0]+'T12:00:00Z').getUTCDay()+6)%7},()=>'<div></div>').join('')+dates.map(day=>{const l=items.filter(i=>!i.gedaan&&ilPlanFiltered(i)&&(i.kind==='vak'?i.gepland===day&&i.genomen:i.kind==='plan'&&i.datum===day)&&(!V.ilPlanPerson||rows.some(r=>i.kind==='vak'?ilAssignedAny(i,r.ids):r.ids.includes(i.voor||i.door))));return '<button class="il-plan-month-day" data-d="'+day+'" onclick="V.ilPlanDate=this.dataset.d;V.ilPlanMode=\'day\';render()"><b>'+Number(day.slice(-2))+'</b><small>'+l.length+' gepland</small><small>'+hourText(l.reduce((a,i)=>a+urenVan(i),0))+' u</small></button>'}).join('')+'</div></div>'}
 else if(mode==='day')board=ilPlanDayTimeline(rows,dates[0],data);
 else {const range=ilPlanWeekRange(rows.flatMap(r=>dates.flatMap(day=>wbItems(r,day))));board='<div class="wb il-plan-table il-week-table" tabindex="0" role="region" aria-label="Weekkalender met uurblokken"><table><thead><tr><th>Persoon</th>'+dayHeader+'</tr></thead><tbody>'+rows.map(r=>'<tr><td class="who">'+esc(r.naam)+'<div class="mut">'+hourText(dates.reduce((a,d)=>a+ilPlanDayStats(wbItems(r,d)).total/60,0))+' / '+hourText(dates.reduce((a,d)=>a+opsCapacityFor(r.ids,d),0))+' u</div><div class="mut">'+esc(r.role||'Management')+(r.status==='uitgelogd'?' · uitgelogd':'')+'</div></td>'+dates.map(x=>ilPlanCell(r,x,data,range)).join('')+'</tr>').join('')+'</tbody></table></div>'}
 const inperiod=items.filter(i=>!i.gedaan&&ilPlanFiltered(i)&&dates.includes(i.gepland||i.datum)),issues=inperiod.filter(i=>ilMachineProblem(i,i.gepland,data)).length,conflicts=ilPlanMachineConflicts(items.filter(i=>dates.includes(i.gepland))).filter(g=>g.some(ilPlanFiltered));
 const summary='<div class="card"><div class="row"><div class="col"><b>'+inperiod.length+' geplande opdrachten / agenda-items</b><div class="mut">'+issues+' verhuurwaarschuwingen · '+conflicts.length+' mogelijke machineconflicten · '+pool.length+' te plannen</div></div><button class="btn sec sm" onclick="planAdd()">Eigen taak</button></div><div class="mut">Tik op een opdracht om te wijzigen; sleep op desktop of kies + Opdracht in een dagvak. Slepen opent het toewijzingsvenster om datum, team en startuur te bevestigen.</div></div>';
 return top+controls+'<div class="il-plan-focusbar"><button class="btn sec sm" aria-pressed="'+!!V.ilPlanFocus+'" onclick="ilPlanFocusToggle()">'+(V.ilPlanFocus?'Toon in te plannen ('+pool.length+')':'Kalenderfocus')+'</button><span class="mut">Tik op een uurvak om een opdracht in te plannen.</span></div><div class="il-plan-layout '+(V.ilPlanFocus?'is-focus':'')+'">'+backlog+board+'</div>'+ilPlanAssistantPanel(items,rows,dates,data)+summary+ilPlanFollow(items,dates,rows)+(conflicts.length?'<div class="card"><b>Mogelijke dubbele machineplanning</b>'+conflicts.map(g=>'<div class="mut">'+esc(g[0].gepland)+' · '+esc(g[0].qsMachine||g[0].ilTransportMachineLabel||g[0].ilMachineId||g[0].ilTransportMachineId)+' · '+g.length+' opdrachten (controleer tijdsindeling)</div>').join('')+'</div>':'')+ilDirectSummary()+ilPlanBottomBar(st);
}

function ilPlanDayTimeline(rows,day,data){
 const buckets=rows.map(r=>({r,all:wbItems(r,day)})),timed=buckets.flatMap(x=>x.all).filter(i=>ilPlanMinutes(i.uur)!==null);
 const start=Math.max(0,Math.floor(Math.min(5*60,...timed.map(i=>ilPlanMinutes(i.uur)))/60)*60),end=Math.min(1440,Math.ceil(Math.max(18*60,...timed.map(i=>ilPlanMinutes(i.uur)+ilPlanDuration(i)))/60)*60),span=Math.max(60,end-start);
 const ticks=Array.from({length:Math.round(span/60)+1},(_,i)=>start+i*60),axis='<div class="il-time-axis">'+ticks.map(t=>'<span style="left:'+((t-start)/span*100)+'%">'+ilPlanClock(t)+'</span>').join('')+'</div>';
 return '<div class="card il-time-card"><b>Dagkalender · '+esc(fmtDay(day))+'</b><div class="mut">Sleep een opdracht naar een uur of tik op een vrij blok. Reistijd tussen opdrachten telt mee; geen depotritten of pauzes. Grijs = rit, rood = te weinig reistijd.</div><div class="il-time-scroll"><div class="il-time-inner"><div class="il-time-row"><div></div>'+axis+'</div>'+buckets.map(({r,all})=>{
  const list=all.filter(ilPlanFiltered),known=list.filter(i=>ilPlanMinutes(i.uur)!==null).sort((a,b)=>ilPlanMinutes(a.uur)-ilPlanMinutes(b.uur)),unknown=list.filter(i=>ilPlanMinutes(i.uur)===null),lanes=[],stats=ilPlanDayStats(all),used=stats.total/60,cap=opsCapacityFor(r.ids,day);
  const blocks=known.map(i=>{const a=ilPlanMinutes(i.uur),b=a+ilPlanDuration(i);let lane=lanes.findIndex(x=>x<=a);if(lane<0)lane=lanes.length;lanes[lane]=b;
   const overlap=ilPlanOverlap(all.filter(x=>x.id!==i.id),i.uur,urenVan(i)),machine=ilMachineProblem(i,day,data),title=(i.kind==='plan'?i.titel:ilPlanTitle(i))+' · '+(proj(i.pid)?.naam||'')+' · '+(i.adres||'')+' · '+ilPlanTimeLabel(i)+(overlap?' · tijdsoverlap':'')+(machine?' · '+machine:'');
   return '<button class="il-plan-task il-time-block '+(i.qsConcept?'is-concept ':'')+(i.gedaan?'is-done ':'')+(i.taak==='Boren'?'is-boring':i.taak==='Signalisatie'?'is-signal':i.taak==='Voegvullen'?'is-fill':i.taak==='Zagen'?'is-saw':i.taak==='Transport'?'is-transport':'is-site')+'" draggable="'+(i.kind==='vak'&&ilPlanCanMove(i))+'" ondragstart="event.dataTransfer.setData(\'text/plain\',this.dataset.id)" data-id="'+esc(i.id)+'" title="'+esc(title)+'" onclick="ilPlanTaskMenu(this.dataset.id)" style="left:'+((a-start)/span*100)+'%;width:'+Math.max(.5,(Math.min(b,end)-a)/span*100)+'%;top:'+(lane*73+4)+'px"><b>'+esc(ilPlanTimeLabel(i))+'</b><b>'+esc(i.kind==='plan'?i.titel:ilPlanTitle(i))+'</b><small>'+esc(proj(i.pid)?.naam||'')+'</small><small>'+esc(i.adres||'')+(overlap||machine?' · ⚠':'')+'</small></button>';
  }).join('');
  const travel=stats.legs.filter(l=>l.start!==null&&l.minutes>0&&ilPlanMinutes(l.to.uur)!==null&&(ilPlanFiltered(l.from)||ilPlanFiltered(l.to))).map(l=>'<span class="il-travel-block '+(l.conflict?'conflict':'')+'" title="'+esc((l.from.adres||'GPS')+' → '+(l.to.adres||'GPS')+' · '+l.minutes+' min'+(l.source==='estimate'?' (raming)':'')+(l.conflict?' · onvoldoende tijd':''))+'" style="left:'+((l.start-start)/span*100)+'%;width:'+Math.max(.5,(Math.min(l.start+l.minutes,end)-l.start)/span*100)+'%;top:'+(Math.max(1,lanes.length)*73+4)+'px">Rit '+l.minutes+' min'+(l.source==='estimate'?'*':'')+'</span>').join('');
  return '<div class="il-time-row"><div class="il-time-person"><b>'+esc(r.naam)+'</b><small class="'+(used>cap?'il-plan-warning':'mut')+'">'+hourText(used)+' / '+cap+' u</small><small>'+esc(ilPlanTravelText(stats))+'</small></div><div class="il-time-track" style="min-height:'+(Math.max(1,lanes.length)*73+(travel?34:8))+'px;--hour-width:'+(60/span*100)+'%" data-k="'+esc(r.k)+'" data-d="'+day+'" ondragover="event.preventDefault()" ondrop="ilPlanDropTime(event,this.dataset.k,this.dataset.d,'+start+','+span+')" onclick="ilPlanTapTime(event,this.dataset.k,this.dataset.d,'+start+','+span+')">'+blocks+travel+'</div></div><div class="il-time-row"><div></div><div class="il-time-unknown">'+(unknown.length?'<small>Zonder startuur</small>'+unknown.map(i=>ilPlanCard(i,day,data,all)).join(''):'')+'<button class="btn sec sm" data-k="'+esc(r.k)+'" data-d="'+day+'" onclick="ilPlanPick(this.dataset.k,this.dataset.d)">+ Opdracht</button></div></div>';
 }).join('')+'</div></div><div class="mut">* Raming zolang de routeprovider geen berekende rit geeft. <button class="btn sec sm" onclick="ilPlanRouteReset()">Rijtijden vernieuwen</button></div></div>';
}

function ilPlanMachineConflicts(items){
 const groups=new Map();
 for(const i of items){const machine=i.ilTransportMachineId||i.ilMachineId;if(i.gedaan||!machine||!i.gepland||!i.genomen)continue;const key=machine+'|'+i.gepland;if(!groups.has(key))groups.set(key,[]);groups.get(key).push(i)}
 return [...groups.values()].filter(g=>g.some((i,n)=>g.slice(n+1).some(j=>!i.uur||!j.uur||ilPlanOverlap([j],i.uur,urenVan(i)))));
}


function ilPlanReviewData(items,drafts,fleet,rows=wbRows()){
 const changed=new Set(drafts.map(d=>d.item_id)),active=items.filter(i=>!i.gedaan&&((i.kind==='vak'&&i.genomen&&i.gepland)||(i.kind==='plan'&&i.datum&&(i.voor||i.door)))),affected=active.filter(i=>changed.has(i.id)),people=new Set(),loads=new Map(),blocks=[],warnings=[];
 for(const i of affected){
  const day=i.gepland||i.datum,ids=i.kind==='vak'?[i.genomen,...ilCrewIds(i)]:[i.voor||i.door];
  for(const id of ids.filter(Boolean)){people.add(id);loads.set(id+'|'+day,{id,day})}
  const machine=i.kind==='vak'?ilMachineProblem(i,day,fleet):'';
  if(machine)blocks.push(ilPlanTitle(i)+' · '+machine);
  if(i.kind==='vak'&&i.qsDesiredDate&&day>i.qsDesiredDate)warnings.push(ilPlanTitle(i)+' · later dan gewenste uitvoeringsdatum');
  if(i.kind==='vak'&&ilTransportOrder(i)&&ilCrewIds(i).length)blocks.push('Transport heeft maximaal één uitvoerder');
 }
 for(const {id,day} of loads.values()){
  const person=rows.find(r=>r.ids.includes(id)),name=person?.naam||id,cap=opsCapacityFor([id],day);
  const list=items.filter(i=>(i.kind==='vak'&&i.gepland===day&&ilAssignedTo(i,id))||(i.kind==='plan'&&i.datum===day&&(i.voor||i.door)===id));
  const stats=ilPlanDayStats(list),used=stats.total/60;if(stats.unknown)warnings.push(name+' · '+stats.unknown+' onbekende verplaatsing(en) op '+fmtDay(day));if(stats.estimate)warnings.push(name+' · reistijd geraamd op '+fmtDay(day));if(stats.legs.some(l=>l.conflict))warnings.push(name+' · onvoldoende reistijd tussen opdrachten op '+fmtDay(day));
  if(!person)blocks.push('Medewerker niet beschikbaar · '+name);
  if(cap===0)blocks.push(name+' · afwezig op '+fmtDay(day));
  else if(used>cap)warnings.push(name+' · '+hourText(used)+' / '+hourText(cap)+' u op '+fmtDay(day));
  if(list.some(i=>changed.has(i.id)&&!i.gedaan&&i.uur&&ilPlanOverlap(list.filter(x=>x.id!==i.id),i.uur,urenVan(i))))warnings.push(name+' · tijdsoverlap op '+fmtDay(day));
 }
 for(const group of ilPlanMachineConflicts(active).filter(g=>g.some(i=>changed.has(i.id))))warnings.push('Mogelijke dubbele machineplanning · '+(group[0].qsMachine||group[0].ilTransportMachineLabel||group[0].ilMachineId||group[0].ilTransportMachineId)+' · '+fmtDay(group[0].gepland));
 const chronology=ilSignalPlanningProblem(items,[...changed]);if(chronology)blocks.push(chronology);if(typeof ilPlanSignalTimeIssues==='function')for(const x of ilPlanSignalTimeIssues(items,[...changed]))blocks.push(x.message);
 return {blocks:[...new Set(blocks)],warnings:[...new Set(warnings)],people:people.size,hours:affected.reduce((a,i)=>a+ilPlanHours(i),0),added:affected.filter(i=>{const v=RAW.items.find(x=>x.id===i.id);return i.kind==='vak'?!v?.genomen||!v?.gepland:!v}).length,changed:drafts.length};
}
function ilPlanReport(){return ilPlanReviewData(qsPlanItems(),[...qsPlanRows().values()],ilFleetData())}
function ilPlanReviewMarkup(r){return '<div class="il-plan-kpis"><div class="il-plan-kpi"><b>'+r.added+'</b><small>Nieuwe toewijzingen</small></div><div class="il-plan-kpi"><b>'+r.changed+'</b><small>Conceptwijzigingen</small></div><div class="il-plan-kpi"><b>'+r.people+'</b><small>Betrokken medewerkers</small></div><div class="il-plan-kpi"><b>'+hourText(r.hours)+'</b><small>Geplande manuren</small></div></div>'+r.blocks.map(x=>'<div class="il-plan-alert">Niet versturen · '+esc(x)+'</div>').join('')+r.warnings.map(x=>'<div class="il-plan-alert warning">Waarschuwing · '+esc(x)+'</div>').join('')+(!r.blocks.length&&!r.warnings.length?'<p class="mut">Geen conflicten gevonden bij de gewijzigde opdrachten.</p>':'')}


/* IL 3.3.37: published rolling personnel calendar for site managers. */
function ilSitePlanDates(today,offset=0){
 return Array.from({length:7},(_,n)=>ilFleetDateAdd(today,offset+n));
}
function ilSitePlanItems(items,person,day){
 return items.filter(i=>!i.qsConcept&&((i.kind==='vak'&&i.gepland===day&&ilAssignedAny(i,person.ids))||(i.kind==='plan'&&i.datum===day&&person.ids.includes(i.voor||i.door))))
  .sort((a,b)=>String(a.uur||'99').localeCompare(String(b.uur||'99'))||((a.volg??1e9)-(b.volg??1e9)));
}
function ilSitePlanStep(n){if(!isWerf())return;V.ilSitePlanOffset=(V.ilSitePlanOffset||0)+n;render()}
function ilSitePlanCard(i){
 const p=proj(i.pid),type=({Boren:'is-boring',Signalisatie:'is-signal',Voegvullen:'is-fill',Zagen:'is-saw',Krimpzagen:'is-saw',Transport:'is-transport',Werfwerkzaamheden:'is-site'})[i.taak]||'is-other';
 const title=i.kind==='plan'?'Agenda':ilPlanTitle(i),time=ilPlanTimeLabel(i);
 const content='<b>'+esc(title||'Opdracht')+'</b>'+(p?'<small>'+esc(p.naam)+'</small>':'')+(i.kind==='vak'&&(i.adres||p?.adres)?'<small>'+esc(i.adres||p.adres)+'</small>':'')+'<small>'+esc(time||'Geen startuur')+'</small>'+(i.gedaan?'<small>Afgewerkt</small>':'');
 const cls='il-plan-task il-site-plan-task '+type+(i.gedaan?' is-done':'');
 return i.kind==='vak'?'<button type="button" class="'+cls+'" data-id="'+esc(i.id)+'" onclick="opsWorkDetail(this.dataset.id)">'+content+'</button>':'<div class="'+cls+'">'+content+'</div>';
}
function ilSitePlanningView(){
 if(!isWerf())return '';
 const today=todayISO(),dates=ilSitePlanDates(today,V.ilSitePlanOffset||0),people=roster().filter(r=>['uitvoerder','zelfstandige'].includes(r.role));
 const items=RAW.items.filter(i=>ilProjectVisible(i)&&!i.qsConcept);
 const fmt=d=>new Date(d+'T12:00:00Z').toLocaleDateString('nl-BE',{weekday:'short',day:'numeric',month:'numeric',timeZone:'UTC'});
 const header='<div class="il-site-plan-toolbar"><div class="il-site-plan-nav"><button class="btn sec sm" aria-label="Vorige zeven dagen" onclick="ilSitePlanStep(-7)">‹</button><button class="btn sec sm" onclick="V.ilSitePlanOffset=0;render()">Vandaag</button><button class="btn sec sm" aria-label="Volgende zeven dagen" onclick="ilSitePlanStep(7)">›</button></div><b>'+esc(fmt(dates[0])+' – '+fmt(dates[6]))+'</b><span class="mut">Gepubliceerde planning</span></div>';
 if(IL_ACTION_DATA.items!=='ready'||IL_ACTION_DATA.projects!=='ready'||ROSTER===null){
  const failed=IL_ACTION_DATA.items==='error'||IL_ACTION_DATA.projects==='error';
  return header+'<div class="card mut">'+(failed?'Planning niet volledig geladen. Vernieuw de app.':'Planning of uitvoerders laden…')+' <button class="btn sec sm" onclick="rosterAt=0;loadRoster()">Uitvoerders vernieuwen</button></div>';
 }
 if(!people.length)return header+'<div class="empty">Geen uitvoerders beschikbaar in het personeelsregister.</div>';
 const dayHeader=dates.map(d=>'<th scope="col" class="'+(d===today?'today':'')+'">'+esc(fmt(d))+'</th>').join('');
 const rows=people.map(person=>'<tr><th scope="row" class="who">'+esc(person.naam)+'</th>'+dates.map(d=>{const list=ilSitePlanItems(items,person,d);return '<td class="cell '+(d===today?'today':'')+'">'+(list.length?list.map(ilSitePlanCard).join(''):'<span class="mut il-site-plan-empty">—</span>')+'</td>'}).join('')+'</tr>').join('');
 return '<section class="il-site-planning">'+header+'<div class="il-plan-table il-site-plan-board" tabindex="0" role="region" aria-label="Gepubliceerde planning per uitvoerder"><table><thead><tr><th scope="col" class="who">Uitvoerder</th>'+dayHeader+'</tr></thead><tbody>'+rows+'</tbody></table></div></section>';
}
// Keep the default rolling window current even when the calendar stays open overnight.
let ilSitePlanLastDay=null;
setInterval(()=>{if(typeof AUTH!=='undefined'&&AUTH.state==='ok'&&isWerf()&&V.tab==='planning'){const now=todayISO();if(ilSitePlanLastDay!==null&&ilSitePlanLastDay!==now&&!(V.ilSitePlanOffset||0))render();ilSitePlanLastDay=now}},60000);
