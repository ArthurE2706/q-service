/* InfraLink 3.3.32 — direct personal signup, single-use role-bound invitations. */
const IL_INVITE_ROLES=['beheerder','werfleider','uitvoerder','zelfstandige'];
function ilInviteToken(hash){const m=/^#invite=([a-f0-9]{64})$/.exec(String(hash||''));return m?m[1]:null}
let IL_INVITE_TOKEN=ilInviteToken(location.hash),IL_INVITE_INFO=null,IL_INVITE_LOADING=false,IL_INVITE_BUSY=false,IL_ADMIN_BUSY=false;
function ilInviteLink(token){if(!/^[a-f0-9]{64}$/.test(token))throw Error('Ongeldige uitnodiging');return ilPublicAppUrl()+'#invite='+token}
function ilInviteClear(){const u=new URL(location.href);if(u.hash.startsWith('#invite=')){u.hash='';history.replaceState(null,'',u.pathname+u.search)}IL_INVITE_TOKEN=null;IL_INVITE_INFO=null}
function ilInviteValidForm(first,last,email,tel,pw,again){return first.length>0&&first.length<=60&&last.length>0&&last.length<=60&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)&&/^\d{8,15}$/.test(tel)&&ilAuthPasswordValid(pw,again)}
async function ilInviteLoad(){
 if(!IL_INVITE_TOKEN||!SB||IL_INVITE_LOADING)return;const token=IL_INVITE_TOKEN;IL_INVITE_LOADING=true;
 try{const {data,error}=await SB.rpc('il_invite_preview',{p_token:token});if(error)throw error;if(IL_INVITE_TOKEN!==token)return;IL_INVITE_INFO=data&&IL_INVITE_ROLES.includes(data.role)?{state:'ready',role:data.role,expires:data.expires_at}:{state:'invalid'}}
 catch(e){if(IL_INVITE_TOKEN===token)IL_INVITE_INFO={state:'error'}}
 finally{IL_INVITE_LOADING=false;if(IL_INVITE_TOKEN===token)render()}
}
function ilInviteView(){
 const back='<button class="btn sec big" onclick="ilInviteClear();render()">Terug naar inloggen</button>';
 if(AUTH.id)return '<div class="card il-account"><h3>Uitnodiging ontvangen</h3><p>Er is al een account aangemeld op dit toestel. Open de uitnodiging in een privévenster of op een ander toestel om een nieuw account aan te maken. Je huidige account blijft behouden.</p>'+back+'</div>';
 if(!IL_INVITE_INFO||IL_INVITE_LOADING)return '<div class="card il-account"><h3>Uitnodiging controleren…</h3>'+back+'</div>';
 if(IL_INVITE_INFO.state==='error')return '<div class="card il-account"><h3>Uitnodiging niet beschikbaar</h3><p>Controleer je internetverbinding en of de nieuwe databaseversie is geïnstalleerd.</p><button class="btn big" onclick="ilInviteLoad()">Opnieuw proberen</button>'+back+'</div>';
 if(IL_INVITE_INFO.state!=='ready')return '<div class="card il-account"><h3>Uitnodiging ongeldig</h3><p>Deze link is verlopen, ingetrokken of al gebruikt. Vraag management om een nieuwe uitnodiging. Heb je al een account gemaakt? Log in met je persoonlijke account of controleer of je registratie nog een bevestiging vereist.</p>'+back+'</div>';
 return '<div class="card il-account"><h3>Je bent uitgenodigd voor InfraLink</h3><p>Maak je persoonlijke werkaccount aan en krijg toegang tot de modules die bij jouw functie horen.</p><div class="card il-invite-role"><span class="mut">Toegewezen functie</span><b>'+esc(roleName(IL_INVITE_INFO.role))+'</b></div><form onsubmit="event.preventDefault();ilInviteRegister()"><label for="il-invite-first">Voornaam</label><input id="il-invite-first" autocomplete="given-name" maxlength="60" required><label for="il-invite-last">Achternaam</label><input id="il-invite-last" autocomplete="family-name" maxlength="60" required><label for="il-invite-email">E-mailadres</label><input id="il-invite-email" type="email" autocomplete="email" required><label for="il-invite-tel">Gsm-nummer</label><input id="il-invite-tel" type="tel" autocomplete="tel" placeholder="+32" required><label for="il-invite-pw">Wachtwoord (minstens 12 tekens)</label><input id="il-invite-pw" type="password" minlength="12" autocomplete="new-password" required><label for="il-invite-repeat">Wachtwoord herhalen</label><input id="il-invite-repeat" type="password" minlength="12" autocomplete="new-password" required><button class="btn big" id="il-invite-register">Account aanmaken</button></form><p class="mut">Je account is persoonlijk. Gebruik je eigen e-mailadres zodat je je wachtwoord kunt herstellen. Na activatie kun je InfraLink op je telefoon, tablet of computer gebruiken.</p>'+back+'</div>';
}
async function ilInviteRegister(){
 if(!SB||IL_INVITE_BUSY||!IL_INVITE_TOKEN||IL_INVITE_INFO?.state!=='ready'||AUTH.id)return;
 const token=IL_INVITE_TOKEN,first=$('#il-invite-first').value.trim(),last=$('#il-invite-last').value.trim(),email=ilAuthEmail($('#il-invite-email').value),tel=normTel($('#il-invite-tel').value),password=$('#il-invite-pw').value,again=$('#il-invite-repeat').value,btn=$('#il-invite-register');
 if(!ilInviteValidForm(first,last,email,tel,password,again))return toast('Controleer je naam, e-mail, gsm-nummer en wachtwoorden.');
 IL_INVITE_BUSY=true;btn.disabled=true;let accountCreated=false;
 try{
  const {data:sessionData,error:sessionError}=await SB.auth.getSession();if(sessionError||sessionData?.session)throw Error('Open de uitnodiging zonder een bestaande aanmelding.');
  const {data,error}=await SB.auth.signUp({email,password,options:{emailRedirectTo:ilAuthRedirect('invite'),data:{il_invite:token,il_first:first,il_last:last,il_tel:tel}}});if(error||!data?.user)throw error||Error('Registratie niet bevestigd');
  // A real Supabase session is required; the database trigger assigns the invited role.
  if(!data.session&&Array.isArray(data.user.identities)&&data.user.identities.length===0)throw Error('Registratie niet voltooid. Controleer je e-mailadres of contacteer management.');
  if(data.session&&(!data.session.user||data.session.user.id!==data.user.id||data.session.user.is_anonymous!==false))throw Error('Ongeldige persoonlijke sessie');
  accountCreated=true;
  ilInviteClear();IL_AUTH_INFO='';IL_LOGIN_LEGACY=false;
  if(data.session){await startSession(data.session);render();return}
  // Backward-compatible fallback while Confirm email is still enabled remotely.
  IL_AUTH_INFO='Je registratie is gestart. InfraLink vereist momenteel nog een e-mailbevestiging. Open de bevestigingsmail (controleer ook spam) of contacteer management.';render();
 }catch(e){toast((accountCreated?'Account aangemaakt, maar aanmelden mislukt. Log in met je persoonlijke account: ':'Account niet aangemaakt: ')+ilAuthError(e))}
 finally{IL_INVITE_BUSY=false;btn.disabled=false}
}
function ilInviteStatus(x){return x.status==='accepted'?'Geaccepteerd':x.status==='revoked'?'Ingetrokken':x.status==='expired'?'Verlopen':x.status==='claimed'?'Accountactivatie in afwachting':'In afwachting'}
function ilInviteAdminMarkup(){return '<div class="card il-account"><div class="row"><b class="col">Gebruikers &amp; uitnodigingen</b><button class="btn sm" onclick="ilInviteNew()">Uitnodigen</button></div><p class="mut">Elke gebruiker heeft een persoonlijk account. Deel een eenmalige uitnodiging met de juiste functie.</p><div id="il-account-admin"><span class="mut">Gebruikers en uitnodigingen laden…</span></div></div>'}
async function ilInviteAdminLoad(){
 const el=$('#il-account-admin'),owner=AUTH.id;if(!el||!isBeheer()||!SB)return;
 try{const {data,error}=await SB.rpc('il_accounts_admin');if(error||!data)throw error||Error('Geen gegevens');if($('#il-account-admin')!==el||AUTH.id!==owner||!isBeheer())return;
  const members=data.members||[],invites=data.invites||[];
  el.innerHTML='<div class="il-account-list">'+(members.length?members.map(m=>{
   const id=ilArg(m.id),protectedOwner=m.protected===true,active=m.status==='approved',role=m.role==='medewerker'?'werfleider':m.role;
   return '<div class="il-account-person"><div class="row"><div class="col"><b>'+esc(m.name||'Naam ontbreekt')+(m.id===owner?' · jij':'')+'</b><div class="mut">'+esc(m.email||'Geen persoonlijk e-mailadres')+'</div><div class="mut">'+esc(m.tel||'Geen gsm-nummer')+'</div></div>'+roleBadge(role)+'</div><div class="mut">'+(protectedOwner?'Hoofdbeheerder · beschermd':active?'Actief':m.status==='blocked'?'Geblokkeerd':'Niet actief')+(m.verified?' · Persoonlijk account':' · Oud of nog niet actief account')+'</div>'+(!protectedOwner&&m.id!==owner&&m.verified?'<div class="row"><button class="btn sec sm col" onclick="ilAccountRole('+id+','+ilArg(role)+')">Functie aanpassen</button><button class="btn '+(active?'danger':'sec')+' sm" onclick="ilAccountStatus('+id+','+(!active)+')">'+(active?'Blokkeren':'Heractiveren')+'</button></div>':'')+'</div>';
  }).join(''):'<p class="mut">Geen gebruikers.</p>')+'</div><h4>Uitnodigingen</h4><div class="il-account-list">'+(invites.length?invites.map(x=>'<div class="il-account-person"><div class="row"><div class="col"><b>'+esc(roleName(x.role))+'</b><div class="mut">'+esc(ilInviteStatus(x))+'</div><div class="mut">Geldig tot '+esc(fmt(new Date(x.expires_at).getTime()))+'</div>'+(x.email?'<div class="mut">'+esc(x.email)+'</div>':'')+'</div>'+(['pending','claimed'].includes(x.status)?'<button class="btn danger sm" onclick="ilInviteRevoke('+ilArg(x.id)+')">Intrekken</button>':'')+'</div></div>').join(''):'<p class="mut">Nog geen uitnodigingen.</p>')+'</div>';
 }catch(e){if($('#il-account-admin')===el)el.innerHTML='<p class="mut">Gebruikersbeheer niet beschikbaar. Voer de SQL-migratie 3.3.15 uit. '+esc(ilAuthError(e))+'</p><button class="btn sec sm" onclick="ilInviteAdminLoad()">Opnieuw proberen</button>'}
}
function ilInviteNew(){
 if(!isBeheer())return;
 modal('<div class="il-account"><h3>Uitnodigen voor InfraLink</h3><p class="mut">Kies de functie van de nieuwe gebruiker. Deze maakt zelf een persoonlijk account aan via de beveiligde uitnodiging.</p><label for="il-invite-role">Functie</label><select id="il-invite-role">'+IL_INVITE_ROLES.map(r=>'<option value="'+r+'" '+(r==='uitvoerder'?'selected':'')+'>'+esc(roleName(r))+'</option>').join('')+'</select><button class="btn big" id="il-invite-create" onclick="ilInviteCreate()">Uitnodiging aanmaken</button><button class="btn sec big" onclick="closeModal()">Annuleren</button><p class="mut">Eenmalig geldig gedurende 7 dagen. Deel alleen met de bedoelde persoon.</p></div>');
}
async function ilInviteCreate(){
 if(!isBeheer()||IL_ADMIN_BUSY)return;const role=$('#il-invite-role')?.value,btn=$('#il-invite-create');if(!IL_INVITE_ROLES.includes(role)||!btn)return;
 IL_ADMIN_BUSY=true;btn.disabled=true;const owner=AUTH.id;
 try{const {data,error}=await SB.rpc('il_invite_create',{p_role:role});if(error||!data?.token)throw error||Error('Uitnodiging niet bevestigd');if(AUTH.id!==owner||!isBeheer())return;const link=ilInviteLink(data.token);
  modal('<div class="il-account"><h3>InfraLink-uitnodiging klaar</h3><div class="card il-invite-role"><b>'+esc(roleName(role))+'</b><span class="mut">Eenmalig geldig · 7 dagen</span></div><p>Deel de persoonlijke activatielink met de bedoelde medewerker. De link wordt slechts eenmaal getoond.</p><label for="il-invite-link">Uitnodigingslink</label><input id="il-invite-link" readonly value="'+esc(link)+'"><button class="btn big" onclick="ilInviteCopy()">Link kopiëren</button><button class="btn sec big" onclick="ilInviteShare()">Uitnodiging delen</button><button class="btn sec big" onclick="ilInviteCopyMessage()">Volledig uitnodigingsbericht kopiëren</button><button class="btn sec big" onclick="closeModal()">Sluiten</button></div>');ilInviteAdminLoad();
 }catch(e){toast('Uitnodiging niet aangemaakt: '+ilAuthError(e))}
 finally{IL_ADMIN_BUSY=false;btn.disabled=false}
}
async function ilInviteCopy(){const el=$('#il-invite-link');if(!el)return;try{await navigator.clipboard.writeText(el.value);toast('Uitnodigingslink gekopieerd')}catch(e){el.focus();el.select();toast('Kopieer de geselecteerde link.')} }
function ilInviteMessage(link){
 return 'Je bent uitgenodigd voor InfraLink, ons digitale platform voor projecten, planning en uitvoering.\n\nActiveer je persoonlijke account via deze link:\n'+link+'\n\nVul je gegevens in en kies een wachtwoord voor je persoonlijke account. De uitnodiging is persoonlijk, eenmalig bruikbaar en 7 dagen geldig.\n\nWelkom bij InfraLink!';
}
async function ilInviteCopyMessage(){const el=$('#il-invite-link');if(!el)return;try{await navigator.clipboard.writeText(ilInviteMessage(el.value));toast('InfraLink-uitnodiging gekopieerd')}catch(e){let area=$('#il-invite-message');if(!area){area=document.createElement('textarea');area.id='il-invite-message';area.readOnly=true;el.after(area)}area.value=ilInviteMessage(el.value);area.focus();area.select();toast('Kopieer het geselecteerde bericht.')}}
async function ilInviteShare(){const el=$('#il-invite-link');if(!el)return;if(!navigator.share)return ilInviteCopyMessage();try{await navigator.share({title:'Uitnodiging voor InfraLink',text:ilInviteMessage(el.value)})}catch(e){if(e?.name!=='AbortError')ilInviteCopyMessage()}}
async function ilInviteRevoke(id){if(!isBeheer()||IL_ADMIN_BUSY)return;if(!await ask('Deze uitnodiging intrekken? De link werkt dan niet meer, ook niet voor een nog onbevestigd account.','Intrekken'))return;await ilAdminAction('il_invite_revoke',{p_id:id},'Uitnodiging ingetrokken')}
function ilAccountRole(id,role){if(!isBeheer()||id===AUTH.id)return;modal('<div class="il-account"><h3>Functie aanpassen</h3><select id="il-new-role">'+IL_INVITE_ROLES.map(r=>'<option value="'+r+'" '+(r===role?'selected':'')+'>'+esc(roleName(r))+'</option>').join('')+'</select><button class="btn big" id="il-role-save">Opslaan</button><button class="btn sec big" onclick="closeModal()">Annuleren</button></div>');$('#il-role-save').onclick=()=>ilAdminAction('il_account_update',{p_id:id,p_role:$('#il-new-role').value,p_active:null},'Functie aangepast')}
async function ilAccountStatus(id,active){if(!isBeheer()||id===AUTH.id)return;if(!await ask(active?'Dit account opnieuw activeren?':'Dit account blokkeren? De gebruiker verliest toegang tot InfraLink.',active?'Heractiveren':'Blokkeren'))return;await ilAdminAction('il_account_update',{p_id:id,p_role:null,p_active:active},active?'Account geactiveerd':'Account geblokkeerd')}
async function ilAdminAction(rpc,args,message){if(!isBeheer()||IL_ADMIN_BUSY)return;IL_ADMIN_BUSY=true;const owner=AUTH.id;try{const {data,error}=await SB.rpc(rpc,args);if(error||data!==true)throw error||Error('Wijziging niet bevestigd');if(AUTH.id!==owner||!isBeheer())return;closeModal();toast(message);ilInviteAdminLoad()}catch(e){toast('Niet uitgevoerd: '+ilAuthError(e))}finally{IL_ADMIN_BUSY=false}}
