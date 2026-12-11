const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testTypeMenu(html){
 const s=html.indexOf("const ASOPT="),a=html.indexOf("function asTypeMenu(){"),b=html.indexOf("let aqT=",a);
 if(s<0||a<0||b<0)throw Error('Missing menu');
 const opt=html.slice(s,html.indexOf('\n',s));
 const code=html.slice(a,b);
 const run=new Function(`return function(){${opt}
 let AS={pid:'p',k:null},out='',wired=0;const proj=()=>({naam:'Teststraat'}),esc=s=>String(s??'').replace(/</g,'&lt;'),modal=s=>out=s,wireAdrQ=()=>wired++,RAW={items:[]},MAT={beton:'Beton'},todayISO=()=> '2026-12-11';
 ${code}
 let n=0;const assert=(ok,m)=>{if(!ok)throw Error(m);n++};
 renderAS();assert(out.includes('Opdracht toevoegen')&&out.includes('as-type-list'),'menu first');
 const keys=[...out.matchAll(/onclick="asPick\\('([^']+)'\\)"/g)].map(m=>m[1]);assert(keys.join(',')==='vg,zg,kz,ws,bo,ov,bv','all choices and order');
 assert(!out.includes('Geschatte tijd')&&!out.includes('Foto toevoegen'),'no form until choice');
 assert(out.indexOf('Registratie zonder opdracht')>out.indexOf('Overige werkzaamheden'.replace(' werkzaamheden','')),'separate concrete registration');
 for(const [k,l] of ASOPT){AS.k=k;renderAS();assert(out.includes(l+' toevoegen')&&out.includes('Terug naar keuze')&&!out.includes('as-type-list'),'detail '+k)}
 AS.k='bv';renderAS();assert(out.includes('Betonvak toevoegen')&&!out.includes('Spoedopdracht'),'registration details');
 AS.k=null;renderAS();assert(out.includes('as-type-list'),'return menu');
 return n;
 }`)();return run();
}
test('Vertical task type selection and individual form screens',()=>testTypeMenu(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
