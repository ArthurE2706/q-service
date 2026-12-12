const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');const path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
const js=fs.readFileSync(path.join(__dirname,'../js/il-orders.js'),'utf8');
const cut=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)));
const m=new Function(js+'\n'+cut('function qsOrderPartition(','let QS_ORDER_BUSY')+';return {ilOrderValid,ilOrderData,ilCoreValid,ilFinishProblem,qsOrderPartition,qsOrderDeleteProblem,qsOrderChildren,ilLayers};')();
const core={pid:'p',taak:'Boren',uren:2,adres:'Teststraat',gemarkeerd:true,ilDrillType:'kern',ilMaterials:['Greppel','Asfalt'],photos:[],ilSignalMaterials:[]};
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

test('Existing separate core rows and transport address format preserved',()=>{const r=m.ilOrderData({pid:'p',taak:'Overige',actie:'ophalen',uren:2,adres:'Werf',nota:'Ophalen',ilPickup:'Depot 1',photos:[]},1,'u','Naam','x');assert.equal(r.ilPickup,'Depot 1');assert.equal(r.ilCores,undefined);assert.equal(m.ilFinishProblem({taak:'Voegvullen',ilOrderVersion:1,zagen:true},{}),'Bevestig eerst dat het zaagwerk voltooid is.');});
