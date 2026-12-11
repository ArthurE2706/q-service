const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testFinPlanning(html){
  const a=html.indexOf("/* QS-1.3 pure operational model */"),b=html.indexOf("/* QS operational UI */",a);if(a<0||b<0)throw Error('Missing model');
  const f=new Function(html.slice(a,b)+";return {qsRate,qsCosts,qsCapacity,qsMetrics}")();
  let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
  eq(f.qsRate({qsTarief:40},{voeg:60},'voeg'),40,"fixed historical rate");eq(f.qsRate({}, {voeg:60},'voeg'),60,"legacy rate");eq(f.qsRate({}, {},'voeg'),null,"missing rate");
  const c=f.qsCosts({duur:120,qsTarief:40},{},'voeg',{materiaal:20,machine:10,transport:5,overig:0,omzet:150});eq(c.known,115,"total");eq(c.result,35,"profit");
  eq(f.qsCosts({duur:120,qsTarief:40},{},'voeg',{omzet:150}).result,null,"incomplete cost not profit");
  eq(f.qsCosts({duur:120},{},'voeg',{materiaal:20,machine:10,transport:5,overig:0,omzet:150}).result,null,"unknown labor");
  const met=f.qsMetrics([{status:'open',qsDeadline:'2026-12-10'}],[{gedaan:true},{gedaan:false,gepland:'2026-12-10',qsHold:'blocked'}],'2026-12-11');eq([met.percent,met.late,met.held,met.review,met.deadline],[50,1,1,1,1],"dashboard");eq(f.qsMetrics([],[],'2026-12-11').percent,null,"empty dashboard");
  return n;
}
test('Historic rates, complete costs and dashboard metrics',()=>{testFinPlanning(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8'))});
