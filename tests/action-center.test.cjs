const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const h=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8');
const src=h.split('/* IL-3.1 action model (pure) */')[1].split('/* IL-3.1 action UI */')[0];
const model=new Function(src+';return ilActionModel')();
const p={id:'p'},c={id:'c',status:'klaar'},t=(id,v={},project=p)=>({p:project,v:{id,kind:'vak',pid:project.id,taak:'Boren',...v}});
const run=(tasks,management=true,cap=8,items=tasks.map(x=>x.v))=>model([p,c],tasks,items,'2026-12-12','2026-12-18',management,()=>cap,v=>v.sigBlocked===true);
test('action filters exclude closed, archived, duplicate tasks and reviewed work',()=>{const a=t('a',{spoed:true}),d=run([a,a,t('b',{spoed:true},c),t('c',{spoed:true,qsDeletedAt:1}),t('d',{gedaan:true,qsReviewOp:1}),t('e',{gedaan:true})]);assert.deepEqual(d.urgent.map(x=>x.v.id),['a']);assert.deepEqual(d.planning.map(x=>x.v.id),['a']);assert.deepEqual(d.review.map(x=>x.v.id),['e'])});
test('published overdue, replan and signalisatie filters',()=>{const d=run([t('a',{genomen:'u',gepland:'2026-12-11',qsReplanRequested:true}),t('b',{genomen:'u',gepland:'2026-12-12',sigBlocked:true})]);assert.equal(d.overdue.length,1);assert.equal(d.replan.length,1);assert.equal(d.blocked.length,1)});
test('capacity includes open calendar items, default estimate, zero capacity; management only',()=>{const a=t('a',{genomen:'u',gepland:'2026-12-12',uren:8}),b=t('b',{genomen:'u',gepland:'2026-12-12'}),items=[a.v,b.v,{id:'ag',kind:'plan',voor:'u',datum:'2026-12-12',uren:1}];assert.equal(run([a,b],true,8,items).capacity[0].used,10);assert.equal(run([a,b],true,0,items).capacity[0].estimated,1);assert.equal(run([a,b],false,8,items).capacity.length,0)});

test('each category opens its own full list, with no truncation or unrelated overview',()=>{
 const ui=h.slice(h.indexOf('/* IL-3.1 action UI */'),h.indexOf('/* ============ Betonploeg'));
 const V={tab:'action'},tasks=Array.from({length:31},(_,i)=>t('urgent-'+i,{spoed:true})),data=run(tasks);
 const stub={V,isStaff:()=>true,isBeheer:()=>false,go:(tab,pid,key)=>{V.tab=tab;V.ilAction=key||null},navigator:{onLine:true},esc:x=>String(x??''),opsLabel:()=> 'Te plannen',ilGeneralOrder:()=>false,fmtDay:x=>x,ilDirectSummary:()=>'<aside>DIRECT</aside>',ilFleetAlerts:()=>'<aside>FLEET</aside>',IL_ACTION_DATA:{projects:'ready',items:'ready'}};
 const f=new Function(...Object.keys(stub),ui+';ilActionData=()=>('+JSON.stringify(data)+');return {open:ilActionOpen,view:vAction}')(...Object.values(stub));
 const overview=f.view();assert.ok(overview.includes('Dringende opdrachten'));assert.ok(overview.includes('FLEET'));assert.ok(!overview.includes('data-id="urgent-0"'));
 f.open('urgent');const list=f.view();assert.ok(list.includes('‹ Actiecentrum'));assert.ok(list.includes('data-id="urgent-30"'));assert.ok(list.includes('data-id="urgent-0"'));assert.equal((list.match(/class="il-action-row"/g)||[]).length,31);assert.ok(!list.includes('FLEET'));assert.ok(!list.includes('Pagina '));
 f.open('review');assert.ok(f.view().includes('Geen open aandachtspunten'));assert.ok(!f.view().includes('urgent-0'));
 f.open('capacity');assert.equal(V.ilAction,'review');
});
test('action navigation returns to overview and deadline/capacity link their related tasks',()=>{
 assert.ok(h.includes("if(tab==='action')V.ilAction=actionKey"));
 assert.ok(h.includes("go('action',null,key)"));
 assert.ok(h.includes('ilActionRelatedOrders(orders)'));assert.ok(h.includes('ilActionRelatedOrders(x.items)'));
});
