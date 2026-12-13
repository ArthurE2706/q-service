/* Vercel server function. Only authenticated users can route between orders they can read.
   Required env: SUPABASE_URL, SUPABASE_ANON_KEY, GOOGLE_ROUTES_API_KEY.
   No service-role key. Configure Google quota and API restriction before use. */
const quota=new Map();
function allowed(uid){const now=Date.now();for(const [k,v] of quota)if(v.until<=now)quota.delete(k);const q=quota.get(uid)||{n:0,until:now+60000};if(q.n>=40)return false;q.n++;quota.set(uid,q);return true}
function point(i,pickup=false){const lat=pickup?i.ilPickupLat:i.lat,lng=pickup?i.ilPickupLng:i.lng,address=String((pickup?i.ilPickup:i.adres)||'').trim();if(typeof lat==='number'&&typeof lng==='number'&&Number.isFinite(lat)&&Number.isFinite(lng)&&Math.abs(lat)<=90&&Math.abs(lng)<=180)return {location:{latLng:{latitude:lat,longitude:lng}}};if(address&&address.length<=400)return {address:address+', België'};return null}
module.exports=async function(req,res){
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json');
 const reply=(status,data)=>res.status(status).json(data);
 if(req.method!=='POST')return reply(405,{error:'POST required'});
 const url=(process.env.SUPABASE_URL||'').replace(/\/$/,''),anon=process.env.SUPABASE_ANON_KEY,key=process.env.GOOGLE_ROUTES_API_KEY;
 if(!url||!anon||!key)return reply(503,{error:'Routeprovider niet ingesteld'});
 const authorization=req.headers.authorization;
 if(typeof authorization!=='string'||!/^Bearer [A-Za-z0-9._-]+$/.test(authorization)||authorization.length>10000)return reply(401,{error:'Niet aangemeld'});
 const headers={apikey:anon,Authorization:authorization},opts={headers,signal:AbortSignal.timeout(6000)};
 try{
  const userRes=await fetch(url+'/auth/v1/user',opts);if(!userRes.ok)return reply(401,{error:'Niet aangemeld'});
  const user=await userRes.json();if(!user.id||user.is_anonymous)return reply(403,{error:'Geen toegang'});
  const get=async(table,id)=>{const u=new URL(url+'/rest/v1/'+table);u.searchParams.set('id','eq.'+id);u.searchParams.set('select','id,data');u.searchParams.set('limit','1');const r=await fetch(u,{headers,signal:AbortSignal.timeout(6000)});if(!r.ok)return null;return (await r.json())[0]?.data||null};
  const member=await get('members',user.id);if(!member||member.status!=='approved'||!['beheerder','werfleider','medewerker','uitvoerder','zelfstandige'].includes(member.role))return reply(403,{error:'Geen toegang'});
  let body=req.body;if(typeof body==='string')body=JSON.parse(body);
  const from=body?.from,to=body?.to;
  if(![from,to].every(id=>typeof id==='string'&&/^[A-Za-z0-9_-]{1,200}$/.test(id))||from===to)return reply(400,{error:'Ongeldige opdracht'});
  if(!allowed(user.id))return reply(429,{error:'Te veel routeberekeningen. Probeer later opnieuw.'});
  const [a,b]=await Promise.all([get('items',from),get('items',to)]);
  const canRead=i=>i&&i.kind==='vak'&&!i.qsDeletedAt&&!i.ilRetired&&(['beheerder','werfleider','medewerker'].includes(member.role)||i.genomen===user.id||Object.hasOwn(i.ilCrew||{},user.id));
  if(!canRead(a)||!canRead(b))return reply(403,{error:'Opdracht niet beschikbaar'});
  const origin=point(a),destination=point(b,b.taak==='Transport');
  if(!origin||!destination)return reply(422,{error:'Locatie ontbreekt'});
  const route=await fetch('https://routes.googleapis.com/directions/v2:computeRoutes',{method:'POST',headers:{'Content-Type':'application/json','X-Goog-Api-Key':key,'X-Goog-FieldMask':'routes.duration,routes.distanceMeters'},body:JSON.stringify({origin,destination,travelMode:'DRIVE',routingPreference:'TRAFFIC_UNAWARE',regionCode:'BE',languageCode:'nl-BE',units:'METRIC'}),signal:AbortSignal.timeout(9000)});
  if(!route.ok)return reply(503,{error:'Routeprovider niet beschikbaar'});
  const result=await route.json(),r=result.routes?.[0],seconds=Number(String(r?.duration||'').replace(/s$/,''));
  if(!r||typeof r.duration!=='string'||!/^\d+(\.\d+)?s$/.test(r.duration)||!Number.isFinite(seconds)||seconds<0||!Number.isFinite(r.distanceMeters))return reply(422,{error:'Geen geldige route'});
  return reply(200,{minutes:Math.ceil(seconds/60),distanceMeters:r.distanceMeters,provider:'Google Maps',traffic:false});
 }catch(e){return reply(503,{error:'Routeberekening niet beschikbaar'})}
};
