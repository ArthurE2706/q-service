-- ONE-TIME reset of old accounts. Run ONLY before issuing any new invitations.
-- First verify that the protected account printed by migration 3.3.15 is YOUR account.
-- Make a database backup. This irreversibly deletes all other Auth users and members.
-- No projects, items, machines, storage files, or work records are explicitly deleted.
begin;
do $reset$
declare owner_id uuid;
begin
 if to_regclass('public.il_account_owner') is null then raise exception 'Installeer eerst migratie 3.3.15';end if;
 lock table public.il_account_invites in share row exclusive mode;
 select user_id into owner_id from public.il_account_owner where singleton;
 if owner_id is null or not exists(select 1 from auth.users u join public.members m on m.id=u.id::text where u.id=owner_id and u.is_anonymous is false and u.email_confirmed_at is not null and nullif(u.encrypted_password,'') is not null and m.data->>'role'='beheerder' and m.data->>'status'='approved') then raise exception 'Geen bevestigd beschermd managementaccount';end if;
 if exists(select 1 from public.il_account_invites) then raise exception 'Er bestaan al uitnodigingen. Reset afgebroken om nieuwe accounts te beschermen.';end if;
 delete from public.members where id<>owner_id::text;
 delete from auth.users where id<>owner_id;
end;
$reset$;
commit;
select m.id,m.data->>'naam' as naam,m.data->>'role' as functie,u.email
from public.members m left join auth.users u on u.id::text=m.id;
