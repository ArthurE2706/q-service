const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testProjectDocs(html){
 const a=html.indexOf("const QS_DOC_BUCKET="),b=html.indexOf("function vProject(){",a);if(a<0||b<0)throw Error('Missing document module');
 const model=html.slice(a,b);
 const run=new Function(`return function(){
  const AUTH={state:'ok',id:'u',role:'werfleider'},isStaff=()=>AUTH.role==='werfleider',p={id:'p1',naam:'Test',status:'open'},proj=id=>id==='p1'?p:null,RAW={items:[{pid:'p1',kind:'vak',genomen:'u'}]},esc=s=>String(s??'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;'),opsSafeLink=()=>'',fmtD=x=>String(x);
  ${model}
  let n=0;const eq=(a,b,m)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(m+': '+a+' != '+b);n++};
  eq(pdCanRead('p1'),true,'staff read');eq(pdCanRead('../p1'),false,'path traversal');eq(pdCanRead('unknown'),false,'unknown project');
  eq(pdName('één/plan.pdf'),'een_plan.pdf','safe file name');eq(pdDisplay('klip--uuid--plan.pdf'),'plan.pdf','display name');eq(pdCategory('klip--uuid--plan.pdf'),'KLIP-plannen','category');eq(pdValidFile({name:'plan.pdf',size:1}),true,'pdf');eq(pdValidFile({name:'plan.exe',size:1}),false,'executable');eq(pdValidFile({name:'plan.pdf',size:52428801}),false,'size');eq(pdValidFile({name:'plan.pdf',size:0}),false,'empty file');
  eq(pdHtml('p1').includes('Documenten uploaden'),true,'staff upload UI');AUTH.role='uitvoerder';eq(pdCanRead('p1'),true,'assigned executor read');eq(pdHtml('p1').includes('Documenten uploaden'),false,'executor no upload UI');RAW.items=[];eq(pdCanRead('p1'),false,'unassigned denied');AUTH.id='v';eq(pdState().rows.size,0,'cache cleared');return n;
 }`)();return run();
}
test('Project document scope, file validation and UI roles',()=>testProjectDocs(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
