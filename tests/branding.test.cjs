const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const read=p=>fs.readFileSync(path.join(__dirname,'..',p),'utf8'),html=read('index.html'),auth=read('js/il-auth.js'),invite=read('js/il-invitations.js');
test('branding matches product scope',()=>{assert.ok(html.includes('InfraLink | Projectbeheer &amp; planning'));assert.ok(html.includes('Projecten. Planning. Uitvoering.'));assert.ok(!html.includes('Werfopvolging voor boren, voegwerk en signalisatie'));assert.equal(JSON.parse(read('manifest.webmanifest')).name,'InfraLink')});
test('public domain is configurable without redirecting the auth callback cross-origin',()=>{
 const f=new Function('location','window',auth+';return {url:ilPublicAppUrl,redirect:ilAuthRedirect}')({origin:'https://old.example',pathname:'/'},{QS_CONFIG:{publicAppUrl:'https://new.example/'}});
 assert.equal(f.url(),'https://new.example/');assert.equal(f.redirect('invite'),'https://old.example/?il-auth=invite');
 const g=new Function('location','window',auth+';return ilPublicAppUrl')({origin:'https://old.example',pathname:'/'},{QS_CONFIG:{publicAppUrl:'http://unsafe.example'}});
 assert.equal(g(),'https://old.example/');
});
test('invitation keeps validated single-use token and branded share message',()=>{
 const f=new Function('location','ilPublicAppUrl',invite+';return {link:ilInviteLink,message:ilInviteMessage}')({hash:''},()=> 'https://app.example/');
 const token='a'.repeat(64),link=f.link(token);assert.equal(link,'https://app.example/#invite='+token);assert.ok(f.message(link).includes(link));assert.ok(f.message(link).includes('InfraLink'));assert.throws(()=>f.link('bad'));
});
