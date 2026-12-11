const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testVoegGroup(html){
 const a=html.indexOf("/* QS 2.2:"),b=html.indexOf("function asTypeMenu(){",a);if(a<0||b<0)throw Error('Missing grouped module');
 const model=html.slice(a,b);
 return new Function("return function(){ const NOFOTO='none',qsNumber=v=>v==null||String(v).trim()===''||!Number.isFinite(Number(v))||Number(v)<0?null:Number(v),uid=()=> 'z',AUTH={id:'u'},proj=()=>({status:'open'}),isStaff=()=>false;"+model+`
 let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
 const z={...vgNewZone(),type:'betonvak',breed:false,lat:50,lng:4,length:40,actual:38,minutes:20,sawn:true};
 eq(vgValidZone(z),true,'valid');eq(vgValidZone({...z,type:'overige'}),false,'required comment');eq(vgValidZone({...z,lat:null}),false,'location');eq(vgValidZone({...z,breed:null}),false,'breed choice');eq(vgValidZone({...z,needPlace:true}),false,'link needed');
 const z2={...z,id:'z2',length:60,actual:null,minutes:15,done:true,removeId:'r'},v={id:'v',pid:'p',taak:'Voegvullen',qsZoneRev:2,qsZones:[z,z2],genomen:'u'};
 let p=vgAggregate(v,[z,z2],100000,'u',40);
 eq(p.gedaan,false,'partial remains open');eq(p.duur,35,'sum minutes');eq(p.lengte,100,'sum lengths');eq(p.qsActualQty,null,'incomplete actual');eq(p.qsZoneRev,3,'revision');
 p=vgAggregate(v,[{...z,done:true},z2],100000,'u',40);eq(p.gedaan,true,'all done');eq(p.klaarDoor,'u','who');eq(p.qsTarief,40,'historical rate');
 const running={...z,startedAt:60000,startedBy:'u'},pause=vgPauseZone(running,180000,'u');eq(pause.minutes,22,'pause accumulates');eq(pause.startedAt,null,'pause clears');eq(pause.history[0].by,'u','history actor');
 eq(vgSignalReady({...z,placeId:'s'},[],'p'),false,'missing sign blocks');eq(vgSignalReady({...z,placeId:'s'},[{id:'s',pid:'p',kind:'vak',taak:'Signalisatie',actie:'plaatsen',gedaan:true}],'p'),true,'linked sign ready');
 const remove={id:'r',pid:'p',taak:'Signalisatie',actie:'weghalen',qsGroupId:'v'};eq(vgSignalBlocked(remove,[]),true,'missing parent blocks');eq(vgSignalBlocked(remove,[{...v,qsZones:[z,{...z2,done:false}]}]),true,'removal waits');eq(vgSignalBlocked(remove,[v]),false,'linked zone complete');
 eq(vgSignalBlocked({...remove,actie:'plaatsen'},[v]),true,'unlinked placement blocked');eq(vgSignalBlocked({...remove,actie:'plaatsen'},[{...v,qsZones:[{...z,placeId:'r'},z2]}]),false,'linked placement allowed');eq(vgCanWork(v),true,'assigned can work');eq(vgCanWork({...v,genomen:'other'}),false,'wrong executor');eq(vgQty([z,z2],'length'),100,'length sum');return n;
 }`)()();
}
test('Grouped voegvullen model',()=>testVoegGroup(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
