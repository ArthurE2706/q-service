/* InfraLink 3.2 — machinepark. All writes and financial redaction are enforced by Supabase RPC. */
let IL_FLEET={owner:null,status:'idle',data:null,err:'',busy:false};
const IL_FLEET_STATUS={requested:'Oude aanvraag',reserved:'Ingepland',active:'Op de werf',returned:'Periode beëindigd',cancelled:'Geannuleerd',available:'Beschikbaar',maintenance:'Onderhoud',out:'Buiten dienst',archived:'Gearchiveerd'};
const IL_FLEET_UNITS={day:'Per dag',week:'Per begonnen week (7 aangerekende dagen)',hour:'Per uur'};
const ilFleetNewId=()=>crypto.randomUUID?crypto.randomUUID():uid()+uid();
const ilFleetDateAdd=(d,n)=>{const a=new Date(d+'T12:00:00Z');a.setUTCDate(a.getUTCDate()+n);return a.toISOString().slice(0,10)};
function ilFleetDays(a,b,weekends){
 if(!a||!b||b<a)return 0;
 const diff=Math.round((Date.parse(b+'T12:00:00Z')-Date.parse(a+'T12:00:00Z'))/86400000)+1;
 if(!Number.isFinite(diff)||diff<1||diff>40000)return 0;
 if(weekends)return diff;
 let n=Math.floor(diff/7)*5;
 for(let i=0;i<diff%7;i++){const day=new Date(ilFleetDateAdd(a,i)+'T12:00:00Z').getUTCDay();if(day!==0&&day!==6)n++}
 return n;
}
function ilFleetCost(a,b,unit,rate,weekends,hours){
 if(rate===null||rate===undefined||!a||!b||b<a)return null;
 if(unit==='hour'&&(hours===null||hours===undefined||hours===''))return null;
 const n=unit==='hour'?Number(hours):unit==='week'?Math.ceil(ilFleetDays(a,b,weekends)/7):ilFleetDays(a,b,weekends);
 return Number.isFinite(n)&&n>=0?Math.round((Number(rate)*n+Number.EPSILON)*100)/100:null;
}
function ilFleetConflict(rentals,machine,a,b,today,exclude=''){
 return rentals.some(r=>r.id!==exclude&&r.machine_id===machine&&['reserved','active'].includes(r.status)&&(r.status==='active'&&r.end_date<today||((r.actual_start&&r.actual_start<r.start_date?r.actual_start:r.start_date)<=b&&r.end_date>=a)));
}
function ilFleetRentalSummary(rows,today){
 let planned=0,accrued=0,final=0,unknown=0;
 for(const r of rows){
   if(r.status==='returned'){if(r.final_cost==null)unknown++;else final+=Number(r.final_cost);continue}
   if(!['active','reserved'].includes(r.status))continue;
   const estimate=ilFleetCost(r.start_date,r.end_date,r.unit,r.rate,r.weekends,r.planned_hours);
   if(estimate==null)unknown++;else planned+=estimate;
   if(r.status==='active'){
     const used=ilFleetCost(r.actual_start,today,r.unit,r.rate,r.weekends,null);
     if(used==null)unknown++;else accrued+=used;
   }
 }
 return {planned,accrued,final,unknown};
}
function ilFleetState(){
 const owner=typeof AUTH!=='undefined'&&AUTH.state==='ok'&&isStaff()?AUTH.id+'|'+AUTH.role:null;
 if(IL_FLEET.owner!==owner)IL_FLEET={owner,status:'idle',data:null,err:'',busy:false};
 return IL_FLEET;
}
function ilFleetRelevant(){return ['fleet','dash','action','calc','planning'].includes(V.tab)||V.tab==='project'&&V.psection==='fleet'}
async function ilFleetRefresh(){
 const s=ilFleetState();if(!s.owner||s.status==='loading'||!SB)return false;
 s.status='loading';s.err='';
 try{
  const {data,error}=await SB.rpc('il_fleet_read');
  if(error||!data||!['categories','machines','rentals','events'].every(k=>Array.isArray(data[k])))throw error||Error('Onvolledige gegevens');
  if(ilFleetState()!==s)return false;
  s.data=data;s.status='ready';return true;
 }catch(e){if(ilFleetState()===s){s.data=null;s.status='error';s.err=String(e?.message||'Verbinding mislukt').slice(0,180)}return false}
 finally{if(ilFleetState()===s){if(ilFleetRelevant())softRender();if(typeof ilTransportMachineUpdate==='function')ilTransportMachineUpdate();if(typeof ilOrderMachineFleetUpdate==='function')ilOrderMachineFleetUpdate()}}
}
// Item updates include optimistic snapshots; debounce and repeat once to read committed fleet state.
function ilFleetCompletionKey(rows){
 return JSON.stringify(rows.filter(i=>i.kind==='vak'&&(i.ilMachineId||i.ilTransportMachineId)&&i.gedaan&&!i.qsDeletedAt&&!i.ilRetired).map(i=>[i.id,i.ilMachineId||i.ilTransportMachineId,i.klaarOp||null]).sort((a,b)=>String(a[0]).localeCompare(String(b[0]))));
}
function ilFleetCompletionChanged(before,after){
 if(!isStaff()||ilFleetCompletionKey(before)===ilFleetCompletionKey(after))return;
 const s=ilFleetState();if(!s.owner)return;
 clearTimeout(s.completionTimer);clearTimeout(s.completionRetry);
 const sync=()=>{if(ilFleetState()!==s)return;if(ilFleetRelevant()&&s.status!=='loading'&&!s.busy)ilFleetRefresh();else if(s.status==='ready')s.needsRefresh=true;};
 s.completionTimer=setTimeout(sync,900);s.completionRetry=setTimeout(sync,3500);
}
function ilFleetEnsure(){
 const s=ilFleetState();
 if(s.owner&&s.needsRefresh&&s.status==='ready'&&ilFleetRelevant()&&!s.busy){s.needsRefresh=false;s.status='queued';setTimeout(()=>{if(ilFleetState()===s){s.status='idle';ilFleetRefresh()}},0)}
 if(s.owner&&s.status==='idle'){s.status='queued';setTimeout(()=>{if(ilFleetState()===s){s.status='idle';ilFleetRefresh()}},0)}
 return s;
}
function ilFleetData(){const s=ilFleetEnsure();return s.status==='ready'?s.data:null}
function ilFleetUnavailable(){
 const s=ilFleetEnsure();
 if(s.status==='error')return '<div class="card"><b>Machinepark niet beschikbaar</b><p class="mut">Voer eerst de migratie <a href="https://github.com/ArthurE2706/q-service/blob/main/supabase/il-fleet-3.2.sql" target="_blank" rel="noopener">il-fleet-3.2.sql</a> uit na back-up, of controleer de verbinding. Bestaande modules blijven beschikbaar.</p><button class="btn sec sm" onclick="ilFleetRefresh()">Opnieuw proberen</button></div>';
 return '<div class="card mut">Machinepark laden…</div>';
}
function ilFleetBadge(s){
 return '<span class="badge '+(['active','reserved'].includes(s)?'b':s==='available'||s==='returned'?'g':['maintenance','requested'].includes(s)?'d-or':s==='out'?'r':'n')+'">'+esc(IL_FLEET_STATUS[s]||s)+'</span>';
}
function ilFleetBtn(label,call,cls='sec sm'){return '<button type="button" class="btn '+cls+'" onclick="'+call+'">'+label+'</button>'}
function ilFleetIdBtn(label,fn,id,cls='sec sm'){return '<button type="button" class="btn '+cls+'" data-id="'+esc(id)+'" onclick="'+fn+'(this.dataset.id)">'+label+'</button>'}
// Imported inventory may contain textual placeholders; hide them without changing stored data.
function ilFleetKnown(value){const t=String(value??'').trim();return /^(?:niet\s+vermeld|niet\s+ingevuld|onbekend|n\.?v\.?t\.?|n\/a|geen serienummer|[-–—]+)$/i.test(t)?'':t}
function ilFleetIdentity(m){return [m.brand,m.model].map(ilFleetKnown).filter(Boolean).join(' ')}
function ilFleetMachineLabel(m){return [ilFleetKnown(m.code),ilFleetIdentity(m)||ilFleetKnown(m.machine_type)].filter(Boolean).join(' · ')}
function ilFleetMachineMeta(m){const fields=[ilFleetKnown(m.machine_type),ilFleetKnown(m.serial)].filter(Boolean);return fields.length?'<div class="mut">'+esc(fields.join(' · '))+'</div>':''}
function ilFleetStoredLabel(value){return String(value??'').split('·').map(part=>part.replace(/\bniet\s+vermeld\b/gi,'').trim().replace(/\s{2,}/g,' ')).filter(Boolean).join(' · ')}
function ilFleetFind(id){return ilFleetData()?.machines.find(m=>m.id===id)}
function ilFleetBooking(id){return ilFleetData()?.rentals.find(r=>r.id===id)}
function ilFleetOptions(list,value,formatter=x=>x.name){return list.map(x=>'<option value="'+esc(x.id)+'" '+(x.id===value?'selected':'')+'>'+esc(formatter(x))+'</option>').join('')}
function ilFleetInput(id,label,value='',type='text',extra=''){return '<label for="'+id+'">'+label+'</label><input id="'+id+'" type="'+type+'" value="'+esc(value??'')+'" '+extra+'>'}
function ilFleetText(id,label,value=''){return '<label for="'+id+'">'+label+'</label><textarea id="'+id+'" maxlength="2000">'+esc(value)+'</textarea>'}
function ilFleetField(id){return $('#'+id)?.value??''}
function ilFleetNum(id){const v=ilFleetField(id);return v===''?null:Number(v)}
function ilFleetForm(title,body,save,handler){
 modal('<h3>'+title+'</h3>'+body+'<p class="mut" id="ilfleeterr" role="alert"></p><div class="acts" style="margin-top:12px">'+ilFleetBtn('Annuleren','closeModal()')+'<button class="btn" id="ilfleetgo">'+save+'</button></div>');
 $('#ilfleetgo').onclick=handler;
}
async function ilFleetWrite(op,p,button){
 const s=ilFleetState();if(!s.owner||s.busy||s.status!=='ready'||!navigator.onLine)return toast('Geen verbinding of bewerking bezig');
 s.busy=true;if(button)button.disabled=true;
 try{
  const {data,error}=op==='machine_state'?await SB.rpc('il_fleet_set_machine_state',{p_id:p.id,p_revision:p.revision,p_state:p.state}):await SB.rpc('il_fleet_write',{op,p});
  if(error||!data?.id)throw error||Error('Geen bevestiging van server');
  if(ilFleetState()!==s)return;
  if(op!=='machine_state')closeModal();toast('Opgeslagen');
  await ilFleetRefresh();
 }catch(e){
  if(ilFleetState()!==s)return;
  const msg=String(e?.message||'Opslaan mislukt').slice(0,220);
  const el=$('#ilfleeterr');if(el)el.textContent=msg;else toast(msg);
 }finally{s.busy=false;if(button)button.disabled=false}
}
function ilFleetCategoryEdit(id){
 if(!isBeheer())return;const d=ilFleetData();if(!d)return;
 const c=d.categories.find(x=>x.id===id),key=c?.id||ilFleetNewId();
 ilFleetForm(c?'Categorie aanpassen':'Categorie toevoegen',ilFleetInput('ilfcname','Naam',c?.name)+ilFleetText('ilfctypes','Machinetypes (één per regel)',(c?.types||[]).join('\n'))+'<label class="row"><input type="checkbox" id="ilfcarchive" '+(c?.archived?'checked':'')+'> Archiveren</label><p class="mut">Verplaats machines eerst voordat een gebruikt type verwijderd wordt.</p>','Opslaan',()=>ilFleetWrite('category',{id:key,revision:c?.revision??null,name:ilFleetField('ilfcname').trim(),types:ilFleetField('ilfctypes').split(/\n/).map(x=>x.trim()).filter(Boolean),archived:$('#ilfcarchive').checked},$('#ilfleetgo')));
}
function ilFleetMachineEdit(id){
 if(!isBeheer())return;const d=ilFleetData();if(!d)return;
 const m=d.machines.find(x=>x.id===id),key=m?.id||ilFleetNewId(),cats=d.categories.filter(c=>!c.archived);
 if(!cats.length)return toast('Maak eerst een categorie');
 const cat=cats.some(c=>c.id===m?.category_id)?m.category_id:cats.some(c=>c.id===V.ilFleetCategory)?V.ilFleetCategory:cats[0].id;
 const body=ilFleetInput('ilfmcode','Intern machinenummer',m?.code,'text','maxlength="50"')+'<label>Categorie</label><select id="ilfmcat">'+ilFleetOptions(cats,cat)+'</select><label>Machinetype</label><select id="ilfmtype"></select>'+ilFleetInput('ilfmbrand','Merk',m?.brand)+ilFleetInput('ilfmmodel','Model',m?.model)+ilFleetInput('ilfmserial','Serienummer',m?.serial)+ilFleetInput('ilfmdepot','Depot / basislocatie',m?.depot)+ilFleetText('ilfmnote','Notitie',m?.note)+'<label>Technische status</label><select id="ilfmstate">'+['available','maintenance','out','archived'].map(k=>'<option value="'+k+'" '+((m?.state||'available')===k?'selected':'')+'>'+(IL_FLEET_OPERATIONAL[k]||IL_FLEET_STATUS[k])+'</option>').join('')+'</select>';
 ilFleetForm(m?'Machine aanpassen':'Machine toevoegen',body,'Opslaan',()=>ilFleetWrite('machine',{id:key,revision:m?.revision??null,code:ilFleetField('ilfmcode'),category_id:ilFleetField('ilfmcat'),machine_type:ilFleetField('ilfmtype'),brand:ilFleetField('ilfmbrand'),model:ilFleetField('ilfmmodel'),serial:ilFleetField('ilfmserial'),depot:ilFleetField('ilfmdepot'),note:ilFleetField('ilfmnote'),state:ilFleetField('ilfmstate'),day_rate:m?.day_rate??0,hour_rate:m?.hour_rate??null,week_rate:m?.week_rate??null,weekends:m?.weekends!==false},$('#ilfleetgo')));
 const fill=()=>{$('#ilfmtype').innerHTML=(cats.find(c=>c.id===ilFleetField('ilfmcat'))?.types||[]).map(t=>'<option '+(t===m?.machine_type?'selected':'')+'>'+esc(t)+'</option>').join('')};$('#ilfmcat').onchange=fill;fill();
}
function ilFleetSearchNormalize(value){
 return String(value??'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]+/g,' ').trim();
}
function ilFleetRequestMatches(m,category,query){
 const base=ilFleetSearchNormalize([m.code,m.machine_type,category,m.brand,m.model,m.depot,m.current_location,m.serial].map(ilFleetKnown).filter(Boolean).join(' '));
 const type=ilFleetSearchNormalize([m.machine_type,category].map(ilFleetKnown).filter(Boolean).join(' '));
 const aliases=[];
 if(/banden|bandenkraan|mobiele graafmachine|wielgraafmachine/.test(type))aliases.push('bandenkraan banden kraan mobiele kraan mobiele graafmachine wielkraan kraan graafmachine');
 if(/rups.*kra|rups.*graaf|kra.*rups/.test(type))aliases.push('rupskraan rups kraan rupsgraafmachine graafmachine kraan');
 if(/wals/.test(type))aliases.push('wals walsen trilwals');
 if(ilFleetSearchNormalize(m.brand)==='bomag')aliases.push('bovag');
 const hay=base+' '+aliases.join(' '),compact=hay.replace(/ /g,'');
 return ilFleetSearchNormalize(query).split(' ').filter(Boolean).every(token=>hay.includes(token)||compact.includes(token));
}
function ilFleetRequestResults(machines,categories,query){
 const names=new Map(categories.map(c=>[c.id,c.name]));
 return machines.filter(m=>m.state==='available'&&ilFleetRequestMatches(m,names.get(m.category_id),query))
  .sort((a,b)=>String(a.machine_type||'').localeCompare(String(b.machine_type||''),'nl')||String(a.brand||'').localeCompare(String(b.brand||''),'nl')||String(a.code||'').localeCompare(String(b.code||''),'nl',{numeric:true}));
}
function ilFleetRequestLabel(m){return [ilFleetKnown(m.machine_type),ilFleetIdentity(m),ilFleetKnown(m.code)].filter(Boolean).join(' · ')}
function ilFleetDestination(r){return r?.destination||proj(r?.project_id)?.adres||''}
function ilFleetPickupSuggestion(m,rows,start){
 const prev=rows.filter(r=>r.machine_id===m?.id&&['active','reserved'].includes(r.status)&&r.end_date<start).sort((a,b)=>b.end_date.localeCompare(a.end_date))[0];
 if(prev&&ilFleetDestination(prev))return {address:ilFleetDestination(prev),label:'Verwachte locatie na vorige werf (controleer)'};
 if(m?.current_location)return {address:m.current_location,label:'Laatst geregistreerde locatie'};
 return {address:m?.depot||'',label:'Vaste standplaats (werkelijke locatie onbekend)'};
}
function ilFleetLocationHtml(m,rows){
 const next=rows.filter(r=>r.status==='reserved').sort((a,b)=>a.start_date.localeCompare(b.start_date))[0];
 return '<div class="il-fleet-locations"><div><small>Vaste standplaats</small><b>'+esc(m.depot||'Niet ingesteld')+'</b></div><div><small>Laatst geregistreerde locatie</small><b>'+esc(m.current_location||'Onbekend')+'</b></div><div><small>Volgende bestemming</small><b>'+esc(next?[next.project_name,ilFleetDestination(next)].filter(Boolean).join(' · '):'Geen reservering')+'</b></div></div>';
}
function ilFleetTransportFields(prefix,from,to,date){
 return ilFleetInput(prefix+'from','Ophaaladres',from)+ilFleetInput(prefix+'to','Afleveradres',to)+ilFleetInput(prefix+'date','Gewenste transportdatum',date,'date')+'<label for="'+prefix+'hours">Geschatte duur</label><select id="'+prefix+'hours">'+Array.from({length:8},(_,i)=>'<option value="'+(i+1)+'" '+(i===1?'selected':'')+'>'+(i+1)+' u</option>').join('')+'</select>';
}
function ilFleetRequest(pid='',machineId='',startDate=''){
 if(!isStaff())return;const d=ilFleetData();if(!d)return;
 if(!d.machines.every(m=>Object.hasOwn(m,'current_location')))return toast('Voer eerst de SQL-migratie 3.3.29 uit.');
 const projects=S.projects.filter(p=>p.status==='open'&&!p.verwijderd),machines=d.machines.filter(m=>m.state==='available');
 if(!projects.length||!machines.length)return toast('Geen actief project of beschikbare machine');
 const key=ilFleetNewId(),today=todayISO(),initial=machines.find(m=>m.id===machineId),day=startDate&&startDate>=today?startDate:today;
 const body='<label>Project</label><select id="ilfrp">'+ilFleetOptions(projects,pid,p=>p.naam)+'</select><label for="ilfrsearch">Machine zoeken</label><input id="ilfrsearch" type="search" autocomplete="off" placeholder="Bv. bandenkraan, Komatsu, Bomag wals…" value="'+esc(initial?ilFleetRequestLabel(initial):'')+'"><input id="ilfrm" type="hidden" value="'+esc(initial?.id||'')+'"><div id="ilfrselected" class="il-fleet-request-selected" aria-live="polite"></div><div id="ilfrresults" class="il-fleet-request-results" aria-label="Zoekresultaten machines"></div>'+ilFleetInput('ilfra','Nodig vanaf',day,'date','required')+ilFleetInput('ilfrb','Nodig tot en met',day,'date','required')+ilFleetText('ilfrnote','Opmerking')+'<div class="card il-fleet-transport-choice"><b>Moet de machine getransporteerd worden?</b><select id="ilfrmode"><option value="">Maak een keuze</option><option value="create">Ja · transportopdracht aanmaken</option><option value="already">Nee · machine staat al op de werf</option><option value="later">Nee · transport anders geregeld</option></select><div id="ilfrtransport" hidden>'+ilFleetTransportFields('ilfrt','','',day)+'<p class="mut" id="ilfrorigin"></p></div><div id="ilfrsite">'+ilFleetInput('ilfrdest','Werflocatie (geplande bestemming)','')+'</div></div><div class="card" id="ilfrpreview"></div>';
 ilFleetForm('Machine inplannen',body,'Machine inplannen',()=>{
  const a=ilFleetField('ilfra'),b=ilFleetField('ilfrb'),mode=ilFleetField('ilfrmode'),m=machines.find(m=>m.id===ilFleetField('ilfrm'));
  if(!m||!mode||!a||!b||a<todayISO()||b<a||ilFleetConflict(d.rentals,m.id,a,b,todayISO()))return toast('Controleer machine, periode en transportkeuze');
  const destination=ilFleetField(mode==='create'?'ilfrtto':'ilfrdest').trim(),td=ilFleetField('ilfrtdate');
  if(!destination)return toast('Vul de werflocatie in');
  if(mode==='create'&&(!ilFleetField('ilfrtfrom').trim()||!td||td<todayISO()||td>a))return toast('Vul beide transportadressen en een datum uiterlijk bij de start in');
  ilFleetWrite('request',{id:key,project_id:ilFleetField('ilfrp'),machine_id:m.id,start_date:a,end_date:b,unit:'day',planned_hours:null,note:ilFleetField('ilfrnote'),destination,transport_mode:mode,pickup:ilFleetField('ilfrtfrom').trim(),transport_date:td,transport_hours:Number(ilFleetField('ilfrthours'))},$('#ilfleetgo'));
 });
 const search=$('#ilfrsearch'),results=$('#ilfrresults'),selected=$('#ilfrselected'),field=$('#ilfrm');
 const suggest=(force=false)=>{
  const m=machines.find(x=>x.id===field.value),site=projects.find(x=>x.id===ilFleetField('ilfrp')),a=ilFleetField('ilfra'),origin=ilFleetPickupSuggestion(m,d.rentals,a);
  if(force||!ilFleetField('ilfrtfrom'))$('#ilfrtfrom').value=origin.address;
  if(force||!ilFleetField('ilfrtto'))$('#ilfrtto').value=site?.adres||'';
  if(force||!ilFleetField('ilfrdest'))$('#ilfrdest').value=site?.adres||'';
  if(force||!ilFleetField('ilfrtdate'))$('#ilfrtdate').value=a;
  $('#ilfrorigin').textContent=origin.label;
 };
 const preview=()=>{
  const a=ilFleetField('ilfra'),b=ilFleetField('ilfrb'),mode=ilFleetField('ilfrmode'),m=machines.find(x=>x.id===field.value),conflict=ilFleetConflict(d.rentals,m?.id,a,b,todayISO());
  $('#ilfrtransport').hidden=mode!=='create';$('#ilfrsite').hidden=mode==='create';
  $('#ilfleetgo').disabled=!m||!mode||!a||!b||b<a||a<todayISO()||conflict;
  $('#ilfrpreview').innerHTML='<b>'+ilFleetDays(a,b,true)+' kalenderdagen</b><div class="mut">'+(!m?'Selecteer eerst een machine.':conflict?'Niet beschikbaar in deze periode.':'Beschikbaar volgens de huidige planning; de server controleert opnieuw.')+'</div>';
 };
 const showResults=()=>{
  const current=machines.find(m=>m.id===field.value);selected.textContent=current?'Geselecteerd: '+ilFleetRequestLabel(current):'';selected.hidden=!current;results.hidden=!!current;
  if(current){results.innerHTML='';return}
  const a=ilFleetField('ilfra'),b=ilFleetField('ilfrb'),found=ilFleetRequestResults(machines,d.categories,search.value);
  results.innerHTML=found.length?found.map(m=>'<button type="button" class="il-fleet-request-option" data-id="'+esc(m.id)+'"><span><b>'+esc(ilFleetRequestLabel(m))+'</b><small>'+esc(m.current_location||m.depot||'Locatie onbekend')+(ilFleetConflict(d.rentals,m.id,a,b,todayISO())?' · Niet vrij':'')+'</small></span><span aria-hidden="true">›</span></button>').join(''):'<p class="mut">Geen actieve machines gevonden.</p>';
 };
 search.oninput=()=>{field.value='';showResults();preview()};
 results.onclick=e=>{const btn=e.target.closest('button[data-id]'),m=btn&&machines.find(x=>x.id===btn.dataset.id);if(!m)return;field.value=m.id;search.value=ilFleetRequestLabel(m);suggest(true);showResults();preview()};
 $('#ilfrp').onchange=()=>{const site=projects.find(x=>x.id===ilFleetField('ilfrp'));$('#ilfrtto').value=$('#ilfrdest').value=site?.adres||'';preview()};
 $('#ilfra').onchange=()=>{if(ilFleetField('ilfrb')<ilFleetField('ilfra'))$('#ilfrb').value=ilFleetField('ilfra');suggest(true);showResults();preview()};
 $('#ilfrb').onchange=()=>{showResults();preview()};$('#ilfrmode').onchange=()=>{suggest();preview()};
 suggest(true);showResults();preview();
}
function ilFleetConfirm(id){const r=ilFleetBooking(id);if(!isBeheer()||!r||r.status!=='requested')return;
 ilFleetForm('Oude aanvraag inplannen','<p>'+esc(ilFleetStoredLabel(r.machine_label))+' · '+esc(r.project_name)+'</p><p>'+esc(r.start_date)+' t/m '+esc(r.end_date)+'</p><p class="mut">De server controleert de volledige periode op overlap. Bestaande aanvragen kunnen éénmalig omgezet worden.</p>','Inplannen',()=>ilFleetWrite('approve',{id,revision:r.revision},$('#ilfleetgo')));
}
function ilFleetCancel(id){const r=ilFleetBooking(id);if(!r||!isStaff())return;ilFleetForm('Aanvraag / reservering annuleren','<p>'+esc(ilFleetStoredLabel(r.machine_label))+' · '+esc(r.project_name)+'</p>','Annuleren bevestigen',()=>ilFleetWrite('cancel',{id,revision:r.revision},$('#ilfleetgo')))}
function ilFleetIssue(id){const r=ilFleetBooking(id);if(!r||!isStaff())return;ilFleetForm('Aankomst handmatig registreren','<p>'+esc(ilFleetStoredLabel(r.machine_label))+' · '+esc(r.project_name)+'</p><p>Aankomst: '+esc(todayISO())+'</p><p class="mut">Normaal registreert InfraLink de locatie automatisch na afgewerkt transport of een afgewerkte opdracht met deze machine. Gebruik dit alleen als manuele correctie.</p>','Op de werf registreren',()=>ilFleetWrite('issue',{id,revision:r.revision},$('#ilfleetgo')))}
function ilFleetResize(id){
 const r=ilFleetBooking(id);if(!isBeheer()||!r)return;
 ilFleetForm('Innameperiode wijzigen',(r.status==='reserved'?ilFleetInput('ilfresizea','Inname vanaf',r.start_date,'date'):'<p>Werkelijke inname: '+esc(r.actual_start)+'</p>')+ilFleetInput('ilfresizeb','Inname tot en met',r.end_date,'date')+'<p class="mut">Dubbele reserveringen worden geweigerd. Controleer ook de transportdatum.</p>','Wijziging opslaan',()=>ilFleetWrite('resize',{id,revision:r.revision,start_date:r.status==='reserved'?ilFleetField('ilfresizea'):r.start_date,end_date:ilFleetField('ilfresizeb')},$('#ilfleetgo')));
}
function ilFleetReturn(id){
 const r=ilFleetBooking(id),d=ilFleetData();if(!r||!d||!isStaff())return;
 const m=d.machines.find(x=>x.id===r.machine_id),next=d.rentals.filter(x=>x.machine_id===r.machine_id&&x.status==='reserved'&&x.end_date>=todayISO()).sort((a,b)=>a.start_date.localeCompare(b.start_date))[0];
 const body='<p>'+esc(ilFleetStoredLabel(r.machine_label))+' · '+esc(r.project_name)+'</p><b>Waar gaat de machine hierna naartoe?</b><select id="ilfinishmode"><option value="stay">Blijft op de huidige werf</option><option value="depot">Transport terug naar depot</option>'+(next?'<option value="next">Volgende werf · '+esc(next.project_name)+'</option>':'')+'</select><div id="ilfinishtransport" hidden>'+ilFleetTransportFields('ilft',m?.current_location||ilFleetDestination(r),m?.depot||'',todayISO())+'</div><p class="mut" id="ilfinishinfo"></p>'+(r.unit==='hour'&&!r.billing_disabled?ilFleetInput('ilfactualh','Werkelijke gebruiksuren (bestaande registratie)','','number','min="0" step="0.01"'):'')+ilFleetText('ilfreturnnote','Opmerking / schade');
 ilFleetForm('Gebruiksperiode beëindigen',body,'Periode beëindigen',()=>{
  const mode=ilFleetField('ilfinishmode'),existing=mode==='next'&&next?.inbound_order_id&&RAW.items.some(i=>i.id===next.inbound_order_id&&!i.gedaan&&!i.qsDeletedAt);
  if(mode!=='stay'&&!existing&&(!ilFleetField('ilftfrom').trim()||!ilFleetField('ilftto').trim()||!ilFleetField('ilftdate')||ilFleetField('ilftdate')<todayISO()))return toast('Vul de transportgegevens in');
  ilFleetWrite('return',{id,revision:r.revision,actual_hours:r.unit==='hour'?ilFleetNum('ilfactualh'):null,return_note:ilFleetField('ilfreturnnote'),finish_mode:mode,next_id:next?.id||null,pickup:ilFleetField('ilftfrom').trim(),destination:ilFleetField('ilftto').trim(),transport_date:ilFleetField('ilftdate'),transport_hours:Number(ilFleetField('ilfthours'))},$('#ilfleetgo'));
 });
 const update=()=>{const mode=ilFleetField('ilfinishmode'),existing=mode==='next'&&next?.inbound_order_id&&RAW.items.some(i=>i.id===next.inbound_order_id&&!i.gedaan&&!i.qsDeletedAt);$('#ilfinishtransport').hidden=mode==='stay'||!!existing;$('#ilftto').value=mode==='next'?ilFleetDestination(next):m?.depot||'';$('#ilfinishinfo').textContent=existing?'De bestaande gekoppelde transportopdracht wordt hergebruikt.':mode==='stay'?'De geregistreerde locatie blijft ongewijzigd.':'De locatie verandert pas wanneer het transport afgewerkt is.'};
 $('#ilfinishmode').onchange=update;update();
}
function ilFleetLinkedTransport(id){const item=RAW.items.find(x=>x.id===id);if(!item)return '<span class="mut">Transport niet beschikbaar</span>';return '<button class="btn sec sm" data-id="'+esc(id)+'" onclick="opsWorkDetail(this.dataset.id)">Transport · '+(item.gedaan?'afgewerkt':item.gepland?esc(item.gepland+(item.uur?' '+item.uur:'')):'te plannen')+'</button>'}

function ilFleetRentalRow(r,showProject=true){
 const admin=isBeheer(),today=todayISO(),live=r.status==='active',over=live&&r.end_date<today;

 let buttons='';
 if(admin&&r.status==='requested')buttons+=ilFleetIdBtn('Inplannen','ilFleetConfirm',r.id,'sm');
 if(['requested','reserved'].includes(r.status)&&(admin||r.status==='requested'&&r.requested_by===AUTH.id))buttons+=ilFleetIdBtn('Annuleren','ilFleetCancel',r.id);
 if(r.status==='reserved')buttons+=ilFleetIdBtn('Aankomst handmatig','ilFleetIssue',r.id,'sm');
 if(admin&&['reserved','active'].includes(r.status))buttons+=ilFleetIdBtn('Periode wijzigen','ilFleetResize',r.id);
 if(live)buttons+=ilFleetIdBtn('Periode beëindigen','ilFleetReturn',r.id,'sm');
 return '<div class="card il-fleet-rental"><div class="row"><div class="col"><b>'+esc(ilFleetStoredLabel(r.machine_label))+'</b>'+(showProject?'<div class="mut">'+esc(r.project_name)+'</div>':'')+'</div>'+ilFleetBadge(r.status)+'</div><div class="mut">Gepland: '+esc(r.start_date)+' t/m '+esc(r.end_date)+(r.destination?' · '+esc(r.destination):'')+'</div>'+(r.actual_start?'<div class="mut">Werkelijk: '+esc(r.actual_start)+' t/m '+esc(r.actual_end||'op de werf')+'</div>':'')+(over?'<p class="badge r">Innameperiode overschreden</p>':'')+(r.note?'<div class="mut">'+esc(r.note)+'</div>':'')+(r.return_note?'<div class="mut">Retour: '+esc(r.return_note)+'</div>':'')+(r.inbound_order_id?ilFleetLinkedTransport(r.inbound_order_id):'')+(r.outbound_order_id?ilFleetLinkedTransport(r.outbound_order_id):'')+(buttons?'<div class="acts" style="margin-top:10px">'+buttons+'</div>':'')+'</div>';
}
function ilFleetMachineDetail(id){
 const m=ilFleetFind(id),d=ilFleetData();if(!m||!d||!isStaff())return;
 V.ilFleetMachine=id;V.ilFleetView='detail';go('fleet');
}
function ilFleetRequestMachine(id){ilFleetRequest('',id)}
function ilFleetMachineState(m,rows,today){if(m.state!=='available')return m.state;if(rows.some(r=>r.status==='active'))return 'active';if(rows.some(r=>r.status==='reserved'&&r.start_date<=today&&r.end_date>=today))return 'reserved';return 'available'}
const IL_FLEET_OPERATIONAL={available:'Actief',out:'Niet actief',maintenance:'Onderhoud',archived:'Gearchiveerd'};
function ilFleetOperationalLabel(state){return IL_FLEET_OPERATIONAL[state]||state}
function ilFleetMachineMatches(m,query){return !query||[m.code,m.brand,m.model,m.machine_type,m.serial,m.depot,m.current_location].some(x=>ilFleetKnown(x).toLowerCase().includes(query))}
function ilFleetMachineFilter(m,filter){return filter==='archived'?m.state==='archived':m.state!=='archived'&&(filter==='all'||m.state===filter||filter==='attention'&&['maintenance','out'].includes(m.state))}
function ilFleetStatusChange(el){
 const m=ilFleetFind(el.dataset.id),next=el.value;
 if(!m)return;
 el.value=m.state;
 if(!isBeheer()||m.state==='archived'||!['available','out','maintenance'].includes(next)||next===m.state)return;
 const d=ilFleetData();if(!d)return;
 if(next!=='available'&&d.rentals.some(r=>r.machine_id===m.id&&['requested','reserved','active'].includes(r.status)))return toast('Openstaande verhuur: handel eerst de aanvragen, reserveringen of actieve verhuur af.');
 return ilFleetWrite('machine_state',{id:m.id,revision:m.revision,state:next},el);
}
function ilFleetMachineCard(m,d){
 const rows=d.rentals.filter(r=>r.machine_id===m.id),state=ilFleetMachineState(m,rows,todayISO()),active=rows.find(r=>r.status==='active')||rows.filter(r=>r.status==='reserved').sort((a,b)=>a.start_date.localeCompare(b.start_date))[0];
 const name=ilFleetIdentity(m)||ilFleetKnown(m.machine_type)||m.code;
 const status=isBeheer()&&m.state!=='archived'
  ?'<select class="il-fleet-status-select" aria-label="Status '+esc(m.code)+'" data-id="'+esc(m.id)+'" onchange="ilFleetStatusChange(this)" '+(!navigator.onLine?'disabled':'')+'>'+['available','out','maintenance'].map(k=>'<option value="'+k+'" '+(m.state===k?'selected':'')+'>'+IL_FLEET_OPERATIONAL[k]+'</option>').join('')+'</select>'
  :'<span class="il-fleet-status-label">'+esc(ilFleetOperationalLabel(m.state))+'</span>';
 return '<div class="il-fleet-machine-line is-'+esc(m.state)+'"><button type="button" class="il-fleet-machine-open" data-id="'+esc(m.id)+'" onclick="ilFleetMachineDetail(this.dataset.id)"><b>'+esc(name)+'</b><small>'+esc([m.code,ilFleetKnown(m.machine_type),m.current_location||'Locatie onbekend'].filter(Boolean).join(' · '))+'</small>'+(state==='active'||state==='reserved'||active?.status==='reserved'?'<small class="il-fleet-usage">'+esc(IL_FLEET_STATUS[active?.status||state]+(active?.project_name?' · '+active.project_name:''))+'</small>':'')+'</button>'+status+'<button type="button" class="il-fleet-machine-arrow" aria-label="Dossier '+esc(m.code)+'" data-id="'+esc(m.id)+'" onclick="ilFleetMachineDetail(this.dataset.id)">›</button></div>';
}
function ilFleetSearchChanged(el){
 V.ilFleetSearch=el.value;
 const pos=el.selectionStart;
 render();
 const input=$('#ilfleetsearch');if(input){input.focus();if(pos!==null)input.setSelectionRange(pos,pos)}
}
function ilFleetGroupToggle(el){
 V.ilFleetCollapsed=V.ilFleetCollapsed||{};
 V.ilFleetCollapsed[el.dataset.id]=el.parentElement.open;
}
function ilFleetMachineGroups(rows,d){
 const groups=new Map();
 for(const m of rows){const key=m.category_id||'';if(!groups.has(key))groups.set(key,[]);groups.get(key).push(m)}
 return [...groups].sort((a,b)=>(d.categories.find(c=>c.id===a[0])?.name||'Overige').localeCompare(d.categories.find(c=>c.id===b[0])?.name||'Overige','nl')).map(([id,items])=>{
  const cat=d.categories.find(c=>c.id===id),collapsed=!V.ilFleetSearch?.trim()&&V.ilFleetCollapsed?.[id];
  return '<details class="il-fleet-group" '+(collapsed?'':'open')+'><summary data-id="'+esc(id)+'" onclick="ilFleetGroupToggle(this)"><b>'+esc(cat?.name||'Overige')+'</b><span>'+items.length+'</span></summary><div class="il-fleet-list">'+items.sort((a,b)=>a.code.localeCompare(b.code,'nl',{numeric:true})).map(m=>ilFleetMachineCard(m,d)).join('')+'</div></details>';
 }).join('');
}
function ilFleetSetView(view){V.ilFleetView=view;V.ilFleetMachine=null;V.ilFleetFilter='all';render()}
function ilFleetOpenCalendar(){if(!isStaff())return;V.ilFleetView='calendar';V.ilFleetCategory='';V.ilFleetFilter='all';go('fleet')}
function ilFleetSetCategory(id){V.ilFleetCategory=id;V.ilFleetView='machines';V.ilFleetFilter='all';render()}
function ilFleetWeek(delta){V.ilFleetWeek=ilFleetDateAdd(V.ilFleetWeek||todayISO(),delta);render()}
function ilFleetCalendarGroups(d,category='',type=''){
 const groups=new Map();
 for(const m of d.machines){
  if(m.state==='archived'||(category&&m.category_id!==category)||(type&&ilFleetKnown(m.machine_type)!==type))continue;
  const key=m.category_id||'';
  if(!groups.has(key))groups.set(key,{id:key,name:d.categories.find(c=>c.id===key)?.name||'Overige',machines:[]});
  groups.get(key).machines.push(m);
 }
 return [...groups.values()].sort((a,b)=>a.name.localeCompare(b.name,'nl')).map(g=>({...g,machines:g.machines.sort((a,b)=>String(a.machine_type||'').localeCompare(String(b.machine_type||''),'nl')||String(a.code||'').localeCompare(String(b.code||''),'nl',{numeric:true}))}));
}
function ilFleetCalendarSetFilter(kind,value){
 if(kind==='category'){V.ilFleetCalendarCategory=value;V.ilFleetCalendarType=''}
 if(kind==='type')V.ilFleetCalendarType=value;
 render();
}
function ilFleetCalendar(d,embedded=false){
 const first=V.ilFleetWeek||todayISO(),dates=Array.from({length:7},(_,i)=>ilFleetDateAdd(first,i)),today=todayISO();
 const machines=d.machines.filter(m=>m.state!=='archived'),categories=d.categories.filter(c=>machines.some(m=>m.category_id===c.id));
 const wanted=V.ilFleetCalendarCategory??V.ilFleetCategory??'',cat=categories.some(c=>c.id===wanted)?wanted:'';
 const types=[...new Set(machines.filter(m=>!cat||m.category_id===cat).map(m=>ilFleetKnown(m.machine_type)).filter(Boolean))].sort((a,b)=>a.localeCompare(b,'nl'));
 const type=types.includes(V.ilFleetCalendarType)?V.ilFleetCalendarType:'',groups=ilFleetCalendarGroups(d,cat,type),count=groups.reduce((n,g)=>n+g.machines.length,0);
 const filters='<div class="il-fleet-calendar-filters"><label>Categorie<select aria-label="Categorie materieelplanning" onchange="ilFleetCalendarSetFilter(\'category\',this.value)"><option value="">Alle categorieën</option>'+ilFleetOptions(categories,cat)+'</select></label><label>Machinetype<select aria-label="Machinetype materieelplanning" onchange="ilFleetCalendarSetFilter(\'type\',this.value)"><option value="">Alle machinetypes</option>'+types.map(t=>'<option value="'+esc(t)+'" '+(t===type?'selected':'')+'>'+esc(t)+'</option>').join('')+'</select></label><span class="mut">'+count+' machines</span></div>';
 const body=groups.map(g=>'<tr class="il-fleet-cal-category"><th scope="rowgroup" class="il-fleet-cal-sticky">'+esc(g.name)+' <small>('+g.machines.length+')</small></th><td colspan="'+dates.length+'"></td></tr>'+g.machines.map(m=>{
  const label=ilFleetIdentity(m);
  return '<tr class="il-fleet-cal-machine"><th scope="row" class="who il-fleet-cal-sticky"><button type="button" class="il-fleet-cal-name" data-id="'+esc(m.id)+'" onclick="ilFleetMachineDetail(this.dataset.id)"><b>'+esc(ilFleetKnown(m.machine_type)||g.name)+'</b><small>'+esc([m.code,label].filter(Boolean).join(' · '))+'</small>'+(m.state!=='available'?'<small class="il-fleet-cal-status is-'+esc(m.state)+'">'+esc(ilFleetOperationalLabel(m.state))+'</small>':'')+'</button></th>'+dates.map(day=>{
   const r=d.rentals.find(r=>r.machine_id===m.id&&['reserved','active'].includes(r.status)&&(r.actual_start||r.start_date)<=day&&(r.status==='active'&&r.end_date<today?true:r.end_date>=day));
   return '<td>'+ (r?'<span class="badge '+(r.status==='active'?'b':'d-or')+'">'+esc(r.project_name)+'</span>':m.state!=='available'?'<span class="badge '+(m.state==='maintenance'?'d-or':'n')+'">'+esc(ilFleetOperationalLabel(m.state))+'</span>':'<button class="il-fleet-free" type="button" data-id="'+esc(m.id)+'" data-day="'+esc(day)+'" '+(day<today?'disabled':'')+' onclick="ilFleetRequest(\'\',this.dataset.id,this.dataset.day)">Vrij</button>')+'</td>';
  }).join('')+'</tr>';
 }).join('')).join('');
 return '<div class="card">'+(embedded?'':'<div class="row">'+ilFleetBtn('‹','ilFleetWeek(-7)')+'<b class="col">'+esc(first)+' – '+esc(dates[6])+'</b>'+ilFleetBtn('›','ilFleetWeek(7)')+'</div>')+'<div class="mut">Geplande en werkelijke gebruiksperiodes · tik op een vrije dag om materieel in te plannen.</div>'+filters+(count?'<div class="wb il-fleet-calendar" tabindex="0" role="region" aria-label="Materieelplanning"><table><thead><tr><th scope="col" class="il-fleet-cal-sticky">Machinetype / machine</th>'+dates.map(d=>'<th scope="col">'+esc(fmtDay(d))+'</th>').join('')+'</tr></thead><tbody>'+body+'</tbody></table></div>':'<div class="empty">Geen machines voor deze filters.</div>')+'</div>';
}
function ilFleetAlerts(){
 if(!isStaff())return '';
 const d=ilFleetData();if(!d)return '<div class="card"><b>Materieel</b><div class="mut">Machinepark '+(ilFleetState().status==='error'?'niet beschikbaar':'laden…')+'</div>'+ilFleetBtn('Machinepark openen',"go('fleet')")+'</div>';
 const t=todayISO(),requests=d.rentals.filter(r=>r.status==='requested').length,returns=d.rentals.filter(r=>r.status==='active'&&r.end_date===t).length,late=d.rentals.filter(r=>r.status==='active'&&r.end_date<t).length,maintenance=d.machines.filter(m=>['maintenance','out'].includes(m.state)).length;
 const conflicts=d.rentals.filter(r=>r.status==='reserved'&&d.rentals.some(q=>q.machine_id===r.machine_id&&q.status==='active'&&q.end_date<t)).length;
 const cats=[['Aanvragen',requests,'requested'],['Vandaag einde periode',returns,'due'],['Periode overschreden',late,'late'],['Reservering bedreigd door laattijdige retour',conflicts,'conflicts'],['Onderhoud / buiten dienst',maintenance,'maintenance']];
 return '<div class="card"><div class="row"><b class="col">Materieel · aandacht vereist</b>'+ilFleetBtn('Machinepark',"go('fleet')")+'</div><div class="il-action-grid">'+cats.map(([l,n,k])=>'<button class="il-action-tile" data-key="'+k+'" onclick="ilFleetAlertOpen(this.dataset.key)"><span class="il-action-copy"><b>'+l+'</b></span><strong>'+n+'</strong><span>›</span></button>').join('')+'</div></div>';
}
function ilFleetAlertOpen(k){if(!isStaff())return;V.ilFleetView=k==='maintenance'?'machines':'rentals';V.ilFleetFilter=k==='maintenance'?'attention':k;V.ilFleetCategory='';go('fleet')}
function vFleet(){
 if(!isStaff())return '<div class="empty">Geen toegang.</div>';
 const d=ilFleetData();if(!d)return ilFleetUnavailable();
 const view=V.ilFleetView||'machines',today=todayISO(),all=d.machines.filter(m=>m.state!=='archived');
 const tabs=[['machines','Machinepark'],['rentals','Ingepland'],['calendar','Materieelplanning'],...(isBeheer()?[['categories','Categorieën']]:[])];
 let h='<div class="row" style="margin-bottom:12px"><div class="col"><b>Eigen materieel · planning en logistiek</b><div class="mut">Beschikbaarheid en projectkoppeling</div></div>'+ilFleetBtn('Vernieuwen','ilFleetRefresh()')+'</div>'+(navigator.onLine?'':'<p class="mut">Offline: gegevens kunnen verouderd zijn.</p>')+'<div class="tabs il-fleet-tabs">'+tabs.map(([k,l])=>'<button class="'+(k===view?'on':'')+'" data-key="'+k+'" onclick="ilFleetSetView(this.dataset.key)">'+l+'</button>').join('')+'</div>';
 if(view==='categories'&&isBeheer())return h+ilFleetBtn('+ Categorie',"ilFleetCategoryEdit('')",'big')+d.categories.map(c=>'<div class="card"><div class="row"><div class="col"><b>'+esc(c.name)+'</b> '+(c.archived?ilFleetBadge('archived'):'')+'<div class="mut">'+esc(c.types.map(ilFleetKnown).filter(Boolean).join(' · '))+'</div></div>'+ilFleetIdBtn('Wijzigen','ilFleetCategoryEdit',c.id)+'</div></div>').join('');
 if(view==='detail'){
  const m=d.machines.find(m=>m.id===V.ilFleetMachine);if(!m)return h+'<div class="empty">Machine niet gevonden</div>';
  const rows=d.rentals.filter(r=>r.machine_id===m.id);
  return h+ilFleetBtn('Terug naar machinepark',"ilFleetSetView('machines')")+'<div class="card"><h3>'+esc(ilFleetMachineLabel(m))+'</h3>'+ilFleetMachineMeta(m)+(ilFleetKnown(m.note)?'<p style="white-space:pre-wrap">'+esc(m.note)+'</p>':'')+'<p><b>'+esc(ilFleetOperationalLabel(m.state))+'</b> · '+esc(m.depot||'Geen depot')+'</p>'+ilFleetBadge(ilFleetMachineState(m,rows,today))+ilFleetLocationHtml(m,rows)+(isBeheer()?ilFleetIdBtn('Machine aanpassen','ilFleetMachineEdit',m.id):'')+(m.state==='available'?ilFleetIdBtn('Inplannen','ilFleetRequestMachine',m.id,'sm'):'')+'</div><h2>Gebruikshistoriek</h2>'+ (rows.map(r=>ilFleetRentalRow(r)).join('')||'<div class="empty">Nog geen gebruiksperiode</div>');
 }
 if(view==='calendar')return h+ilFleetCalendar(d);
 if(view==='rentals'){
  const f=['all','requested','reserved','active','due','late','returned','cancelled','conflicts'].includes(V.ilFleetFilter)?V.ilFleetFilter:'all',rows=d.rentals.filter(r=>f==='all'||r.status===f||f==='due'&&r.status==='active'&&r.end_date===today||f==='late'&&r.status==='active'&&r.end_date<today||f==='conflicts'&&r.status==='reserved'&&d.rentals.some(q=>q.machine_id===r.machine_id&&q.status==='active'&&q.end_date<today));
  return h+ilFleetBtn('+ Materieel inplannen','ilFleetRequest()','big')+'<div class="chips">'+[['all','Alle'],['requested','Oude aanvragen'],['reserved','Ingepland'],['active','Op de werf'],['due','Vandaag einde periode'],['late','Periode overschreden'],['conflicts','Conflict door laattijdige retour'],['returned','Retour'],['cancelled','Geannuleerd']].map(([k,l])=>'<button class="chip '+(k===f?'on':'')+'" data-key="'+k+'" onclick="V.ilFleetFilter=this.dataset.key;render()">'+l+'</button>').join('')+'</div>'+(rows.map(r=>ilFleetRentalRow(r)).join('')||'<div class="empty">Geen gebruiksperiodes in deze categorie.</div>');
 }
 const counts={available:0,out:0,maintenance:0};all.forEach(m=>{counts[m.state]=(counts[m.state]||0)+1});
 const filter=['all','available','out','maintenance','attention','archived'].includes(V.ilFleetFilter)?V.ilFleetFilter:'all',cat=V.ilFleetCategory||'';
 h+='<div class="il-fleet-overview"><div class="row"><b class="col">'+all.length+' machines</b>'+(isBeheer()?ilFleetBtn('+ Machine toevoegen',"ilFleetMachineEdit('')",'sm'):'')+'</div><div class="il-fleet-counters">'+[['available','Actief'],['out','Niet actief'],['maintenance','Onderhoud']].map(([k,l])=>'<button type="button" class="il-fleet-counter is-'+k+(filter===k?' on':'')+'" data-key="'+k+'" aria-pressed="'+(filter===k)+'" onclick="V.ilFleetFilter=V.ilFleetFilter===this.dataset.key?\'all\':this.dataset.key;render()"><span>'+l+'</span><b>'+counts[k]+'</b></button>').join('')+'</div>';
 h+='<div class="il-fleet-search"><input type="text" id="ilfleetsearch" aria-label="Zoek een machine" placeholder="Zoek op nummer, merk, model, type of depot…" value="'+esc(V.ilFleetSearch||'')+'" oninput="ilFleetSearchChanged(this)"><select aria-label="Categorie" onchange="ilFleetSetCategory(this.value)"><option value="">Alle categorieën</option>'+ilFleetOptions(d.categories.filter(c=>!c.archived),cat)+'</select></div>';
 h+='<div class="chips">'+[['all','Alle'],['available','Actief'],['out','Niet actief'],['maintenance','Onderhoud'],...(filter==='attention'?[['attention','Onderhoud / niet actief']]:[]),...(isBeheer()?[['archived','Gearchiveerd']]:[])].map(([k,l])=>'<button type="button" class="chip '+(k===filter?'on':'')+'" data-key="'+k+'" onclick="V.ilFleetFilter=this.dataset.key;render()">'+l+'</button>').join('')+'</div></div>';
 const query=String(V.ilFleetSearch||'').trim().toLowerCase();
 const rows=d.machines.filter(m=>ilFleetMachineMatches(m,query)&&(!cat||m.category_id===cat)&&ilFleetMachineFilter(m,filter));
 return h+(ilFleetMachineGroups(rows,d)||'<div class="empty">Geen machines. Voeg materieel toe of wijzig de filters.</div>');
}
function ilFleetProject(p){
 if(!isStaff())return '';const d=ilFleetData();if(!d)return ilFleetUnavailable();
 const rows=d.rentals.filter(r=>r.project_id===p.id);
 return '<div class="row" style="margin:12px 0"><h2 class="col" style="margin:0">Materieel op de werf</h2>'+(p.status!=='klaar'?'<button class="btn sm" data-id="'+esc(p.id)+'" onclick="ilFleetRequest(this.dataset.id)">+ Inplannen</button>':'')+'</div>'+(rows.map(r=>ilFleetRentalRow(r,false)).join('')||'<div class="empty">Nog geen materieel gekoppeld.</div>');
}
function ilFleetPeriod(r,per,today){
 if(r.status!=='returned'||!r.actual_end)return false;if(per==='alles')return true;
 const month=today.slice(0,7),prev=ilFleetDateAdd(month+'-01',-1).slice(0,7);return r.actual_end.slice(0,7)===(per==='vorige'?prev:month);
}
function ilFleetCostRows(d){
 const visible=new Set(S.projects.map(p=>p.id));return d.rentals.filter(r=>visible.has(r.project_id)&&(!V.cprj||r.project_id===V.cprj)&&ilFleetPeriod(r,V.cper||'maand',todayISO()));
}
function ilFleetCalcCard(){return ''} // Retained historical rates; financial UI temporarily disabled.
function ilFleetCsv(){return toast('Interne materieeltarieven zijn voorlopig uitgeschakeld.');}
