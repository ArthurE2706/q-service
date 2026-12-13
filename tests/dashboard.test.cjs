const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const h=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8');
const src=h.split('/* IL-3.3.23 dashboard model */')[1].split('/* IL-3.3.23 dashboard UI */')[0];
const {ilDashDay,ilDashModel,ilDashFleetModel,ilDashAttention}=new Function(src+';return {ilDashDay,ilDashModel,ilDashFleetModel,ilDashAttention}')();
test('dashboard counts unique published work and retains today completions on closed projects',()=>{
 const p={id:'p',status:'open'},q={id:'q',status:'klaar'},r={id:'r',verwijderd:true};
 const task=(p,id,extra={})=>({p,v:{id,taak:'Boren',...extra}});
 const done=task(q,'a',{gedaan:true,klaarOp:Date.parse('2026-12-12T23:30:00Z'),gepland:'2026-12-13',genomen:'u'});
 const live=task(p,'b',{gepland:'2026-12-13',genomen:'u'});
 const d=ilDashModel([p,q,r],[done,live,live,task(p,'c',{qsDeletedAt:1}),task(r,'d'),task(p,'e',{gepland:'2026-12-13'})],'2026-12-13');
 assert.equal(ilDashDay(Date.parse('2026-12-12T23:30:00Z')),'2026-12-13');
 assert.equal(d.active.length,1);assert.equal(d.open.length,2);assert.equal(d.planned.length,2);assert.equal(d.done.length,1);
});
test('fleet counts exclude archived; attention only shows nonzero and keeps role scope',()=>{
 assert.deepEqual(ilDashFleetModel([{state:'available'},{state:'out'},{state:'archived'},{state:'maintenance'}]),{available:1,out:1,maintenance:1});
 const d={overdue:[1],urgent:[],capacity:[1],review:[1]};
 assert.deepEqual(ilDashAttention(d,false).map(x=>x.key),['overdue','review']);
 assert.deepEqual(ilDashAttention(d,true).map(x=>x.key),['overdue','review','capacity']);
});
test('main dashboard does not render legacy charts, photo counts or log by default',()=>{
 const v=h.slice(h.indexOf('function vDash(){'),h.indexOf('function ilProjectProgress()'));
 assert.ok(v.includes('return opsDashboard()'));assert.ok(!v.includes('ilFleetAlerts()'));assert.ok(v.includes("V.ilDashDetail==='log'"));
 const op=h.slice(h.indexOf('function opsDashboard(){'),h.indexOf('function opsCapacityFor('));
 for(const forbidden of ['qs-bar','Uren afgerond','Arbeid afgerond','Verdeling werkzaamheden'])assert.ok(!op.includes(forbidden));
});
