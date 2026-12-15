// Eén abonnement per browserprofiel. De server bepaalt de eigenaar via auth.uid().
const ilPush = {owner:null,state:'loading',key:null,last:0,busy:false};
const ilPushActive = () => ilPush.owner===AUTH.id && ilPush.state==='active';
async function ilPushRPC(op, sub={}) {
  const {data,error}=await SB.rpc('il_push_device',{op,sub});
  if(error) throw error;
  return data;
}
function ilPushCard(prompt=false){
  const state=ilPush.owner===AUTH.id?ilPush.state:'loading';
  if(prompt && (!['off','expired','install'].includes(state) || localStorage.getItem('ilLater:'+AUTH.id)))return '';
  const label={
    loading:'Registratie controleren…',offline:'Server nog niet ingesteld of tijdelijk onbereikbaar.',
    install:'Voeg InfraLink via Delen toe aan je beginscherm en open de app vanaf dat icoon.',
    unsupported:'Deze browser ondersteunt geen pushmeldingen.',
    denied:'Sta meldingen voor InfraLink toe in de instellingen van je toestel.',
    off:'Ontvang je planning en wijzigingen ook als InfraLink gesloten is.',
    expired:'Registreer dit toestel opnieuw.',active:'Dit toestel is geregistreerd.'
  };
  let buttons='';
  if(state==='active')buttons='<button class="btn sec sm" onclick="ilPushAction(\'test\')">Testmelding</button> <button class="btn sec sm" onclick="ilPushAction(\'remove\')">Uitzetten</button>';
  if(['off','expired'].includes(state))buttons='<button class="btn sm" onclick="ilPushAction(\'register\')">Meldingen activeren</button>';
  if(prompt)buttons+=' <button class="btn sec sm" onclick="localStorage.setItem(\'ilLater:\'+AUTH.id,1);this.closest(\'.card\').remove()">Later</button>';
  return '<div class="card"><b>Pushmeldingen</b><p class="mut">'+label[state]+'</p>'+buttons+'</div>';
}
function ilPushPaint(){
  const p=document.getElementById('ilPushPrompt'),s=document.getElementById('ilPushSettings');
  if(p)p.innerHTML=ilPushCard(true);
  if(s)s.innerHTML=ilPushCard();
}
async function ilPushRefresh(force=false){
  if(AUTH.state!=='ok'||!AUTH.id||!SB)return;
  const owner=AUTH.id;
  if(ilPush.owner===owner && (ilPush.busy||(!force&&Date.now()-ilPush.last<120000)))return;
  const check=Date.now();
  Object.assign(ilPush,{owner,last:check,busy:true,state:'loading'});
  let state='offline';
  try {
    const key=await ilPushRPC('key');
    if(key==='offline')return;
    if(/iPhone|iPad|iPod/.test(navigator.userAgent)&&!navigator.standalone&&!matchMedia('(display-mode: standalone)').matches)state='install';
    else if(!('PushManager' in window && 'Notification' in window && 'serviceWorker' in navigator))state='unsupported';
    else {
      const reg=await navigator.serviceWorker.register('/sw.js');
      const sub=await reg.pushManager.getSubscription();
      if(owner!==AUTH.id)return;
      ilPush.key=key;
      state=Notification.permission==='denied'?'denied':sub&&notifOk()?await ilPushRPC('status',sub.toJSON()):'off';
      if(state==='denied'&&sub)await ilPushRPC('remove',sub.toJSON());
    }
  } catch {} finally {
    if(ilPush.owner===owner&&ilPush.last===check){
      Object.assign(ilPush,{state,busy:false});ilPushPaint();
    }
  }
}
async function ilPushRemove(){
  if(!('serviceWorker' in navigator))return;
  const reg=await navigator.serviceWorker.getRegistration();
  const sub=await reg?.pushManager?.getSubscription();
  if(!sub)return;
  try {await ilPushRPC('remove',sub.toJSON())} finally {await sub.unsubscribe()}
}
async function ilPushAction(op){
  if(ilPush.busy||ilPush.owner!==AUTH.id)return;
  const owner=AUTH.id;
  ilPush.busy=true;
  try {
    if(op==='register' && await Notification.requestPermission()!=='granted')return;
    if(op==='remove'){await ilPushRemove();return}
    const reg=await navigator.serviceWorker.ready;
    let sub=await reg.pushManager.getSubscription();
    if(op==='register'){
      if(sub)await ilPushRemove();
      const raw=ilPush.key.replace(/-/g,'+').replace(/_/g,'/');
      const key=Uint8Array.from(atob(raw),c=>c.charCodeAt(0));
      sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});
    }
    if(!sub||owner!==AUTH.id)throw Error();
    const result=await ilPushRPC(op,sub.toJSON());
    if(!['active','queued','wait'].includes(result))throw Error();
    toast(result==='active'?'Geregistreerd. Probeer nu een testmelding.':result==='wait'?'Wacht een minuut voor de volgende test.':'Testmelding staat klaar voor verzending.');
  } catch {toast('Pushmelding instellen mislukt. Controleer je verbinding en toestemming.')}
  finally {ilPush.busy=false;ilPushRefresh(true)}
}
async function ilPushOverview(){
  const el=document.getElementById('ilPushList');
  if(!el||!isBeheer())return;
  const {data,error}=await SB.rpc('il_push_overview');
  if(!isBeheer())return;
  el.innerHTML=error?'Registraties niet beschikbaar.':data.map(r=>{
    const m=(AUTH.members||[]).find(x=>x.id===r.person);
    return '<div class="row"><span class="col">'+esc(m?.naam||'Onbekend')+'</span><span class="mut">'+esc(r.state)+'</span></div>';
  }).join('');
}
let ilPendingNotice=new URL(location.href).searchParams.get('ilNotice');
async function ilPushOpen(){
  if(ilPendingNotice===null||AUTH.state!=='ok'||!AUTH.role)return;
  const id=ilPendingNotice;ilPendingNotice=null;
  const url=new URL(location.href);url.searchParams.delete('ilNotice');history.replaceState(history.state,'',url);
  const owner=AUTH.id;
  go('inbox');
  if(!id)return;
  const st=ilNoticeState();
  for(let i=0;i<50&&st.state==='loading';i++)await new Promise(resolve=>setTimeout(resolve,100));
  if(owner!==AUTH.id)return;
  if(!st.rows.some(r=>String(r.id)===id))await ilNoticeLoad(true);
  if(owner===AUTH.id && ilNoticeState().rows.some(r=>String(r.id)===id))await ilInboxOpen(id);
  else if(owner===AUTH.id)toast('Bekijk je inbox voor de actuele meldingen.');
}
navigator.serviceWorker?.addEventListener('message',e=>{
  if(e.data?.type==='il-notice'){ilPendingNotice=String(e.data.id||'');ilPushOpen()}
});
window.addEventListener('focus',()=>ilPushRefresh(true));
