const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const h=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
const code=h.split('/* InfraLink refresh view persistence */')[1].split('/* InfraLink refresh view persistence end */')[0];
const {snapshot,allowed}=new Function(code+';return {snapshot:ilViewSnapshot,allowed:ilViewAllowed}')();
test('refresh preserves project and planning views only for the current authorized account',()=>{
 const p=snapshot({tab:'project',pid:'p1',psection:'docs',ptab:'all',ilPlanDate:'2026-12-23',route:{private:true}},'u','werfleider');
 assert.deepEqual(allowed(p,'u','werfleider',['projects','project']),{tab:'project',pid:'p1',psection:'docs',ptab:'all',ilPlanDate:'2026-12-23'});
 assert.equal(allowed(p,'other','werfleider',['project']),null);
 assert.equal(allowed(p,'u','uitvoerder',['home']),null);
 assert.equal(allowed(p,'u','werfleider',['projects']),null);
});
test('refresh button removed and gesture respects modal, cancel and current page',()=>{
 assert.ok(!h.includes('id="refr"'));assert.ok(h.includes("addEventListener('touchcancel',reset"));assert.ok(h.includes('ilRememberView();location.reload()'));assert.ok(h.includes('ilRestoreView()'));
});
