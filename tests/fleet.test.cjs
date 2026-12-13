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

test('material calendar groups by category, filters by actual type and excludes archived',()=>{
 const groups=new Function(src+';return ilFleetCalendarGroups')();
 const d={categories:[{id:'g',name:'Graafmachines'},{id:'w',name:'Wielladers'}],machines:[
  {code:'W001',category_id:'w',machine_type:'Wiellader',state:'out'},
  {code:'RKR010',category_id:'g',machine_type:'Rupsgraafmachine',state:'maintenance'},
  {code:'RKR002',category_id:'g',machine_type:'Rupsgraafmachine',state:'available'},
  {code:'BKR001',category_id:'g',machine_type:'Mobiele graafmachine',state:'available'},
  {code:'W002',category_id:'w',machine_type:'Wiellader',state:'archived'}]};
 assert.deepEqual(groups(d).map(g=>g.name),['Graafmachines','Wielladers']);
 assert.deepEqual(groups(d,'g','Rupsgraafmachine')[0].machines.map(m=>m.code),['RKR002','RKR010']);
 assert.deepEqual(groups(d,'','Wiellader')[0].machines.map(m=>m.code),['W001']);
 assert.deepEqual(groups(d,'w','Rupsgraafmachine'),[]);
});
test('calendar displays type, code, brand/model, status and existing reservation',()=>{
 const V={ilFleetWeek:'2026-12-14'},esc=x=>String(x??''),todayISO=()=> '2026-12-13',fmtDay=x=>x;
 const calendar=new Function('V','esc','todayISO','fmtDay',src+';return ilFleetCalendar')(V,esc,todayISO,fmtDay);
 const d={categories:[{id:'g',name:'Graafmachines'}],machines:[
 {id:'m',code:'RKR001',category_id:'g',machine_type:'Rupsgraafmachine',brand:'Komatsu',model:'PC210',state:'available'},
 {id:'n',code:'RKR002',category_id:'g',machine_type:'Rupsgraafmachine',state:'out'},
 {id:'o',code:'RKR003',category_id:'g',machine_type:'Rupsgraafmachine',state:'maintenance'}],
 rentals:[{machine_id:'m',status:'reserved',start_date:'2026-12-14',end_date:'2026-12-15',project_name:'Werf Gent'}]};
 const html=calendar(d);
 for(const expected of ['Graafmachines','Rupsgraafmachine','RKR001 · Komatsu PC210','Werf Gent','Niet actief','Onderhoud','il-fleet-cal-sticky','Vrij','Alle machinetypes'])assert.ok(html.includes(expected),expected);
 V.ilFleetCalendarType='Rupsgraafmachine';assert.ok(calendar(d).includes('3 machines'));
});
