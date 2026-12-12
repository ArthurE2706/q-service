const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
async function releaseChecks(html,sql){
  const cut=(a,b)=>{const i=html.indexOf(a),j=html.indexOf(b,i+a.length);if(i<0||j<0)throw Error('Missing '+a);return html.slice(i,j)};
  let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
  const f=new Function(cut("/* QS-1.3 pure operational model */","/* QS operational UI */")+";return {qsState,qsPause,qsFinish,qsReopen,qsCosts,qsMetrics,qsMinutes}")();
  let v={qsPrepared:false,taak:'Voegvullen',kind:'vak'};
  eq(f.qsState(v),'Aangevraagd','request');v={...v,qsPrepared:true};eq(f.qsState(v),'Te plannen','ready');
  v={...v,genomen:'u',gepland:'2026-12-11'};eq(f.qsState(v),'Ingepland','assigned');
  v={...v,startOp:60000};eq(f.qsState(v),'In uitvoering','started');
  v={...v,...f.qsPause(v,1860000,'u'),qsHold:'partial',qsHoldReason:'Restmateriaal ontbreekt'};
  eq(f.qsState(v),'Gedeeltelijk uitgevoerd','partial');eq(f.qsMinutes(v),30,'partial minutes');
  v={...v,qsHold:null,startOp:2400000};v={...v,...f.qsFinish(v,4200000,40,'u'),gedaan:true,klaarOp:4200000};
  eq(f.qsMinutes(v),60,'resumed total');eq(f.qsState(v),'Uitgevoerd','completed');
  v={...v,qsReviewOp:4300000};eq(f.qsState(v),'Gecontroleerd','review');eq(f.qsState(v,true),'Afgesloten','closed');
  const costs=f.qsCosts(v,{voeg:60},'voeg',{materiaal:10,machine:10,transport:5,overig:0,omzet:100});
  eq([costs.labor,costs.known,costs.result],[40,65,35],'historical rate and costs');
  eq(f.qsMetrics([{status:'klaar'}],[v],'2026-12-11').percent,100,'dashboard after close');
  v=f.qsReopen(v,4400000,'u');eq([v.gedaan,v.duur,v.qsReviewOp],[false,60,null],'reopen retains time and invalidates review');
  const reviewFn=new Function("return async function(){const p={id:'p',naam:'Test',status:'open',qsReviewRequired:true,vakken:[{kind:'vak',taak:'Voegvullen',gedaan:true,qsReviewOp:null}]};let calls=0,shown=0,serverRows=[];const AUTH={id:'u'},myName=()=> 'Test',isStaff=()=>true,proj=()=>p,allV=p=>p.vakken,esc=x=>x,modal=()=>shown++,ask=async()=>true,toast=()=>{},closeModal=()=>{},go=()=>{},waShare=async()=>{},updProj=async(id,patch,strict)=>{if(!strict)throw Error('not strict');calls++;Object.assign(p,patch)},SB={from(){let after=null;return {select(){return this},eq(){return this},order(){return this},limit(){return this},gt(k,v){after=v;return this},then(resolve){resolve({data:serverRows.filter(r=>after===null||r.id>after).slice(0,100)})}}}};"+cut("function qsOrderPartition(","function qsOrderHistory(")+cut("async function qsOrderServerItems(","async function qsDeleteOrder(")+cut("const projectWork=","function mergeProject(")+cut("async function finish(id){","const trashProject=")+";await confirmFinish('p');const localBlocked=calls===0&&shown===1;p.vakken[0].qsReviewOp=1;serverRows=[{id:'a',data:{kind:'vak',taak:'Zagen',gedaan:true}}];const serverBlocked=!(await finish('p'))&&calls===0;serverRows[0].data.qsReviewOp=1;const closed=await finish('p');return [localBlocked,serverBlocked,closed,p.status,calls]}")();
  eq(await reviewFn(),[true,true,true,'klaar',1],'local and server review gate');
  const financeFn=new Function("return async function(){let AUTH={id:'u',state:'ok',role:'beheerder'},QFIN={owner:null,state:'idle',rows:new Map()},V={tab:'calc'},reads=0,render=()=>{},isStaff=()=>AUTH.role==='beheerder',isBeheer=()=>AUTH.role==='beheerder',softRender=()=>{},err=true,SB={from(){reads++;return {select(){return this},order(){return this},limit(){return this},gt(){return this},then(resolve){resolve(err?{error:Error('missing table')}:{data:[]})}}}};"+cut("function opsFinanceOwner()","async function opsCostEdit(")+";await opsFinanceRefresh();const error=QFIN.state;err=false;await opsFinanceRefresh();const ready=QFIN.state;QFIN.rows.set('a',{omzet:100});const staff=!!opsHasCosts({id:'a'});AUTH.role='uitvoerder';opsFinanceState();const cleared=QFIN.rows.size===0&&!opsHasCosts({id:'a'});const before=reads;await opsFinanceRefresh();return [error,ready,staff,cleared,reads===before]}")();
  eq(await financeFn(),['error','ready',true,true,true],'missing migration and role change');
  // Static checks only, not a SQL execution or proof of actual database privileges.
  eq(/alter table public\.qs_costs enable row level security/i.test(sql),true,'RLS declared');
  eq(/create policy qs_costs_select[\s\S]*?using \(public\.is_leiding\(\)\)/i.test(sql),true,'leadership read policy declared');
  eq(/create policy qs_costs_insert[\s\S]*?updated_by=auth\.uid\(\)/i.test(sql),true,'insert actor policy declared');
  eq(/create policy qs_costs_update[\s\S]*?updated_by=auth\.uid\(\)/i.test(sql),true,'update actor policy declared');
  return n;
}
test('Release candidate: complete workflow, review gates, finance fallback and declared RLS',async()=>{await releaseChecks(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8'),fs.readFileSync(path.join(__dirname,'../supabase/qs-finance.sql'),'utf8'))});
