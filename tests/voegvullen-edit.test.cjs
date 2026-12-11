const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testVoegEdit(html){
 const a=html.indexOf("/* QS 2.2:"),b=html.indexOf("function asTypeMenu(){",a);const model=html.slice(a,b);
 return new Function("return function(){ const NOFOTO='none',qsNumber=v=>v==null||String(v).trim()===''||!Number.isFinite(Number(v))||Number(v)<0?null:Number(v),uid=()=> 'z',AUTH={id:'u'},proj=()=>({status:'open'}),isStaff=()=>true;"+model+`
 let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
 const z={...vgNewZone(),type:'betonvak',breed:false,lat:50,lng:4,length:40,placeId:'s'},v={id:'v',pid:'p',taak:'Voegvullen',qsZones:[z]},s={id:'s',pid:'p',kind:'vak',taak:'Signalisatie',actie:'plaatsen',qsGroupId:'v',lat:51,lng:4};
 eq(vgHasHistory(z),false,'untouched');eq(vgHasHistory({...z,minutes:3}),true,'timed');eq(vgEditProblem(v,[{...z,length:60}],[]),'','length editable');eq(vgEditProblem({...v,qsZones:[{...z,minutes:3}]},[],[]).length>0,true,'protect history');eq(vgEditProblem({...v,qsZones:[{...z,done:true}]},[{...z,done:true,length:70}],[]).length>0,true,'protect finished');eq(vgEditProblem(v,[{...z,placeId:null}],[{...s,genomen:'u'}]).length>0,true,'protect assigned sign');eq(vgEditProblem(v,[{...z,placeId:null}],[s]),'','allow detach unassigned');eq(vgSignalBlocked(s,[v]),false,'linked signal ready');eq(vgSignalBlocked(s,[{...v,qsZones:[{...z,placeId:null}]}]),true,'detached signal blocked');return n;
 }`)()();
}
test('Full grouped order edit',()=>testVoegEdit(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
