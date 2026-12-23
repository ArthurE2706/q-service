/* InfraLink 3.3.5 — work sheets and durable follow-up */
function ilWorkBucket(v){return !v.gedaan?'open':v.qsReviewOp?'approved':'review'}
function ilWorkCounts(L){return {open:L.filter(v=>ilWorkBucket(v)==='open').length,review:L.filter(v=>ilWorkBucket(v)==='review').length,approved:L.filter(v=>ilWorkBucket(v)==='approved').length,all:L.length}}
function ilWorkStatus(v){return v.gedaan?(v.qsReviewOp?'Goedgekeurd':'Te controleren'):opsLabel(v)}
function ilWorkList(p,tasks){
 const counts=ilWorkCounts(tasks),key=['open','review','approved','all'].includes(V.ilWorkFilter)?V.ilWorkFilter:'open';
 const L=tasks.filter(v=>key==='all'||ilWorkBucket(v)===key).sort((a,b)=>Number(!!b.spoed)-Number(!!a.spoed)||String(a.gepland||'9999').localeCompare(String(b.gepland||'9999'))||Number(b.tijd||0)-Number(a.tijd||0));
 return '<div class="il-project-tabs">'+[['open','Openstaand'],['review','Te controleren'],['approved','Goedgekeurd'],['all','Alle']].map(([k,l])=>'<button class="il-project-tab '+(key===k?'on':'')+'" aria-pressed="'+(key===k)+'" onclick="V.ilWorkFilter='+ilArg(k)+';render()">'+l+' <span>'+counts[k]+'</span></button>').join('')+'</div><div class="il-project-grid il-work-grid">'+(L.length?L.map(v=>ilProjectOrderCard(p,v)).join(''):'<div class="empty">Geen opdrachten in deze categorie.</div>')+'</div>';
}
function ilWorkCard(p,v){
 const status=ilWorkStatus(v),d=v.taak==='Voegvullen'?(v.zagen&&v.zaagType==='breed'?'Breedzagen inbegrepen':v.zagen?'Normaal zagen (historisch)':'Zonder breedzagen'):v.taak==='Boren'?(v.ilDrillType==='functioneel'?v.ilPurpose||'':(v.ilMaterials||[]).join(' · ')):'';
 return '<article class="il-work-card"><button class="il-project-card" type="button" onclick="opsWorkDetail('+ilArg(v.id)+')"><div class="il-project-card-top"><div class="il-project-card-heading"><strong class="il-project-name">'+esc(ilGeneralOrder(v)?v.taak:ilOrderTitle(v))+'</strong>'+(ilGeneralOrder(v)&&ilOrderActionLabel(v)?'<span class="il-project-location"><b>'+esc(ilOrderActionLabel(v))+'</b></span>':'')+(ilMachineTransport(v)&&v.ilTransportMachineLabel?'<span class="il-project-location">'+esc(v.ilTransportMachineLabel)+'</span>':'')+(d?'<span class="il-project-location">'+esc(d)+'</span>':'')+'<span class="il-project-location">'+esc(v.adres||p.adres||'Geen adres ingesteld')+'</span></div><div class="il-project-card-status"><span class="il-project-status '+(v.qsReviewOp?'complete':'')+'">'+esc(status)+'</span>'+(v.spoed?'<span class="il-project-urgent">Dringend</span>':'')+'<span class="il-project-chevron" aria-hidden="true">›</span></div></div><div class="il-project-card-footer"><div><span>Uitvoerders</span><b>'+esc(ilCrewNames(v)||'Niet toegewezen')+'</b><span>'+esc(v.gepland?fmtDay(v.gepland):'Nog niet ingepland')+'</span></div><div><span>Geschatte duur</span><b>'+esc(v.uren??'—')+' u</b></div></div></button>'+(isStaff()&&p.status==='open'&&v.gedaan&&!v.qsReviewOp?'<button class="btn ok il-work-approve" onclick="ilWorkAction('+ilArg(v.id)+',\'approve\')">Goedkeuren</button>':'')+'</article>';
}
const IL_WORK_BUSY=new Set();
function ilWorkPairs(rows){return '<dl class="il-work-pairs">'+rows.filter(([,v])=>v!==null&&v!==undefined&&v!=='').map(([k,v])=>'<div><dt>'+esc(k)+'</dt><dd>'+esc(v)+'</dd></div>').join('')+'</dl>'}
function ilWorkPhoto(u){return u&&!String(u).startsWith('data:image/svg')?'<img class="il-work-photo" src="'+esc(u)+'" data-lb alt="Werkfoto">':''}

/* Executor-first work sheet. Only assigned workers may open it. */
function ilExecMachine(v){
 if(ilMachineTransport(v))return v.ilTransportMachineLabel||v.ilTransportMachineId||'';
 const fleet=isStaff()?ilFleetState().data:null,m=(fleet?.machines||[]).find(x=>x.id===v.ilMachineId||!v.ilMachineId&&x.code===v.qsMachine);
 return m?ilFleetMachineLabel(m):v.qsMachine||v.ilMachineId||'';
}
async function ilExecMachineLoad(v){
 if(ilMachineTransport(v)||!ilExecMachine(v)||!SB)return;
 const owner=AUTH.id,els=[...document.querySelectorAll('[data-il-exec-machine]')].filter(el=>el.dataset.ilExecMachine===v.id);
 if(!els.length)return;
 try{const {data,error}=await SB.rpc('il_exec_machine_label',{p_id:v.id});if(error||typeof data!=='string'||!data||AUTH.id!==owner)return;els.forEach(el=>{if(el.isConnected&&el.dataset.ilExecMachine===v.id)el.textContent=data})}catch(e){/* Existing code remains usable if lookup is unavailable. */}
}
function ilExecMaterials(v){return v.taak==='Signalisatie'&&Array.isArray(v.ilSignalMaterials)?v.ilSignalMaterials:[]}
function ilExecSignalDone(v,m){return Number(v.ilSignalChecked?.[m.id])===Number(m.qty)}
function ilExecProgressProblem(v){
 if(!v||v.gedaan||!v.ilOrderVersion)return '';
 if(['Voegvullen','Zagen','Krimpzagen'].includes(v.taak)&&(v.qsActualQty==null||!Number.isFinite(Number(v.qsActualQty))||Number(v.qsActualQty)<=0))return 'Registreer eerst de werkelijk uitgevoerde meters.';
 if(v.taak==='Signalisatie'&&ilExecMaterials(v).some(m=>!ilExecSignalDone(v,m)))return 'Vink eerst alle signalisatiematerialen af.';
 if(ilTransportOrder(v)&&Number(v.ilTransportStep)!==2)return 'Bevestig eerst het ophalen en afleveren.';
 return '';
}
function ilExecAddress(v,label){
 const pin=mapsPin(v),address=String(v.adres||'').trim()||(ilLocation(v)?'GPS: '+v.lat+', '+v.lng:'Geen locatie ingesteld');
 return '<div class="il-exec-address"><div class="col"><span class="mut">'+esc(label)+'</span><b>'+esc(address)+'</b></div>'+(pin?'<a class="btn sec sm" href="'+esc(pin)+'" target="_blank" rel="noopener noreferrer">Route</a>':'')+'</div>';
}
function ilExecResources(v,can=false){
 const machine=ilExecMachine(v),equipment=String(v.ilEquipment||'').trim(),materials=ilExecMaterials(v);
 if(!machine&&!equipment&&!materials.length)return '';
 return '<section class="card il-exec-resources"><h4>Machines en benodigd materiaal</h4>'+(machine?'<div class="il-exec-resource"><span class="mut">'+(ilMachineTransport(v)?'Te transporteren machine':'Benodigde machine')+'</span><b data-il-exec-machine="'+esc(v.id)+'">'+esc(machine)+'</b></div>':'')+(equipment?'<div class="il-exec-resource"><span class="mut">Benodigd materieel</span><b class="il-work-note">'+esc(equipment)+'</b></div>':'')+(materials.length?ilExecProgressMarkup(v,can):'')+'</section>';
}
function ilExecLinks(v,items){
 return ilSignalEdges(items).filter(e=>e.work.id===v.id||e.signal.id===v.id).map(e=>{const x=e.work.id===v.id?e.signal:e.work;return '<div class="il-exec-link"><b>'+esc(ilOrderTitle(x))+'</b><span class="mut">'+esc(x.gepland?fmtDay(x.gepland):x.qsDesiredDate?'Gewenst: '+fmtDay(x.qsDesiredDate):'Nog niet ingepland')+(x.uur?' · '+esc(x.uur):'')+' · '+esc(x.gedaan?'Afgewerkt':'Nog uit te voeren')+'</span>'+(x.adres?'<span class="mut">'+esc(x.adres)+'</span>':'')+'</div>'}).join('');
}
function ilExecWorkRows(v){
 const yn=x=>x==null?null:x?'Ja':'Nee';
 if(v.taak==='Voegvullen')return [['Uit te voeren werkzaamheden',v.zagen&&v.zaagType==='breed'?'Breedzagen en voegvullen':v.zagen?'Zagen en voegvullen (historisch)':'Voegvullen zonder breedzagen'],['Breedzagen',v.zaagType==='breed'&&v.zagen?'Ja':v.zagen?'Historisch zaagwerk':'Nee']];
 if(['Zagen','Krimpzagen'].includes(v.taak))return [['Zaagtype',ilOrderTitle(v)],['Materiaal',v.zaagType==='normaal'?IL_SAW_MATS[v.materiaal]||v.materiaal:null],['Zaagdiepte',v.ilDepth!=null?v.ilDepth+' cm':null],['Geschatte lengte',v.lengte!=null?v.lengte+' m':null],['Gemarkeerd',yn(v.gemarkeerd)]];
 if(v.taak==='Boren')return [['Type boring',ilOrderTitle(v)],['Materialen',v.ilDrillType==='functioneel'?null:(v.ilMaterials||[]).map(m=>m==='Greppel'?'Greppel (rijke beton + schraalbeton)':m).join(', ')],['Doel',v.ilDrillType==='functioneel'?v.ilPurpose:null],['Diameter',v.ilDrillType==='functioneel'&&v.ilDiameter!=null?v.ilDiameter+' mm':null],['Diepte',v.ilDrillType==='functioneel'&&v.ilDepth!=null?v.ilDepth+' cm':null],['Gepland aantal',v.ilPlannedCount],['Gemarkeerd',yn(v.gemarkeerd)]];
 return [];
}
function ilExecTeam(v){
 return '<div class="il-exec-team"><div><b>'+esc(v.genomen===AUTH.id?'Jij':v.genomenNaam||'Niet toegewezen')+'</b><span class="mut">Hoofduitvoerder</span></div>'+Object.entries(ilCrewMap(v)).map(([id,name])=>'<div><b>'+esc(id===AUTH.id?'Jij':name)+'</b><span class="mut">Mede-uitvoerder</span></div>').join('')+'</div>';
}
function ilExecCard(p,v){
 const assigned=ilAssignedTo(v,AUTH.id),machine=ilExecMachine(v),resources=String(v.ilEquipment||'').trim(),pin=mapsPin(v),materials=ilExecMaterials(v);
 return '<article class="card il-exec-preview"><div class="row">'+(v.lat!=null&&!v.gedaan?'<input type="checkbox" class="il-exec-route-select" '+(V.selT?.[v.id]?'checked':'')+' onchange="selTask('+ilArg(v.id)+',this.checked)" aria-label="Selecteer voor route">':'')+'<div class="col"><span class="mut">'+esc(p.naam)+'</span><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div>'+(v.spoed?'<span class="il-project-urgent">Dringend</span>':'')+'<div>'+esc(v.adres||(ilLocation(v)?'GPS-locatie':'Geen locatie ingesteld'))+'</div><div class="mut">'+esc(v.gepland?fmtDay(v.gepland):'Nog niet ingepland')+' · '+esc(ilPlanTimeLabel(v)?ilPlanTimeLabel(v)+' · ':'')+esc(hourText(ilPlanDuration(v)/60))+' u'+(assigned?' · '+(isMijnGen(v)?'Hoofduitvoerder':'Mede-uitvoerder'):'')+'</div>'+(machine||resources||materials.length?'<div class="il-exec-preview-resources"><b>Materieel</b><div>'+esc([machine,resources,materials.length?materials.length+' soorten signalisatiemateriaal':''].filter(Boolean).join(' · '))+'</div></div>':'')+'<div class="row">'+(pin?'<a class="btn sec sm" href="'+esc(pin)+'" target="_blank" rel="noopener noreferrer">Route</a>':'')+'<button class="btn big col" onclick="opsWorkDetail('+ilArg(v.id)+')">Open opdracht</button></div></article>';
}
function ilExecProgressMarkup(v,can){
 const a=ilArg(v.id),locked=can?'':' disabled';
 if(v.taak==='Signalisatie'){
  const materials=ilExecMaterials(v);if(!materials.length)return '';
  return '<h4>Benodigd signalisatiemateriaal</h4><div class="mut">'+materials.filter(m=>ilExecSignalDone(v,m)).length+' / '+materials.length+' bevestigd</div><div class="il-exec-checks">'+materials.map(m=>{const item=SG_CATALOG.find(x=>x.id===m.id);return '<label class="il-exec-check"><input type="checkbox" '+(ilExecSignalDone(v,m)?'checked':'')+locked+' onchange="ilExecProgress('+a+',\'signal\','+ilArg(m.id)+',this.checked,this)">'+(item?sgIcon(item):'')+'<span class="col">'+esc([item?.code,item?.label].filter(Boolean).join(' – ')||m.id)+'</span><b>'+esc(m.qty)+' st.</b></label>'}).join('')+'</div>';
 }
 if(ilTransportOrder(v)){const step=Number(v.ilTransportStep)||0,label=ilMachineTransport(v)?'Machine':'Materiaal';return '<h4>Transportregistratie</h4><div class="il-exec-checks"><label class="il-exec-check"><input type="checkbox" '+(step>=1?'checked':'')+locked+' onchange="ilExecProgress('+a+',\'transport\',1,this.checked,this)"><span>'+label+' opgehaald</span></label><label class="il-exec-check"><input type="checkbox" '+(step>=2?'checked':'')+(!can||step<1?' disabled':'')+' onchange="ilExecProgress('+a+',\'transport\',2,this.checked,this)"><span>'+label+' afgeleverd</span></label></div>'}
 return '';
}
let IL_EXEC_BUSY=false;
async function ilExecProgress(id,kind,key,on,el){
 const v=RAW.items.find(x=>x.id===id);if(!ilOrderCanWork(v)||IL_EXEC_BUSY){if(el)el.checked=!on;return toast('Opdracht niet beschikbaar.')}
 let patch;
 if(kind==='signal'&&v.taak==='Signalisatie'){const m=ilExecMaterials(v).find(x=>x.id===key);if(!m){if(el)el.checked=!on;return}const checks=Object.fromEntries(ilExecMaterials(v).filter(x=>ilExecSignalDone(v,x)).map(x=>[x.id,x.qty]));if(on)checks[key]=m.qty;else delete checks[key];patch={ilSignalChecked:checks}}
 else if(kind==='transport'&&ilTransportOrder(v)){const step=Number(v.ilTransportStep)||0;if(key===2&&on&&step<1){if(el)el.checked=false;return toast('Bevestig eerst het ophalen.')}patch={ilTransportStep:key===1?(on?Math.max(1,step):0):on?2:1}}
 else {if(el)el.checked=!on;return}
 IL_EXEC_BUSY=true;if(el)el.disabled=true;const owner=AUTH.id;
 try{await planWrite(id,planExpected(v),patch);if(AUTH.id!==owner)return;RAW.items=RAW.items.map(x=>x.id===id?{...x,...patch}:x);rebuild();softRender();ilExecSheet(RAW.items.find(x=>x.id===id),proj(v.pid));}
 catch(e){if(el)el.checked=!on;toast(String(e?.message||'Opslaan niet bevestigd').slice(0,180))}
 finally{IL_EXEC_BUSY=false;if(el)el.disabled=false}
}
async function ilExecCall(pid){
 const p=proj(pid);if(!p)return;const id=p.ilLeaderId||(!p.qsLeader||String(p.qsLeader).trim().toLowerCase()===ownerName(p).trim().toLowerCase()?p.door:null);
 if(!id)return toast('Er is geen telefoonaccount gekoppeld aan de werfleider.');const tel=normTel(await telOf(id));if(!tel)return toast('Geen telefoonnummer beschikbaar voor deze werfleider.');location.href='tel:+'+tel;
}
function ilExecCommunication(v,p){
 const a=ilArg(v.id),lead=isMijnGen(v),open=p.status==='open'&&!v.gedaan;
 return '<details class="card il-exec-menu"><summary>Opvolging en communicatie</summary><div class="il-exec-menu-body"><button class="btn sec big" onclick="ilExecCall('+ilArg(p.id)+')">Werfleider bellen</button>'+(open?'<button class="btn sec big" onclick="notAdd('+a+')">Opmerking toevoegen</button><button class="btn sec big" onclick="addSig('+ilArg(p.id)+',false,true,'+a+',true)">Extra foto toevoegen</button>'+(lead?'<button class="btn sec big" onclick="opsStateEdit('+a+')">Probleem melden / status aanpassen</button><button class="btn sec big" onclick="geefTerugUitv('+a+')">Herplanning aanvragen</button>':'<p class="mut">Meld een probleem via een opmerking of bel de werfleider. De hoofduitvoerder beheert de gezamenlijke status en herplanning.</p>'):'')+'<details><summary>Opdrachthistoriek</summary><div id="ilworkhistory" class="mut">Historiek laden…</div></details></div></details>';
}
function ilExecFinishReason(v,p){
 if(!v||!p||v.gedaan||p.status!=='open')return 'Project of opdracht is gesloten.';
 if(!isMijnGen(v))return 'De hoofduitvoerder rondt de opdracht af.';
 if(opsPaused(v))return 'Opdracht onderbroken. Hervat eerst via Opvolging en communicatie.';
 if(sigWacht(v))return 'Wacht op de gekoppelde signalisatie of werkzaamheden.';
 const active=ilCrewActive(v);if(active.length)return 'Stop eerst de werktimers van '+active.map(x=>x.name).join(', ')+'.';
 return ilFinishProblem(v,p);
}
function ilExecFinish(id){
 const v=RAW.items.find(x=>x.id===id),p=v&&proj(v.pid),reason=ilExecFinishReason(v,p);
 if(reason)return toast(reason);doneVak(p.id,id);
}
function ilExecTimer(v){
 const a=ilArg(v.id),running=!!v.startOp&&!v.eindOp,m=(qsNumber(v.qsVorigMin)??0)+(running?qsCurrentMinutes(v,Date.now()):0);
 return '<div class="il-exec-timer"><span class="mut">Geregistreerde werkduur</span><b>'+esc(fmtDuur(m))+'</b>'+(running?'<span class="mut">Actief sinds '+esc(hm(v.startOp))+'</span><button class="btn sec big" onclick="stopNiet('+a+',true)">Pauzeren</button>':'<button class="btn big" onclick="startVak('+a+',true)">'+(m>0?'Hervatten':'Start')+'</button>')+'</div>';
}
function ilExecSheet(v,p){
 if(!v||!p||!ilAssignedTo(v,AUTH.id))return toast('Opdracht niet beschikbaar');
 const a=ilArg(v.id),lead=isMijnGen(v),open=p.status==='open'&&!v.gedaan,can=ilOrderCanWork(v),problem=ilExecFinishReason(v,p),rows=ilExecWorkRows(v),links=ilExecLinks(v,RAW.items),prepared=[...new Set(v.ilPhotos?.length?v.ilPhotos:[v.foto].filter(Boolean))].map(ilWorkPhoto).filter(Boolean),after=(p.fotos||[]).filter(f=>f.bron===v.id).map(f=>ilWorkPhoto(f.foto)).filter(Boolean);
 const address=ilTransportOrder(v)?ilExecAddress({adres:v.ilPickup,lat:v.ilPickupLat,lng:v.ilPickupLng},'Ophaallocatie')+ilExecAddress(v,'Afleverlocatie'):ilExecAddress(v,'Uitvoeringslocatie');
 const metadata=ilWorkPairs([['Geplande datum',v.gepland?fmtDay(v.gepland):'Nog niet ingepland'],['Geplande uren',ilPlanTimeLabel(v)||null],['Geplande duur',hourText(ilPlanDuration(v)/60)+' u'],['Gewenste uitvoeringsdatum',v.qsDesiredDate?fmtDay(v.qsDesiredDate):null],['Geschatte werkduur',v.uren!=null?v.uren+' u':'Niet ingesteld'],['Werfleider',p.qsLeader||ownerName(p)||'Niet ingesteld']]);
 const qty=['Voegvullen','Zagen','Krimpzagen'].includes(v.taak)||v.taak==='Boren'&&v.ilDrillType==='functioneel';
 const qtyLabel=v.taak==='Boren'?'Werkelijk aantal boringen':v.taak==='Voegvullen'?'Werkelijk gevulde meters':'Werkelijk gezaagde meters';
 const execution=(v.taak==='Boren'&&v.ilDrillType!=='functioneel'?boorBody(p,v,!ilCoreAllowed(v)):'')+(v.taak==='Voegvullen'&&v.zagen?'<div class="il-exec-checks"><label class="il-exec-check"><input type="checkbox" '+(v.gezaagd?'checked':'')+(!can?' disabled':'')+' onchange="ilExecSaw('+a+',this.checked,this)"><span>'+(v.zaagType==='breed'?'Breedzagen uitgevoerd':'Zaagwerk voltooid')+'</span></label></div>':'')+(qty?'<div class="il-exec-resource"><span class="mut">'+qtyLabel+'</span><b>'+esc(v.qsActualQty==null?'Nog niet geregistreerd':v.qsActualQty+' '+(v.taak==='Boren'?'st.':'m'))+'</b>'+ilWorkPairs([['Werkelijke diepte',v.ilActualDepth!=null?v.ilActualDepth+' cm':null],['Werkelijke diameter',v.ilActualDiameter!=null?v.ilActualDiameter+' mm':null]])+'</div>':'')+(qty&&can?'<button class="btn sec big" onclick="ilActual('+a+')">Uitvoering registreren</button>':'')+(ilTransportOrder(v)?ilExecProgressMarkup(v,can):'');
 const state=(!v.gedaan&&sigWacht(v)?'<div class="il-exec-alert">Wacht op de gekoppelde signalisatie / werkzaamheden.</div>':'')+(opsPaused(v)?'<div class="il-exec-alert">Opdracht onderbroken'+(v.qsHoldReason?': '+esc(v.qsHoldReason):'')+'</div>':'');
 const instruction=v.nota||v.plan||prepared.length?'<section class="card"><h4>Instructies en bijlagen</h4>'+(v.nota?'<p class="il-work-note">'+esc(v.nota)+'</p>':'')+'<div class="acts">'+planLink(v)+pdButton(p.id)+'</div>'+(prepared.length?'<h4>Voorbereidingsfoto’s</h4><div class="il-work-photos">'+prepared.join('')+'</div>':'')+'</section>':'<section class="card"><div class="acts">'+pdButton(p.id)+'</div></section>';
 modal('<div class="il-worksheet il-exec-sheet"><header class="il-exec-header"><div class="row"><div class="col"><span class="mut">'+esc(p.naam)+'</span><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div>'+(v.spoed?'<span class="il-project-urgent">Dringend</span>':'')+'</header><section class="card il-exec-info">'+address+metadata+'<h4>'+(ilTransportOrder(v)?'Uitvoerder':'Uitvoeringsteam')+'</h4>'+ilExecTeam(v)+'</section>'+state+(rows.length?'<section class="card"><h4>Werkzaamheden</h4>'+ilWorkPairs(rows)+'</section>':'')+ilExecResources(v,can)+instruction+(links?'<section class="card"><h4>Gekoppelde opdrachten</h4>'+links+'</section>':'')+'<section class="card il-exec-actions"><h4>Uitvoering</h4>'+execution+(after.length?'<div class="il-work-photos">'+after.join('')+'</div>':'')+(open?'<div class="acts"><button class="btn sec sm col" onclick="addSig('+ilArg(p.id)+',false,true,'+a+',true)">Foto afwerking</button><button class="btn sec sm col" onclick="addSig('+ilArg(p.id)+',true,true,'+a+',true)">Galerij</button></div>':'')+(lead&&can?ilExecTimer(v):'')+(!lead&&open?'<div class="mut">Je registreert je eigen werktijd hieronder. De hoofduitvoerder sluit de opdracht af.</div>':'')+'</section>'+ilCrewControls(v)+(lead&&!v.gedaan?'<section class="card il-exec-actions">'+(problem?'<div class="il-exec-alert" role="status">'+esc(problem)+'</div>':'')+'<button class="btn ok big" onclick="ilExecFinish('+a+')">Opdracht afronden</button></section>':'')+(v.gedaan?'<section class="card">'+ilWorkPairs([['Voltooid',v.klaarOp?fmt(v.klaarOp):'Afgewerkt'],['Afgewerkt door',v.klaarNaam],['Opmerking',v.klaarNota]])+'</section>':'')+ilExecCommunication(v,p)+'<button class="btn sec big" onclick="closeModal()">Sluiten</button></div>','nobg');
 ilWorkHistory(v.id);ilExecMachineLoad(v);
}
async function ilExecSaw(id,on,el){
 const v=RAW.items.find(x=>x.id===id);if(!ilOrderCanWork(v)||v.taak!=='Voegvullen'||!v.zagen||IL_EXEC_BUSY){if(el)el.checked=!on;return}
 IL_EXEC_BUSY=true;if(el)el.disabled=true;const owner=AUTH.id,patch=on?{gezaagd:true,gezaagdOp:Date.now(),gezaagdDoor:AUTH.id}:{gezaagd:false};
 try{await planWrite(id,planExpected(v),patch);if(AUTH.id!==owner)return;RAW.items=RAW.items.map(x=>x.id===id?{...x,...patch}:x);rebuild();softRender();ilExecSheet(RAW.items.find(x=>x.id===id),proj(v.pid))}
 catch(e){if(el)el.checked=!on;planError(e)}finally{IL_EXEC_BUSY=false;if(el)el.disabled=false}
}

function ilWorkTeamSection(v,p){
 const management=isBeheer(),planning=management?qsPlanState():null,draft=planning?.rows.get(v.id),effective=draft?.action==='update'?{...v,...draft.patch}:v,transport=ilTransportOrder(v),arg=ilArg(v.id),editable=management&&p.status==='open'&&ilPlanCanMove(v)&&draft?.action!=='delete';
 const crew=Object.values(ilCrewMap(effective)),count=(effective.genomen?1:0)+crew.length,minutes=ilPlanDuration(effective);
 return '<section class="card il-work-team"><h4>'+(transport?'Uitvoerder':'Uitvoeringsteam')+'</h4>'+ilWorkPairs([[transport?'Uitvoerder':'Hoofduitvoerder',effective.genomenNaam||'Nog niet toegewezen'],...(!transport?[['Mede-uitvoerders',crew.join(' · ')||'Geen geselecteerd'],['Aantal uitvoerders',String(count)],['Geplande manuren',count?fmtDuur(count*minutes):'Niet toegewezen']]:[])])+(draft?.action==='update'?'<p class="mut">Concept · nog niet verstuurd naar de uitvoerders.</p>':'')+(editable?'<button class="btn big" onclick="ilOpenWorkTeam('+arg+')">'+(transport?'Uitvoerder wijzigen':'Hoofd- en mede-uitvoerders selecteren')+'</button>':management&&p.status==='open'&&!v.gedaan?'<p class="mut">Teamwijziging niet beschikbaar zolang een werktimer actief is of de opdracht wordt verwijderd.</p>':'')+(management&&draft?.action==='update'&&planning.state==='ready'?'<button class="btn sec big" onclick="qsPublishPlan()">Planning versturen</button>':'')+(!management&&p.status==='open'&&!v.gedaan?'<p class="mut">Management wijst het uitvoeringsteam toe.</p>':'')+'</section>';
}
async function ilOpenWorkTeam(id){
 if(!isBeheer())return toast('Alleen management wijzigt de planning.');
 const owner=AUTH.id,st=qsPlanState();
 if(st.state!=='ready'){if(st.state==='loading'||st.busy)return toast('Planning wordt geladen. Probeer opnieuw.');await qsPlanLoad(true)}
 if(AUTH.id!==owner||!isBeheer())return;
 if(qsPlanState().state!=='ready')return toast('Conceptplanning niet beschikbaar. Controleer de verbinding.');
 const v=qsPlanItem(id);if(!v||proj(v.pid)?.status!=='open'||!ilPlanCanMove(v))return toast('Opdracht niet beschikbaar voor teamwijziging.');
 V.ilPlanTarget=null;toewijzen(id,null,true);
}
function ilWorkSheet(id){
 const v=RAW.items.find(x=>x.id===id),p=v&&proj(v.pid);if(!p||(!isStaff()&&!ilAssignedTo(v,AUTH.id)))return toast('Opdracht niet beschikbaar');
 const staff=isStaff();if(!staff)return ilExecSheet(v,p);const open=p.status==='open',m=qsMinutes(v),images=[...new Set([v.foto,v.foto2,...(v.ilPhotos||[])].filter(Boolean))],after=(p.fotos||[]).filter(f=>f.bron===id),arg=ilArg(id),problem=ilFinishProblem(v,p);
 modal('<div class="il-worksheet"><div class="il-work-heading"><div><div class="mut">'+esc(p.naam)+'</div><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div><div class="card"><b>Opdrachtgegevens</b>'+ilWorkPairs([['Opdrachttype',ilGeneralOrder(v)?v.taak:null],['Subcategorie',ilGeneralOrder(v)?ilOrderActionLabel(v)||'Niet ingesteld':null],['Te transporteren machine',ilMachineTransport(v)?v.ilTransportMachineLabel||v.ilTransportMachineId||'Niet ingesteld':null],[ilTransportOrder(v)?'Afleveradres':'Locatie',v.adres||p.adres||'Niet ingesteld'],['Geschatte duur',v.uren!=null?v.uren+' u':'Niet ingesteld'],['Werfleider',p.qsLeader||ownerName(p)||'Niet ingesteld'],['Breedzagen',v.taak==='Voegvullen'?(v.zagen&&v.zaagType==='breed'?'Ja':v.zagen?'Normaal zagen (historisch)':'Nee'):null],['Gewenste datum',v.qsDesiredDate?fmtDay(v.qsDesiredDate):null]])+ilOrderDetails(v)+(v.nota?'<h4>Instructies</h4><p class="il-work-note">'+esc(v.nota)+'</p>':'')+planLink(v)+pdButton(p.id)+(ilTransportOrder(v)&&v.ilPickup?'<a class="btn sec sm" href="'+esc(mapsPin({adres:v.ilPickup,lat:v.ilPickupLat,lng:v.ilPickupLng}))+'" target="_blank" rel="noopener">Naar ophaaladres</a> ':'')+(mapsPin(v)?'<a class="btn sec sm" href="'+esc(mapsPin(v))+'" target="_blank" rel="noopener">'+(ilTransportOrder(v)?'Naar afleveradres':'Navigeren')+'</a>':'')+'</div>'+ilWorkTeamSection(v,p)+'<div class="card"><b>Uitvoering</b>'+ilWorkPairs([[ilCrewIds(v).length?'Hoofduitvoerder':'Uitvoerder',v.genomenNaam||'Niet toegewezen'],['Gepland',v.gepland?fmtDay(v.gepland):'Te plannen'],['Gepland startuur',v.uur||null],['Geplande duur',v.gepland?fmtDuur(ilPlanDuration(v)):null],['Gestart',v.startOp?fmt(v.startOp):null],['Voltooid',v.klaarOp?fmt(v.klaarOp):null],['Werkelijke duur',m==null?(v.zUren!=null?v.zUren+' u':'Niet geregistreerd'):fmtDuur(m)],['Werkelijke hoeveelheid',v.qsActualQty==null?null:v.qsActualQty+' '+(v.qsQtyUnit||'')],['Afgewerkt door',v.klaarNaam||null],['Handmatig afgewerkt',v.ilManualReason||null],['Goedgekeurd door',v.qsReviewOp?(v.qsReviewNaam||'Werfleiding')+' · '+fmt(v.qsReviewOp):null],['Afkeuring / opvolging',v.qsHoldReason||v.ilFollowNote||null]])+(v.klaarNota?'<h4>Opmerking uitvoerder</h4><p class="il-work-note">'+esc(v.klaarNota)+'</p>':'')+(ilOrderCanWork(v)?ilOrderExecution(v,p):(v.taak==='Boren'?boorBody(p,v,!ilCoreAllowed(v)):''))+ilCrewControls(v)+(!staff&&open&&!v.gedaan&&isMijnGen(v)?opsControls(v):'')+'</div><div class="card"><b>Foto’s</b><div class="il-work-photos">'+images.map(ilWorkPhoto).join('')+after.map(f=>ilWorkPhoto(f.foto)).join('')+'</div>'+(!images.some(u=>ilWorkPhoto(u))&&!after.length?'<p class="mut">Geen foto’s geregistreerd.</p>':'')+(open&&(!staff||isMijnGen(v))?'<div class="acts"><button class="btn sec sm" onclick="addSig('+ilArg(p.id)+',false,true,'+arg+')">Foto afwerking</button><button class="btn sec sm" onclick="notAdd('+arg+')">Notitie</button></div>':'')+'</div>'+
 (staff&&open?'<div class="card il-work-actions"><b>Opvolging</b>'+'<button class="btn sec big" onclick="ilOrderDuplicate('+arg+')">Opdracht dupliceren</button><button class="btn sec sm" onclick="notAdd('+arg+')">Opmerking toevoegen</button>'+(!v.gedaan?'<button class="btn sec big" onclick="ilWorkForm('+arg+',\'complete\')">Handmatig afwerken</button><button class="btn sec big" onclick="ilWorkForm('+arg+',\'follow\')">Opvolging registreren</button>':'')+(v.gedaan&&!v.qsReviewOp?'<button class="btn ok big" onclick="ilWorkAction('+arg+',\'approve\')">Goedkeuren</button><button class="btn sec big" onclick="ilWorkForm('+arg+',\'reject\')">Afkeuren</button>':'')+(v.gedaan||!v.startOp||v.eindOp?'<button class="btn sec sm" onclick="calcEdit('+arg+')">Gewerkte tijd corrigeren</button>':'')+(!v.gedaan&&!qsOrderHistory(v)?'<details><summary>Opdrachtbeheer</summary><div class="acts"><button class="btn sec sm" onclick="editItem('+arg+')">Aanpassen</button><button class="btn danger sm" onclick="qsDeleteOrder('+arg+')">Verwijderen</button></div></details>':'')+'</div>':'')+
 '<div class="card"><b>Opdrachthistoriek</b><div id="ilworkhistory" class="mut">Historiek laden…</div></div><button class="btn sec big" onclick="closeModal()">Sluiten</button></div>','nobg');
 ilWorkHistory(id);
}
async function ilWorkHistory(id){
 const el=$('#ilworkhistory'),owner=AUTH.id;if(!el)return;
 try{const {data,error}=await SB.rpc('il_work_history',{p_id:id});if(error)throw error;if($('#ilworkhistory')!==el||AUTH.id!==owner)return;
 el.innerHTML=(data||[]).map(e=>'<div class="il-work-event"><b>'+esc(e.label)+'</b><span>'+esc(e.actor_name||'Systeem')+' · '+esc(fmt(new Date(e.created_at).getTime()))+'</span>'+(e.note?'<span>'+esc(e.note)+'</span>':'')+'</div>').join('')||'<p class="mut">Geen nieuwe historiek. Bestaande registratie staat bovenaan.</p>';
 }catch(e){if($('#ilworkhistory')===el)el.textContent='Historiek niet beschikbaar. Controleer de migratie en verbinding.'}
}
function ilWorkForm(id,action){
 const v=RAW.items.find(x=>x.id===id);if(!isStaff()||!v||proj(v.pid)?.status!=='open')return;
 const complete=action==='complete',follow=action==='follow';
 const options=complete?[['forgot','Vergeten af te melden'],['checked','Ter plaatse gecontroleerd'],['phone','Telefonisch bevestigd'],['other','Andere reden']]:[['ongoing','Nog bezig'],['partial','Onvoldoende tijd / gedeeltelijk uitgevoerd'],['blocked','Technisch probleem / werf niet toegankelijk'],['deferred','Niet uitgevoerd / herplanning nodig']];
 modal('<h3>'+ (complete?'Handmatig afwerken':follow?'Opvolging registreren':'Opdracht afkeuren')+'</h3><div class="mut">'+esc(ilOrderTitle(v))+'</div>'+((complete||follow)?'<label>Reden *</label><div class="il-text-options">'+options.map(([k,l])=>'<label class="row"><input type="radio" name="ilworkreason" value="'+k+'" '+(k===options[0][0]?'checked':'')+'> '+l+'</label>').join('')+'</div>':'')+'<label>Toelichting '+(complete?'(optioneel, verplicht bij andere reden)':'*')+'</label><textarea id="ilworknote" maxlength="1000"></textarea>'+(complete?'<label>Werkelijk gewerkte minuten (optioneel)</label><input id="ilworkminutes" type="number" min="0" max="10080" step="1" placeholder="Leeg = geregistreerde tijd behouden">'+(v.startOp&&!v.eindOp?'<p class="mut">De timer loopt nog. Geef de werkelijke minuten op; de timer wordt afgesloten.</p>':'')+(ilCrewActive(v).length?'<p class="mut">Stop eerst de actieve timers van de mede-uitvoerders via de werkfiche.</p>':'')+(v.taak==='Voegvullen'&&v.zagen&&!v.gezaagd?'<label class="row"><input type="checkbox" id="ilworksaw"> Ik bevestig dat ook het zaagwerk klaar is</label>':''):'')+'<button class="btn big" id="ilworksubmit">Bevestigen</button><button class="btn sec big" onclick="opsWorkDetail('+ilArg(id)+')">Terug naar werkfiche</button>','nobg');
 const btn=$('#ilworksubmit');btn.onclick=()=>ilWorkAction(id,action,{reason:document.querySelector('[name="ilworkreason"]:checked')?.value||'',note:$('#ilworknote').value.trim(),minutes:$('#ilworkminutes')?.value??'',saw:!!$('#ilworksaw')?.checked},btn);
}
async function ilWorkAction(id,action,form={},btn=null){
 const v=RAW.items.find(x=>x.id===id);if(!isStaff()||!v||IL_WORK_BUSY.has(id)||proj(v.pid)?.status!=='open')return;
 if(action==='approve'&&(!v.gedaan||v.qsReviewOp||!await ask('Bevestig dat je het uitgevoerde werk gecontroleerd hebt.','Goedkeuren')))return;
 if(action==='complete'&&v.startOp&&!v.eindOp&&form.minutes==='')return toast('Geef de werkelijk gewerkte minuten op.');
 if((action==='reject'||action==='follow'||form.reason==='other')&&!form.note)return toast('Geef een toelichting.');
 const minutes=form.minutes==null||form.minutes===''?null:Number(form.minutes);if(minutes!==null&&(!Number.isInteger(minutes)||minutes<0||minutes>10080))return toast('Ongeldige werkduur.');
 IL_WORK_BUSY.add(id);if(btn)btn.disabled=true;const owner=AUTH.id;
 try{const {data,error}=await SB.rpc('il_work_action',{p_id:id,p_action:action,p_expected:planExpected(v),p_reason:form.reason||'',p_note:form.note||'',p_minutes:minutes,p_saw:!!form.saw});if(error||!data)throw error||Error('Niet bevestigd');if(AUTH.id!==owner)return;
 RAW.items=RAW.items.map(x=>x.id===id?{...data,id}:x);rebuild();closeModal();softRender();toast(action==='approve'?'Opdracht goedgekeurd':action==='complete'?'Opdracht handmatig afgewerkt':action==='reject'?'Afgekeurd · herplanning vereist':'Opvolging geregistreerd');ilNoticeLoad(true);
 }catch(e){toast('Niet uitgevoerd: '+String(e?.message||'Controleer verbinding').slice(0,180))}
 finally{IL_WORK_BUSY.delete(id);if(btn)btn.disabled=false}
}
let IL_NOTICE={owner:null,rows:[],state:'idle',last:0};
function ilNoticeState(){
 const owner=AUTH.state==='ok'?AUTH.id:null;
 if(IL_NOTICE.owner!==owner)IL_NOTICE={owner,rows:[],state:'idle',last:0};
 return IL_NOTICE;
}
function ilNoticeCount(){
 const st=ilNoticeState();
 if(st.owner&&st.state==='idle'){st.state='queued';setTimeout(()=>{if(ilNoticeState()===st){st.state='idle';ilNoticeLoad(true)}},0)}
 return st.rows.filter(r=>!r.read_at).length;
}
async function ilNoticeLoad(force=false){
 if(!AUTH.id||AUTH.state!=='ok'||!SB)return;const st=ilNoticeState();if(st.busy||st.state==='loading'||!force&&Date.now()-st.last<30000)return;const rev=st.rev||0;st.state='loading';st.last=Date.now();
 try{const {data,error}=await SB.rpc('il_notice_read');if(error||!Array.isArray(data))throw error||Error('Onvolledige meldingen');if(ilNoticeState()!==st||(st.rev||0)!==rev)return;
  const old=new Set(st.rows.map(r=>String(r.id)));if(st.loaded){const fresh=data.filter(r=>!r.read_at&&!old.has(String(r.id)));if(fresh.length)ilNoticeNotify(fresh)}
  st.rows=data;st.loaded=true;st.state='ready';
 }catch(e){if(ilNoticeState()===st&&(st.rev||0)===rev)st.state='error'}finally{if(ilNoticeState()===st&&(st.rev||0)===rev)softRender()}
}
function ilNoticeNotify(rows){
 const daily=rows.filter(r=>r.kind==='daily'),other=rows.filter(r=>r.kind!=='daily');
 daily.forEach(r=>notify(r.title,r.body));
 if(other.length===1)notify(other[0].title,other[0].body);else if(other.length>1)notify(other.length+' nieuwe meldingen',other.slice(0,3).map(r=>r.title+' · '+r.body).join('\n')+(other.length>3?'\nBekijk de overige meldingen in je inbox.':''));
}
function ilDailyStatus(v){
 if(v.gedaan)return v.qsReviewOp?'Goedgekeurd':'Goedkeuring ontbreekt';
 if(v.qsHold==='blocked')return 'Geblokkeerd';
 if(v.qsHold==='partial')return 'Gedeeltelijk uitgevoerd';
 if(v.qsHold==='deferred'||v.qsReplanRequested)return 'Herplanning vereist';
 if(v.startOp&&!v.eindOp)return 'Nog in uitvoering';
 return 'Niet afgemeld';
}
function ilNoticeOrderCard(v,daily){
 const p=proj(v.pid),arg=ilArg(v.id),management=isBeheer()&&p?.status==='open',running=v.startOp&&!v.eindOp;
 return '<div class="card"><b>'+esc(p?.naam||'Project')+' · '+esc(ilOrderTitle(v))+'</b><div class="mut">'+esc([v.gepland?fmtDay(v.gepland):null,v.uur,v.genomenNaam].filter(Boolean).join(' · '))+'</div>'+(daily?'<div class="mut">Actuele status: '+esc(ilDailyStatus(v))+'</div>':'')+'<button class="btn sec sm" onclick="opsWorkDetail('+arg+')">Werkfiche openen</button>'+(management?'<div class="acts">'+(ilPlanCanMove(v)?'<button class="btn sec sm" onclick="toewijzen('+arg+')">Planning / uitvoerder wijzigen</button>':'')+(!running?'<button class="btn sec sm" onclick="calcEdit('+arg+')">Gewerkte tijd corrigeren</button>':'')+(!v.gedaan?'<button class="btn sec sm" onclick="ilWorkForm('+arg+',\'complete\')">Handmatig afwerken</button>':!v.qsReviewOp?'<button class="btn ok sm" onclick="ilWorkAction('+arg+',\'approve\')">Goedkeuren</button>':'')+'</div>':'')+'</div>';
}
function ilInboxFilter(rows,mode){return rows.filter(r=>mode!=='unread'||!r.read_at)}
function ilInboxKind(kind){return ({planning_day:'Dagplanning',planning_week:'Weekplanning',agenda:'Agenda',changed:'Planning / opdracht',completed:'Afgewerkt',work_status:'Opdrachtstatus',daily:'Werfopvolging',replan:'Herplanning',project:'Project',new_order:'Nieuwe opdracht',signup:'Inschrijving'})[kind]||'Melding'}
function ilNoticeOpen(){go('inbox')}
function vInbox(){
 const st=ilNoticeState(),mode=V.ilInboxFilter==='unread'?'unread':'all',rows=ilInboxFilter(st.rows,mode),count=st.rows.filter(r=>!r.read_at).length;
 const head='<div class="il-inbox-head"><div><h2>Jouw inbox</h2><p class="mut">Persoonlijke meldingen en planningswijzigingen</p></div><button class="btn sec sm" onclick="ilNoticeLoad(true)">Vernieuwen</button></div><div class="il-inbox-tabs"><button type="button" class="chip '+(mode==='all'?'on':'')+'" onclick="V.ilInboxFilter=\'all\';render()">Alle meldingen</button><button type="button" class="chip '+(mode==='unread'?'on':'')+'" onclick="V.ilInboxFilter=\'unread\';render()">Ongelezen'+(count?' ('+count+')':'')+'</button></div>';
 const disabled=st.busy||!st.loaded||!navigator.onLine?' disabled':'';
 const actions='<div class="il-inbox-actions"><button type="button" class="btn sec sm" onclick="ilNoticeBulk(\'read\')"'+(count?disabled:' disabled')+'>Alles als gelezen</button><button type="button" class="btn sec sm il-inbox-delete" onclick="ilNoticeBulk(\'clear\')"'+(st.rows.length?disabled:' disabled')+'>Inbox leegmaken</button></div>';
 const note=st.state==='error'?'<p class="mut">Meldingen niet beschikbaar. Vernieuw of controleer de SQL-migraties.</p>':!st.loaded?'<p class="mut">Inbox laden…</p>':!navigator.onLine?'<p class="mut">Offline · mogelijk verouderde meldingen.</p>':'';
 return '<div class="il-inbox">'+head+actions+note+(rows.length?'<section class="card il-inbox-list">'+rows.map(r=>{
  const id=ilArg(String(r.id)),kind=ilInboxKind(r.kind),canOpen=r.order_id||r.project_id||(Array.isArray(r.order_ids)&&r.order_ids.length)||['planning_day','planning_week','agenda'].includes(r.kind);
  return '<article class="il-inbox-entry '+(!r.read_at?'unread':'')+'" data-notice-id="'+esc(String(r.id))+'"><button type="button" class="il-inbox-swipe-action" aria-label="Melding verwijderen" tabindex="-1" onclick="ilNoticeDelete('+id+')"'+disabled+'><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M9 7V4h6v3m3 0-1 13H7L6 7m4 4v5m4-5v5"/></svg><span>Verwijder</span></button><div class="il-inbox-surface"><button type="button" class="il-inbox-open" onclick="ilInboxOpen('+id+')"><span class="il-inbox-dot"></span><span class="il-inbox-copy"><span class="il-inbox-meta">'+esc(kind)+' · '+esc(fmt(new Date(r.created_at).getTime()))+'</span><b>'+esc(r.title)+'</b><span>'+esc(r.body)+'</span></span><span class="mut">'+(canOpen?'›':'')+'</span></button>'+(!r.read_at?'<button type="button" class="btn sec sm il-inbox-seen" onclick="ilNoticeSeen('+id+')">Gelezen</button>':'')+'<button type="button" class="il-inbox-row-delete" title="Melding verwijderen" aria-label="Melding verwijderen" onclick="ilNoticeDelete('+id+')"'+disabled+'><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M9 7V4h6v3m3 0-1 13H7L6 7m4 4v5m4-5v5"/></svg></button></div></article>';
 }).join('')+'</section>':st.loaded?'<div class="card mut">'+(mode==='unread'?'Geen ongelezen meldingen.':'Geen meldingen.')+'</div>':'')+(isBeheer()?insCard0():'')+'</div>';
}
async function ilNoticeSeen(id,rerender=true){
 const st=ilNoticeState();if(st.busy)return false;try{const {data,error}=await SB.rpc('il_notice_seen',{p_id:String(id)});if(error||data!==true)throw error||Error('Niet bevestigd');if(ilNoticeState()!==st)return false;const r=st.rows.find(x=>String(x.id)===String(id));if(r)r.read_at=new Date().toISOString();if(rerender)softRender();return true}catch(e){toast('Melding niet bijgewerkt');return false}
}

async function ilNoticeMutation(rpc,args,apply,message,action){
 const st=ilNoticeState();if(!st.owner||!st.loaded||st.busy||!navigator.onLine)return false;
 st.busy=true;st.rev=(st.rev||0)+1;st.state='ready';softRender();
 try{
  const {data,error}=await SB.rpc(rpc,args);
  if(error||(typeof data!=='number'&&data!==true))throw error||Error('Niet bevestigd');
  if(ilNoticeState()!==st)return false;
  apply(st);toast(message,action);return true;
 }catch(e){if(ilNoticeState()===st)toast('Inbox niet bijgewerkt. Controleer je verbinding of de inboxmigratie.');return false}
 finally{if(ilNoticeState()===st){st.busy=false;softRender();ilNoticeLoad(true)}}
}
async function ilNoticeBulk(mode){
 const st=ilNoticeState();if(st.busy||!st.loaded)return;
 if(mode==='clear'&&!await ask('Alle persoonlijke meldingen verwijderen? Projecten en opdrachten blijven behouden.','Inbox leegmaken'))return;
 if(ilNoticeState()!==st)return;
 if(mode==='read')return ilNoticeMutation('il_notice_seen_all',{},x=>{const now=new Date().toISOString();x.rows.forEach(r=>{if(!r.read_at)r.read_at=now})},'Alle meldingen als gelezen gemarkeerd');
 if(mode==='clear')return ilNoticeMutation('il_notice_clear',{},x=>{x.rows=[]},'Inbox leeggemaakt');
}
function ilNoticeDelete(id){
 const st=ilNoticeState(),row=st.rows.find(r=>String(r.id)===String(id));if(!row)return;
 const owner=st.owner;
 return ilNoticeMutation('il_notice_dismiss',{p_id:String(id)},x=>{x.rows=x.rows.filter(r=>String(r.id)!==String(id))},'Melding verwijderd',{t:'Ongedaan maken',f:()=>{
  if(ilNoticeState().owner!==owner)return;
  ilNoticeMutation('il_notice_restore',{p_id:String(id)},x=>{if(!x.rows.some(r=>String(r.id)===String(id)))x.rows.push(row);x.rows.sort((a,b)=>String(b.id).length-String(a.id).length||String(b.id).localeCompare(String(a.id)))},'Melding teruggezet');
 }});
}
let ilInboxSwipe=null,ilInboxSuppress=null;
const IL_INBOX_REVEAL=88;
function ilInboxSetReveal(row,open){
 const surface=row.querySelector('.il-inbox-surface'),action=row.querySelector('.il-inbox-swipe-action');
 row.classList.toggle('il-inbox-revealed',open);
 if(surface)surface.style.transform=open?'translateX(-'+IL_INBOX_REVEAL+'px)':'';
 if(action)action.tabIndex=open?0:-1;
}
function ilInboxCloseRevealed(except){
 document.querySelectorAll('.il-inbox-revealed').forEach(row=>{if(row!==except)ilInboxSetReveal(row,false)});
}
if(typeof document!=='undefined'){
 document.addEventListener('pointerdown',e=>{
  const row=e.target.closest?.('.il-inbox-entry');
  ilInboxCloseRevealed(row);
  if(!row||e.pointerType==='mouse'||!e.isPrimary||e.target.closest('.il-inbox-row-delete,.il-inbox-swipe-action,.il-inbox-seen')||ilNoticeState().busy||!navigator.onLine)return;
  const surface=row.querySelector('.il-inbox-surface');
  if(!surface)return;
  const start=row.classList.contains('il-inbox-revealed')?-IL_INBOX_REVEAL:0;
  ilInboxSwipe={row,surface,id:row.dataset.noticeId,pointer:e.pointerId,x:e.clientX,y:e.clientY,start,dx:0};
 });
 document.addEventListener('pointermove',e=>{
  const g=ilInboxSwipe;if(!g||g.pointer!==e.pointerId)return;
  const dx=e.clientX-g.x,dy=e.clientY-g.y;
  if(!g.active&&Math.abs(dy)>12&&Math.abs(dy)>Math.abs(dx)){ilInboxSwipe=null;return}
  if(!g.active&&(dx<-12||g.start<0&&dx>12)&&Math.abs(dx)>Math.abs(dy)){
   g.active=true;try{g.row.setPointerCapture(e.pointerId)}catch(_){}
  }
  if(g.active){
   g.dx=dx;g.row.classList.add('il-inbox-swiping');
   g.surface.style.transform='translateX('+Math.max(-IL_INBOX_REVEAL*2,Math.min(0,g.start+dx))+'px)';
   if(e.cancelable)e.preventDefault();
  }
 },{passive:false});
 const finish=(e,cancelled)=>{
  const g=ilInboxSwipe;if(!g||g.pointer!==e.pointerId)return;
  ilInboxSwipe=null;g.row.classList.remove('il-inbox-swiping');
  if(!g.active)return;
  ilInboxSuppress={id:g.id,until:Date.now()+450};
  const distance=g.start+g.dx;
  if(!cancelled&&g.dx<-140){
   ilInboxSetReveal(g.row,false);ilNoticeDelete(g.id);return;
  }
  ilInboxSetReveal(g.row,cancelled?g.start<0:distance<-42);
 };
 document.addEventListener('pointerup',e=>finish(e,false));
 document.addEventListener('pointercancel',e=>finish(e,true));
 document.addEventListener('click',e=>{
  const row=e.target.closest?.('.il-inbox-entry');
  if(!row)return;
  if(e.target.closest('.il-inbox-swipe-action,.il-inbox-row-delete'))return;
  if(ilInboxSuppress&&row.dataset.noticeId===ilInboxSuppress.id&&Date.now()<ilInboxSuppress.until){e.preventDefault();e.stopImmediatePropagation();ilInboxSuppress=null;return}
  if(row.classList.contains('il-inbox-revealed')){e.preventDefault();e.stopImmediatePropagation();ilInboxSetReveal(row,false)}
 },true);
 document.addEventListener('keydown',e=>{if(e.key==='Escape')ilInboxCloseRevealed()});
}
function ilInboxOrderVisible(v){return v&&v.kind==='vak'&&!!proj(v.pid)&&(isStaff()||ilAssignedTo(v,AUTH.id))}
async function ilInboxOpen(id){
 const st=ilNoticeState(),r=st.rows.find(x=>String(x.id)===String(id));if(!r)return;
 if(!r.read_at)await ilNoticeSeen(id);if(ilNoticeState()!==st)return;
 const ids=new Set(Array.isArray(r.order_ids)?r.order_ids.map(String):[]);
 if(ids.size){
  const list=RAW.items.filter(v=>ids.has(String(v.id))&&ilInboxOrderVisible(v));
  modal('<h3>'+esc(r.title)+'</h3><div class="il-work-note" style="white-space:pre-wrap;overflow-wrap:anywhere">'+esc(r.body)+'</div>'+list.map(v=>ilNoticeOrderCard(v,r.kind==='daily')).join('')+(!list.length?'<p class="mut">Geen gekoppelde opdrachten meer beschikbaar.</p>':'')+(isStaff()&&r.project_id&&proj(r.project_id)?'<button class="btn sec big" onclick="closeModal();openProject('+ilArg(r.project_id)+')">Project openen</button>':'')+(['planning_day','planning_week','agenda'].includes(r.kind)?'<button class="btn sec big" onclick="closeModal();go(isUitv()?\'home\':\'planning\')">Naar planning</button>':'')+'<button class="btn sec big" onclick="closeModal()">Terug naar inbox</button>');return;
 }
 const v=RAW.items.find(x=>String(x.id)===String(r.order_id));
 if(ilInboxOrderVisible(v))return opsWorkDetail(v.id);
 if(isStaff()&&r.project_id&&proj(r.project_id))return openProject(r.project_id);
 if(['planning_day','planning_week','agenda'].includes(r.kind))return go(isUitv()?'home':'planning');
}
setInterval(()=>{if(typeof AUTH!=='undefined'&&AUTH.state==='ok')ilNoticeLoad()},45000);
