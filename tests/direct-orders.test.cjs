const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');const path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
const js=fs.readFileSync(path.join(__dirname,'../js/il-orders.js'),'utf8');
const cut=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)));
const m=new Function(js+'\n'+cut('function qsOrderPartition(','let QS_ORDER_BUSY')+';return {ilOrderValid,ilOrderData,ilCoreValid,ilFinishProblem,qsOrderPartition,qsOrderDeleteProblem,qsOrderChildren,ilLayers,ilHoursValid,ilSignalRows};')();
const core={pid:'p',qsDesiredDate:'2026-12-15',taak:'Boren',uren:2,adres:'Teststraat',gemarkeerd:true,ilDrillType:'kern',ilMaterials:['Greppel','Asfalt'],photos:[],ilSignalMaterials:[]};
test('Direct core orders: one row, duration, multiple materials, no dimensions or scheduling fields',()=>{
 assert.equal(m.ilOrderValid(core),'');assert.ok(m.ilOrderValid({...core,ilMaterials:[]}));assert.ok(m.ilOrderValid({...core,uren:''}));
 const row=m.ilOrderData({...core,ilDiameter:10,ilDepth:5},1,'u','Naam','x');
 assert.equal(row.ilDiameter,null);assert.equal(row.ilDepth,null);assert.deepEqual(row.ilMaterials,['Greppel','Asfalt']);assert.equal(row.qsPrepared,true);assert.equal(row.gepland,undefined);assert.equal(row.genomen,undefined);
});
test('Functional drilling: purpose required; no materials',()=>{
 assert.equal(m.ilOrderValid({...core,ilDrillType:'functioneel',ilPurpose:'Deuvels'}),'');assert.ok(m.ilOrderValid({...core,ilDrillType:'functioneel',ilPurpose:''}));
 const row=m.ilOrderData({...core,ilDrillType:'functioneel',ilPurpose:'Splijten'},1,'u','Naam','x');assert.deepEqual(row.ilMaterials,[]);assert.ok(m.ilFinishProblem(row,{}));assert.equal(m.ilFinishProblem({...row,qsActualQty:4},{}),'');
});
test('Core registration: valid GPS, different photographs and correct material',()=>{
 const row=m.ilOrderData(core,1,'u','Naam','x'),c={material:'Greppel',lat:50,lng:4,foto:'a',foto2:'b',thickness:{'Rijke beton':4,'Schraalbeton':6}};
 assert.equal(m.ilCoreValid(c,row),true);assert.equal(m.ilCoreValid({...c,foto2:'a'},row),false);assert.equal(m.ilCoreValid({...c,lat:null},row),false);assert.equal(m.ilCoreValid({...c,material:'Zandcement'},row),false);assert.ok(m.ilFinishProblem(row,{cores:[]}));assert.equal(m.ilFinishProblem({...row,id:'a'},{cores:[{bron:'a',foto:'a',foto2:'b'}]}),'');
});
test('Archive: old grouped data excluded, new orders and core children handled normally',()=>{
 const old={id:'z',qsZones:[{}]},child={id:'c',bron:'z'},plain={id:'a',kind:'vak',taak:'Zagen'},photo={id:'f',bron:'a'};
 const part=m.qsOrderPartition([old,child,plain,photo]);assert.deepEqual(part.active.map(x=>x.id),['a','f']);assert.deepEqual(part.retired.map(x=>x.id),['z','c']);
 assert.deepEqual(m.qsOrderChildren(plain,[plain,photo]).map(x=>x.id),['f']);assert.equal(m.qsOrderDeleteProblem(plain,[plain]),'');assert.ok(m.qsOrderDeleteProblem(plain,[plain,{id:'s',ilSignalFor:'a'}]));assert.ok(m.qsOrderDeleteProblem({...plain,startOp:10},[plain]));
});
test('Flat creation form and integration compile',()=>{
 assert.ok(html.includes('js/il-orders.js'));assert.ok(html.includes('Nieuwe opdracht'));assert.ok(!html.includes('function vgOpenDraft'));assert.ok(!html.includes('function vgWork'));
 assert.ok(js.includes('Opslaan en volgende opdracht'));assert.ok(js.includes('De opdracht komt automatisch bij management onder In te plannen.'));
 new Function(js+'\n'+html.match(/<script>([\s\S]*?)<\/script>/)[1]);
});

test('Existing separate core rows and transport address format preserved',()=>{const r=m.ilOrderData({pid:'p',taak:'Transport',actie:'ophalen',uren:2,adres:'Werf',nota:'Ophalen',ilPickup:'Depot 1',photos:[]},1,'u','Naam','x');assert.equal(r.ilPickup,'Depot 1');assert.equal(r.ilCores,undefined);assert.equal(m.ilFinishProblem({taak:'Voegvullen',ilOrderVersion:1,zagen:true},{}),'Bevestig eerst dat het zaagwerk voltooid is.');});

test('Hours and saw variants',()=>{for(const n of [1,2,3,4,5,6,7,8])assert.ok(m.ilHoursValid(n));for(const n of [0,9,1.5,'',null])assert.equal(m.ilHoursValid(n),false);for(const zaagType of ['breed','krimp']){const d={...core,taak:'Zagen',zaagType,materiaal:'',ilDepth:'invalid'};assert.equal(m.ilOrderValid(d),'');const r=m.ilOrderData(d,1,'u','Naam','x');assert.equal(r.materiaal,null);assert.equal(r.ilDepth,null)}assert.ok(m.ilOrderValid({...core,taak:'Zagen',zaagType:'normaal',materiaal:''}))});
test('Separate placement and removal, dependency and direct RPC',()=>{const d={...core,ilPlaceId:'s1',ilRemoveId:'s2',signalDraft:{plaatsen:{id:'s1',actie:'plaatsen',uren:2,qsDesiredDate:'2026-12-14',otherAddress:'',nota:'',materials:[]},weghalen:{id:'s2',actie:'weghalen',uren:1,qsDesiredDate:'2026-12-16',otherAddress:'Andere straat',nota:'',materials:[]}}};const main={id:'a',...m.ilOrderData(d,1,'u','Naam','x')},rows=m.ilSignalRows(d,1,'u','Naam','x');assert.equal(rows.length,2);assert.equal(rows[1].data.adres,'Andere straat');assert.equal(rows[0].data.gepland,undefined);assert.equal(main.ilRemoveId,'s2');const block=new Function("const SIGT=['Boren','Zagen'];"+cut('function ilSignalBlocked(','const sigWacht=')+';return ilSignalBlocked')();const place={id:'s1',...rows[0].data},remove={id:'s2',...rows[1].data};assert.equal(block(main,[main,place,remove]),true);assert.equal(block(main,[main,{...place,gedaan:true},remove]),false);assert.equal(block(remove,[main,place,remove]),true);assert.equal(block(remove,[{...main,gedaan:true},place,remove]),false);assert.ok(m.qsOrderDeleteProblem(remove,[main,place,remove]));assert.ok(js.includes("SB.rpc('il_create_linked_order'"));assert.ok(js.includes('id="il-direct-person"'));});

test('Voegvullen requires only breedzagen ja/nee and ignores obsolete preparation fields',()=>{
 const d={pid:'p',qsDesiredDate:'2026-12-15',taak:'Voegvullen',uren:3,adres:'Werf',photos:[],lengte:'invalid',voeg:'unused'};
 assert.ok(m.ilOrderValid({...d,zaagType:''}));assert.ok(m.ilOrderValid({...d,zaagType:'normaal'}));
 for(const [zaagType,zagen] of [['breed',true],['nee',false]]){assert.equal(m.ilOrderValid({...d,zaagType}),'');const r=m.ilOrderData({...d,zaagType},1,'u','Naam','x');assert.equal(r.zagen,zagen);assert.equal(r.zaagType,zagen?'breed':null);assert.equal(r.lengte,null);assert.equal(r.voeg,null);}
});
test('Address candidates are actual geocoded results, without invented house numbers',()=>{
 const parse=new Function(cut('function ilAddressResults(','async function addrSearch(')+';return ilAddressResults')();
 const a={lat:'50.9',lon:'3.8',address:{road:'Dorpsstraat',house_number:'12',postcode:'9860',village:'Oosterzele'},display_name:'Dorpsstraat 12, Oosterzele, België'};
 const r=parse([a,a,{...a,lat:'999'},{...a,lat:null},{...a,lat:'51',address:{road:'Dorpsstraat',village:'Oosterzele'}}]);assert.equal(r.length,2);assert.equal(r[0].nm,'Dorpsstraat 12, 9860 Oosterzele');assert.equal(r[0].lat,50.9);assert.equal(r[1].nr,'');assert.ok(js.includes("ilWireAddress('ilorder'"));assert.ok(html.includes("ilWireAddress('ilproj'"));assert.ok(js.includes("ilWireAddress('ilsignal'"));
});

test('Separate transport and site order types, correct actions and pickup persistence',()=>{const base={pid:'p',qsDesiredDate:'2026-12-15',uren:2,adres:'Werf',nota:'Werk',photos:[]};const transport={...base,taak:'Transport',actie:'machine',ilTransportMachineId:'m1',ilTransportMachineLabel:'M1 · Volvo EC55',ilPickup:'Depot',ilPickupLat:50.9,ilPickupLng:3.8};const site={...base,taak:'Werfwerkzaamheden',actie:'wegenisherstel'};assert.equal(m.ilOrderValid(transport),'');assert.equal(m.ilOrderValid(site),'');assert.equal(m.ilOrderValid({...transport,nota:''}),'');assert.equal(m.ilOrderValid({...site,nota:'   '}),'');assert.equal(m.ilOrderValid({...site,nota:undefined}),'');assert.ok(m.ilOrderValid({...transport,ilPickup:''}));assert.ok(m.ilOrderValid({...site,actie:'machine'}));assert.ok(m.ilOrderValid({...transport,actie:'wegenisherstel'}));assert.ok(m.ilOrderValid({...site,taak:'Overige'}));const r=m.ilOrderData(transport,1,'u','Naam','x');assert.equal(r.taak,'Transport');assert.equal(r.ilPickupLat,50.9);assert.equal(r.ilTransportMachineId,'m1');assert.equal(r.ilMachineId,null);assert.ok(m.ilOrderValid({...transport,ilTransportMachineId:''}));const s=m.ilOrderData({...site,ilPickup:'old'},1,'u','Naam','x');assert.equal(s.taak,'Werfwerkzaamheden');assert.equal(s.ilPickup,null);});

test('Desired execution date is mandatory and must be a real calendar date',()=>{for(const qsDesiredDate of ['',undefined,'2026-02-29','2026-04-31','2026-13-01','0000-01-01'])assert.ok(m.ilOrderValid({...core,qsDesiredDate}));assert.equal(m.ilOrderValid({...core,qsDesiredDate:'2028-02-29'}),'');assert.equal(m.ilOrderData(core,1,'u','Naam','x').qsDesiredDate,core.qsDesiredDate);});

test('Linked signage desired and planned date bounds',()=>{const fn=new Function(js+';return {ilSignalDateBounds,ilSignalDateError,ilSignalPlanningProblem};')();const rows=[{id:'w',kind:'vak',pid:'p',taak:'Boren',ilPlaceId:'s',ilRemoveId:'r',qsDesiredDate:'2026-12-15'},{id:'s',kind:'vak',pid:'p',taak:'Signalisatie',actie:'plaatsen',qsDesiredDate:'2026-12-14'},{id:'r',kind:'vak',pid:'p',taak:'Signalisatie',actie:'weghalen',qsDesiredDate:'2026-12-16'}];const b=fn.ilSignalDateBounds('w',rows);assert.deepEqual(b,{min:'2026-12-14',max:'2026-12-16'});assert.ok(fn.ilSignalDateError('2026-12-13',b));assert.ok(fn.ilSignalDateError('2026-12-17',b));assert.equal(fn.ilSignalDateError('2026-12-14',b),'');assert.ok(fn.ilSignalPlanningProblem([{...rows[0],gepland:'2026-12-13'},...rows.slice(1)]));});
