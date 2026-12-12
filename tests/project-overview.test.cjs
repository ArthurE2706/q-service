const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8'),css=fs.readFileSync(path.join(__dirname,'../css/infralink.css'),'utf8');
const cut=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)));
const m=new Function("const allV=p=>p.tasks||[];const ownerName=p=>p.owner||'';const esc=x=>String(x).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');const ilArg=x=>JSON.stringify(x).replaceAll('\"','&quot;');"+cut('function ilProjectStats(','function projList()')+cut('function pcard(p){','function confirmProject()')+';return {ilProjectStats,ilProjectMatches,ilProjectListModel,pcard};')();
test('Project metrics count real orders and only published, unfinished assignments',()=>{
 const p={id:'a',naam:'Werf',tasks:[{taak:'Zagen',gedaan:true,genomen:'u',gepland:'2026-12-12'},{taak:'Boren',genomen:'u',gepland:'2026-12-13'},{taak:'Voegvullen',genomen:'u'},{foto:'x'}]};
 assert.deepEqual(m.ilProjectStats(p),{total:3,done:1,open:2,planned:1,pct:33});
 assert.deepEqual(m.ilProjectStats({}),{total:0,done:0,open:0,planned:0,pct:0});
 assert.ok(m.ilProjectMatches({...p,qsRef:'AB-12'},'ab-12'));assert.ok(m.ilProjectMatches(p,'qs-a'));assert.ok(m.ilProjectMatches({...p,qsLeader:'Jan'},'jan'));assert.equal(m.ilProjectMatches(p,'onbekend'),false);
 assert.deepEqual(m.ilProjectListModel([{...p,datum:1},{...p,id:'b',status:'klaar',datum:2}],'open','').map(x=>x.id),['a']);
 assert.deepEqual(m.ilProjectListModel([{...p,datum:1},{...p,id:'b',status:'klaar',datum:2}],'klaar','').map(x=>x.id),['b']);
 assert.deepEqual(m.ilProjectListModel([{...p,datum:1},{...p,id:'b',datum:2}],'alle','').map(x=>x.id),['b','a']);
});
test('Project cards are accessible open controls, never delete controls; Info retains delete',()=>{
 const card=m.pcard({id:'a',naam:'<Werf>',tasks:[]});assert.ok(card.includes('openProject('));assert.ok(card.includes('&lt;Werf&gt;'));assert.ok(!card.includes('delProject('));assert.ok(!card.includes('Verwijderen'));
 const view=cut('function vProject(){','const TYPES='),info=view.indexOf("if(section==='info')"),del=view.indexOf('delProject(');
 assert.ok(info>=0&&del>info);assert.equal((view.match(/delProject\(/g)||[]).length,1);assert.ok(view.includes('il-project-danger'));
 assert.ok(css.includes('.il-project-grid{display:grid;grid-template-columns:repeat(2'));assert.ok(css.includes('.il-project-grid{grid-template-columns:1fr}'));
});
