const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const h=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8');
const src=h.split('/* IL-3.3.27 role navigation */')[1].split('/* IL-3.3.27 role navigation end */')[0];
const nav=new Function(src+';return ilNavigation')();
const keys=(role,plan)=>nav(role,plan).map(x=>x[0]);
test('management prioritizes dashboard inbox planning and action, administration last',()=>{
 assert.deepEqual(keys('beheerder',true),['dash','inbox','planning','action','projects','todo','fleet','route','calc','beheer']);
});
test('site manager prioritizes projects inbox tasks and action without new privileges',()=>{
 assert.deepEqual(keys('werfleider',false),['projects','inbox','todo','action','planning','fleet','dash','route']);
});
test('executor and contractor have only agenda inbox and completed',()=>{
 for(const r of ['uitvoerder','zelfstandige'])assert.deepEqual(keys(r,true),['home','inbox','klaar']);
});
test('other accounts retain previous accessible modules; inbox badge stays personal',()=>{
 assert.deepEqual(keys('medewerker',false),['todo','inbox','projects','route']);
 assert.deepEqual(nav('uitvoerder',false,{inbox:4,home:2,beheer:8}).map(x=>[x[0],x[3]]),[['home',2],['inbox',4],['klaar',0]]);
});

test('inbox symbol resolves to an actual SVG in the shared icon converter',()=>{
 const source=h.slice(h.indexOf('/* Strakke lijn-iconen in plaats van emoji */'));
 const a=source.indexOf('  const P='),b=source.indexOf('  const escH=',a);
 const f=new Function(source.slice(a,b)+';return {P,M,RE,svg}')();
 for(const role of ['beheerder','werfleider','uitvoerder','zelfstandige','medewerker']){
  const entry=nav(role,true).find(x=>x[0]==='inbox');assert.ok(entry);
  const symbol=entry[1],matches=[...symbol.matchAll(f.RE)];assert.equal(matches.length,1);
  assert.equal(f.M[matches[0][1]],'inbox');assert.ok(f.svg('inbox').includes('<rect'));assert.ok(f.svg('inbox').includes('<path'));
 }
});

test('executors and contractors see Mijn opdrachten as their first tab',()=>{for(const r of ['uitvoerder','zelfstandige'])assert.equal(nav(r,false)[0][2],'Mijn opdrachten');assert.ok(h.includes("home:'Mijn opdrachten'"))});
