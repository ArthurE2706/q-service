/* InfraLink 3.3 — flat order model. No nested work units. */
const IL_ORDER_TYPES=['Voegvullen','Zagen','Boren','Signalisatie','Transport','Werfwerkzaamheden'];
const IL_DRILL_MATS=['Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'];
const IL_TRANSPORT_TYPES={ophalen:'Materiaal ophalen',leveren:'Materiaal leveren',machine:'Machinetransport'};
const IL_SITE_TYPES={voorbereiden:'Voorbereidende werken',betonvakken:'Betonvakken',voetpadwerk:'Voetpadwerk',riolering:'Riolering',wegenisherstel:'Herstel wegenis algemeen'};
const IL_SITE_LEGACY={herstellen:'Herstellingswerken',opbraak:'Opbraakwerken',reinigen:'Reinigingswerken',opruimen:'Opruimwerken',afwerking:'Afwerkingswerken',overig:'Overige werkzaamheden'};
function ilTransportOrder(v){return v?.taak==='Transport'}
function ilMachineTransport(v){return ilTransportOrder(v)&&v.actie==='machine'}
function ilSiteOrder(v){return v?.taak==='Werfwerkzaamheden'}
function ilGeneralOrder(v){return ilTransportOrder(v)||ilSiteOrder(v)}
function ilOrderActionLabel(v){return (ilTransportOrder(v)?IL_TRANSPORT_TYPES[v.actie]:ilSiteOrder(v)?(IL_SITE_TYPES[v.actie]||IL_SITE_LEGACY[v.actie]):v.actie)||''}
const IL_SAW_MATS={beton:'Beton',asfalt:'Asfalt',klinkers:'Klinkers',kasseien:'Kasseien',overige:'Overige'};
let IL_ORDER=null,IL_ORDER_BUSY=false,IL_CORE=null,IL_CORE_BUSY=false,IL_TIMER_BUSY=false;
function ilArg(s){return esc(JSON.stringify(String(s)))}
function ilLocation(g){return !!g&&Number.isFinite(g.lat)&&Number.isFinite(g.lng)&&Math.abs(g.lat)<=90&&Math.abs(g.lng)<=180}
function ilOptionalNumber(x,integer=false){return x==null||String(x).trim()===''||Number.isFinite(Number(x))&&Number(x)>0&&(!integer||Number.isInteger(Number(x)))}
function ilLayers(m){return m==='Greppel'?['Rijke beton','Schraalbeton']:[m]}
function ilDesiredDateValid(value){
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value)||value.slice(0,4)==='0000')return false;
 const date=new Date(value+'T00:00:00Z');return Number.isFinite(date.getTime())&&date.toISOString().slice(0,10)===value;
}
// Only explicit links within the same project participate. Historical orders remain readable.
function ilSignalEdges(items){
 const live=items.filter(x=>x&&x.kind==='vak'&&x.taak&&!x.qsDeletedAt&&!x.ilRetired),byId=new Map(live.map(x=>[x.id,x])),out=[],seen=new Set();
 const add=(work,signal,action)=>{if(!work||!signal||work.taak==='Signalisatie'||signal.taak!=='Signalisatie'||work.pid!==signal.pid||(signal.actie||'plaatsen')!==action)return;const key=work.id+'|'+signal.id+'|'+action;if(!seen.has(key)){seen.add(key);out.push({work,signal,action})}};
 for(const x of live){if(x.taak==='Signalisatie'){const action=x.actie||'plaatsen';if(['plaatsen','weghalen'].includes(action))add(byId.get(x.ilSignalFor||x.bron),x,action)}else{add(x,byId.get(x.ilPlaceId),'plaatsen');add(x,byId.get(x.ilRemoveId),'weghalen')}}
 return out;
}
function ilSignalDateBounds(id,items,field='qsDesiredDate'){
 let min='',max='';
 for(const {work,signal,action} of ilSignalEdges(items)){
  const other=work.id===id?signal:signal.id===id?work:null;if(!other)continue;
  const day=field==='gepland'?(other.gepland||other.qsDesiredDate):other.qsDesiredDate;if(!ilDesiredDateValid(day))continue;
  const lower=work.id===id?action==='plaatsen':action==='weghalen';
  if(lower&&(!min||day>min))min=day;if(!lower&&(!max||day<max))max=day;
 }
 return {min,max};
}
function ilSignalDateError(date,bounds){
 if(!ilDesiredDateValid(date))return '';
 if(bounds.min&&date<bounds.min)return 'Uitvoeringsdatum kan niet vóór '+bounds.min+' liggen wegens gekoppelde signalisatie.';
 if(bounds.max&&date>bounds.max)return 'Uitvoeringsdatum kan niet na '+bounds.max+' liggen wegens gekoppelde signalisatie.';
 return '';
}
function ilSignalDraftItems(d){
 const main={...d,kind:'vak'},drafts=Object.values(d.signalDraft||{}).map(x=>({...x,pid:d.pid,kind:'vak',taak:'Signalisatie'}));
 return [...RAW.items.filter(x=>x.id!==d.id&&!drafts.some(y=>y.id===x.id)),main,...drafts];
}
function ilSignalBoundsMarkup(bounds){return (bounds.min?' min="'+esc(bounds.min)+'"':'')+(bounds.max?' max="'+esc(bounds.max)+'"':'')}
function ilOrderDesiredMarkup(d){
 const bounds=ilSignalDateBounds(d.id,ilSignalDraftItems(d)),problem=ilSignalDateError(d.qsDesiredDate,bounds);
 return '<label>Gewenste uitvoeringsdatum *</label><input id="il-desired-date" type="date" required value="'+esc(d.qsDesiredDate||'')+'"'+ilSignalBoundsMarkup(bounds)+' onchange="ilOrderDesiredPick(this)">'+(bounds.min||bounds.max?'<div class="mut">Signalisatie: '+esc([bounds.min?'vanaf '+bounds.min:'',bounds.max?'tot '+bounds.max:''].filter(Boolean).join(' · '))+'</div>':'')+(problem?'<div class="mut" role="alert">'+esc(problem)+'</div>':'');
}
function ilOrderDesiredPick(input){const d=IL_ORDER;if(!d||IL_ORDER_BUSY)return;const problem=ilSignalDateError(input.value,ilSignalDateBounds(d.id,ilSignalDraftItems(d)));if(problem){input.value=d.qsDesiredDate||'';return toast(problem)}d.qsDesiredDate=input.value}
function ilSignalPlanningProblem(items,ids=null){
 for(const {work,signal,action} of ilSignalEdges(items)){
  if(ids&&!ids.includes(work.id)&&!ids.includes(signal.id))continue;
  if(!work.gepland&&!signal.gepland)continue;
  const wd=work.gepland||work.qsDesiredDate,sd=signal.gepland||signal.qsDesiredDate;
  if(!ilDesiredDateValid(wd)||!ilDesiredDateValid(sd))continue;
  if(action==='plaatsen'?sd>wd:sd<wd)return 'Planning: signalisatie '+action+' moet '+(action==='plaatsen'?'vóór of op':'op of na')+' de hoofdopdracht gebeuren ('+wd+').';
 }
 return '';
}
function ilOrderValid(d){
 if(!d||!IL_ORDER_TYPES.includes(d.taak))return 'Kies de werkzaamheden.';
 if(ilTransportOrder(d)&&(d.crew||[]).length)return 'Transport heeft maximaal één uitvoerder.';
 if(!ilHoursValid(d.uren)&&!(d.edit&&Number(d.uren)===Number(d.original?.uren)&&Number(d.uren)>0))return 'Kies een geschatte werkduur van 1 tot 8 uur.';
 if(!ilLocation(d)&&!String(d.adres||'').trim())return 'Vul een locatie in.';
 if(!ilDesiredDateValid(d.qsDesiredDate))return 'Kies een geldige gewenste uitvoeringsdatum.';
 if(d.taak==='Boren'){
  if(!['kern','functioneel'].includes(d.ilDrillType)||typeof d.gemarkeerd!=='boolean'||!ilOptionalNumber(d.ilPlannedCount,true))return 'Kies het type boring, markering en eventueel een geldig aantal.';
  if(d.ilDrillType==='kern'&&(!Array.isArray(d.ilMaterials)||!d.ilMaterials.length||d.ilMaterials.some(x=>!IL_DRILL_MATS.includes(x))))return 'Kies minimaal één materiaal.';
  if(d.ilDrillType==='functioneel'&&(!['Deuvels','Splijten'].includes(d.ilPurpose)||!ilOptionalNumber(d.ilDiameter)||!ilOptionalNumber(d.ilDepth)))return 'Kies het doel en controleer eventuele afmetingen.';
 }
 if(d.taak==='Zagen'&&!ilOptionalNumber(d.lengte))return 'Vul een geldige lengte in.';
 if(d.taak==='Voegvullen'&&!['nee','breed'].includes(d.zaagType)&&!(d.edit&&d.original?.zaagType==='normaal'&&d.zaagType==='normaal'))return 'Kies of breedzagen nodig is (ja of nee).';
 if(d.taak==='Zagen'&&(!['normaal','breed','krimp'].includes(d.zaagType)||typeof d.gemarkeerd!=='boolean'||(d.zaagType==='normaal'&&(!Object.hasOwn(IL_SAW_MATS,d.materiaal)||!ilOptionalNumber(d.ilDepth)))))return 'Kies zaagtype, materiaal en markering; controleer de zaagdiepte.';
 if(d.taak==='Signalisatie'&&(!['plaatsen','weghalen','aanpassen'].includes(d.actie)||!sgValid(d.ilSignalMaterials||[])))return 'Controleer het type en de materiaallijst.';
 if(ilGeneralOrder(d)&&!Object.hasOwn(ilTransportOrder(d)?IL_TRANSPORT_TYPES:IL_SITE_TYPES,d.actie))return 'Kies de werkzaamheden.';
 if(ilTransportOrder(d)&&(!String(d.ilPickup||'').trim()||!String(d.adres||'').trim()))return 'Vul het ophaal- en afleveradres in.';
 if(ilMachineTransport(d)&&(!d.ilTransportMachineId||!String(d.ilTransportMachineLabel||'').trim()))return 'Kies de te transporteren machine uit het machinepark.';
 return '';
}
function ilOrderDuplicate(id){const v=RAW.items.find(x=>x.id===id&&x.kind==='vak'&&x.taak&&!x.qsDeletedAt&&!x.ilRetired);if(!isStaff()||!v||proj(v.pid)?.status!=='open')return toast('Kies een opdracht in een actief project.');ilOrderOpen(v.pid,null,v)}
function ilOrderOpen(pid,id=null,source=null){
 if(!isStaff()||proj(pid)?.status!=='open')return toast('Open eerst een actief project.');
 if(IL_ORDER_BUSY)return toast('Opslaan bezig.');
 if(IL_ORDER?.pending)return ilOrderPending();
 const p=proj(pid),v=id?RAW.items.find(x=>x.id===id&&x.pid===pid):source?.pid===pid?source:null;
 if(id&&(!v||v.gedaan||v.startOp&&!v.eindOp))return toast('Opdracht niet beschikbaar voor wijziging.');
 if(id&&v&&(qsOrderHistory(v)||(v.taak==='Boren'&&boorCores(p,v).length)))return toast('Werk is gestart. Gebruik Werkgegevens voor uitvoeringscorrecties.');
 IL_ORDER={id:id||uid(),owner:AUTH.id,pid,edit:!!id,duplicate:!!source,original:id&&v?clean(v):null,taak:v?.taak==='Krimpzagen'?'Zagen':v?.taak||'',uren:v?.uren??'',adres:v?(v.adres||''):(p.adres||''),lat:v?(v.lat??null):(p.lat??null),lng:v?(v.lng??null):(p.lng??null),nota:v?.nota||'',spoed:!!v?.spoed,qsDesiredDate:v?.qsDesiredDate||'',zagen:v?.zagen!==false,zaagType:v?.zaagType||'normaal',voeg:v?.voeg||'',materiaal:v?.materiaal||'beton',gemarkeerd:v?.gemarkeerd??null,lengte:v?.lengte??'',ilDrillType:v?.ilDrillType||'kern',ilMaterials:[...(v?.ilMaterials||(v?.taak==='Boren'&&v?.ilDrillType!=='functioneel'?IL_DRILL_MATS:[]))],ilPurpose:v?.ilPurpose||'',ilPlannedCount:v?.ilPlannedCount??'',ilDiameter:v?.ilDiameter??'',ilDepth:v?.ilDepth??'',actie:v?.actie||(v?.taak==='Signalisatie'?'plaatsen':''),ilSignalMaterials:clean(v?.ilSignalMaterials||[]),ilPlaceId:v?.ilPlaceId||'',ilSignalFor:v?.ilSignalFor||'',ilEquipment:v?.ilEquipment||'',ilPickup:typeof v?.ilPickup==='string'?v.ilPickup:(v?.ilPickup?.adres||''),ilPickupLat:v?.ilPickupLat??v?.ilPickup?.lat??null,ilPickupLng:v?.ilPickupLng??v?.ilPickup?.lng??null,ilMachineId:v?.ilMachineId||'',ilTransportMachineId:v?.ilTransportMachineId||'',ilTransportMachineLabel:v?.ilTransportMachineLabel||'',photos:[...(v?.ilPhotos||(!v?.foto||String(v.foto).startsWith('data:image/svg')?[]:[v.foto]))],plan:v?.plan||null,planNaam:v?.planNaam||null,direct:false,assignee:'',day:todayISO(),next:false};
 if(v?.taak==='Krimpzagen')IL_ORDER.zaagType='krimp';else if(v?.taak==='Voegvullen'&&v.zagen===false)IL_ORDER.zaagType='nee';
 IL_ORDER.ilRemoveId=v?.ilRemoveId||'';IL_ORDER.needPlace=!!(v?.ilPlaceId||v?.sigNodig);IL_ORDER.needRemove=!!v?.ilRemoveId;IL_ORDER.signalDraft={};
 if(source){const d=IL_ORDER;d.ilPlaceId='';d.ilRemoveId='';d.ilSignalFor='';d.photos=[...(source.ilPhotos||[])];if(ilSiteOrder(d)&&!Object.hasOwn(IL_SITE_TYPES,d.actie))d.actie='';}
 V.psection='tasks';loadRoster();ilFleetEnsure();ilOrderRender();
}
function ilHoursValid(v){return Number.isInteger(Number(v))&&Number(v)>=1&&Number(v)<=8}
function ilHoursButtons(value,handler){return '<div class="il-hour-grid">'+[1,2,3,4,5,6,7,8].map(n=>'<button type="button" class="chip '+(Number(value)===n?'on':'')+'" aria-pressed="'+(Number(value)===n)+'" onclick="'+handler+'('+n+')">'+n+' u</button>').join('')+'</div>'}
function ilHours(n){ilOrderSet('uren',n,true)}
function addSheet(pid){ilOrderOpen(pid)}
function ilOrderSet(k,value,rerender=false){if(!IL_ORDER||IL_ORDER_BUSY||rerender&&!ilOrderPreserve())return;const d=IL_ORDER;d[k]=value;if(k==='actie'&&!ilMachineTransport(d)){d.ilTransportMachineId='';d.ilTransportMachineLabel=''}if(k==='actie'&&ilMachineTransport(d)){d.ilMachineId='';ilFleetEnsure()}if(k==='direct'&&!value){d.assignee='';d.crew=[];}if(rerender)ilOrderRender();if(k==='direct'&&value)ilOrderRefreshPeople();}
function ilOrderType(t){const d=IL_ORDER;if(!d||d.edit||IL_ORDER_BUSY||!ilOrderPreserve())return;d.taak=t;if(t==='Transport')d.crew=[];d.ilTransportMachineId='';d.ilTransportMachineLabel='';d.zaagType=t==='Voegvullen'?'':'normaal';d.actie=t==='Signalisatie'?'plaatsen':'';d.gemarkeerd=null;d.ilPlaceId='';d.ilSignalFor='';d.ilRemoveId='';d.needPlace=false;d.needRemove=false;d.signalDraft={};d.ilDepth='';d.ilDiameter='';ilOrderRender()}
function ilOrderMat(m){const d=IL_ORDER;if(!d||IL_ORDER_BUSY)return;d.ilMaterials=d.ilMaterials.includes(m)?d.ilMaterials.filter(x=>x!==m):[...d.ilMaterials,m];ilOrderRender()}
function ilOrderInput(k,label,type='text',extra=''){const d=IL_ORDER;return '<label>'+label+'</label><input type="'+type+'" value="'+esc(d[k]??'')+'" oninput="ilOrderSet(\''+k+'\',this.value)" '+extra+'>'}
function ilOrderSelect(k,l,choices,redraw=false){return '<label>'+l+'</label><div class="il-text-options">'+choices.map(([v,n])=>'<button type="button" class="il-text-option '+(IL_ORDER[k]===v?'on':'')+'" aria-pressed="'+(IL_ORDER[k]===v)+'" onclick="ilOrderSet('+ilArg(k)+','+ilArg(v)+',true)">'+esc(n)+'</button>').join('')+'</div>'}
function ilTypeMenu(d){return '<div class="il-text-options">'+IL_ORDER_TYPES.map(t=>'<button type="button" class="il-text-option" onclick="ilOrderType('+ilArg(t)+')">'+esc(t)+'</button>').join('')+'</div>'}
function ilOrderMarked(){return '<label>Gemarkeerd? *</label><div class="chips">'+[true,false].map(v=>'<button class="chip '+(IL_ORDER.gemarkeerd===v?'on':'')+'" onclick="ilOrderSet(\'gemarkeerd\','+v+',true)">'+(v?'Ja':'Nee')+'</button>').join('')+'</div>'}
function ilOrderPeople(d=IL_ORDER){
 const known=new Map((AUTH.members||[]).map(m=>[m.id,m]));
 const rows=d?.directPeople??roster().map(g=>({id:g.ids[0],naam:g.naam,role:g.role,status:g.status}));
 const seen=new Set(),out=[];
 for(const m of rows){
  const k=known.get(m.id),status=k?.status||m.status,role=k?.role||m.role,name=String(k?.naam||m.naam||'').trim();
  if(!m.id||m.id===AUTH.id||!name||seen.has(m.id)||!['uitvoerder','zelfstandige'].includes(role)||status&&status!=='approved')continue;
  seen.add(m.id);out.push({id:m.id,name});
 }
 return out.sort((a,b)=>a.name.localeCompare(b.name,'nl')||a.id.localeCompare(b.id));
}
function ilCrewMap(v){return v?.ilCrew&&typeof v.ilCrew==='object'&&!Array.isArray(v.ilCrew)?v.ilCrew:{}}
function ilCrewIds(v){return Object.keys(ilCrewMap(v))}
function ilAssignedTo(v,id){return !!id&&(v?.genomen===id||Object.hasOwn(ilCrewMap(v),id))}
function ilAssignedAny(v,ids){return ids.some(id=>ilAssignedTo(v,id))}
function ilCrewTime(v,id){return v?.ilCrewTimes?.[id]||{}}
function ilCrewActive(v){return Object.entries(v?.ilCrewTimes||{}).filter(([,t])=>!!t?.start).map(([id,t])=>({id,name:ilCrewMap(v)[id]||t.name||id}))}
function ilCrewNames(v){return [v?.genomenNaam,...Object.values(ilCrewMap(v))].filter(Boolean).join(' · ')}
function ilCrewChecks(people,selected,lead,handler,day,skip=[]){
 const candidates=people.filter(g=>g.id!==lead);return '<label>Mede-uitvoerders (optioneel)</label>'+(!candidates.length?'<p class="mut">Geen andere actieve uitvoerders beschikbaar.</p>':'')+candidates.map(g=>'<label class="row"><input type="checkbox" '+(selected.includes(g.id)?'checked':'')+' onchange="'+handler+'('+ilArg(g.id)+',this.checked)"><span class="col">'+esc(g.name)+' <small class="mut">'+hourText(dagItems([g.id],g.name,day,skip).reduce((a,i)=>a+urenVan(i),0))+'/'+opsCapacityFor([g.id],day)+' u</small></span></label>').join('');
}
function ilDirectCrewPick(id,on){const d=IL_ORDER;if(!d||IL_ORDER_BUSY||ilTransportOrder(d))return;d.crew=[...new Set([...(d.crew||[]).filter(x=>x!==id),...(on&&id!==d.assignee?[id]:[])])];ilOrderPeopleUpdate()}
function ilDirectLeadPick(id){const d=IL_ORDER;if(!d||IL_ORDER_BUSY)return;d.assignee=id;d.crew=(d.crew||[]).filter(x=>x!==id);ilOrderPeopleUpdate()}
function ilCrewControls(v){
 const own=ilCrewTime(v,AUTH.id),active=ilCrewActive(v),staff=isStaff(),member=ilCrewIds(v).includes(AUTH.id),arg=ilArg(v.id),locked=v.gedaan||proj(v.pid)?.status!=='open'||opsPaused(v)||sigWacht(v);
 const entries=Object.entries({...Object.fromEntries(Object.entries(v.ilCrewTimes||{}).map(([id,t])=>[id,t.name||id])),...ilCrewMap(v)}).map(([id,name])=>{const t=ilCrewTime(v,id);return '<div class="row"><span class="col">'+esc(name)+' · '+esc(fmtDuur((Number(t.minutes)||0)+(t.start?Math.max(0,Math.round((Date.now()-t.start)/60000)):0)))+(t.start?' · actief':'')+'</span>'+(staff&&t.start?'<button class="btn sec sm" onclick="ilCrewAct('+arg+',\'stop\','+ilArg(id)+')">Timer stoppen</button>':'')+'</div>'}).join('');
 return (ilCrewIds(v).length||Object.keys(v.ilCrewTimes||{}).length)?'<div class="card"><b>Uitvoeringsteam</b><div class="mut">Hoofduitvoerder: '+esc(v.genomenNaam||'Niet ingesteld')+'</div>'+entries+(member&&!v.gedaan?'<button class="btn '+(own.start?'sec':'ok')+' big" '+(!own.start&&locked?'disabled':'')+' onclick="ilCrewAct('+arg+',\''+(own.start?'stop':'start')+'\')">'+(own.start?'Mijn werk stoppen':'Mijn werktimer starten')+'</button>':'')+(active.length?'<p class="mut">Actieve mede-uitvoerders: '+esc(active.map(x=>x.name).join(', '))+'</p>':'')+'</div>':'';
}
let IL_CREW_BUSY=false;
async function ilCrewAct(id,action,member=null,note=null){
 if(IL_CREW_BUSY)return;IL_CREW_BUSY=true;
 try{const {data,error}=await SB.rpc('il_crew_action',{p_id:id,p_action:action,p_member:member,p_note:note});if(error||!data)throw error||Error('Niet bevestigd');toast(action==='start'?'Eigen werktimer gestart':action==='stop'?'Eigen werktijd bewaard':'Notitie toegevoegd');if(action==='start'||action==='stop')opsWorkDetail(id);else closeModal();}
 catch(e){toast(String(e?.message||'Niet bevestigd').slice(0,180))}finally{IL_CREW_BUSY=false}
}
function ilOrderPeopleMarkup(d){
 const people=ilOrderPeople(d),selected=people.find(g=>g.id===d.assignee);
 return '<label for="il-direct-person">Hoofduitvoerder *</label><select id="il-direct-person" aria-label="Kies hoofduitvoerder" onchange="ilDirectLeadPick(this.value)"><option value="">Selecteer een uitvoerder</option>'+people.map(g=>'<option value="'+esc(g.id)+'" '+(d.assignee===g.id?'selected':'')+'>'+esc(g.name)+' · '+hourText(dagItems([g.id],g.name,d.day,[]).reduce((a,i)=>a+urenVan(i),0))+'/'+opsCapacityFor([g.id],d.day)+' u</option>').join('')+'</select>'+
 (d.directPeopleLoading?'<p class="mut" role="status">Uitvoerders laden…</p>':d.directPeopleError?'<p class="mut" role="alert">Personeelslijst niet bevestigd. Probeer opnieuw.</p>':!people.length?'<p class="mut">Geen beschikbare uitvoerders gevonden. Controleer de gebruikersrollen of vernieuw de lijst.</p>':'')+
 (selected?'<div class="mut">'+(ilTransportOrder(d)?'Uitvoerder: ':'Hoofduitvoerder: ')+esc(selected.name)+'</div>'+(ilTransportOrder(d)?'<p class="mut">Transport heeft één uitvoerder.</p>':ilCrewChecks(people,d.crew||[],d.assignee,'ilDirectCrewPick',d.day)):'');
}
function ilOrderPeopleUpdate(){
 const d=IL_ORDER,el=document.getElementById('il-direct-people');
 if(!d?.direct||!el||d.owner!==AUTH.id)return;
 el.innerHTML=ilOrderPeopleMarkup(d);
}
function ilOrderDirectDay(value){if(!IL_ORDER||IL_ORDER_BUSY)return;const d=IL_ORDER,problem=ilSignalDateError(value,ilSignalDateBounds(d.id,ilSignalDraftItems(d),'gepland'));if(problem){const el=$('#il-direct-day');if(el)el.value=d.day;return toast(problem)}d.day=value;ilOrderPeopleUpdate()}
function ilSignalChoices(d,action){
 return RAW.items.filter(s=>s.pid===d.pid&&s.kind==='vak'&&s.taak==='Signalisatie'&&(s.actie||'plaatsen')===action&&(action!=='weghalen'||(!s.gedaan&&!s.startOp)||s.id===d.original?.ilRemoveId));
}
function ilSignalToggle(action,on){
 const d=IL_ORDER;if(!d||IL_ORDER_BUSY)return;
 const key=action==='plaatsen'?'ilPlaceId':'ilRemoveId',need=action==='plaatsen'?'needPlace':'needRemove';
 d[need]=on;if(!on){d[key]='';delete d.signalDraft[action]}ilOrderRender()
}
function ilSignalYesNo(action,on){return '<div class="chips">'+[true,false].map(v=>'<button type="button" class="chip '+(on===v?'on':'')+'" aria-pressed="'+(on===v)+'" onclick="ilSignalToggle('+ilArg(action)+','+v+')">'+(v?'Ja':'Nee')+'</button>').join('')+'</div>'}
function ilSignalBlock(d){
 return '<div class="il-order-section"><b>Werfsignalisatie</b>'+[['plaatsen',d.needPlace,d.ilPlaceId],['weghalen',d.needRemove,d.ilRemoveId]].map(([a,on,id])=>'<label>Signalisatie '+a+'?</label>'+ilSignalYesNo(a,on)+(on?'<button class="btn sec big" onclick="ilSignalOpen('+ilArg(a)+')">'+(id?'Koppeling aanpassen':'Signalisatie '+a+' configureren')+'</button><div class="mut">'+(id?(d.signalDraft[a]?'Nieuwe opdracht · '+d.signalDraft[a].uren+' u':'Bestaande opdracht gekoppeld'):'Nog te configureren')+'</div>':'')).join('')+'</div>'
}
let IL_SIGNAL=null;
function ilSignalOpen(action){
 const d=IL_ORDER;if(!d||IL_ORDER_BUSY||!['plaatsen','weghalen'].includes(action))return;
 const key=action==='plaatsen'?'ilPlaceId':'ilRemoveId',prev=d.signalDraft[action];
 IL_SIGNAL={action,key,mode:prev?'new':d[key]?'existing':d.original?'existing':'new',existing:prev?'':d[key],id:prev?.id||uid(),uren:prev?.uren||0,qsDesiredDate:prev?.qsDesiredDate||'',adres:prev?.otherAddress||'',lat:prev?.lat??null,lng:prev?.lng??null,nota:prev?.nota||'',spoed:prev?.spoed??d.spoed,materials:clean(prev?.materials||[]),plan:prev?.plan||null,planNaam:prev?.planNaam||null};ilSignalRender()
}
function ilSignalPreserve(){if(IL_SIGNAL&&document.getElementById('sglist-link')){try{IL_SIGNAL.materials=sgRead('link')}catch(e){toast(e.message);return false}}return true}
function ilSignalMode(m){if(!IL_SIGNAL||IL_ORDER_BUSY||!ilSignalPreserve())return;IL_SIGNAL.mode=m;ilSignalRender()}
function ilSignalPick(id){if(!IL_SIGNAL||IL_ORDER_BUSY)return;IL_SIGNAL.existing=id;ilSignalRender()}
function ilSignalHours(n){if(!IL_SIGNAL||IL_ORDER_BUSY||!ilSignalPreserve())return;IL_SIGNAL.uren=n;ilSignalRender()}
function ilSignalRender(){
 const d=IL_ORDER,s=IL_SIGNAL;if(!d||!s)return;const choices=ilSignalChoices(d,s.action);
 modal('<h3>Signalisatie '+esc(s.action)+'</h3><div class="il-text-options">'+(!d.original?'<button class="il-text-option '+(s.mode==='new'?'on':'')+'" onclick="ilSignalMode(\'new\')">Nieuwe opdracht aanmaken</button>':'')+'<button class="il-text-option '+(s.mode==='existing'?'on':'')+'" onclick="ilSignalMode(\'existing\')">Bestaande opdracht koppelen</button></div>'+(s.mode==='existing'?(choices.length?'<div class="il-text-options">'+choices.map(x=>'<button class="il-text-option '+(x.id===s.existing?'on':'')+'" onclick="ilSignalPick('+ilArg(x.id)+')">'+esc((x.gedaan?'Uitgevoerd · ':x.genomen?'Ingepland · ':'Open · ')+(x.adres||x.id)+(x.qsDesiredDate?' · '+x.qsDesiredDate:'')+(x.nota?' · '+x.nota:''))+'</button>').join('')+'</div>':'<p class="mut">Geen geschikte opdracht in dit project. '+(d.original?'Maak eerst een aparte signalisatieopdracht aan.':'Kies Nieuwe opdracht aanmaken.')+'</p>'):'<label>Geschatte werkduur *</label>'+ilHoursButtons(s.uren,'ilSignalHours')+'<label>Gewenste uitvoeringsdatum *</label><input type="date" required value="'+esc(s.qsDesiredDate)+'"'+(ilDesiredDateValid(d.qsDesiredDate)?ilSignalBoundsMarkup(s.action==='plaatsen'?{max:d.qsDesiredDate}:{min:d.qsDesiredDate}):'')+' onchange="ilSignalDatePick(this)"><label>Afwijkende locatie (optioneel)</label>'+ilAddressMarkup('ilsignal',s.adres,'Leeg = locatie hoofdopdracht')+'<label>Instructies</label><textarea oninput="IL_SIGNAL.nota=this.value">'+esc(s.nota)+'</textarea>'+sgCatalog('link',s.materials)+'<label>Signalisatieplan (optioneel)</label>'+(s.plan?'<div class="mut">'+esc(s.planNaam||'Plan toegevoegd')+'</div>':'')+'<input type="file" accept=".pdf,.jpg,.jpeg,.png" onchange="ilSignalPlan(this)"><label class="row"><input type="checkbox" '+(s.spoed?'checked':'')+' onchange="IL_SIGNAL.spoed=this.checked"> Dringende opdracht</label>')+'<button class="btn big" onclick="ilSignalConfirm()">Koppeling bevestigen</button><button class="btn sec big" onclick="IL_SIGNAL=null;ilOrderRender()">Terug naar opdracht</button>','nobg');
 ilWireAddress('ilsignal',r=>{if(IL_SIGNAL===s&&!IL_ORDER_BUSY){s.adres=r.nm;s.lat=r.lat;s.lng=r.lng}},value=>{if(IL_SIGNAL===s&&!IL_ORDER_BUSY){s.adres=value;s.lat=null;s.lng=null}});
}
async function ilSignalPlan(el){const s=IL_SIGNAL,f=el.files?.[0];if(!s||!f||IL_ORDER_BUSY||!ilSignalPreserve())return;if(f.size>10*1048576||!/\.(pdf|jpg|jpeg|png)$/i.test(f.name))return toast('Plan: PDF/JPG/PNG tot 10 MB');IL_ORDER_BUSY=true;try{const u=await uploadFile(f);if(IL_SIGNAL===s){s.plan=u;s.planNaam=f.name;ilSignalRender()}}catch(e){toast('Plan niet geüpload.')}finally{IL_ORDER_BUSY=false}}
function ilSignalDatePick(input){const d=IL_ORDER,s=IL_SIGNAL;if(!d||!s)return;const bounds=s.action==='plaatsen'?{max:d.qsDesiredDate}:{min:d.qsDesiredDate},problem=ilDesiredDateValid(d.qsDesiredDate)?ilSignalDateError(input.value,bounds):'';if(problem){input.value=s.qsDesiredDate;return toast(problem)}s.qsDesiredDate=input.value}
function ilSignalConfirm(){
 const d=IL_ORDER,s=IL_SIGNAL;if(!d||!s||IL_ORDER_BUSY||!ilSignalPreserve())return;
 if(s.mode==='existing'){const selected=ilSignalChoices(d,s.action).find(x=>x.id===s.existing);if(!selected)return toast('Kies een beschikbare signalisatieopdracht.');const problem=ilDesiredDateValid(d.qsDesiredDate)&&ilSignalDateError(selected.qsDesiredDate,s.action==='plaatsen'?{max:d.qsDesiredDate}:{min:d.qsDesiredDate});if(problem)return toast(problem);d[s.key]=s.existing;delete d.signalDraft[s.action]}
 else {const problem=ilDesiredDateValid(d.qsDesiredDate)&&ilSignalDateError(s.qsDesiredDate,s.action==='plaatsen'?{max:d.qsDesiredDate}:{min:d.qsDesiredDate});if(problem)return toast(problem);if(!ilDesiredDateValid(s.qsDesiredDate))return toast('Kies een geldige gewenste uitvoeringsdatum.');if(d.original||!ilHoursValid(s.uren)||!sgValid(s.materials))return toast('Kies werkduur en geldige materialen.');d[s.key]=s.id;d.signalDraft[s.action]={id:s.id,actie:s.action,uren:s.uren,qsDesiredDate:s.qsDesiredDate,otherAddress:s.adres.trim(),lat:s.lat??null,lng:s.lng??null,nota:s.nota.trim(),spoed:s.spoed,materials:s.materials,plan:s.plan,planNaam:s.planNaam}}
 IL_SIGNAL=null;ilOrderRender()
}
function ilSignalRows(d,now,owner,name,placeholder){
 return Object.values(d.signalDraft||{}).map(s=>({id:s.id,data:{pid:d.pid,kind:'vak',taak:'Signalisatie',actie:s.actie,uren:Number(s.uren),qsDesiredDate:s.qsDesiredDate||null,adres:s.otherAddress||d.adres,lat:s.otherAddress?s.lat??null:d.lat,lng:s.otherAddress?s.lng??null:d.lng,nota:s.nota,spoed:!!s.spoed,ilSignalMaterials:s.materials||[],plan:s.plan||null,planNaam:s.planNaam||null,foto:placeholder,zagen:false,qsPrepared:true,ilOrderVersion:1,ilOrderRev:now,door:owner,doorNaam:name,tijd:now,aangevraagd:now,gedaan:false}}))
}

function ilTransportMachines(data=ilFleetState().data){return (data?.machines||[]).filter(m=>m.state!=='archived').slice().sort((a,b)=>a.code.localeCompare(b.code,'nl',{numeric:true}))}
function ilTransportMachineMarkup(d,fleet=ilFleetState()){
 if(fleet.status!=='ready')return '<label>Te transporteren machine *</label><div class="mut">'+(fleet.status==='error'?'Machinepark niet beschikbaar.':'Machinepark laden…')+' <button type="button" class="btn sec sm" onclick="ilTransportFleetRefresh()">Vernieuwen</button></div>';
 const list=ilTransportMachines(fleet.data),selected=list.find(m=>m.id===d.ilTransportMachineId);
 return '<label for="il-transport-machine">Te transporteren machine *</label><select id="il-transport-machine" onchange="ilTransportMachinePick(this.value)"><option value="">Selecteer een machine</option>'+list.map(m=>'<option value="'+esc(m.id)+'" '+(m.id===d.ilTransportMachineId?'selected':'')+'>'+esc(ilFleetMachineLabel(m)+(m.state==='available'?'':' · '+(IL_FLEET_STATUS[m.state]||m.state)))+'</option>').join('')+'</select>'+(selected?'<div class="mut">Geselecteerd: '+esc(ilFleetMachineLabel(selected))+'</div>':d.ilTransportMachineId?'<div class="mut" role="alert">Eerder gekozen machine niet meer beschikbaar. Kies opnieuw.</div>':!list.length?'<div class="mut">Geen actieve machines in het machinepark.</div>':'');
}
function ilTransportMachineUpdate(){const d=IL_ORDER,el=document.getElementById('il-transport-machine-wrap');if(d&&ilMachineTransport(d)&&d.owner===AUTH.id&&el)el.innerHTML=ilTransportMachineMarkup(d)}
function ilTransportMachinePick(id){const d=IL_ORDER;if(!d||!ilMachineTransport(d)||IL_ORDER_BUSY)return;const m=ilTransportMachines().find(x=>x.id===id);d.ilTransportMachineId=m?.id||'';d.ilTransportMachineLabel=m?ilFleetMachineLabel(m):'';ilTransportMachineUpdate()}
async function ilTransportFleetRefresh(){await ilFleetRefresh();ilTransportMachineUpdate()}
function ilTransportPickupProject(){const d=IL_ORDER,p=d&&proj(d.pid);if(!d||!ilTransportOrder(d)||IL_ORDER_BUSY||!ilOrderPreserve())return;if(!String(p?.adres||'').trim())return toast('Geen projectadres ingesteld.');d.ilPickup=p.adres;d.ilPickupLat=p.lat??null;d.ilPickupLng=p.lng??null;ilOrderRender()}
// Optional machine: category-first picker, independent of the order form inputs.
function ilOrderMachineChoices(data,selected='',query=''){
 const categories=new Map((data?.categories||[]).map(c=>[c.id,c.name]));
 const groups=new Map();
 for(const m of data?.machines||[]){
  if(m.state!=='available'&&m.id!==selected)continue;
  const name=categories.get(m.category_id)||'Overige';
  if(!ilFleetRequestMatches(m,name,query))continue;
  const key=categories.has(m.category_id)?String(m.category_id):'';
  if(!groups.has(key))groups.set(key,{key,name,machines:[]});
  groups.get(key).machines.push(m);
 }
 return [...groups.values()].sort((a,b)=>a.name.localeCompare(b.name,'nl')).map(g=>({...g,machines:g.machines.sort((a,b)=>String(a.code||'').localeCompare(String(b.code||''),'nl',{numeric:true}))}));
}
function ilOrderMachineSelected(d,data){
 const m=data?.machines?.find(m=>m.id===d.ilMachineId);
 return d.ilMachineId?'<div class="il-order-machine-selection"><span><small>Geselecteerd</small><b>'+esc(m?ilFleetRequestLabel(m):'Eerder gekozen machine')+'</b>'+(m&&m.state==='available'?'':'<small>Niet beschikbaar in de actieve lijst. Controleer de selectie.</small>')+'</span><button type="button" class="btn sec sm" onclick="ilOrderMachinePick(null)">Wissen</button></div>':'<div class="mut il-order-machine-none">Geen specifieke machine geselecteerd.</div>';
}
function ilOrderMachineResults(d,data){
 const query=d.machineQuery||'',searching=!!ilFleetSearchNormalize(query),groups=ilOrderMachineChoices(data,d.ilMachineId,query);
 return groups.length?groups.map(g=>{
  const open=searching||d.machineGroup===g.key||(d.machineGroup===undefined&&g.machines.some(m=>m.id===d.ilMachineId));
  return '<section class="il-order-machine-group"><button type="button" class="il-order-machine-category" data-key="'+esc(g.key)+'" aria-expanded="'+open+'" onclick="ilOrderMachineGroup(this.dataset.key)" '+(searching?'disabled':'')+'><span>'+esc(g.name)+'</span><small>'+g.machines.length+'</small><span aria-hidden="true">'+(open?'⌄':'›')+'</span></button>'+(open?g.machines.map(m=>'<button type="button" class="il-fleet-request-option il-order-machine-option'+(m.id===d.ilMachineId?' selected':'')+'" data-id="'+esc(m.id)+'" aria-pressed="'+(m.id===d.ilMachineId)+'" onclick="ilOrderMachinePick(this.dataset.id)" '+(m.state!=='available'&&m.id!==d.ilMachineId?'disabled':'')+'><span><b>'+esc(ilFleetMachineLabel(m))+'</b>'+((ilFleetKnown(m.machine_type)||m.state!=='available')?'<small>'+esc([ilFleetKnown(m.machine_type),m.state!=='available'?ilFleetOperationalLabel(m.state):''].filter(Boolean).join(' · '))+'</small>':'')+'</span><span aria-hidden="true">'+(m.id===d.ilMachineId?'✓':'›')+'</span></button>').join(''):'')+'</section>';
 }).join(''):'<p class="mut il-fleet-request-empty">'+(searching?'Geen machines gevonden voor deze zoekterm.':'Geen actieve machines gevonden.')+'</p>';
}
function ilOrderMachineMarkup(d,fleet=ilFleetState()){
 if(fleet.status!=='ready')return '<label>Benodigde machine (optioneel)</label><div class="mut">Machinepark '+(fleet.status==='error'?'niet beschikbaar':'wordt geladen')+'. <button type="button" class="btn sec sm" onclick="ilOrderRefreshFleet()">Vernieuwen</button></div>'+(d.ilMachineId?ilOrderMachineSelected(d,null):'');
 return '<div class="il-order-machine-picker"><label for="il-order-machine-search">Benodigde machine (optioneel)</label><input id="il-order-machine-search" type="search" autocomplete="off" placeholder="Zoek op categorie, nummer, merk of type…" value="'+esc(d.machineQuery||'')+'" oninput="ilOrderMachineSearch(this.value)"><div id="il-order-machine-selected" aria-live="polite">'+ilOrderMachineSelected(d,fleet.data)+'</div><div class="il-order-machine-results" id="il-order-machine-results" role="region" aria-label="Machines per categorie" tabindex="0">'+ilOrderMachineResults(d,fleet.data)+'</div></div>';
}
function ilOrderMachineDraft(){
 const d=IL_ORDER;return d&&d.owner===AUTH.id&&isStaff()&&!IL_ORDER_BUSY&&!ilMachineTransport(d)?d:null;
}
function ilOrderMachineUpdate(){
 const d=ilOrderMachineDraft(),s=ilFleetState(),el=document.getElementById('il-order-machine-results'),selected=document.getElementById('il-order-machine-selected');
 if(!d||s.status!=='ready'||!el||!selected)return;
 const pos=el.scrollTop;el.innerHTML=ilOrderMachineResults(d,s.data);el.scrollTop=pos;selected.innerHTML=ilOrderMachineSelected(d,s.data);
}
function ilOrderMachineSearch(value){const d=ilOrderMachineDraft();if(!d)return;d.machineQuery=value;ilOrderMachineUpdate();const el=document.getElementById('il-order-machine-results');if(el)el.scrollTop=0}
function ilOrderMachineGroup(key){const d=ilOrderMachineDraft();if(!d)return;const s=ilFleetState();if(s.status!=='ready')return;const current=d.machineGroup===undefined?ilOrderMachineChoices(s.data,d.ilMachineId).find(g=>g.machines.some(m=>m.id===d.ilMachineId))?.key:d.machineGroup;d.machineGroup=current===key?null:key;ilOrderMachineUpdate();const el=document.getElementById('il-order-machine-results');const btn=el&&[...el.querySelectorAll('.il-order-machine-category')].find(x=>x.dataset.key===key);if(btn)btn.focus({preventScroll:true})}
function ilOrderMachinePick(id){const d=ilOrderMachineDraft();if(!d)return;const s=ilFleetState();if(id!==null&&(s.status!=='ready'||!s.data.machines.some(m=>m.id===id&&m.state==='available')))return toast('Machine niet meer beschikbaar. Vernieuw het machinepark.');d.ilMachineId=id||'';ilOrderMachineUpdate()}
function ilOrderMachineFleetUpdate(){
 const d=ilOrderMachineDraft(),el=document.getElementById('il-order-machine-wrap');if(!d||!el)return;
 // Only refresh the picker, never reset partially filled order inputs.
 const input=document.getElementById('il-order-machine-search');if(input&&ilFleetState().status==='ready')ilOrderMachineUpdate();else el.innerHTML=ilOrderMachineMarkup(d);
}
function ilOrderRender(){
 const d=IL_ORDER;if(!d||d.owner!==AUTH.id||!isStaff())return;
 const p=proj(d.pid),field=(k,l,t='number',ex='min="0.1" step="any"')=>ilOrderInput(k,l,t,ex);let extra='';
 if(d.taak==='Voegvullen')extra='<label>Breedzagen?</label><div class="chips">'+[['breed','Ja'],['nee','Nee']].map(([v,n])=>'<button type="button" class="chip '+(d.zaagType===v?'on':'')+'" onclick="ilOrderSet(\'zaagType\','+ilArg(v)+',true)">'+n+'</button>').join('')+'</div>'+(d.edit&&d.zaagType==='normaal'?'<p class="mut">Bestaande opdracht: normaal zagen. Kies Ja of Nee om dit aan te passen.</p>':'');
 if(d.taak==='Zagen')extra=ilOrderSelect('zaagType','Zaagtype',[['normaal','Normaal zagen'],['breed','Breed zagen'],['krimp','Krimpzagen']])+(d.zaagType==='normaal'?ilOrderSelect('materiaal','Materiaal',Object.entries(IL_SAW_MATS))+field('ilDepth','Zaagdiepte (cm, optioneel)'):'')+ilOrderMarked()+field('lengte','Geschatte lengte (m, optioneel)');
 if(d.taak==='Boren')extra=ilOrderSelect('ilDrillType','Type boring',[['kern','Kernboringen'],['functioneel','Functionele boringen']],true)+(d.ilDrillType==='kern'?'<label>Materialen * (meerdere mogelijk)</label><div class="chips">'+IL_DRILL_MATS.map(m=>'<button class="chip '+(d.ilMaterials.includes(m)?'on':'')+'" onclick="ilOrderMat('+ilArg(m)+')">'+esc(m)+(m==='Greppel'?' · rijke + schraalbeton':'')+'</button>').join('')+'</div>':ilOrderSelect('ilPurpose','Doel *',[['','Kies doel'],['Deuvels','Deuvels'],['Splijten','Splijten']])+field('ilDiameter','Diameter (mm, optioneel)')+field('ilDepth','Diepte (cm, optioneel)'))+field('ilPlannedCount','Gepland aantal (optioneel)','number','min="1" step="1"')+ilOrderMarked();
 if(d.taak==='Signalisatie')extra=ilOrderSelect('actie','Werkzaamheden',[['plaatsen','Plaatsen'],['weghalen','Weghalen'],['aanpassen','Aanpassen']],true)+ilOrderSelect('ilSignalFor','Koppelen aan opdracht (optioneel)',[['','Zelfstandige signalisatie'],...RAW.items.filter(x=>x.pid===d.pid&&x.kind==='vak'&&x.taak&&x.taak!=='Signalisatie'&&x.id!==d.id).map(x=>[x.id,x.taak+' · '+(x.adres||x.nota||x.id)])])+sgCatalog('order',d.ilSignalMaterials);
 if(ilGeneralOrder(d))extra=ilOrderSelect('actie','Werkzaamheden *',Object.entries(ilTransportOrder(d)?IL_TRANSPORT_TYPES:IL_SITE_TYPES),true)+(ilMachineTransport(d)?'<div id="il-transport-machine-wrap">'+ilTransportMachineMarkup(d)+'</div>':'')+(ilTransportOrder(d)?'<label>Ophaaladres *</label>'+ilAddressMarkup('ilpickup',d.ilPickup||'')+'<div class="acts"><button type="button" class="btn sec sm" onclick="ilTransportPickupProject()">Projectlocatie</button></div>':'')+ilOrderInput('ilEquipment','Benodigd materieel (optioneel)');
 const sign=d.taak&&d.taak!=='Signalisatie'?ilSignalBlock(d):'';
 const machine=ilMachineTransport(d)?'':'<div id="il-order-machine-wrap">'+ilOrderMachineMarkup(d)+'</div>';
 modal('<h3>'+(d.edit?'Opdracht aanpassen':d.duplicate?'Opdracht dupliceren':'Nieuwe opdracht')+'</h3><div class="mut">'+esc(p?.naam||'')+'</div>'+(d.duplicate?'<p class="mut">Nieuwe opdracht op basis van een bestaande fiche. Planning, uitvoering en signalisatiekoppelingen worden niet overgenomen. Bevestig de gewenste datum en eventuele nieuwe koppelingen.</p>':'')+(d.taak?'<div class="row"><b class="col">'+esc(ilGeneralOrder(d)?ilOrderTitle(d):d.taak)+'</b>'+(!d.edit?'<button class="btn sec sm" onclick="ilOrderType(\'\')">‹ Andere werkzaamheden</button>':'')+'</div>':'<label>Kies de werkzaamheden</label>'+ilTypeMenu(d))+ (d.taak?extra+'<label>Geschatte totale werkduur *</label>'+ilHoursButtons(d.uren,'ilHours')+(d.edit&&!ilHoursValid(d.uren)?'<div class="mut">Bestaande duur: '+esc(d.uren)+' u</div>':'')+'<label>'+(ilTransportOrder(d)?'Afleveradres / bestemming *':'Locatie *')+'</label>'+ilAddressMarkup('ilorder',d.adres)+'<div class="acts"><button class="btn sec sm" onclick="ilOrderLoc(\'project\')">Projectlocatie</button><button class="btn sec sm" onclick="ilOrderLoc(\'gps\')">Huidige GPS</button></div>'+(ilLocation(d)?'<div class="mut" id="ilorderlocstatus">Coördinaten vastgelegd</div>':'<div class="mut" id="ilorderlocstatus">Adres nog niet op kaart bevestigd.</div>')+sign+machine+ilOrderDesiredMarkup(d)+'<label>Instructies / opmerkingen (optioneel)</label><textarea oninput="ilOrderSet(\'nota\',this.value)">'+esc(d.nota)+'</textarea><label>Foto’s (optioneel)</label><div class="acts">'+d.photos.map((u,i)=>'<div><img class="thumb" src="'+esc(u)+'" alt="Voorbereidingsfoto"><button class="btn sec sm" onclick="ilOrderRemovePhoto('+i+')">Wissen</button></div>').join('')+'<button class="btn sec sm" onclick="ilOrderPhoto(false)">Foto nemen</button><button class="btn sec sm" onclick="ilOrderPhoto(true)">Galerij</button></div><label>Plan (optioneel)</label>'+(d.plan?'<div class="mut">'+esc(d.planNaam||'Plan toegevoegd')+' <button class="btn sec sm" onclick="ilRemovePlan()">Wissen</button></div>':'')+'<input type="file" accept=".pdf,.jpg,.jpeg,.png" onchange="ilOrderPlan(this)"><label class="row"><input type="checkbox" '+(d.spoed?'checked':'')+' onchange="ilOrderSet(\'spoed\',this.checked)"> Dringende opdracht</label>'+(d.edit?(isBeheer()?'<div class="card"><b>Uitvoeringsteam</b><p class="mut">Hoofd- en mede-uitvoerders wijzig je rechtstreeks vanuit de werkfiche via Uitvoeringsteam. Sla eerst je wijzigingen aan deze opdracht op.</p></div>':''):'<div class="card il-direct-box"><label class="row"><input type="checkbox" '+(d.direct?'checked':'')+' onchange="ilOrderSet(\'direct\',this.checked,true)"> Onmiddellijk inplannen bij een uitvoerder</label>'+(d.direct?'<label for="il-direct-day">Uitvoeringsdatum *</label><input id="il-direct-day" type="date" min="'+esc([todayISO(),ilSignalDateBounds(d.id,ilSignalDraftItems(d),'gepland').min].sort().pop())+'"'+(ilSignalDateBounds(d.id,ilSignalDraftItems(d),'gepland').max?' max="'+esc(ilSignalDateBounds(d.id,ilSignalDraftItems(d),'gepland').max)+'"':'')+' value="'+esc(d.day)+'" onchange="ilOrderDirectDay(this.value)"><div id="il-direct-people">'+ilOrderPeopleMarkup(d)+'</div>'+'<div class="mut">Direct zichtbaar na bevestiging door de database. Personeels- en conceptcapaciteit en gekozen machine worden gecontroleerd. Nieuwe signalisatieopdrachten blijven apart te plannen. </div><button class="btn sec sm" onclick="ilOrderRefreshPeople()">Personeelslijst vernieuwen</button>':'<div class="mut">De opdracht komt automatisch bij management onder In te plannen.</div>')+'</div>')+'<p class="mut" id="ilordererr" role="alert"></p><button class="btn big" id="ilordersave" onclick="ilOrderSave(false)">'+(d.edit?'Wijzigingen opslaan':d.direct?'Aanmaken en inplannen':'Opdracht aanmaken')+'</button>'+(!d.edit?'<button class="btn sec big" onclick="ilOrderSave(true)">Opslaan en volgende opdracht</button>':''):'')+'<button class="btn sec big" onclick="ilOrderCancel()">Annuleren</button>','nobg');
 ilWireAddress('ilpickup',r=>{if(IL_ORDER===d&&!IL_ORDER_BUSY){d.ilPickup=r.nm;d.ilPickupLat=r.lat;d.ilPickupLng=r.lng}},value=>{if(IL_ORDER===d&&!IL_ORDER_BUSY){d.ilPickup=value;d.ilPickupLat=null;d.ilPickupLng=null}},ilMachineTransport(d)?ilDepotAddressSuggestions:null);
 ilWireAddress('ilorder',r=>{if(IL_ORDER!==d||IL_ORDER_BUSY)return;d.adres=r.nm;d.lat=r.lat;d.lng=r.lng;const status=$('#ilorderlocstatus');if(status)status.textContent=ilLocation(d)?'Coördinaten vastgelegd':'Adres geselecteerd; coördinaten nog niet bevestigd.';},value=>{if(IL_ORDER!==d||IL_ORDER_BUSY)return;d.adres=value;d.lat=null;d.lng=null;const status=$('#ilorderlocstatus');if(status)status.textContent='Adres nog niet op kaart bevestigd.';},ilMachineTransport(d)?ilDepotAddressSuggestions:null);
}
function ilOrderPreserve(){if(IL_ORDER?.taak==='Signalisatie'&&document.getElementById('sglist-order')){try{IL_ORDER.ilSignalMaterials=sgRead('order')}catch(e){toast(e.message);return false}}return true}
async function ilOrderRefreshFleet(){if(!ilOrderPreserve())return;await ilFleetRefresh();ilOrderMachineFleetUpdate()}
async function ilOrderRefreshPeople(){
 const d=IL_ORDER;if(!d?.direct||d.owner!==AUTH.id||!isStaff()||IL_ORDER_BUSY||d.directPeopleLoading||!ilOrderPreserve())return;
 d.directPeopleLoading=true;d.directPeopleError=false;ilOrderPeopleUpdate();
 try{
  const {data,error}=await SB.rpc('member_roster');
  if(error||!Array.isArray(data))throw error||Error('Personeelslijst ontbreekt');
  if(IL_ORDER!==d||d.owner!==AUTH.id)return;
  d.directPeople=data;
  if(d.assignee&&!ilOrderPeople(d).some(g=>g.id===d.assignee))d.assignee='';d.crew=(d.crew||[]).filter(id=>id!==d.assignee&&ilOrderPeople(d).some(g=>g.id===id));
 }catch(e){if(IL_ORDER===d)d.directPeopleError=true}
 finally{if(IL_ORDER===d){d.directPeopleLoading=false;ilOrderPeopleUpdate()}}
}
function ilRemovePlan(){if(!IL_ORDER_BUSY&&ilOrderPreserve()){IL_ORDER.plan=null;IL_ORDER.planNaam=null;ilOrderRender()}}
function ilOrderRemovePhoto(i){if(!ilOrderPreserve()||IL_ORDER_BUSY)return;IL_ORDER.photos.splice(i,1);ilOrderRender()}
async function ilOrderPhoto(gal){const d=IL_ORDER;if(!d||IL_ORDER_BUSY||!ilOrderPreserve())return;IL_ORDER_BUSY=true;try{const fs=await takePhoto(true,gal);if(IL_ORDER!==d||!fs)return;d.photos.push(...fs.slice(0,Math.max(0,10-d.photos.length)).map(f=>f.d));ilOrderRender()}finally{IL_ORDER_BUSY=false}}
async function ilOrderPlan(el){const d=IL_ORDER,f=el.files?.[0];if(!d||!f||IL_ORDER_BUSY||!ilOrderPreserve())return;if(f.size>10*1048576||!/\.(pdf|jpg|jpeg|png)$/i.test(f.name))return toast('Plan: PDF/JPG/PNG tot 10 MB');IL_ORDER_BUSY=true;try{const u=await uploadFile(f);if(IL_ORDER===d){d.plan=u;d.planNaam=f.name;ilOrderRender()}}catch(e){toast('Plan niet geüpload.')}finally{IL_ORDER_BUSY=false}}
async function ilOrderLoc(mode){const d=IL_ORDER;if(!d||IL_ORDER_BUSY||!ilOrderPreserve())return;IL_ORDER_BUSY=true;try{const p=proj(d.pid),g=mode==='project'?p:mode==='gps'?await getLoc():await resolveLoc(d.adres);if(IL_ORDER!==d)return;if(mode==='project'){if(!String(p?.adres||'').trim()&&(ilTransportOrder(d)||!ilLocation(p)))return toast('Geen projectlocatie ingesteld. Kies een uitvoeringsadres of GPS-locatie.');d.adres=p.adres||'';d.lat=p.lat??null;d.lng=p.lng??null}else if(ilLocation(g)){d.lat=g.lat;d.lng=g.lng;if(mode==='gps')d.adres=await revGeo(g.lat,g.lng)||g.lat+', '+g.lng}else return toast('Locatie niet gevonden. Vul het adres handmatig in.');if(IL_ORDER===d)ilOrderRender()}finally{IL_ORDER_BUSY=false}}
function ilOrderData(d,now,owner,name,placeholder=NOFOTO){
 const core=d.taak==='Boren'&&d.ilDrillType==='kern',drill=d.taak==='Boren',saw=d.taak==='Zagen',fill=d.taak==='Voegvullen',sign=d.taak==='Signalisatie',other=ilGeneralOrder(d);
 const num=x=>String(x??'').trim()===''?null:Number(x);
 return {pid:d.pid,kind:'vak',taak:d.taak,actie:sign||other?d.actie:null,uren:Number(d.uren),adres:String(d.adres||'').trim(),lat:d.lat??null,lng:d.lng??null,nota:String(d.nota||'').trim(),spoed:!!d.spoed,qsDesiredDate:d.qsDesiredDate||null,zagen:saw||(fill&&d.zaagType!=='nee'),zaagType:saw||fill&&d.zaagType!=='nee'?d.zaagType:null,voeg:fill&&d.edit?d.original?.voeg??null:null,materiaal:saw&&d.zaagType==='normaal'?d.materiaal:null,gemarkeerd:saw||drill?d.gemarkeerd:null,lengte:saw?num(d.lengte):fill&&d.edit?d.original?.lengte??null:null,ilDrillType:drill?d.ilDrillType:null,ilMaterials:core?[...new Set(d.ilMaterials)]:[],ilPurpose:drill&&!core?d.ilPurpose:null,ilPlannedCount:drill?num(d.ilPlannedCount):null,ilDiameter:drill&&!core?num(d.ilDiameter):null,ilDepth:saw&&d.zaagType==='normaal'||drill&&!core?num(d.ilDepth):null,ilSignalMaterials:sign?d.ilSignalMaterials:[],ilPlaceId:!sign?d.ilPlaceId||null:null,ilRemoveId:!sign?d.ilRemoveId||null:null,ilSignalFor:sign?d.ilSignalFor||null:null,sigNodig:!sign&&!!d.ilPlaceId,ilEquipment:other?d.ilEquipment||'':null,ilPickup:ilTransportOrder(d)?String(d.ilPickup||'').trim():null,ilPickupLat:ilTransportOrder(d)?d.ilPickupLat??null:null,ilPickupLng:ilTransportOrder(d)?d.ilPickupLng??null:null,ilTransportMachineId:ilMachineTransport(d)?d.ilTransportMachineId||null:null,ilTransportMachineLabel:ilMachineTransport(d)?d.ilTransportMachineLabel||null:null,ilMachineId:ilMachineTransport(d)?null:d.ilMachineId||null,qsMachine:ilMachineTransport(d)?null:d.ilMachineId?ilFleetState().data?.machines.find(m=>m.id===d.ilMachineId)?.code||d.original?.qsMachine||null:d.original?.ilMachineId?null:d.original?.qsMachine??null,ilPhotos:[...d.photos],foto:d.photos[0]||placeholder,plan:d.plan||null,planNaam:d.planNaam||null,ilOrderVersion:1,ilOrderRev:now,qsPrepared:true,...(!d.edit?{door:owner,doorNaam:name,tijd:now,aangevraagd:now,gedaan:false}:{} )};
}
async function ilInsert(id,data){
 const {error}=await SB.from('items').insert({id,data,updated_at:new Date().toISOString()});
 if(!error)return;
 const {data:r,error:e}=await SB.from('items').select('id,data').eq('id',id).maybeSingle();
 if(e||!r||r.data.door!==data.door||r.data.ilOrderRev!==data.ilOrderRev)throw error;
}
async function ilOrderSave(next){
 const d=IL_ORDER;if(!d||d.owner!==AUTH.id||!isStaff()||IL_ORDER_BUSY||!ilOrderPreserve())return;
 if(d.pending)return ilOrderCommit(d);
 const err=ilOrderValid(d);if(err)return toast(err);if(ilTransportOrder(d)&&(d.crew||[]).length)return toast('Transport heeft maximaal één uitvoerder.');
 const dateItems=ilSignalDraftItems(d),dateProblem=ilSignalDateError(d.qsDesiredDate,ilSignalDateBounds(d.id,dateItems));if(dateProblem)return toast(dateProblem);
 if(d.direct){const planProblem=ilSignalDateError(d.day,ilSignalDateBounds(d.id,dateItems,'gepland'));if(planProblem)return toast(planProblem);}
 if(Object.values(d.signalDraft||{}).some(s=>!ilDesiredDateValid(s.qsDesiredDate)))return toast('Kies ook een gewenste uitvoeringsdatum voor elke nieuwe gekoppelde signalisatieopdracht.');
 if(ilMachineTransport(d)){const fleet=ilFleetState(),m=fleet.status==='ready'&&ilTransportMachines(fleet.data).find(x=>x.id===d.ilTransportMachineId);if(!m)return toast('Vernieuw het machinepark en kies een geldige machine.');d.ilTransportMachineLabel=ilFleetMachineLabel(m);}
 if(proj(d.pid)?.status!=='open')return toast('Project is niet meer open.');
 if(d.direct&&d.directPeopleLoading)return toast('Personeelslijst wordt geladen.');
 if(d.direct&&(!ilOrderPeople(d).some(p=>p.id===d.assignee)||!d.day||d.day<todayISO()))return toast('Kies een beschikbare uitvoerder en geldige datum.');
 for(const [a,need,id] of [['plaatsen',d.needPlace,d.ilPlaceId],['weghalen',d.needRemove,d.ilRemoveId]])if(need&&(!id||!(d.signalDraft[a]?.id===id||ilSignalChoices(d,a).some(x=>x.id===id))))return toast('Configureer eerst signalisatie '+a+'.');
 if(d.original&&d.original.ilRemoveId&&d.original.ilRemoveId!==d.ilRemoveId&&RAW.items.some(x=>x.id===d.original.ilRemoveId&&(x.gedaan||x.startOp)))return toast('Signalisatie is al weggehaald of in uitvoering; koppeling behouden.');
 if(d.ilSignalFor&&!RAW.items.some(x=>x.id===d.ilSignalFor&&x.pid===d.pid&&x.taak!=='Signalisatie'&&x.kind==='vak'&&x.taak&&(d.actie!=='plaatsen'||!qsOrderHistory(x))))return toast('Gekoppelde opdracht niet meer beschikbaar.');
 IL_ORDER_BUSY=true;try{
 const btn=$('#ilordersave');if(btn)btn.disabled=true;
 for(let i=0;i<d.photos.length;i++)if(String(d.photos[i]).startsWith('data:'))d.photos[i]=await uploadFoto(d.photos[i]);
 const now=Date.now(),data=ilOrderData(d,now,AUTH.id,myName());if(d.direct&&(d.crew||[]).length){const people=ilOrderPeople(d);if(d.crew.some(id=>id===d.assignee||!people.some(p=>p.id===id)))throw Error('Ongeldig uitvoeringsteam');data.ilCrew=Object.fromEntries(d.crew.map(id=>[id,people.find(p=>p.id===id).name]));}d.pending={data,signals:ilSignalRows(d,now,AUTH.id,myName(),NOFOTO),next:!!next};
 }catch(e){toast('Foto-upload niet bevestigd. Probeer opnieuw.');ilOrderRender();return}finally{IL_ORDER_BUSY=false}
 return ilOrderCommit(d);
}
async function ilOrderCommit(d){
 if(!d?.pending||IL_ORDER_BUSY||d.owner!==AUTH.id||!isStaff())return;
 IL_ORDER_BUSY=true;const {data,next,signals}=d.pending;modal('<h3>Opdracht opslaan</h3><p class="mut">Wacht op bevestiging van de database.</p>','saving');
 try{
  if(d.edit){await planWrite(d.id,{...planExpected(d.original),nota:d.original.nota??null,ilOrderRev:d.original.ilOrderRev??null},data)}
  else if(d.direct||signals.length){const {data:r,error}=await SB.rpc('il_create_linked_order',{p_id:d.id,p_order:data,p_signals:signals,p_assignee:d.direct?d.assignee:null,p_day:d.direct?d.day:null});if(error||r!==d.id)throw error||Error('Opdracht niet bevestigd.')}
  else await ilInsert(d.id,data);
  const pid=d.pid;IL_ORDER=null;closeModal();V.ptab='all';openProject(pid);toast(d.direct?'Opdracht aangemaakt en gepubliceerd':d.edit?'Opdracht aangepast':'Opdracht aangemaakt · te plannen');if(next&&!d.edit){IL_ORDER_BUSY=false;ilOrderOpen(pid)}
 }catch(e){d.error=String(e?.message||'Niet bevestigd').slice(0,250);ilOrderPending()}finally{IL_ORDER_BUSY=false}
}
function ilOrderPending(){const d=IL_ORDER;if(!d?.pending)return;modal('<h3>Opslaan niet bevestigd</h3><p class="mut">'+esc(d.error||'Controleer je verbinding.')+'</p><p class="mut">De invoer en opdracht-ID blijven behouden zolang je ingelogd bent. Opnieuw proberen maakt geen tweede opdracht aan.</p><button class="btn big" onclick="ilOrderCommit(IL_ORDER)">Opnieuw proberen</button>'+(!d.edit?'<button class="btn sec big" onclick="ilOrderRetryEdit()">Invoer aanpassen</button>':'')+'<button class="btn sec big" onclick="ilOrderCancel()">Sluiten / invoer wissen</button>','nobg')}
async function ilOrderCancel(){if(IL_ORDER_BUSY)return;const d=IL_ORDER;if(d?.pending&&!await ask('De opslag is niet bevestigd. Controleer het project voordat je opnieuw aanmaakt. Invoer wissen?','Invoer wissen'))return ilOrderPending();IL_ORDER=null;closeModal()}
function ilOrderTitle(v){return v.taak==='Boren'?(v.ilDrillType==='functioneel'?'Functionele boringen':'Kernboringen'):v.taak==='Zagen'&&v.zaagType==='krimp'?'Krimpzagen':v.taak==='Zagen'&&v.zaagType==='breed'?'Breed zagen':ilGeneralOrder(v)?(v.taak+(ilOrderActionLabel(v)?' · '+ilOrderActionLabel(v):'')):v.taak==='Signalisatie'?'Signalisatie '+(v.actie||'plaatsen'):v.taak||'Opdracht'}
function ilOrderDetails(v){
 const bits=[];
 if(v.taak==='Boren'){bits.push(v.ilDrillType==='functioneel'?v.ilPurpose||'Functioneel':(v.ilMaterials||[]).join(', '));if(v.ilPlannedCount!=null)bits.push(v.ilPlannedCount+' gepland');if(v.ilDrillType==='functioneel'&&v.ilDiameter!=null)bits.push(v.ilDiameter+' mm');}
 if(v.ilDepth!=null)bits.push(v.ilDepth+' cm');if(v.gemarkeerd!=null)bits.push(v.gemarkeerd?'Gemarkeerd':'Niet gemarkeerd');if(v.lengte!=null)bits.push(v.lengte+' m geschat');
 if(v.ilEquipment)bits.push(v.ilEquipment);if(ilTransportOrder(v)&&v.ilPickup)bits.push('Ophaaladres: '+v.ilPickup);if(v.qsMachine)bits.push('Machine: '+v.qsMachine);
 return (bits.filter(Boolean).length?'<div class="mut">'+bits.filter(Boolean).map(esc).join(' · ')+'</div>':'')+(v.taak==='Signalisatie'?sgSelected(v.ilSignalMaterials||[]): '')+(v.ilPlaceId?'<div class="mut">Signalisatie: '+(sigWacht(v)?'wachten':'geplaatst')+'</div>':'')+(v.ilRemoveId?'<div class="mut">Signalisatie weghalen: '+esc(RAW.items.find(x=>x.id===v.ilRemoveId)?.gedaan?'Uitgevoerd':'Na afwerking')+'</div>':'')+(v.ilSignalFor?'<div class="mut">Gekoppelde opdracht: '+esc(RAW.items.find(x=>x.id===v.ilSignalFor)?.taak||'Niet beschikbaar')+'</div>':'')+((v.ilPhotos||[]).length?'<div class="acts">'+v.ilPhotos.map(u=>'<img class="thumb" src="'+esc(u)+'" data-lb alt="Opdrachtfoto">').join('')+'</div>':'');
}
function ilProjectOrderCard(p,v){return ilWorkCard(p,v)}
function ilOrderCanWork(v){return !!v&&isMijnGen(v)&&!v.gedaan&&proj(v.pid)?.status==='open'&&!opsPaused(v)&&!sigWacht(v)}
function ilCoreMaterials(v){return v.ilMaterials?.length?v.ilMaterials:IL_DRILL_MATS}
function ilCoreValid(c,v){return !!c&&ilCoreMaterials(v).includes(c.material)&&ilLocation(c)&&!!c.foto&&!!c.foto2&&c.foto!==c.foto2&&ilLayers(c.material).every(m=>ilOptionalNumber(c.thickness?.[m]))}
function ilCoreAllowed(v){return isUitv()&&ilOrderCanWork(v)&&v.taak==='Boren'&&v.ilDrillType!=='functioneel'}
function ilCoreOpen(id){
 const v=RAW.items.find(x=>x.id===id);if(!ilCoreAllowed(v)||IL_CORE_BUSY)return toast('Enkel de toegewezen uitvoerder registreert boorkernen.');
 if(IL_CORE?.order!==id||IL_CORE.owner!==AUTH.id)IL_CORE={order:id,id:uid(),owner:AUTH.id,material:ilCoreMaterials(v).length===1?ilCoreMaterials(v)[0]:'',thickness:{},foto:null,foto2:null,gps:null,nota:''};ilCoreRender();
}
function ilCoreRender(){
 const d=IL_CORE,v=RAW.items.find(x=>x.id===d?.order);if(!d||!ilCoreAllowed(v)||d.owner!==AUTH.id)return toast('Opdracht niet beschikbaar.');
 modal('<h3>Boorkern registreren</h3><label>Materiaal *</label><div class="chips">'+ilCoreMaterials(v).map(m=>'<button class="chip '+(d.material===m?'on':'')+'" onclick="ilCoreMaterial('+ilArg(m)+')">'+esc(m)+'</button>').join('')+'</div>'+(d.material?ilLayers(d.material).map(m=>'<label>Dikte '+esc(m)+' (cm, optioneel)</label><input type="number" min="0.1" step="any" value="'+esc(d.thickness[m]??'')+'" oninput="IL_CORE.thickness['+ilArg(m)+']=this.value">').join(''):'')+'<label>Foto kern *</label>'+(d.foto?'<img class="thumb" src="'+esc(d.foto)+'">':'')+'<button class="btn sec big" onclick="ilCorePhoto(\'foto\')">Kernfoto nemen</button><label>Foto boorlocatie *</label>'+(d.foto2?'<img class="thumb" src="'+esc(d.foto2)+'">':'')+'<button class="btn sec big" onclick="ilCorePhoto(\'foto2\')">Locatiefoto nemen</button><div class="mut">'+(ilLocation(d.gps)?'GPS geregistreerd':'GPS ontbreekt')+'</div><button class="btn sec sm" onclick="ilCoreGPS()">GPS ophalen</button><label>Opmerking</label><textarea oninput="IL_CORE.nota=this.value">'+esc(d.nota)+'</textarea><button class="btn big" onclick="ilCoreSave()">Boorkern opslaan</button><button class="btn sec big" onclick="ilCoreCancel()">Annuleren</button>','nobg');
}
function ilCoreMaterial(m){if(!IL_CORE||IL_CORE_BUSY||IL_CORE.pending)return;IL_CORE.material=m;IL_CORE.thickness={};ilCoreRender()}
async function ilCorePhoto(k){const d=IL_CORE;if(!d||IL_CORE_BUSY||d.pending||!['foto','foto2'].includes(k))return;IL_CORE_BUSY=true;try{const f=(await takePhoto(false,false))?.[0];if(d===IL_CORE&&f){d[k]=f.d;if(k==='foto2')d.gps=ilLocation(f.gps)?f.gps:null;ilCoreRender()}}finally{IL_CORE_BUSY=false}}
async function ilCoreGPS(){const d=IL_CORE;if(!d||IL_CORE_BUSY||d.pending)return;IL_CORE_BUSY=true;try{const g=await getLoc();if(IL_CORE===d&&ilLocation(g)){d.gps=g;ilCoreRender()}else toast('GPS niet beschikbaar.')}finally{IL_CORE_BUSY=false}}
function ilCoreCancel(){if(IL_CORE_BUSY)return;const id=IL_CORE?.order;IL_CORE=null;if(id)opsWorkDetail(id);else closeModal()}
async function ilCoreSave(){
 const d=IL_CORE,v=RAW.items.find(x=>x.id===d?.order);if(!d||IL_CORE_BUSY||d.owner!==AUTH.id||!ilCoreAllowed(v))return;
 const c=d.pending||{kind:'core',pid:v.pid,bron:v.id,material:d.material,type:d.material,thickness:Object.fromEntries(ilLayers(d.material).map(m=>[m,String(d.thickness[m]??'').trim()===''?null:Number(d.thickness[m])])),foto:d.foto,foto2:d.foto2,lat:d.gps?.lat,lng:d.gps?.lng,nota:d.nota.trim(),tijd:Date.now(),door:AUTH.id,doorNaam:myName(),ilOrderRev:Date.now()};
 if(!ilCoreValid(c,v))return toast('Materiaal, twee verschillende foto’s en GPS zijn verplicht. Controleer eventuele diktes.');
 IL_CORE_BUSY=true;try{if(!d.pending){if(String(d.foto).startsWith('data:'))d.foto=await uploadFoto(d.foto);if(String(d.foto2).startsWith('data:'))d.foto2=await uploadFoto(d.foto2);c.foto=d.foto;c.foto2=d.foto2;d.pending=c}await ilInsert(d.id,c);if(AUTH.id!==d.owner)return;if(!RAW.items.some(x=>x.id===d.id)){RAW.items.push({...c,id:d.id});rebuild();softRender()}IL_CORE=null;opsWorkDetail(v.id);toast('Boorkern geregistreerd');}catch(e){toast('Kern niet bevestigd. Probeer opnieuw met dezelfde invoer.');ilCoreRender()}finally{IL_CORE_BUSY=false}
}
function boorCores(p,v){return (p?.cores||[]).filter(c=>c.bron===v.id)}
function boorBody(p,v,ro=false){
 if(v.ilDrillType==='functioneel')return '<div class="mut">'+esc(v.ilPurpose||'Functionele boringen')+' · '+esc(v.qsActualQty??'—')+' uitgevoerd</div>';
 const L=boorCores(p,v);return '<div class="card"><b>Boorkernen · '+L.length+'</b>'+L.map(c=>'<div class="row" style="margin-top:8px">'+coreThumbs(c,48)+'<div class="col"><b>Kern '+esc(c.nr)+' · '+esc(c.material||c.type)+'</b><div class="mut">'+ilLayers(c.material||c.type).map(m=>esc(m)+': '+esc(c.thickness?.[m]??'—')+' cm').join(' · ')+'</div><div class="mut">'+esc(c.doorNaam||'')+' · '+fmt(c.tijd)+'</div></div></div>').join('')+(!ro&&ilCoreAllowed(v)?'<button class="btn ok big" onclick="ilCoreOpen('+ilArg(v.id)+')">Boorkern registreren (2 foto’s)</button>':'')+(isStaff()?brReportButton(p.id,v.id):'')+'</div>';
}
function pCores(p){const B=p.boor||[];return (isStaff()&&(B.length||p.cores.length)?brReportButton(p.id):'')+(B.length?B.map(v=>ilProjectOrderCard(p,v)).join(''):'<div class="empty">Nog geen booropdrachten.</div>')}
function brReportRows(p,id=null){return (p.cores||[]).filter(c=>!id||c.bron===id).map(c=>({...c,order:c.bron||null,material:c.material||c.type,number:c.nr})).sort((a,b)=>(a.tijd||0)-(b.tijd||0))}
function brReportButton(pid,id=null){return '<button class="btn sec sm" onclick="brReport('+ilArg(pid)+','+(id?ilArg(id):'null')+')">Boorkernrapport PDF</button>'}
let BR_REPORT_BUSY=false;
function brLayers(m){return ilLayers(m)}
function ilActual(id){
 const v=RAW.items.find(x=>x.id===id);if(!ilOrderCanWork(v)||v.taak==='Boren'&&v.ilDrillType!=='functioneel')return;
 const drill=v.taak==='Boren';modal('<h3>Uitvoering registreren</h3><label>'+ (drill?'Werkelijk aantal boringen':v.taak==='Voegvullen'?'Werkelijk gevulde meters':'Werkelijk gezaagde meters')+'</label><input id="ilactual" type="number" min="0" step="'+(drill?'1':'any')+'" value="'+esc(v.qsActualQty??'')+'">'+(v.taak==='Zagen'||v.taak==='Krimpzagen'||drill?'<label>Werkelijke diepte (cm, optioneel)</label><input id="ilactualdepth" type="number" min="0.1" step="any" value="'+esc(v.ilActualDepth??'')+'">':'')+(drill?'<label>Werkelijke diameter (mm, optioneel)</label><input id="ilactualdiam" type="number" min="0.1" step="any" value="'+esc(v.ilActualDiameter??'')+'">':'')+'<button class="btn big" id="ilactualsave">Opslaan</button><button class="btn sec big" onclick="opsWorkDetail('+ilArg(id)+')">Terug</button>');$('#ilactualsave').onclick=async()=>{const btn=$('#ilactualsave'),raw=$('#ilactual').value,n=Number(raw),depth=$('#ilactualdepth')?.value,diam=$('#ilactualdiam')?.value;if(btn.disabled||!ilOrderCanWork(v)||raw===''||!Number.isFinite(n)||n<0||drill&&!Number.isInteger(n)||!ilOptionalNumber(depth)||!ilOptionalNumber(diam))return toast('Vul geldige uitvoeringsgegevens in.');btn.disabled=true;try{await planWrite(id,planExpected(v),{qsActualQty:n,qsQtyUnit:drill?'stuks':'m',ilActualDepth:depth?Number(depth):null,ilActualDiameter:diam?Number(diam):null,ilOrderRev:Date.now()});opsWorkDetail(id);toast('Uitvoering geregistreerd')}catch(e){btn.disabled=false;planError(e)}}
}
function ilFinishProblem(v,p=proj(v?.pid)){const progress=typeof ilExecProgressProblem==='function'?ilExecProgressProblem(v):'';if(progress)return progress;if(v?.ilOrderVersion&&v.taak==='Voegvullen'&&v.zagen&&!v.gezaagd)return v.zaagType==='breed'?'Bevestig eerst dat het breedzagen is uitgevoerd.':'Bevestig eerst dat het zaagwerk voltooid is.';if(v?.taak==='Boren'){if(v.ilDrillType==='functioneel'){if(v.qsActualQty==null||!Number.isInteger(Number(v.qsActualQty))||Number(v.qsActualQty)<0)return 'Registreer eerst het werkelijk aantal boringen.'}else{const cores=boorCores(p,v);if(!cores.length||cores.some(c=>!c.foto||!c.foto2||c.foto===c.foto2))return 'Registreer minstens één boorkern met twee verschillende foto’s.'}}return ''}
function ilOrderExecution(v,p){return ilOrderDetails(v)+(v.taak==='Boren'?boorBody(p,v,!ilCoreAllowed(v)):'')+(ilOrderCanWork(v)?'<div class="acts" style="margin-top:10px">'+timerHtml(v)+(['Voegvullen','Zagen','Krimpzagen'].includes(v.taak)||v.taak==='Boren'&&v.ilDrillType==='functioneel'?'<button class="btn sec sm" onclick="ilActual('+ilArg(v.id)+')">Uitvoering registreren</button>':'')+(!noSaw(v)&&!v.gezaagd?'<button class="btn sec sm" onclick="zaagVak('+ilArg(v.id)+',true)">Zaagwerk voltooid</button>':'')+'<button class="btn ok sm" onclick="doneVak('+ilArg(p.id)+','+ilArg(v.id)+')">Opdracht afronden</button></div>':'')}

const SG_CATALOG=[{"group":"Gevaarsborden","id":"A31","code":"A31","label":"Wegenwerken","img":"9204b2a513c3dec2f8a993f2721ad22ae1aeb227"},{"group":"Gevaarsborden","id":"A7a","code":"A7a","label":"Rijbaanversmalling beide zijden","img":"0d3a8ad48eabcb07b66fb98ee43114bc7ad9a6c9"},{"group":"Gevaarsborden","id":"A7b","code":"A7b","label":"Rijbaanversmalling links","img":"35d0e370a3a6d08aa6a6d9fec5aa6bb813082510"},{"group":"Gevaarsborden","id":"A7c","code":"A7c","label":"Rijbaanversmalling rechts","img":"2584315ef09bc4d9042700908d5278f07129aec8"},{"group":"Gevaarsborden","id":"A13","code":"A13","label":"Uitholling of ezelsrug","img":"4c7d660ebff0b960ab66faa89255d2d794ca49c4"},{"group":"Gevaarsborden","id":"A15","code":"A15","label":"Glad wegdek"},{"group":"Gevaarsborden","id":"A17","code":"A17","label":"Opspattende steenslag"},{"group":"Gevaarsborden","id":"A25","code":"A25","label":"Oversteekplaats fietsers","img":"5da483555ed76c2abfbba59f3fed6741ba594405"},{"group":"Gevaarsborden","id":"A33","code":"A33","label":"Verkeerslichten","img":"bdf77644f01cca1b2c8bb1f8c0eeda6cc4a0587a"},{"group":"Gevaarsborden","id":"A51","code":"A51","label":"Ander gevaar","img":"8c1eee93f7065fc2f0872479b2c1dbeb077de9dc"},{"group":"Verbod","id":"C1","code":"C1","label":"Verboden rijrichting","img":"c3228803f146a2f6c9f2a8c5641a40746a541c1c"},{"group":"Verbod","id":"C1 + M2","code":"C1 + M2","label":"Verboden rijrichting, uitgezonderd fietsers","img":"c3228803f146a2f6c9f2a8c5641a40746a541c1c"},{"group":"Verbod","id":"C3","code":"C3","label":"Verboden toegang beide richtingen","img":"d0954de4659a90055906d3a08e37cccab10aadc6"},{"group":"Verbod","id":"C3 + Type IV","code":"C3 + Type IV","label":"Verboden toegang, uitgezonderd plaatselijk verkeer","img":"d0954de4659a90055906d3a08e37cccab10aadc6"},{"group":"Verbod","id":"C3 + Type IV (werf)","code":"C3 + Type IV (werf)","label":"Uitgezonderd werfverkeer volgens vergunning","img":"d0954de4659a90055906d3a08e37cccab10aadc6"},{"group":"Verbod","id":"C11","code":"C11","label":"Verboden toegang voor fietsers","img":"d35502c87a3c50a7ebc04e79187b99dddbafff1b"},{"group":"Verbod","id":"C19","code":"C19","label":"Verboden toegang voor voetgangers","img":"b47bd9473e41795e6b4580acc10539c10fb3cdca"},{"group":"Verbod","id":"C31a","code":"C31a","label":"Verboden links afslaan","img":"9c71cc2c82e70830916be19487b5590233d47d4a"},{"group":"Verbod","id":"C31b","code":"C31b","label":"Verboden rechts afslaan","img":"9bb20517515bba06fdd10c7f851770c91208d227"},{"group":"Verbod","id":"C35","code":"C35","label":"Inhaalverbod","img":"028cea05d2e408948b9ce30221531a233ef8c33d"},{"group":"Verbod","id":"C43 – 30","code":"C43 – 30","label":"Maximum 30 km/u"},{"group":"Verbod","id":"C43 – 50","code":"C43 – 50","label":"Maximum 50 km/u"},{"group":"Verbod","id":"C43 – 70","code":"C43 – 70","label":"Maximum 70 km/u"},{"group":"Verbod","id":"C45","code":"C45","label":"Einde snelheidsbeperking"},{"group":"Verbod","id":"C46","code":"C46","label":"Einde plaatselijke verboden"},{"group":"Omleiding","id":"D1 – Links","code":"D1 – Links","label":"Verplicht links voorbijrijden"},{"group":"Omleiding","id":"D1 – Rechts","code":"D1 – Rechts","label":"Verplicht rechts voorbijrijden"},{"group":"Omleiding","id":"F39","code":"F39","label":"Aankondiging wegomleiding"},{"group":"Omleiding","id":"F41 – Links","code":"F41 – Links","label":"Wegomleiding links"},{"group":"Omleiding","id":"F41 – Rechts","code":"F41 – Rechts","label":"Wegomleiding rechts"},{"group":"Omleiding","id":"F41 – Rechtdoor","code":"F41 – Rechtdoor","label":"Wegomleiding rechtdoor"},{"group":"Omleiding","id":"F45","code":"F45","label":"Doodlopende straat","img":"9908211afd3e1afff3f4159e4564aeb807c56c30"},{"group":"Omleiding","id":"F45b","code":"F45b","label":"Doodlopende straat met doorgang fietsers en voetgangers","img":"eb5d9b052304404e6a817167c8a56acbb3e2225f"},{"group":"Omleiding","id":"F47","code":"F47","label":"Einde wegenwerken"},{"group":"Omleiding","id":"B19","code":"B19","label":"Voorrang verlenen aan tegenliggers","img":"0c01d9f17150007e86e67beee3e439d0ebeb29eb"},{"group":"Omleiding","id":"B21","code":"B21","label":"Voorrang tegenover tegenliggers","img":"ec7c90d8d36f7568bafe2ddc5f96aa1d2856350b"},{"group":"Parkeren","id":"E1","code":"E1","label":"Parkeerverbod","img":"c9264fe767562db1f4fd009c9a31a7a3f27e0f21"},{"group":"Parkeren","id":"E1 + onderbord","code":"E1 + onderbord","label":"Tijdelijk parkeerverbod met datum","img":"c9264fe767562db1f4fd009c9a31a7a3f27e0f21"},{"group":"Parkeren","id":"E3","code":"E3","label":"Stilstaan en parkeren verboden","img":"90a343732d20e647bd3bc08114c5dafb9e08fdb6"},{"group":"Afbakening","id":"Nadarhek","code":"","label":"Nadarhek"},{"group":"Afbakening","id":"Werfhek rood-wit","code":"","label":"Werfhek rood-wit"},{"group":"Afbakening","id":"Bouwhek","code":"","label":"Bouwhek"},{"group":"Afbakening","id":"Signalisatiebaken links","code":"","label":"Signalisatiebaken links"},{"group":"Afbakening","id":"Signalisatiebaken rechts","code":"","label":"Signalisatiebaken rechts"},{"group":"Afbakening","id":"Verkeerskegel","code":"","label":"Verkeerskegel"},{"group":"Afbakening","id":"Voetplaat","code":"","label":"Voetplaat"},{"group":"Afbakening","id":"Bordpaal","code":"","label":"Bordpaal"},{"group":"Afbakening","id":"Bordsteun","code":"","label":"Bordsteun"},{"group":"Afbakening","id":"Kunststof barrier","code":"","label":"Kunststof barrier"},{"group":"Afbakening","id":"Betonbarrier","code":"","label":"Betonbarrier"},{"group":"Afbakening","id":"Signalisatielint","code":"","label":"Signalisatielint"},{"group":"Aanvullend","id":"Mobiele verkeerslichten","code":"","label":"Mobiele verkeerslichten"},{"group":"Aanvullend","id":"Oranje knipperlamp","code":"","label":"Oranje knipperlamp"},{"group":"Aanvullend","id":"Signalisatielamp","code":"","label":"Signalisatielamp"},{"group":"Aanvullend","id":"Lichtpijl","code":"","label":"Lichtpijl"},{"group":"Aanvullend","id":"Signalisatieaanhangwagen","code":"","label":"Signalisatieaanhangwagen"},{"group":"Aanvullend","id":"Onderbord afstand","code":"","label":"Onderbord afstand"},{"group":"Aanvullend","id":"Bord fietsers afstappen","code":"","label":"Bord fietsers afstappen"},{"group":"Aanvullend","id":"Bord voetgangers andere zijde","code":"","label":"Bord voetgangers andere zijde"},{"group":"Aanvullend","id":"Bord verantwoordelijke signalisatie","code":"","label":"Bord verantwoordelijke signalisatie"},{"group":"Aanvullend","id":"Overige","code":"","label":"Overige"}];
function sgTotal(m){return (m||[]).reduce((a,x)=>a+(Number(x.qty)||0),0)}
function sgValid(m){return Array.isArray(m)&&new Set(m.map(x=>x.id)).size===m.length&&m.every(x=>SG_CATALOG.some(c=>c.id===x.id)&&Number.isInteger(x.qty)&&x.qty>0&&x.qty<=9999)}
function sgIcon(c){if(c.img)return '<img class="sg-img" loading="lazy" referrerpolicy="no-referrer" src="https://www.wegcode.be/media/image/orig/'+c.img+'.png" alt="'+esc(c.code)+'" onerror="this.hidden=true">';
 if(c.code.startsWith('D1 –'))return '<span class="sg-arrow">'+(c.code.endsWith('Links')?'↙':'↘')+'</span>';
 if(c.code.startsWith('F41 –'))return '<span class="sg-detour">'+(c.code.endsWith('Links')?'←':c.code.endsWith('Rechts')?'→':'↑')+'</span>';
 if(c.code.startsWith('C43 –'))return '<span class="sg-speed">'+esc(c.code.split(' – ')[1])+'</span>';
 return c.code?'<span class="sg-code">'+esc(c.code)+'</span>':''}
function sgSelected(m){return m?.length?'<div class="sg-selected"><b>Benodigd materiaal</b>'+m.map(x=>{const c=SG_CATALOG.find(c=>c.id===x.id);return '<div class="sg-row">'+(c?sgIcon(c):'')+'<div class="col"><b>'+esc(c?.code||'')+'</b> '+esc(c?.label||x.id)+'</div><strong>× '+esc(x.qty)+'</strong></div>'}).join('')+'</div>':''}
function sgCatalog(prefix,m){return '<details class="sg-catalog"><summary>Benodigd signalisatiemateriaal</summary><input type="search" placeholder="Zoek op code of materiaal" oninput="sgFilter(this,\''+prefix+'\')"><div class="sg-list" id="sglist-'+prefix+'">'+SG_CATALOG.map((c,i)=>'<div class="sg-row" data-sg-search="'+esc((c.group+' '+c.code+' '+c.label).toLowerCase())+'">'+sgIcon(c)+'<div class="col"><div class="mut">'+esc(c.group)+'</div><b>'+esc(c.code)+'</b> '+esc(c.label)+'</div><button type="button" class="btn sec sm" onclick="sgStep(\''+prefix+'\','+i+',-1)">−</button><input id="sgqty-'+prefix+'-'+i+'" aria-label="Aantal '+esc(c.id)+'" type="number" min="0" max="9999" step="1" value="'+esc((m||[]).find(x=>x.id===c.id)?.qty||0)+'"><button type="button" class="btn sec sm" onclick="sgStep(\''+prefix+'\','+i+',1)">+</button></div>').join('')+'</div><p class="mut">Materiaallijst, geen automatisch signalisatieplan. Raadpleeg de goedgekeurde vergunning. Beeld ter herkenning; richting en onderbord staan in de tekst.</p></details>'}
function sgFilter(el,prefix){const q=el.value.trim().toLowerCase();document.getElementById('sglist-'+prefix)?.querySelectorAll('[data-sg-search]').forEach(x=>x.hidden=!x.dataset.sgSearch.includes(q))}
function sgStep(prefix,i,d){const el=document.getElementById('sgqty-'+prefix+'-'+i);if(el)el.value=Math.max(0,Math.min(9999,(Number(el.value)||0)+d))}
function sgRead(prefix){const m=[];for(let i=0;i<SG_CATALOG.length;i++){const el=document.getElementById('sgqty-'+prefix+'-'+i);if(!el)continue;const n=Number(el.value);if(!Number.isInteger(n)||n<0||n>9999)throw Error('Gebruik hele aantallen tussen 0 en 9999');if(n)m.push({id:SG_CATALOG[i].id,qty:n})}return m}
async function brReport(pid,id=null){const p=proj(pid);if(!p||BR_REPORT_BUSY||!isStaff())return;if(!window.jspdf)return toast('PDF-bibliotheek niet geladen');const rows=brReportRows(p,id);if(!rows.length)return toast('Nog geen boorkernen geregistreerd');BR_REPORT_BUSY=true;try{const {jsPDF}=window.jspdf,doc=new jsPDF({unit:'mm',format:'a4'});const names={};try{const ids=[...new Set(rows.map(c=>c.door).filter(Boolean))];if(ids.length&&AUTH.user){const ps=await AUTH.user.profiles(ids);ids.forEach(k=>names[k]=ps[k]?.name||'')}}catch(e){}const cleanText=s=>String(s??'').replace(/[^\x20-\x7e\xa0-\xff\n]/g,'-');let missing=0;for(let i=0;i<rows.length;i++){const c=rows[i];if(i)doc.addPage();doc.setFillColor(18,23,20);doc.rect(0,0,210,25,'F');doc.setTextColor(163,214,92);doc.setFont('helvetica','bold');doc.setFontSize(15);doc.text('INFRALINK | BOORKERNRAPPORT',15,15);doc.setTextColor(20,25,22);doc.setFontSize(16);doc.text(doc.splitTextToSize(cleanText(p.naam).slice(0,140),180),15,35);doc.setFontSize(11);doc.setFont('helvetica','normal');const lines=['Rapportkern '+String(i+1).padStart(3,'0')+' / '+rows.length,'Kernnummer: '+(c.number??'onbekend')+' | Opdracht: '+(c.order||'losse kern'),'Materiaal: '+(c.material||'onbekend'),'Datum: '+(c.tijd?fmt(c.tijd):'onbekend')+' | Uitvoerder: '+(c.doorNaam||names[c.door]||'onbekend'),'GPS: '+(ilLocation(c)?c.lat+', '+c.lng:'niet geregistreerd'),...((c.material==='Greppel'?brLayers(c.material):[c.material]).filter(Boolean).map(m=>m+': '+(c.thickness?.[m]!=null?c.thickness[m]+' cm':'niet gemeten'))),'Opmerking: '+(c.nota||'-')];let y=51;for(const line of lines){const wrapped=doc.splitTextToSize(cleanText(line).slice(0,350),180);doc.text(wrapped,15,y);y+=wrapped.length*5+2}if(y>205){doc.addPage();doc.setFont('helvetica','bold');doc.text('Boorkern '+String(i+1).padStart(3,'0')+' - foto’s',15,22);y=35}y=Math.max(113,y+3);for(const [k,label,x] of [['foto','Foto boorkern',15],['foto2','Foto boorlocatie',108]]){doc.setFont('helvetica','bold');doc.text(label,x,y);try{if(!c[k])throw Error('missing');const src=await fotoData(c[k]),pr=doc.getImageProperties(src),scale=Math.min(87/pr.width,Math.max(20,265-y)/pr.height);doc.addImage(src,pr.fileType||'JPEG',x,y+5,pr.width*scale,pr.height*scale)}catch(e){missing++;doc.setFont('helvetica','normal');doc.text('Foto niet beschikbaar',x,y+10)}}doc.setFont('helvetica','normal');doc.setFontSize(9);doc.text('InfraLink | '+(i+1)+' / '+rows.length,15,285)}doc.save('boorkernrapport-'+String(p.naam||'project').replace(/[^a-z0-9_-]+/gi,'-')+(id?'-opdracht':'')+'.pdf');if(missing)toast('Rapport gemaakt; '+missing+' foto(s) niet beschikbaar')}catch(e){toast('Rapport maken mislukt')}finally{BR_REPORT_BUSY=false}}
async function ilCheckTimer(id){
 if(RAW.items.some(v=>v.id!==id&&!v.gedaan&&((v.startOp&&!v.eindOp&&(v.startDoor===AUTH.id||v.genomen===AUTH.id))||ilCrewTime(v,AUTH.id).start)))throw Error('Er loopt al een andere werktimer');
 let last=null;for(;;){let q=SB.from('items').select('id,data').eq('data->>startDoor',AUTH.id).order('id',{ascending:true}).limit(100);if(last)q=q.gt('id',last);const {data,error}=await q;if(error||!Array.isArray(data))throw error||Error('Timercontrole mislukt');if(data.some(r=>r.id!==id&&!r.data.gedaan&&r.data.startOp&&!r.data.eindOp))throw Error('Er loopt al een andere werktimer');if(data.length<100)break;last=data[data.length-1].id}
}

async function ilOrderRetryEdit(){
 const d=IL_ORDER;if(!d?.pending||d.edit||IL_ORDER_BUSY||d.owner!==AUTH.id)return;
 IL_ORDER_BUSY=true;try{const {data,error}=await SB.from('items').select('id,data').eq('id',d.id).maybeSingle();if(error)throw error;if(data)return toast('Opdracht bestaat al. Controleer het project; maak geen duplicaat.');d.pending=null;d.error='';ilOrderRender()}catch(e){toast('Opslagstatus onbekend. Controleer eerst de verbinding.')}finally{IL_ORDER_BUSY=false}
}
