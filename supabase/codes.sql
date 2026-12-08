-- Q Service – inloggen met een toegangscode (idempotent: veilig om meerdere keren uit te voeren)
-- Vereist: Supabase > Authentication > Sign In / Providers > "Allow anonymous sign-ins" = AAN.

-- Codes staan in een tabel die de app niet kan lezen. Alleen de functie hieronder (security definer) controleert ze.
create table if not exists public.access_codes (
  code  text primary key,
  role  text not null check (role in ('beheerder','medewerker')),
  label text
);
create table if not exists public.code_attempts (
  id  bigserial primary key,
  at  timestamptz not null default now(),
  uid uuid,
  ok  boolean not null
);
alter table public.access_codes  enable row level security;
alter table public.code_attempts enable row level security;
revoke all on public.access_codes, public.code_attempts from anon, authenticated;

-- Code inwisselen: geeft 'beheerder', 'medewerker', 'ongeldig' of 'geblokkeerd' terug.
-- Bescherming tegen gokken: na 10 foute pogingen in 10 minuten (voor iedereen samen) is inloggen 10 minuten geblokkeerd.
create or replace function public.redeem_code(c text, n text) returns text
  language plpgsql security definer set search_path = public as $$
declare r text; fails int;
begin
  if auth.uid() is null then return 'ongeldig'; end if;
  delete from public.code_attempts where at < now() - interval '1 day';
  select count(*) into fails from public.code_attempts where at > now() - interval '10 minutes' and not ok;
  if fails >= 10 then return 'geblokkeerd'; end if;
  select role into r from public.access_codes where code = btrim(coalesce(c,''));
  if r is null then
    insert into public.code_attempts(uid, ok) values (auth.uid(), false);
    return 'ongeldig';
  end if;
  insert into public.members(id, data)
    values (auth.uid()::text, jsonb_build_object('status','approved','role',r,'naam',left(btrim(coalesce(n,'')),60),'aangevraagd',(extract(epoch from now())*1000)::bigint))
  on conflict (id) do update
    set data = public.members.data || jsonb_build_object('status','approved','role',r,'naam',left(btrim(coalesce(n,'')),60)), updated_at = now();
  insert into public.code_attempts(uid, ok) values (auth.uid(), true);
  return r;
end $$;
revoke all on function public.redeem_code(text, text) from public, anon;
grant execute on function public.redeem_code(text, text) to authenticated;

-- Leden worden voortaan enkel via een code aangemaakt: zelf een lid aanmaken of herstellen kan niet meer.
drop policy if exists members_insert on public.members;
drop policy if exists members_update_self on public.members;
