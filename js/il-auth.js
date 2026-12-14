/* InfraLink 3.3.14 — opt-in conversion of the current identity. */
let IL_RECOVERY_UID=null,IL_LOGIN_LEGACY=false,IL_AUTH_BUSY=false,IL_AUTH_INFO='';
// Set publicAppUrl only after the new HTTPS domain and Supabase redirect allowlist are configured.
function ilPublicAppUrl(){
 const current=new URL(location.pathname,location.origin);
 try{
  const configured=window.QS_CONFIG?.publicAppUrl;
  if(configured){const u=new URL(configured);if(u.protocol==='https:'&&!u.username&&!u.password&&!u.search&&!u.hash)return u.href}
 }catch(e){}
 return current.href;
}
// Auth callbacks stay on the origin on which signup/recovery started (session compatibility).
function ilAuthRedirect(mode){const u=new URL(location.pathname,location.origin);u.searchParams.set('il-auth',mode);return u.href}
function ilAuthMode(){return new URLSearchParams(location.search).get('il-auth')}
function ilAuthClearRedirect(){if(!ilAuthMode())return;const u=new URL(location.href);u.searchParams.delete('il-auth');history.replaceState(null,'',u.pathname+u.search+u.hash)}
function ilAuthVerified(u){return !!(u&&u.is_anonymous===false&&u.email&&u.email_confirmed_at)}
function ilAuthEmail(s){return String(s||'').trim().toLowerCase()}
function ilAuthError(e){return String(e?.message||'Controleer de verbinding.').slice(0,220)}
function ilAuthPasswordValid(a,b){return typeof a==='string'&&a.length>=12&&a===b}
function ilAuthLoginMarkup(){
 return '<div class="card il-account"><h2>Inloggen bij InfraLink</h2><p class="mut">Log in met je persoonlijke account voor toegang tot je projecten, planning en opdrachten.</p>'+(IL_AUTH_INFO?'<p role="status" class="mut">'+esc(IL_AUTH_INFO)+'</p>':'')+'<form onsubmit="event.preventDefault();ilAuthLogin()"><label for="il-email">E-mailadres</label><input id="il-email" type="email" autocomplete="username" required><label for="il-pw">Wachtwoord</label><input id="il-pw" type="password" autocomplete="current-password" required><button type="submit" class="btn big" id="il-auth-login">Inloggen</button></form><button type="button" class="btn sec big" onclick="ilAuthForgot()">Wachtwoord vergeten?</button><div class="mut">Nog geen account? Vraag management om een persoonlijke uitnodigingslink.</div></div>';
}
async function ilAuthLogin(){
 if(IL_AUTH_BUSY||!SB)return;const email=ilAuthEmail($('#il-email')?.value),password=$('#il-pw')?.value,btn=$('#il-auth-login');
 if(!email||!password)return toast('Vul je e-mailadres en wachtwoord in.');IL_AUTH_BUSY=true;if(btn)btn.disabled=true;
 try{const {data,error}=await SB.auth.signInWithPassword({email,password});if(error||!data?.session)throw error||Error('Aanmelding niet bevestigd');IL_AUTH_INFO='';IL_LOGIN_LEGACY=false;ilAuthClearRedirect();await startSession(data.session)}
 catch(e){toast('Inloggen mislukt: '+ilAuthError(e))}
 finally{IL_AUTH_BUSY=false;if(btn)btn.disabled=false}
}
function ilAuthForgot(){
 const email=ilAuthEmail($('#il-email')?.value);
 modal('<div class="il-account"><h3>Wachtwoord vergeten?</h3><p class="mut">Ontvang een veilige herstellink voor je persoonlijke InfraLink-account.</p><form onsubmit="event.preventDefault();ilAuthSendReset()"><label for="il-reset-email">E-mailadres</label><input id="il-reset-email" type="email" autocomplete="email" required value="'+esc(email)+'"><button class="btn big" id="il-reset-send">Herstellink versturen</button></form><button class="btn sec big" onclick="closeModal()">Terug</button></div>');
}
async function ilAuthSendReset(){
 if(IL_AUTH_BUSY||!SB)return;const email=ilAuthEmail($('#il-reset-email')?.value),btn=$('#il-reset-send');if(!email)return;IL_AUTH_BUSY=true;btn.disabled=true;
 try{const {error}=await SB.auth.resetPasswordForEmail(email,{redirectTo:ilAuthRedirect('recovery')});if(error)throw error;closeModal();IL_AUTH_INFO='Als dit e-mailadres geregistreerd is, ontvang je een InfraLink-herstellink. Controleer ook je ongewenste e-mail.';render()}
 catch(e){toast('Herstellink niet verstuurd: '+ilAuthError(e))}
 finally{IL_AUTH_BUSY=false;btn.disabled=false}
}
function ilAuthPasswordMarkup(recovery=false){
 return '<div class="card il-account"><h3>'+(recovery?'Nieuw wachtwoord instellen':'Wachtwoord instellen')+'</h3><p class="mut">Minimaal 12 tekens.</p><form onsubmit="event.preventDefault();ilAuthSavePassword('+recovery+')"><label for="il-new-password">Nieuw wachtwoord</label><input id="il-new-password" type="password" autocomplete="new-password" minlength="12" required><label for="il-repeat-password">Herhaal wachtwoord</label><input id="il-repeat-password" type="password" autocomplete="new-password" minlength="12" required><button type="submit" id="il-password-save" class="btn big">Wachtwoord opslaan</button></form>'+(recovery?'<button class="btn sec big" onclick="ilAuthCancelRecovery()">Annuleren en uitloggen</button>':'<button class="btn sec big" onclick="ilAccountOpen()">Terug</button>')+'</div>';
}
async function ilAuthSavePassword(recovery=false){
 if(IL_AUTH_BUSY||!SB)return;const owner=recovery?IL_RECOVERY_UID:AUTH.id,a=$('#il-new-password')?.value,b=$('#il-repeat-password')?.value,btn=$('#il-password-save');if(!owner||!ilAuthPasswordValid(a,b))return toast('Gebruik minstens 12 tekens en twee identieke wachtwoorden.');if(!recovery&&AUTH.state!=='ok')return;
 IL_AUTH_BUSY=true;if(btn)btn.disabled=true;
 try{const {data,error}=await SB.auth.getUser();if(error||data?.user?.id!==owner||!ilAuthVerified(data.user))throw Error('Bevestig eerst je e-mailadres en controleer je account.');const result=await SB.auth.updateUser({password:a});if(result.error||result.data?.user?.id!==owner)throw result.error||Error('Wachtwoord niet bevestigd');if(recovery){IL_RECOVERY_UID=null;ilAuthClearRedirect();render()}else{closeModal();ilAccountOpen()}toast('Wachtwoord opgeslagen. Test je persoonlijke login op een tweede toestel.')}
 catch(e){toast('Niet opgeslagen: '+ilAuthError(e))}
 finally{IL_AUTH_BUSY=false;if(btn)btn.disabled=false}
}
async function ilAuthCancelRecovery(){if(IL_AUTH_BUSY)return;if(await signOut()){IL_RECOVERY_UID=null;ilAuthClearRedirect();render()}}
async function ilAccountOpen(){
 if(!SB||AUTH.state!=='ok')return;const owner=AUTH.id;
 modal('<div class="il-account"><h3>Persoonlijk account</h3><p class="mut">Account controleren…</p><button class="btn sec big" onclick="settings()">Terug</button></div>');
 try{const {data,error}=await SB.auth.getUser();if(error||data?.user?.id!==owner||AUTH.id!==owner||AUTH.state!=='ok')throw error||Error('Account niet bevestigd');const u=data.user;
  const header='<div class="il-account"><h3>Persoonlijk account</h3><b>'+esc(myName())+'</b><p class="mut">'+esc(roleName(AUTH.role))+' · Bestaande gebruikers-ID blijft behouden.</p>';
  const footer='<button class="btn sec big" onclick="settings()">Terug naar instellingen</button></div>';
  if(ilAuthVerified(u)){modal(header+'<div class="card"><b>Persoonlijk account actief</b><p>'+esc(u.email)+'</p><p class="mut">Stel je wachtwoord in en test inloggen op een tweede toestel voordat je hier uitlogt.</p></div><button class="btn big" onclick="modal(ilAuthPasswordMarkup(false))">Wachtwoord instellen / wijzigen</button>'+footer);return}
  if(!u.is_anonymous&&!u.new_email){modal(header+'<p class="mut">Dit account heeft nog geen bevestigd e-mailadres. Controleer je bevestigingsmail of vraag management om hulp.</p><button class="btn sec big" onclick="ilAccountOpen()">Bevestiging controleren</button>'+footer);return}
  modal(header+'<p>Stap 1 van 2: koppel je persoonlijke e-mailadres aan dit account. Je functie, gebruikers-ID en opdrachten veranderen niet.</p>'+(u.new_email?'<p class="mut">Bevestiging aangevraagd voor '+esc(u.new_email)+'. Open de mail en kom terug naar dit scherm.</p>':'')+'<form onsubmit="event.preventDefault();ilAuthLinkEmail()"><label for="il-link-email">E-mailadres</label><input id="il-link-email" type="email" autocomplete="email" required value="'+esc(u.new_email||u.email||'')+'"><button id="il-link-send" class="btn big">Bevestigingsmail versturen</button></form><button class="btn sec big" onclick="ilAccountOpen()">Ik heb mijn e-mail bevestigd</button><p class="mut">Log niet uit totdat de koppeling én het wachtwoord op een tweede toestel getest zijn.</p>'+footer);
 }catch(e){if(AUTH.id===owner)modal('<div class="il-account"><h3>Account niet beschikbaar</h3><p class="mut">'+esc(ilAuthError(e))+'</p><button class="btn sec big" onclick="ilAccountOpen()">Opnieuw proberen</button><button class="btn sec big" onclick="settings()">Terug</button></div>')}
}
async function ilAuthLinkEmail(){
 if(IL_AUTH_BUSY||AUTH.state!=='ok'||!SB)return;const owner=AUTH.id,email=ilAuthEmail($('#il-link-email')?.value),btn=$('#il-link-send');if(!email)return;IL_AUTH_BUSY=true;btn.disabled=true;
 try{const {data,error}=await SB.auth.getUser();if(error||data?.user?.id!==owner||ilAuthVerified(data.user)||!data.user.is_anonymous&&!data.user.new_email)throw error||Error('Gebruik je bestaande anonieme account.');const result=await SB.auth.updateUser({email},{emailRedirectTo:ilAuthRedirect('link')});if(result.error||result.data?.user?.id!==owner)throw result.error||Error('Koppeling niet bevestigd');toast('Bevestigingsmail aangevraagd. Open de mail en controleer daarna je account.');if(AUTH.id===owner)ilAccountOpen()}
 catch(e){toast('Koppeling niet bevestigd: '+ilAuthError(e))}
 finally{IL_AUTH_BUSY=false;btn.disabled=false}
}
function ilAuthUnapprovedMarkup(){return '<div class="card il-account"><h3>Geen actieve toegang</h3><p class="mut">Dit persoonlijke account is niet actief in InfraLink. Management moet de toegang controleren. Je functie kan niet met een toegangscode worden gewijzigd.</p><button class="btn sec big" onclick="signOut()">Uitloggen</button></div>'}
