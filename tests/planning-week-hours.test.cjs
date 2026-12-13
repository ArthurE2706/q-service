const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const src=fs.readFileSync(require('node:path').join(__dirname,'../js/il-planning.js'),'utf8');
const {range,minute}=new Function('ilPlanMinutes','ilPlanDuration',src+';return {range:ilPlanWeekRange,minute:ilPlanWeekMinute}')(v=>v?Number(v.split(':')[0])*60+Number(v.split(':')[1]):null,i=>i.duration||60);
test('week hour grid has a normal working day and expands for earlier/later jobs',()=>{
 assert.deepEqual(range([]),{start:300,end:1080});
 assert.deepEqual(range([{uur:'04:30',duration:60},{uur:'18:30',duration:90}]),{start:240,end:1200});
 assert.equal(minute(300,1080,60/780),360);assert.equal(minute(300,1080,75/780),375);assert.equal(minute(300,1080,1),1065);
});
test('weekly grid renders actual time labels and forwards hour to assignment',()=>{
 const view=src.slice(src.indexOf('/* IL week time grid */'),src.indexOf('function ilPlanPick('));
 assert.ok(view.includes('ilPlanWeekPick(this.dataset.k,this.dataset.d,this.dataset.h)'));assert.ok(view.includes('V.ilPlanTarget={k,d,h:ilPlanClock'));
 assert.ok(view.includes('Zonder startuur'));assert.ok(view.includes('ilPlanTimeLabel(i)'));assert.ok(src.includes('ilPlanCell(r,x,data,range)'));
});
