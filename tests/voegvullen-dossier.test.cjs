const {test}=require('node:test');const fs=require('node:fs');const path=require('node:path');
function testDossier(html){
const a=html.indexOf("/* QS 2.2.2:"),b=html.indexOf("function vgWork(id){",a),code=html.slice(a,b);
return new Function("return function(){const AUTH={id:'u'},V={tab:'project'},RAW={items:[]};let staff=true,out='';const isStaff=()=>staff,isBeheer=()=>staff,proj=()=>({id:'p',naam:'Test',status:'open'}),vgGrouped=v=>Array.isArray(v?.qsZones),vgCount=z=>z.filter(x=>x.done).length,vgElapsed=z=>z.minutes||0,qsNumber=v=>v==null||v===''?null:Number(v),vgArg=x=>JSON.stringify(x).replace(/\"/g,'&quot;'),esc=x=>String(x),fmtDuur=x=>String(x),fmt=x=>String(x),planSummary=()=>'<div>Planning</div>',pdButton=()=>'<div>Documenten</div>',vgLabel=z=>z.type,vgSaw=z=>z.zoneKind==='saw',sgIs=z=>z.zoneKind==='signal',brIs=z=>z.zoneKind==='drill',brCore=z=>z.type==='kern',brList=()=>'',brCount=()=>0,brReportButton=()=>'<button>Boorkernrapport PDF</button>',sgExtra=()=>'',sgBacklinks=()=>[],vgZoneSpec=z=>z.zoneKind==='saw'?'Beton · 20 cm':'Niet breed zagen',mapsPin=()=>'/maps',planLink=()=>'',vgSignalReady=()=>true,vcls=()=>'',taskBadges=()=>'',vgSummary=()=>'',vgMine=()=>false,modal=x=>out=x,fillNames=()=>{},toast=()=>{};"+code+`
let n=0;const eq=(a,b)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(JSON.stringify(a)+' != '+JSON.stringify(b));n++};
const v={id:'v',pid:'p',qsZones:[{id:'a',type:'Betonvak',done:true,sawn:true,minutes:60,actual:10,afterPhotos:['/a.jpg']},{id:'b',type:'Overige voegen',done:false,minutes:20,actual:null}],uren:2};RAW.items=[v];
const m=vgDossierMetrics(v,0);eq(m.percent,50);eq(m.minutes,80);eq(m.qty,10);eq(m.missing,0);eq(vgDossierMetrics({...v,qsZones:[{done:true,actual:null}]},0).missing,1);
vgDossier('v');eq(out.includes('Opdrachtgegevens'),true);eq(out.includes('Opdracht aanpassen'),true);eq(out.includes('Voorbereidingsfoto’s'),false);eq(out.includes('Tijd corrigeren'),false);
vgDossier('v','execution');eq(out.includes('Afwerkingsfoto’s'),true);eq(out.includes('Tijd corrigeren'),true);eq(out.includes('Werkzone heropenen'),true);eq(out.includes('Zaagwerk voltooid'),false);eq(out.includes('Opdracht aanpassen'),false);
let card=vgCard(proj(),v);eq(card.includes('vgDossier'),true);eq(card.includes('>Uitvoering</button>'),false);eq(card.includes('Opdracht openen'),true);eq(card.includes('qsDeleteOrder'),true);
staff=false;V.tab='home';card=vgCard(proj(),v);eq(card.includes('vgWork'),true);eq(card.includes('vgDossier'),false);eq(card.includes('qsDeleteOrder'),false);out='';vgDossier('v');eq(out,'');return n;
}`)()()
}
test('Voegvullen dossier tabs',()=>testDossier(fs.readFileSync(path.join(__dirname,'../index.html'),'utf8')));
