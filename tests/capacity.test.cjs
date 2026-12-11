const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function capacityTests(html){
 const a=html.indexOf("/* QS-1.3 pure operational model */"),b=html.indexOf("/* QS operational UI */",a);const f=new Function(html.slice(a,b)+";return qsCapacity")();
 const rows=[{kind:'cfg',qsCapacityFor:'u',qsCapacityDate:'2026-12-11',qsCapacityHours:0},{kind:'cfg',qsCapacityFor:'v',qsCapacityDate:'2026-12-11',qsCapacityHours:5}];
 const res=[f([],['u'],'2026-12-11'),f(rows,['u'],'2026-12-11'),f(rows,['v'],'2026-12-11'),f(rows,['u'],'2026-12-12')];
 if(res.join()!=='8,0,5,8')throw Error('capacity');return 4;
}
test('Capacity defaults and absence',()=>capacityTests(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
