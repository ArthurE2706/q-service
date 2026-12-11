// Run from the repository root: node --test tests/qsdb.test.cjs
const {test}=require('node:test');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
async function runQSDBTests(make){
  const assert=(ok,msg)=>{if(!ok)throw Error(msg)};
  const calls=[];
  let mode='ok',rt;
  const result=async()=>{if(mode==='reject')throw Error('Network');return mode==='error'?{error:Error('Denied')}:mode==='empty'?{data:null}:{data:true,error:null}};
  const SB={channel(){return{on(e,f,cb){rt=cb;return this},subscribe(){return this}}},from(){return{select(){let after=null;return{order(){return this},limit(){return this},gt(k,v){after=v;return this},then(resolve){resolve({data:after===null?[{id:'a',data:{n:1}}]:[]})}}},upsert:result,delete(){return{eq(){return{select:async()=>{const r=await result();return r.error?r:{data:r.data?[{id:'a'}]:[]}}}}}}}},rpc:result,removeChannel(){}};
  const {db}=make(SB,'u');let rows={};db.collection('items').onSnapshot(s=>{rows=Object.fromEntries(s.docs.map(d=>[d.id,d.data()]))});for(let i=0;i<20;i++)await Promise.resolve();
  const rejects=async(p)=>{let failed=false;try{await p}catch(e){failed=true}assert(failed,'expected rejection')};
  assert(rows.a.n===1,'initial load');
  mode='reject';await rejects(db.doc('items/b').set({n:2}));assert(!rows.b,'failed creation removed');
  mode='error';await rejects(db.doc('items/a').set({n:3}));assert(rows.a.n===1,'failed replace reverted');
  mode='reject';await rejects(db.doc('items/a').update({n:4}));assert(rows.a.n===1,'network update reverted');
  mode='empty';await rejects(db.doc('items/a').update({n:4}));assert(rows.a.n===1,'denied patch reverted');
  mode='reject';await rejects(db.doc('items/a').delete());assert(rows.a.n===1,'network delete reverted');
  mode='empty';await rejects(db.doc('items/a').delete());assert(rows.a.n===1,'denied delete reverted');
  mode='ok';await db.doc('items/b').set({n:2});assert(rows.b.n===2,'successful set');
  await db.doc('items/b').update({n:5});assert(rows.b.n===5,'successful patch');
  await db.doc('items/b').delete();assert(!rows.b,'successful delete');
  mode='reject';const p=db.doc('items/a').update({n:4});rt({eventType:'UPDATE',new:{id:'a',data:{n:9}}});await rejects(p);assert(rows.a.n===9,'newer realtime state preserved');
  return 11;
}
test('QSDB confirmed writes and rollback (11 assertions)',async()=>{
  const window={};vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../js/qsdb.js'),'utf8'),{window,console});
  await runQSDBTests(window.QSDB.make);
});
test('Inline scripts parse',()=>{
  const html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
  for(const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi))if(!/\bsrc\s*=/.test(m[1])&&m[2].trim())new vm.Script(m[2]);
});
