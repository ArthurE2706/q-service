const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const js=fs.readFileSync(path.join(__dirname,'../js/il-orders.js'),'utf8');
const env="const esc=s=>String(s).replace(/&/g,'&amp;').replace(/\"/g,'&quot;').replace(/</g,'&lt;').replace(/>/g,'&gt;');const hourText=String;const dagItems=()=>[];const urenVan=()=>1;const opsCapacityFor=()=>8;";
const m=new Function(env+js+';return {ilCrewChecks,ilAssignedTo,ilAssignedAny,ilCrewActive,ilCrewTime,ilCrewNames};')();
test('Crew membership and separate timers',()=>{const v={genomen:'a',genomenNaam:'A',ilCrew:{b:'B',c:'C'},ilCrewTimes:{b:{minutes:15,start:100},c:{minutes:8,start:null}}};assert.equal(m.ilAssignedTo(v,'a'),true);assert.equal(m.ilAssignedTo(v,'b'),true);assert.equal(m.ilAssignedTo(v,'d'),false);assert.equal(m.ilAssignedAny(v,['c']),true);assert.equal(m.ilCrewNames(v),'A · B · C');assert.deepEqual(m.ilCrewActive(v),[{id:'b',name:'B'}]);assert.equal(m.ilCrewTime(v,'c').minutes,8);assert.equal(m.ilAssignedTo({genomen:'a'},'a'),true);});
test('Additional worker selector excludes lead and escapes event exactly once',()=>{const html=m.ilCrewChecks([{id:'a',name:'Lead'},{id:'b',name:'Other'}],['b'],'a','pick','2026-12-12');assert.ok(html.includes('onchange="pick(&quot;b&quot;,this.checked)"'));assert.ok(!html.includes('&amp;quot;'));assert.ok(!html.includes('Lead'));assert.ok(html.includes('checked'));});
