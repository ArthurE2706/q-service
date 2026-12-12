const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const root=path.join(__dirname,'..');
const order=fs.readFileSync(path.join(root,'js/il-orders.js'),'utf8'),planning=fs.readFileSync(path.join(root,'js/il-planning.js'),'utf8'),html=fs.readFileSync(path.join(root,'index.html'),'utf8'),sql=fs.readFileSync(path.join(root,'supabase/infralink-3.3.sql'),'utf8');
const lib=new Function(order+'\n'+planning+'\nconst ilFleetDateAdd=(d,n)=>{const a=new Date(d+"T12:00:00Z");a.setUTCDate(a.getUTCDate()+n);return a.toISOString().slice(0,10)};const urenVan=i=>Number(i.uren)||1;return {ilOrderValid,ilCoreValid,ilPlanDates,ilPlanOverlap,ilMachineProblem,ilPlanMachineConflicts}')();
const valid={qsDesiredDate:'2026-12-15',taak:'Boren',uren:3,adres:'Werf',gemarkeerd:true,ilDrillType:'kern',ilMaterials:['Greppel','Asfalt'],ilPlannedCount:3};
test('Flat order validation, core vs functional drilling',()=>{
 assert.equal(lib.ilOrderValid(valid),'');assert.ok(lib.ilOrderValid({...valid,uren:0}));assert.ok(lib.ilOrderValid({...valid,adres:''}));assert.ok(lib.ilOrderValid({...valid,ilMaterials:[]}));assert.ok(lib.ilOrderValid({...valid,ilDrillType:'functioneel',ilPurpose:'',ilMaterials:[]}));assert.equal(lib.ilOrderValid({...valid,ilDrillType:'functioneel',ilPurpose:'Deuvels',ilMaterials:[]}), '');
 const c={material:'Greppel',foto:'a',foto2:'b',lat:50,lng:4,thickness:{'Rijke beton':12,Schraalbeton:8}};
 assert.equal(lib.ilCoreValid(c,valid),true);assert.equal(lib.ilCoreValid({...c,foto2:'a'},valid),false);assert.equal(lib.ilCoreValid({...c,lat:91},valid),false);assert.equal(lib.ilCoreValid({...c,material:'Zandcement'},valid),false);
});
test('Calendar Monday, month and exact overlap',()=>{
 assert.equal(lib.ilPlanDates('2026-12-12','week')[0],'2026-12-07');assert.equal(lib.ilPlanDates('2026-12-12','week')[6],'2026-12-13');assert.equal(lib.ilPlanDates('2028-02-13','month').length,29);assert.deepEqual(lib.ilPlanDates('2026-12-12','day'),['2026-12-12']);assert.equal(lib.ilPlanOverlap([{uur:'07:00',uren:3}],'09:00',2),true);assert.equal(lib.ilPlanOverlap([{uur:'07:00',uren:3}],'10:00',2),false);assert.equal(lib.ilPlanOverlap([{uren:3}],'09:00',2),false);
});
test('Machine reservation for the correct project and day',()=>{
 const i={ilMachineId:'m',pid:'p'},d={machines:[{id:'m',state:'available'}],rentals:[{machine_id:'m',project_id:'p',status:'reserved',start_date:'2026-12-14',end_date:'2026-12-16'}]};
 assert.equal(lib.ilMachineProblem(i,'2026-12-15',d),'');assert.ok(lib.ilMachineProblem(i,'2026-12-17',d));assert.ok(lib.ilMachineProblem({...i,pid:'q'},'2026-12-15',d));assert.ok(lib.ilMachineProblem(i,'2026-12-15',null));const a={id:'a',genomen:'u',ilMachineId:'m',gepland:'2026-12-15',uur:'07:00',uren:3},b={...a,id:'b',genomen:'v',uur:'09:00'};assert.equal(lib.ilPlanMachineConflicts([a,b]).length,1);assert.equal(lib.ilPlanMachineConflicts([a,{...b,uur:'10:00'}]).length,0);assert.equal(lib.ilPlanMachineConflicts([a,{...b,uur:null}]).length,1);
});
test('Obsolete records retired, independent order and own children retained/deleted normally',()=>{
 const a=html.indexOf('function qsOrderPartition('),b=html.indexOf('let QS_ORDER_BUSY',a),f=new Function(html.slice(a,b)+';return {qsOrderPartition,qsOrderDeleteProblem}')();
 const old={id:'a',kind:'vak',taak:'Zagen',qsZones:[]},child={id:'b',kind:'vak',taak:'Signalisatie',qsGroupId:'a'},photo={id:'c',kind:'sig',bron:'a'},v={id:'n',kind:'vak',taak:'Boren'},c={id:'c2',kind:'sig',bron:'n'};
 assert.deepEqual(f.qsOrderPartition([old,child,photo,v,c]).active.map(x=>x.id),['n','c2']);assert.deepEqual(f.qsOrderPartition([old,child,photo,v,c]).retired.map(x=>x.id),['a','b','c']);assert.deepEqual(f.qsOrderPartition([{...v,qsDeletedAt:1},c]).archived.map(x=>x.id),['n','c2']);assert.ok(f.qsOrderDeleteProblem(v,[v,{id:'s',ilSignalFor:'n'}]));
});
test('SQL boundary and frontend integration',()=>{
 assert.match(sql,/create or replace function public\.il_create_direct_order/);assert.match(sql,/greatest\(pub,draft\)\+n>cap/);assert.match(sql,/create trigger il_guard_flat_order/);assert.match(sql,/delete from public\.qs_plan_drafts d using public\.items/);assert.doesNotMatch(sql,/delete from public\.items\s+where[^;]*ilRetired/);assert.match(html,/js\/il-orders\.js/);assert.match(html,/js\/il-planning\.js/);assert.doesNotMatch(html+order+planning,/\bvg(?:Grouped|Work|ZoneEdit|Save|Commit)\b/);new Function(order+'\n'+planning+'\n'+html.match(/<script>([\s\S]*?)<\/script>/)[1]);
});

test('Publication removes only the submitted draft IDs and revisions; no unrestricted DELETE',()=>{
 const legacy=fs.readFileSync(path.join(root,'supabase/qs-planning-2.7.sql'),'utf8');
 for(const migration of [sql,legacy]){
  assert.doesNotMatch(migration,/delete from public\.qs_plan_drafts\s*;/i);
  assert.match(migration,/delete from public\.qs_plan_drafts as draft\s+where p_versions->>draft\.item_id = draft\.revision;/);
 }
 const patch=fs.readFileSync(path.join(root,'supabase/il-publish-fix.sql'),'utf8');
 assert.match(patch,/pg_get_functiondef/);
 assert.match(patch,/execute replace\(definition,original_clause,fixed_clause\)/);
 assert.match(patch,/p_versions->>draft\.item_id = draft\.revision/);
});
