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
function ilExecMachine(v){return ilMachineTransport(v)?v.ilTransportMachineLabel||v.ilTransportMachineId||'':v.qsMachine||v.ilMachineId||''}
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
function ilExecResources(v){
 const machine=ilExecMachine(v),equipment=String(v.ilEquipment||'').trim(),materials=ilExecMaterials(v);
 if(!machine&&!equipment&&!materials.length)return '';
 return '<section class="card il-exec-resources"><h4>Machines en benodigd materiaal</h4>'+(machine?'<div class="il-exec-resource"><span class="mut">'+(ilMachineTransport(v)?'Te transporteren machine':'Benodigde machine')+'</span><b>'+esc(machine)+'</b></div>':'')+(equipment?'<div class="il-exec-resource"><span class="mut">Benodigd materieel</span><b class="il-work-note">'+esc(equipment)+'</b></div>':'')+(materials.length?sgSelected(materials):'')+'</section>';
}
function ilExecLinks(v,items){
 return ilSignalEdges(items).filter(e=>e.work.id===v.id||e.signal.id===v.id).map(e=>{const x=e.work.id===v.id?e.signal:e.work;return '<div class="il-exec-link"><b>'+esc(ilOrderTitle(x))+'</b><span class="mut">'+esc(x.gepland?fmtDay(x.gepland):x.qsDesiredDate?'Gewenst: '+fmtDay(x.qsDesiredDate):'Nog niet ingepland')+' · '+esc(x.gedaan?'Afgewerkt':'Nog uit te voeren')+'</span></div>'}).join('');
}
function ilExecWorkRows(v){
 const yn=x=>x==null?null:x?'Ja':'Nee';
 if(v.taak==='Voegvullen')return [['Breedzagen',v.zaagType==='breed'&&v.zagen?'Ja':v.zagen?'Ja (historisch)':'Nee']];
 if(['Zagen','Krimpzagen'].includes(v.taak))return [['Materiaal',v.zaagType==='normaal'?IL_SAW_MATS[v.materiaal]||v.materiaal:null],['Zaagdiepte',v.ilDepth!=null?v.ilDepth+' cm':null],['Geschatte lengte',v.lengte!=null?v.lengte+' m':null],['Gemarkeerd',yn(v.gemarkeerd)]];
 if(v.taak==='Boren')return [['Materialen',v.ilDrillType==='functioneel'?null:(v.ilMaterials||[]).join(', ')],['Doel',v.ilDrillType==='functioneel'?v.ilPurpose:null],['Diameter',v.ilDrillType==='functioneel'&&v.ilDiameter!=null?v.ilDiameter+' mm':null],['Diepte',v.ilDrillType==='functioneel'&&v.ilDepth!=null?v.ilDepth+' cm':null],['Gepland aantal',v.ilPlannedCount],['Gemarkeerd',yn(v.gemarkeerd)]];
 return [];
}
function ilExecTeam(v){
 return '<div class="il-exec-team"><div><b>'+esc(v.genomen===AUTH.id?'Jij':v.genomenNaam||'Niet toegewezen')+'</b><span class="mut">Hoofduitvoerder</span></div>'+Object.entries(ilCrewMap(v)).map(([id,name])=>'<div><b>'+esc(id===AUTH.id?'Jij':name)+'</b><span class="mut">Mede-uitvoerder</span></div>').join('')+'</div>';
}
function ilExecCard(p,v){
 const assigned=ilAssignedTo(v,AUTH.id),machine=ilExecMachine(v),resources=String(v.ilEquipment||'').trim(),pin=mapsPin(v),materials=ilExecMaterials(v);
 return '<article class="card il-exec-preview"><div class="row">'+(v.lat!=null&&!v.gedaan?'<input type="checkbox" class="il-exec-route-select" '+(V.selT?.[v.id]?'checked':'')+' onchange="selTask('+ilArg(v.id)+',this.checked)" aria-label="Selecteer voor route">':'')+'<div class="col"><span class="mut">'+esc(p.naam)+'</span><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div>'+(v.spoed?'<span class="il-project-urgent">Dringend</span>':'')+'<div>'+esc(v.adres||(ilLocation(v)?'GPS-locatie':'Geen locatie ingesteld'))+'</div><div class="mut">'+esc(v.gepland?fmtDay(v.gepland):'Nog niet ingepland')+' · '+esc(v.uren??'—')+' u'+(assigned?' · '+(isMijnGen(v)?'Hoofduitvoerder':'Mede-uitvoerder'):'')+'</div>'+(machine||resources||materials.length?'<div class="il-exec-preview-resources"><b>Materieel</b><div>'+esc([machine,resources,materials.length?materials.length+' soorten signalisatiemateriaal':''].filter(Boolean).join(' · '))+'</div></div>':'')+'<div class="row">'+(pin?'<a class="btn sec sm" href="'+esc(pin)+'" target="_blank" rel="noopener noreferrer">Route</a>':'')+'<button class="btn big col" onclick="opsWorkDetail('+ilArg(v.id)+')">Open opdracht</button></div></article>';
}
function ilExecProgressMarkup(v,can){
 const a=ilArg(v.id),locked=can?'':' disabled';
 if(v.taak==='Signalisatie'){
  const materials=ilExecMaterials(v);if(!materials.length)return '';
  return '<h4>Signalisatie afvinken</h4><div class="mut">'+materials.filter(m=>ilExecSignalDone(v,m)).length+' / '+materials.length+' bevestigd</div><div class="il-exec-checks">'+materials.map(m=>{const item=SG_CATALOG.find(x=>x.id===m.id);return '<label class="il-exec-check"><input type="checkbox" '+(ilExecSignalDone(v,m)?'checked':'')+locked+' onchange="ilExecProgress('+a+',\'signal\','+ilArg(m.id)+',this.checked,this)"><span class="col">'+esc([item?.code,item?.label].filter(Boolean).join(' – ')||m.id)+'</span><b>'+esc(m.qty)+' st.</b></label>'}).join('')+'</div>';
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
 return '<details class="card il-exec-menu"><summary>Opvolging en communicatie</summary><div class="il-exec-menu-body"><button class="btn sec big" onclick="ilExecCall('+ilArg(p.id)+')">Werfleider bellen</button>'+(open?'<button class="btn sec big" onclick="notAdd('+a+')">Opmerking toevoegen</button><button class="btn sec big" onclick="addSig('+ilArg(p.id)+',false,true,'+a+')">Extra foto toevoegen</button>'+(lead?'<button class="btn sec big" onclick="opsStateEdit('+a+')">Probleem melden / status aanpassen</button><button class="btn sec big" onclick="geefTerugUitv('+a+')">Herplanning aanvragen</button>':'<p class="mut">Meld een probleem via een opmerking of bel de werfleider. De hoofduitvoerder beheert de gezamenlijke status en herplanning.</p>'):'')+'<details><summary>Opdrachthistoriek</summary><div id="ilworkhistory" class="mut">Historiek laden…</div></details></div></details>';
}
function ilExecSheet(v,p){
 if(!v||!p||!ilAssignedTo(v,AUTH.id))return toast('Opdracht niet beschikbaar');
 const a=ilArg(v.id),lead=isMijnGen(v),open=p.status==='open'&&!v.gedaan,can=ilOrderCanWork(v),problem=ilFinishProblem(v,p),crewActive=ilCrewActive(v),rows=ilExecWorkRows(v),links=ilExecLinks(v,RAW.items),prepared=[...new Set(v.ilPhotos?.length?v.ilPhotos:[v.foto].filter(Boolean))].map(ilWorkPhoto).filter(Boolean),after=(p.fotos||[]).filter(f=>f.bron===v.id).map(f=>ilWorkPhoto(f.foto)).filter(Boolean);
 const address=ilTransportOrder(v)?ilExecAddress({adres:v.ilPickup,lat:v.ilPickupLat,lng:v.ilPickupLng},'Ophaallocatie')+ilExecAddress(v,'Afleverlocatie'):ilExecAddress(v,'Uitvoeringslocatie');
 const metadata=ilWorkPairs([['Geplande datum',v.gepland?fmtDay(v.gepland):'Nog niet ingepland'],['Geschatte werkduur',v.uren!=null?v.uren+' u':'Niet ingesteld'],['Werfleider',p.qsLeader||ownerName(p)||'Niet ingesteld']]);
 const qty=['Voegvullen','Zagen','Krimpzagen'].includes(v.taak)||v.taak==='Boren'&&v.ilDrillType==='functioneel';
 const execution=(v.taak==='Boren'&&v.ilDrillType!=='functioneel'?boorBody(p,v,!ilCoreAllowed(v)):'')+(qty?'<div class="il-exec-resource"><span class="mut">'+(v.taak==='Boren'?'Uitgevoerde boringen':'Uitgevoerde lopende meters')+'</span><b>'+esc(v.qsActualQty==null?'Nog niet geregistreerd':v.qsActualQty+' '+(v.taak==='Boren'?'st.':'m'))+'</b></div>':'')+(qty&&can?'<button class="btn sec big" onclick="ilActual('+a+')">Uitvoering registreren</button>':'')+(v.taak==='Voegvullen'&&v.zagen?'<div class="il-exec-checks"><label class="il-exec-check"><input type="checkbox" '+(v.gezaagd?'checked':'')+(!can?' disabled':'')+' onchange="ilExecSaw('+a+',this.checked,this)"><span>Zaagwerk voltooid</span></label></div>':'')+ilExecProgressMarkup(v,can);
 const state=(!v.gedaan&&sigWacht(v)?'<div class="il-exec-alert">Wacht op de gekoppelde signalisatie / werkzaamheden.</div>':'')+(opsPaused(v)?'<div class="il-exec-alert">Opdracht onderbroken'+(v.qsHoldReason?': '+esc(v.qsHoldReason):'')+'</div>':'');
 modal('<div class="il-worksheet il-exec-sheet"><header class="il-exec-header"><div class="row"><div class="col"><span class="mut">'+esc(p.naam)+'</span><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div>'+(v.spoed?'<span class="il-project-urgent">Dringend</span>':'')+'</header><section class="card il-exec-info">'+address+metadata+'<h4>Uitvoeringsteam</h4>'+ilExecTeam(v)+'</section>'+state+ilExecResources(v)+(rows.length||links?'<section class="card"><h4>Werkzaamheden</h4>'+ilWorkPairs(rows)+(links?'<h4>Gekoppelde opdrachten</h4>'+links:'')+'</section>':'')+'<section class="card"><h4>Instructies en opmerkingen</h4>'+(v.nota?'<p class="il-work-note">'+esc(v.nota)+'</p>':'<p class="mut">Geen instructies toegevoegd.</p>')+'<div class="acts">'+planLink(v)+pdButton(p.id)+'</div>'+(prepared.length?'<h4>Voorbereidingsfoto’s</h4><div class="il-work-photos">'+prepared.join('')+'</div>':'')+'</section><section class="card il-exec-actions"><h4>Uitvoering</h4>'+execution+(after.length?'<div class="il-work-photos">'+after.join('')+'</div>':'')+(open?'<button class="btn sec big" onclick="addSig('+ilArg(p.id)+',false,true,'+a+')">Foto afwerking toevoegen</button>':'')+(lead&&can?'<div class="il-exec-timer">'+timerHtml(v)+'</div>':'')+(!lead&&open?'<div class="mut">Je registreert je eigen werktijd hieronder. De hoofduitvoerder sluit de opdracht af.</div>':'')+(lead&&can&&crewActive.length?'<div class="il-exec-alert">Nog actief: '+esc(crewActive.map(x=>x.name).join(', '))+'</div>':'')+(lead&&can&&problem?'<div class="mut">'+esc(problem)+'</div>':'')+(lead&&can?'<button class="btn ok big" '+(problem||crewActive.length?'disabled':'')+' onclick="doneVak('+ilArg(p.id)+','+a+')">Opdracht afwerken</button>':'')+(v.gedaan?ilWorkPairs([['Voltooid',v.klaarOp?fmt(v.klaarOp):'Afgewerkt'],['Afgewerkt door',v.klaarNaam],['Opmerking',v.klaarNota]]):'')+'</section>'+ilCrewControls(v)+ilExecCommunication(v,p)+'<button class="btn sec big" onclick="closeModal()">Sluiten</button></div>','nobg');
 ilWorkHistory(v.id);
}
async function ilExecSaw(id,on,el){
 const v=RAW.items.find(x=>x.id===id);if(!ilOrderCanWork(v)||v.taak!=='Voegvullen'||!v.zagen||IL_EXEC_BUSY){if(el)el.checked=!on;return}
 IL_EXEC_BUSY=true;if(el)el.disabled=true;const owner=AUTH.id,patch=on?{gezaagd:true,gezaagdOp:Date.now(),gezaagdDoor:AUTH.id}:{gezaagd:false};
 try{await planWrite(id,planExpected(v),patch);if(AUTH.id!==owner)return;RAW.items=RAW.items.map(x=>x.id===id?{...x,...patch}:x);rebuild();softRender();ilExecSheet(RAW.items.find(x=>x.id===id),proj(v.pid))}
 catch(e){if(el)el.checked=!on;planError(e)}finally{IL_EXEC_BUSY=false;if(el)el.disabled=false}
}

function ilWorkSheet(id){
 const v=RAW.items.find(x=>x.id===id),p=v&&proj(v.pid);if(!p||(!isStaff()&&!ilAssignedTo(v,AUTH.id)))return toast('Opdracht niet beschikbaar');
 const staff=isStaff();if(!staff)return ilExecSheet(v,p);const open=p.status==='open',m=qsMinutes(v),images=[...new Set([v.foto,v.foto2,...(v.ilPhotos||[])].filter(Boolean))],after=(p.fotos||[]).filter(f=>f.bron===id),arg=ilArg(id),problem=ilFinishProblem(v,p);
 modal('<div class="il-worksheet"><div class="il-work-heading"><div><div class="mut">'+esc(p.naam)+'</div><h3>'+esc(ilOrderTitle(v))+'</h3></div><span class="il-project-status">'+esc(ilWorkStatus(v))+'</span></div><div class="card"><b>Opdrachtgegevens</b>'+ilWorkPairs([['Opdrachttype',ilGeneralOrder(v)?v.taak:null],['Subcategorie',ilGeneralOrder(v)?ilOrderActionLabel(v)||'Niet ingesteld':null],['Te transporteren machine',ilMachineTransport(v)?v.ilTransportMachineLabel||v.ilTransportMachineId||'Niet ingesteld':null],[ilTransportOrder(v)?'Afleveradres':'Locatie',v.adres||p.adres||'Niet ingesteld'],['Geschatte duur',v.uren!=null?v.uren+' u':'Niet ingesteld'],['Werfleider',p.qsLeader||ownerName(p)||'Niet ingesteld'],['Breedzagen',v.taak==='Voegvullen'?(v.zagen&&v.zaagType==='breed'?'Ja':v.zagen?'Normaal zagen (historisch)':'Nee'):null],['Gewenste datum',v.qsDesiredDate?fmtDay(v.qsDesiredDate):null]])+ilOrderDetails(v)+(v.nota?'<h4>Instructies</h4><p class="il-work-note">'+esc(v.nota)+'</p>':'')+planLink(v)+pdButton(p.id)+(ilTransportOrder(v)&&v.ilPickup?'<a class="btn sec sm" href="'+esc(mapsPin({adres:v.ilPickup,lat:v.ilPickupLat,lng:v.ilPickupLng}))+'" target="_blank" rel="noopener">Naar ophaaladres</a> ':'')+(mapsPin(v)?'<a class="btn sec sm" href="'+esc(mapsPin(v))+'" target="_blank" rel="noopener">'+(ilTransportOrder(v)?'Naar afleveradres':'Navigeren')+'</a>':'')+'</div><div class="card"><b>Uitvoering</b>'+ilWorkPairs([[ilCrewIds(v).length?'Hoofduitvoerder':'Uitvoerder',v.genomenNaam||'Niet toegewezen'],['Gepland',v.gepland?fmtDay(v.gepland):'Te plannen'],['Gestart',v.startOp?fmt(v.startOp):null],['Voltooid',v.klaarOp?fmt(v.klaarOp):null],['Werkelijke duur',m==null?(v.zUren!=null?v.zUren+' u':'Niet geregistreerd'):fmtDuur(m)],['Werkelijke hoeveelheid',v.qsActualQty==null?null:v.qsActualQty+' '+(v.qsQtyUnit||'')],['Afgewerkt door',v.klaarNaam||null],['Handmatig afgewerkt',v.ilManualReason||null],['Goedgekeurd door',v.qsReviewOp?(v.qsReviewNaam||'Werfleiding')+' · '+fmt(v.qsReviewOp):null],['Afkeuring / opvolging',v.qsHoldReason||v.ilFollowNote||null]])+(v.klaarNota?'<h4>Opmerking uitvoerder</h4><p class="il-work-note">'+esc(v.klaarNota)+'</p>':'')+(ilOrderCanWork(v)?ilOrderExecution(v,p):(v.taak==='Boren'?boorBody(p,v,!ilCoreAllowed(v)):''))+ilCrewControls(v)+(!staff&&open&&!v.gedaan&&isMijnGen(v)?opsControls(v):'')+'</div><div class="card"><b>Foto’s</b><div class="il-work-photos">'+images.map(ilWorkPhoto).join('')+after.map(f=>ilWorkPhoto(f.foto)).join('')+'</div>'+(!images.some(u=>ilWorkPhoto(u))&&!after.length?'<p class="mut">Geen foto’s geregistreerd.</p>':'')+(open&&(!staff||isMijnGen(v))?'<div class="acts"><button class="btn sec sm" onclick="addSig('+ilArg(p.id)+',false,true,'+arg+')">Foto afwerking</button><button class="btn sec sm" onclick="notAdd('+arg+')">Notitie</button></div>':'')+'</div>'+
 (staff&&open?'<div class="card il-work-actions"><b>Opvolging</b>'+(!v.gedaan&&isBeheer()?'<button class="btn sec big" onclick="toewijzen('+arg+')">Uitvoeringsteam / planning</button>':'')+'<button class="btn sec big" onclick="ilOrderDuplicate('+arg+')">Opdracht dupliceren</button>'+(!v.gedaan?'<button class="btn sec big" onclick="ilWorkForm('+arg+',\'complete\')">Handmatig afwerken</button><button class="btn sec big" onclick="ilWorkForm('+arg+',\'follow\')">Opvolging registreren</button>':'')+(v.gedaan&&!v.qsReviewOp?'<button class="btn ok big" onclick="ilWorkAction('+arg+',\'approve\')">Goedkeuren</button><button class="btn sec big" onclick="ilWorkForm('+arg+',\'reject\')">Afkeuren</button>':'')+(v.gedaan||!v.startOp||v.eindOp?'<button class="btn sec sm" onclick="calcEdit('+arg+')">Gewerkte tijd corrigeren</button>':'')+(!v.gedaan&&!qsOrderHistory(v)?'<details><summary>Opdrachtbeheer</summary><div class="acts"><button class="btn sec sm" onclick="editItem('+arg+')">Aanpassen</button><button class="btn danger sm" onclick="qsDeleteOrder('+arg+')">Verwijderen</button></div></details>':'')+'</div>':'')+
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
function ilNoticeState(){if(IL_NOTICE.owner!==AUTH.id)IL_NOTICE={owner:AUTH.id,rows:[],state:'idle',last:0};return IL_NOTICE}
async function ilNoticeLoad(force=false){
 if(!AUTH.id||AUTH.state!=='ok'||!SB)return;const st=ilNoticeState();if(st.state==='loading'||!force&&Date.now()-st.last<30000)return;st.state='loading';st.last=Date.now();
 try{const {data,error}=await SB.rpc('il_notice_read');if(error)throw error;if(ilNoticeState()!==st)return;const old=new Set(st.rows.map(r=>r.id));if(st.loaded){const fresh=(data||[]).filter(r=>!r.read_at&&!old.has(r.id));if(fresh.length)notify(fresh.length===1?fresh[0].title:fresh.length+' nieuwe meldingen',fresh.length===1?fresh[0].body:'Bekijk je meldingen in InfraLink.')}st.rows=data||[];st.loaded=true;st.state='ready'}
 catch(e){st.state='error'}finally{if(ilNoticeState()===st)softRender()}
}
function ilNoticePanel(){
 const st=ilNoticeState();if(st.state==='idle')setTimeout(()=>ilNoticeLoad(),0);
 if(st.state==='error')return '<div class="card mut">Meldingen niet beschikbaar. Controleer migratie 3.3.5. <button class="btn sec sm" onclick="ilNoticeLoad(true)">Vernieuwen</button></div>';
 const n=st.rows.filter(r=>!r.read_at).length;
 return '<div class="card il-notice-summary"><div class="col"><b>Meldingen'+(n?' · '+n+' nieuw':'')+'</b><div class="mut">Werfopvolging en wijzigingen</div></div><button class="btn sec sm" onclick="ilNoticeOpen()">Bekijken</button></div>';
}
function ilNoticeOpen(){
 const st=ilNoticeState();modal('<h3>Meldingen</h3>'+(st.rows.length?st.rows.map(r=>'<div class="card"><b>'+esc(r.title)+'</b><p class="il-work-note">'+esc(r.body)+'</p><div class="mut">'+esc(fmt(new Date(r.created_at).getTime()))+(r.read_at?' · gelezen':' · nieuw')+'</div><div class="acts">'+(r.order_id&&RAW.items.some(v=>v.id===r.order_id)?'<button class="btn sec sm" onclick="ilNoticeGo('+ilArg(r.id)+','+ilArg(r.order_id)+')">Werkfiche</button>':'')+(r.kind==='daily'&&isStaff()?'<button class="btn sec sm" onclick="ilNoticeDaily('+ilArg(r.id)+')">Opdrachten opvolgen</button>':'')+(!r.read_at?'<button class="btn sec sm" onclick="ilNoticeSeen('+ilArg(r.id)+')">Gelezen</button>':'')+'</div></div>').join(''):'<p class="mut">Geen meldingen.</p>')+'<button class="btn sec big" onclick="closeModal()">Sluiten</button>','nobg');
}
async function ilNoticeSeen(id,rerender=true){try{const {error}=await SB.rpc('il_notice_seen',{p_id:String(id)});if(error)throw error;const r=ilNoticeState().rows.find(x=>String(x.id)===String(id));if(r)r.read_at=new Date().toISOString();if(rerender)ilNoticeOpen();softRender()}catch(e){toast('Melding niet bijgewerkt')}}
async function ilNoticeGo(id,order){await ilNoticeSeen(id,false);opsWorkDetail(order)}
async function ilNoticeDaily(id){const r=ilNoticeState().rows.find(x=>String(x.id)===String(id));if(!r)return;await ilNoticeSeen(id,false);const ids=new Set(r.order_ids||[]),L=allTasks().filter(({p,v})=>ids.has(v.id)&&!v.gedaan&&p.status==='open');modal('<h3>Dagelijkse werfopvolging</h3><div class="mut">'+L.length+' nog openstaande opdrachten uit deze melding</div>'+L.map(({p,v})=>'<div class="card"><b>'+esc(p.naam)+' · '+esc(ilOrderTitle(v))+'</b><p class="mut">'+esc(v.genomenNaam||'Niet toegewezen')+' · '+esc(ilWorkStatus(v))+' · '+esc(v.gepland||'')+'</p><button class="btn sec sm" onclick="opsWorkDetail('+ilArg(v.id)+')">Werkfiche openen</button></div>').join('')+(!L.length?'<p class="mut">Alle opdrachten uit deze melding zijn afgehandeld of niet meer actief.</p>':'')+'<button class="btn sec big" onclick="ilNoticeOpen()">Terug naar meldingen</button>','nobg')}
setInterval(()=>{if(typeof AUTH!=='undefined'&&AUTH.state==='ok')ilNoticeLoad()},45000);
