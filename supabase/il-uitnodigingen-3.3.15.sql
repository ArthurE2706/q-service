-- InfraLink 3.3.15: invitation-only account registration.
-- Run after 3.3.14 and only once your own personal management login has been tested.
-- Exactly one confirmed, password-enabled management account is required on first installation.
-- Existing members and Auth accounts are NOT deleted by this migration.
begin;
create table if not exists public.il_account_owner(
 singleton boolean primary key default true check(singleton),
 user_id uuid not null unique
);
alter table public.il_account_owner enable row level security;
revoke all on public.il_account_owner from public,anon,authenticated;
do $owner$
declare ids uuid[]; chosen uuid;
begin
 select user_id into chosen from public.il_account_owner where singleton;
 if chosen is null then
  select array_agg(u.id) into ids
  from auth.users u join public.members m on m.id=u.id::text
  where m.data->>'role'='beheerder' and m.data->>'status'='approved'
   and u.is_anonymous is false and u.email_confirmed_at is not null
   and nullif(u.email,'') is not null and nullif(u.encrypted_password,'') is not null;
  if coalesce(cardinality(ids),0)<>1 then
   raise exception 'Er moet exact een bevestigd persoonlijk managementaccount zijn. Geen wijzigingen uitgevoerd. Controleer Authentication > Users en public.members.';
  end if;
  insert into public.il_account_owner(singleton,user_id) values(true,ids[1]);
 elsif not exists(select 1 from auth.users u join public.members m on m.id=u.id::text
  where u.id=chosen and u.is_anonymous is false and u.email_confirmed_at is not null
  and nullif(u.encrypted_password,'') is not null and m.data->>'role'='beheerder' and m.data->>'status'='approved') then
  raise exception 'Beschermd hoofdbeheeraccount niet actief; geen wijzigingen';
 end if;
end;
$owner$;
create table if not exists public.il_account_invites(
 id uuid primary key default gen_random_uuid(),
 token_hash bytea not null unique,
 role text not null check(role in ('beheerder','werfleider','uitvoerder','zelfstandige')),
 created_by uuid not null,
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '7 days'),
 claimed_by uuid unique,
 claimed_at timestamptz,
 claimed_email text,
 claimed_name text,
 claimed_tel text,
 accepted_at timestamptz,
 revoked_at timestamptz
);
alter table public.il_account_invites enable row level security;
revoke all on public.il_account_invites from public,anon,authenticated;
create or replace function public.il_account_admin() returns boolean
language sql stable security definer set search_path=public,pg_temp as $admin$
 select coalesce(public.is_beheer(),false) and exists(
  select 1 from auth.users u where u.id=auth.uid() and u.is_anonymous is false
   and u.email_confirmed_at is not null and nullif(u.encrypted_password,'') is not null
 );
$admin$;
create or replace function public.il_invite_create(p_role text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $create$
declare token text; invite public.il_account_invites%rowtype;
begin
 if not public.il_account_admin() then raise exception 'Geen managementrechten';end if;
 if not coalesce(p_role in ('beheerder','werfleider','uitvoerder','zelfstandige'),false) then raise exception 'Ongeldige functie';end if;
 token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 insert into public.il_account_invites(token_hash,role,created_by) values(sha256(convert_to(token,'UTF8')),p_role,auth.uid()) returning * into invite;
 return jsonb_build_object('id',invite.id,'token',token,'role',invite.role,'expires_at',invite.expires_at);
end;
$create$;
create or replace function public.il_invite_preview(p_token text) returns jsonb
language sql stable security definer set search_path=public,pg_temp as $preview$
 select jsonb_build_object('role',i.role,'expires_at',i.expires_at)
 from public.il_account_invites i where p_token ~ '^[0-9a-f]{64}$'
 and i.token_hash=sha256(convert_to(p_token,'UTF8'))
 and i.claimed_by is null and i.revoked_at is null and i.accepted_at is null and i.expires_at>now();
$preview$;
create or replace function public.il_invite_revoke(p_id uuid) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $revoke$
begin
 if not public.il_account_admin() then raise exception 'Geen managementrechten';end if;
 update public.il_account_invites set revoked_at=now() where id=p_id and accepted_at is null and revoked_at is null and expires_at>now();
 return found;
end;
$revoke$;
-- Enforce the invitation at the Auth INSERT, not only in the browser.
-- A successful claim reserves the link atomically; concurrent signups cannot both claim it.
create or replace function public.il_invite_claim_user() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $claim$
declare token text:=new.raw_user_meta_data->>'il_invite'; first_name text:=btrim(coalesce(new.raw_user_meta_data->>'il_first',''));last_name text:=btrim(coalesce(new.raw_user_meta_data->>'il_last',''));tel text:=coalesce(new.raw_user_meta_data->>'il_tel',''); mail text:=lower(btrim(coalesce(new.email,'')));
begin
 if new.is_anonymous is distinct from false or not coalesce(token ~ '^[0-9a-f]{64}$',false) or length(mail)=0
  or length(first_name) not between 1 and 60 or length(last_name) not between 1 and 60 or tel !~ '^[0-9]{8,15}$' then
  raise exception 'Geldige InfraLink-uitnodiging en persoonsgegevens vereist';
 end if;
 update public.il_account_invites set claimed_by=new.id,claimed_at=now(),claimed_email=mail,claimed_name=first_name||' '||last_name,claimed_tel=tel
 where token_hash=sha256(convert_to(token,'UTF8')) and claimed_by is null and accepted_at is null and revoked_at is null and expires_at>now();
 if not found then raise exception 'Uitnodiging ongeldig, gebruikt of verlopen';end if;
 -- Never retain the bearer secret in Auth user metadata.
 new.raw_user_meta_data:=coalesce(new.raw_user_meta_data,'{}'::jsonb)-'il_invite';
 return new;
end;
$claim$;
drop trigger if exists il_invite_claim_user on auth.users;
create trigger il_invite_claim_user before insert on auth.users for each row execute function public.il_invite_claim_user();
-- No membership is created before email confirmation.
create or replace function public.il_invite_activate_user() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $activate$
declare invite public.il_account_invites%rowtype;
begin
 if new.is_anonymous is distinct from false or new.email_confirmed_at is null then return new;end if;
 if tg_op='UPDATE' then
  if old.email_confirmed_at is not null then return new;end if;
 end if;
 select * into invite from public.il_account_invites where claimed_by=new.id and accepted_at is null and revoked_at is null and expires_at>now() for update;
 if not found then return new;end if;
 if lower(btrim(coalesce(new.email,''))) is distinct from invite.claimed_email then return new;end if;
 insert into public.members(id,data) values(new.id::text,jsonb_build_object('status','approved','role',invite.role,'naam',invite.claimed_name,'tel',invite.claimed_tel,'aangevraagd',floor(extract(epoch from now())*1000)::bigint,'ilInviteId',invite.id::text));
 update public.il_account_invites set accepted_at=now() where id=invite.id;
 return new;
end;
$activate$;
drop trigger if exists il_invite_activate_user on auth.users;
create trigger il_invite_activate_user after insert or update of email_confirmed_at on auth.users for each row execute function public.il_invite_activate_user();
-- Protect the verified owner at both the membership and Auth levels.
create or replace function public.il_protect_account_owner() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $protect$
begin
 if exists(select 1 from public.il_account_owner o where o.user_id::text=old.id::text) then
  if tg_op='DELETE' then raise exception 'Het hoofdbeheeraccount mag niet verwijderd worden';end if;
  if new.id is distinct from old.id or new.data->>'role' is distinct from 'beheerder' or new.data->>'status' is distinct from 'approved' then raise exception 'Het hoofdbeheeraccount mag niet geblokkeerd of gedegradeerd worden';end if;
 end if;
 if tg_op='DELETE' then return old;end if;return new;
end;
$protect$;
drop trigger if exists il_protect_account_owner on public.members;
create trigger il_protect_account_owner before update or delete on public.members for each row execute function public.il_protect_account_owner();
create or replace function public.il_protect_auth_owner() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $protect_auth$
begin
 if exists(select 1 from public.il_account_owner where user_id=old.id) then raise exception 'Het hoofdbeheeraccount mag niet verwijderd worden';end if;
 return old;
end;
$protect_auth$;
drop trigger if exists il_protect_auth_owner on auth.users;
create trigger il_protect_auth_owner before delete on auth.users for each row execute function public.il_protect_auth_owner();
create or replace function public.il_accounts_admin() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $list$
declare members jsonb; invites jsonb;
begin
 if not public.il_account_admin() then raise exception 'Geen managementrechten';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'name',m.data->>'naam','role',m.data->>'role','status',m.data->>'status','email',u.email,'tel',m.data->>'tel','verified',coalesce(u.is_anonymous is false and u.email_confirmed_at is not null and nullif(u.encrypted_password,'') is not null,false),'protected',o.user_id is not null) order by (o.user_id is not null) desc,m.data->>'naam',m.id),'[]'::jsonb) into members
 from public.members m left join auth.users u on u.id::text=m.id left join public.il_account_owner o on o.user_id::text=m.id;
 select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'role',i.role,'expires_at',i.expires_at,'email',i.claimed_email,'status',case when i.accepted_at is not null then 'accepted' when i.revoked_at is not null then 'revoked' when i.expires_at<=now() then 'expired' when i.claimed_by is not null then 'claimed' else 'pending' end) order by i.created_at desc),'[]'::jsonb) into invites
 from public.il_account_invites i;
 return jsonb_build_object('members',members,'invites',invites);
end;
$list$;
create or replace function public.il_account_update(p_id text,p_role text,p_active boolean) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $update$
declare m jsonb;
begin
 if not public.il_account_admin() or p_id is null or p_id=auth.uid()::text then raise exception 'Geen rechten om dit account aan te passen';end if;
 if exists(select 1 from public.il_account_owner where user_id::text=p_id) then raise exception 'Hoofdbeheeraccount beschermd';end if;
 if p_role is not null and p_role not in ('beheerder','werfleider','uitvoerder','zelfstandige') then raise exception 'Ongeldige functie';end if;
 if not exists(select 1 from auth.users u where u.id::text=p_id and u.is_anonymous is false and u.email_confirmed_at is not null and nullif(u.encrypted_password,'') is not null) then raise exception 'Geen bevestigd persoonlijk account';end if;
 select data into m from public.members where id=p_id for update;
 if not found then return false;end if;
 update public.members set data=data||jsonb_strip_nulls(jsonb_build_object('role',p_role,'status',case when p_active is null then null when p_active then 'approved' else 'blocked' end,'beslist',floor(extract(epoch from now())*1000)::bigint,'door',auth.uid()::text)),updated_at=now() where id=p_id;
 return found;
end;
$update$;
-- Legacy code access is disabled server-side, including old clients.
create or replace function public.redeem_code(c text,n text) returns text
language sql security definer set search_path=public,pg_temp as $disabled$ select 'ongeldig'::text; $disabled$;
revoke all on function public.redeem_code(text,text) from public,anon,authenticated;
revoke all on function public.list_codes() from public,anon,authenticated;
revoke all on function public.set_code(text,text) from public,anon,authenticated;
revoke all on function public.il_account_admin() from public,anon,authenticated;
revoke all on function public.il_invite_claim_user() from public,anon,authenticated;
revoke all on function public.il_invite_activate_user() from public,anon,authenticated;
revoke all on function public.il_protect_account_owner() from public,anon,authenticated;
revoke all on function public.il_protect_auth_owner() from public,anon,authenticated;
revoke all on function public.il_invite_create(text) from public,anon,authenticated;
revoke all on function public.il_invite_preview(text) from public,anon,authenticated;
revoke all on function public.il_invite_revoke(uuid) from public,anon,authenticated;
revoke all on function public.il_accounts_admin() from public,anon,authenticated;
revoke all on function public.il_account_update(text,text,boolean) from public,anon,authenticated;
grant execute on function public.il_invite_preview(text) to anon,authenticated;
grant execute on function public.il_invite_create(text),public.il_invite_revoke(uuid),public.il_accounts_admin(),public.il_account_update(text,text,boolean) to authenticated;
commit;
select m.id,m.data->>'naam' as beschermd_management,u.email
from public.il_account_owner o join public.members m on m.id=o.user_id::text join auth.users u on u.id=o.user_id;
