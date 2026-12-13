const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const src=fs.readFileSync(require('node:path').join(__dirname,'../js/il-planning.js'),'utf8');
test('calendar search and date controls precede board, before assistant and follow-up panels',()=>{
 const start=src.indexOf('function ilPlanningView(){'),view=src.slice(start,src.indexOf('\nfunction ',start+10));
 const line=view.split('\n').find(l=>l.trim().startsWith('return top+controls+'));
 assert.ok(line);assert.ok(line.indexOf('backlog+board')<line.indexOf('ilPlanAssistantPanel'));
 assert.ok(line.indexOf('backlog+board')<line.indexOf('ilPlanFollow'));
 assert.equal((view.match(/backlog\+board/g)||[]).length,1);
 assert.ok(view.includes('aria-label="Kies datum"'));assert.ok(view.includes('aria-label="Zoek project of adres"'));
 assert.ok(view.includes('V.ilPlanDate=this.value||todayISO()'));assert.ok(view.includes('V.ilPlanSearch=this.value'));
});
