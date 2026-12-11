const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testOperations(html){
  const a=html.indexOf("/* QS-1.3 pure operational model */"),b=html.indexOf("/* QS operational UI */",a);if(a<0||b<0)throw Error('Missing model');
  const f=new Function(html.slice(a,b)+";return {qsNumber,qsState,qsMinutes,qsPause,qsFinish,qsReopen}")();
  let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
  eq(f.qsState({qsPrepared:false}),"Aangevraagd","requested");eq(f.qsState({}),"Te plannen","legacy");eq(f.qsState({genomen:'u',gepland:'2026-12-11'}),"Ingepland","planned");eq(f.qsState({startOp:100}),"In uitvoering","running");eq(f.qsState({qsHold:'blocked',startOp:100}),"Geblokkeerd","block priority");eq(f.qsState({qsHold:'deferred'}),"Uitgesteld","defer");eq(f.qsState({qsHold:'partial'}),"Gedeeltelijk uitgevoerd","partial");eq(f.qsState({gedaan:true}),"Uitgevoerd","done");eq(f.qsState({gedaan:true,qsReviewOp:1}),"Gecontroleerd","review");eq(f.qsState({gedaan:true},true),"Afgesloten","closed");
  const v={startOp:60000,qsVorigMin:15},pause=f.qsPause(v,660000,'u');eq(pause.duur,25,"pause accumulated");eq(pause.startOp,null,"pause stopped");eq(pause.qsTimeHistory.length,1,"pause history");
  const resumed={...pause,startOp:1200000};const finish=f.qsFinish(resumed,1500000,40,'u');eq(finish.duur,30,"resume accumulated");eq(finish.qsTarief,40,"rate snapshot");eq(finish.qsTimeHistory.length,2,"all segments");
  const reopen=f.qsReopen({...resumed,...finish,gedaan:true,klaarOp:1500000},1600000,'u');eq(reopen.qsVorigMin,30,"reopen minutes");eq(reopen.gedaan,false,"reopen status");eq(reopen.qsTimeHistory.length,3,"reopen event");
  eq(f.qsNumber(''),null,"blank not zero");eq(f.qsNumber('0'),0,"zero known");eq(f.qsNumber('-1'),null,"negative rejected");return n;
}
test('Operational states and time history',()=>{testOperations(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8'))});
