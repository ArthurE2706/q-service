const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
async function testOther(html){
 const a=html.indexOf("/* QS 2.2:"),b=html.indexOf("function asTypeMenu(){",a);if(a<0||b<0)throw Error("grouped module missing");
 return new Function("return async function(){const NOFOTO='none',qsNumber=v=>v==null||String(v).trim()===''||!Number.isFinite(Number(v))||Number(v)<0?null:Number(v),uid=()=> 'z',AUTH={id:'u'},proj=()=>({status:'open'}),isStaff=()=>true,esc=String,RAW={items:[]},PLAN_BUSY=new Set(),myName=()=> 'Test',toast=m=>{msg=m},ask=async()=>true,planError=e=>{throw e};let msg='',writes=0,rendered=0;"+html.slice(a,b)+`
let n=0;const eq=(a,b,label='')=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(label+' '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
const z={...vgNewZone('Overige'),id:'a',type:'ophalen',nota:'Mortel ophalen',lat:50,lng:4,pickup:{lat:51,lng:4,adres:'Depot'}},w={...vgNewZone('Overige'),id:'b',type:'herstellen',nota:'Beton herstellen',lat:50,lng:4},t={...w,id:'c',type:'opruimen',nota:'Opruimen'};
eq(Object.keys(OV_TYPES).length,9);eq(Object.hasOwn(OV_TYPES,'slijpen'),false);eq(Object.hasOwn(OV_TYPES,'frezen'),false);
eq(vgValidZone(z),true);eq(vgValidZone({...z,pickup:null}),false);eq(vgValidZone({...z,lat:null}),false);eq(vgValidZone({...z,nota:' '}),false);eq(vgValidZone(w),true);eq(vgValidZone({...w,type:'overig',nota:''}),false);eq(vgValidZone({...w,type:'frezen'}),false);eq(ovTransport(z),true);eq(ovTransport(w),false);
const v={id:'v',pid:'p',taak:'Overige',genomen:'u',qsZones:[z,w,t]};RAW.items=[v];
eq(vgGrouped(v),true);eq(ovReady(v,z),true);eq(ovReady(v,w),false);eq(ovReady(v,t),false);eq(ovStatus(v,w,true),'Wacht op vorige werkzone');eq(ovReady({...v,qsZones:[{...z,done:true},w,t]},w),true);eq(ovReady({...v,qsZones:[{...z,done:true},w,t]},t),false);
eq(ovOrderProblem([z,w,t],[t,z,w]),'');eq(!!ovOrderProblem([{...z,done:true},w,t],[w,z,t]),true);eq(ovOrderProblem([{...z,done:true},w,t],[z,t,w]),'');eq(!!ovOrderProblem([{...z,done:true},{...w,minutes:1},t],[z,t,w]),true);eq(!!ovOrderProblem([{...z,done:true},w,t],[w,t]),true);eq(ovLaterHistory({...v,qsZones:[z,{...w,minutes:1},t]},z),true);
const agg=vgAggregate({},[{...z,done:true,minutes:30},{...w,minutes:20},t],100,'u',50);eq(agg.duur,50);eq(agg.qsQtyUnit,null);eq(agg.qsActualQty,null);eq(agg.lengte,null);eq(agg.gedaan,false);eq(agg.lat,w.lat);
vgDraftView=()=>rendered++;VG={owner:'u',task:'Overige',mode:'create',zones:[z,w,t]};ovMove(1,-1);eq(VG.zones.map(x=>x.id),['b','a','c']);eq(rendered,1);
VG={owner:'u',task:'Overige',mode:'edit',original:{qsZones:[{...z,done:true},w,t]},zones:[{...z,done:true},w,t]};ovMove(1,-1);eq(VG.zones.map(x=>x.id),['a','b','c']);ovMove(2,-1);eq(VG.zones.map(x=>x.id),['a','c','b']);
vgCommit=async(v,zones)=>{writes++;v.qsZones=zones};vgWork=()=>rendered++;vgCheckTimer=async()=>{};
await vgAction('v','b','start');eq(writes,0);eq(msg,'Rond eerst de vorige werkzone af');await vgAction('v','b','done');eq(writes,0);await vgAction('v','a','start');eq(writes,1);eq(!!v.qsZones[0].startedAt,true);await vgAction('v','a','done');eq(writes,2);eq(v.qsZones[0].done,true);eq(ovReady(v,v.qsZones[1]),true);await vgAction('v','b','done');eq(writes,3);eq(v.qsZones[1].done,true);await vgAction('v','a','reopen');eq(writes,3);eq(v.qsZones[0].done,true);return n;
}`)()()}
test('Ordered miscellaneous work zones and execution guards',()=>testOther(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
