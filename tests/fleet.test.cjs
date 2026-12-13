const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const src=fs.readFileSync(require('node:path').join(__dirname,'../js/il-fleet.js'),'utf8');
const {days,cost,conflict,summary,period}=new Function(src+';return {days:ilFleetDays,cost:ilFleetCost,conflict:ilFleetConflict,summary:ilFleetRentalSummary,period:ilFleetPeriod}')();
test('inclusive days; weekdays; weekend-only; leap day',()=>{assert.equal(days('2026-12-14','2026-12-18',true),5);assert.equal(days('2026-12-14','2026-12-21',false),6);assert.equal(days('2026-12-19','2026-12-20',false),0);assert.equal(days('2028-02-28','2028-03-01',true),3);assert.equal(days('2026-12-18','2026-12-14',true),0)});
test('day/week/hour billing and unknown hours',()=>{assert.equal(cost('2026-12-14','2026-12-18','day',185,true),925);assert.equal(cost('2026-12-14','2026-12-21','week',800,true),1600);assert.equal(cost('2026-12-14','2026-12-21','week',800,false),800);assert.equal(cost('2026-12-14','2026-12-14','hour',35,true,2.5),87.5);assert.equal(cost('2026-12-14','2026-12-14','hour',35,true,null),null)});
test('inclusive overlap, overdue active, pending not blocking',()=>{const r={id:'a',machine_id:'m',status:'reserved',start_date:'2026-12-14',end_date:'2026-12-18'};assert.equal(conflict([r],'m','2026-12-18','2026-12-20','2026-12-12'),true);assert.equal(conflict([r],'m','2026-12-19','2026-12-20','2026-12-12'),false);assert.equal(conflict([{...r,status:'requested'}],'m','2026-12-18','2026-12-20','2026-12-12'),false);assert.equal(conflict([{...r,status:'active'}],'m','2026-12-25','2026-12-26','2026-12-19'),true)});
test('confirmed estimate vs accrued vs returned and period',()=>{const r={id:'a',status:'active',start_date:'2026-12-14',end_date:'2026-12-18',actual_start:'2026-12-14',unit:'day',rate:185,weekends:true};const rr={...r,id:'b',status:'returned',final_cost:925,actual_end:'2026-12-18'};const s=summary([r,rr,{...r,status:'requested'}],'2026-12-16');assert.deepEqual(s,{planned:925,accrued:555,final:925,unknown:0});assert.equal(period(rr,'maand','2026-12-30'),true);assert.equal(period(rr,'vorige','2027-01-03'),true);assert.equal(period(r,'alles','2026-12-30'),false)});

test('operational state is separate from rental state and filters',()=>{
 const {label,filter,match,state}=new Function(src+';return {label:ilFleetOperationalLabel,filter:ilFleetMachineFilter,match:ilFleetMachineMatches,state:ilFleetMachineState}')();
 const m={id:'a',code:'RKR001',state:'available',depot:'Ophasselt'};
 assert.equal(label(m.state),'Actief');assert.equal(state(m,[{status:'active'}],'2026-12-13'),'active');
 assert.equal(label('out'),'Niet actief');assert.equal(label('maintenance'),'Onderhoud');
 assert.equal(filter(m,'available'),true);assert.equal(filter({...m,state:'out'},'maintenance'),false);
 assert.equal(filter({...m,state:'out'},'attention'),true);assert.equal(filter({...m,state:'archived'},'all'),false);
 assert.equal(match(m,'ophasselt'),true);assert.equal(match(m,'ternat'),false);
});
