const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');const vm=require('node:vm');
async function planningTests(make){
const assert=(x,m)=>{if(!x)throw Error(m)};
let rows=Array.from({length:1101},(_,i)=>({id:String(i).padStart(4,'0'),data:{kind:'vak',genomen:null,gedaan:false,n:i},updated_at:'old'})),rt,readCount=0,writeCount=0;
function query(){let id,after=null,stamp,doc,payload,mode='read';return{select(){return this},order(){return this},limit(){return this},gt(k,v){after=v;return this},eq(k,v){if(k==='id')id=v;if(k==='updated_at')stamp=v;if(k==='data')doc=v;return this},maybeSingle(){const r=rows.find(x=>x.id===id);return Promise.resolve({data:r?JSON.parse(JSON.stringify(r)):null})},update(p){payload=p;mode='write';return this},then(resolve){if(mode==='write'){const row=rows.find(x=>x.id===id&&x.updated_at===stamp&&JSON.stringify(x.data)===doc);if(!row)return resolve({data:[]});Object.assign(row,payload);writeCount++;return resolve({data:[JSON.parse(JSON.stringify(row))]})}readCount++;if(readCount===2){rows[0].data.n=9999;rt({eventType:'UPDATE',new:JSON.parse(JSON.stringify(rows[0]))})}resolve({data:rows.filter(r=>after===null||r.id>after).slice(0,250).map(r=>JSON.parse(JSON.stringify(r)))})}}}
const SB={from:query,channel(){return{on(e,f,cb){rt=cb;return this},subscribe(){return this}}},removeChannel(){}};
const {db}=make(SB,'u');let snapshot;db.collection('items').onSnapshot(s=>snapshot=s);for(let i=0;i<60;i++)await Promise.resolve();
assert(snapshot.docs.length===1101,'pagination');assert(snapshot.docs.find(x=>x.id==='0000').data().n===9999,'realtime during load');
const a=db.doc('items/0001'),b=db.doc('items/0001'),expected={genomen:null,gedaan:false};
const both=await Promise.allSettled([a.guardedUpdate(expected,{genomen:'u1'}),b.guardedUpdate(expected,{genomen:'u2'})]);
assert(both.filter(x=>x.status==='fulfilled').length===1,'concurrent compare and swap');assert(writeCount===1,'only one write');
const winner=rows[1].data.genomen;let rejected=false;try{await a.guardedUpdate(expected,{genomen:'u3'})}catch(e){rejected=true}assert(rejected&&rows[1].data.genomen===winner,'stale form blocked');
await a.guardedUpdate({genomen:winner,gedaan:false},{genomen:'u4'});assert(rows[1].data.genomen==='u4'&&rows[1].data.n===1,'valid transfer preserves data');
return 6;
}
test('Paged load, realtime reconciliation and guarded assignment',async()=>{const window={};vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../js/qsdb.js'),'utf8'),{window,console});await planningTests(window.QSDB.make)});
