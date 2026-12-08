-- Q Service – databaseschema voor Supabase
-- Plak dit in Supabase > SQL Editor > New query en klik op Run.

create table if not exists public.members  (id text primary key, data jsonb not null default '{}', updated_at timestamptz not null default now());
create table if not exists public.projects (id text primary key, data jsonb not null default '{}', updated_at timestamptz not null default now());
create table if not exists public.items    (id text primary key, data jsonb not null default '{}', updated_at timestamptz not null default now());
create index if not exists items_pid_idx  on public.items ((data->>'pid'));
create index if not exists items_door_idx on public.items ((data->>'door'));

alter table public.members  enable row level security;
alter table public.projects enable row level security;
alter table public.items    enable row level security;

-- Hulpfuncties (security definer, zodat de policies elkaar niet in een lus aanroepen)
create or replace function public.is_member() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved') $$;

create or replace function public.is_beheer() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved' and data->>'role' = 'beheerder') $$;

-- Samenvoegen van velden in een document zonder de rest te overschrijven
create or replace function public.patch_doc(tbl text, did text, p jsonb) returns integer
  language plpgsql security invoker set search_path = public as $$
declare n integer;
begin
  if tbl not in ('members','projects','items') then raise exception 'ongeldige tabel'; end if;
  execute format('update public.%I set data = data || $1, updated_at = now() where id = $2', tbl) using p, did;
  get diagnostics n = row_count;
  return n;
end $$;

-- LEDEN: iedereen ziet enkel zichzelf, uitvoerders zien alles
drop policy if exists members_select on public.members;
create policy members_select on public.members for select to authenticated
  using (id = auth.uid()::text or public.is_beheer());
drop policy if exists members_insert on public.members;
create policy members_insert on public.members for insert to authenticated
  with check (id = auth.uid()::text and data->>'status' = 'pending' and data->>'role' = 'medewerker');
drop policy if exists members_update_admin on public.members;
create policy members_update_admin on public.members for update to authenticated
  using (public.is_beheer()) with check (public.is_beheer());
drop policy if exists members_update_self on public.members;
create policy members_update_self on public.members for update to authenticated
  using (id = auth.uid()::text and data->>'status' = 'rejected')
  with check (id = auth.uid()::text and data->>'status' = 'pending' and data->>'role' = 'medewerker');
drop policy if exists members_delete on public.members;
create policy members_delete on public.members for delete to authenticated
  using (public.is_beheer());

-- PROJECTEN: goedgekeurde leden lezen en maken, uitvoerders wijzigen en verwijderen
drop policy if exists projects_select on public.projects;
create policy projects_select on public.projects for select to authenticated using (public.is_member());
drop policy if exists projects_insert on public.projects;
create policy projects_insert on public.projects for insert to authenticated with check (public.is_member());
drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
  using (public.is_beheer()) with check (public.is_beheer());
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated using (public.is_beheer());

-- OPDRACHTEN/FOTO'S: de betonploeg ziet en maakt enkel haar eigen aanvragen
drop policy if exists items_select on public.items;
create policy items_select on public.items for select to authenticated
  using (public.is_beheer() or (public.is_member() and data->>'door' = auth.uid()::text));
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (public.is_member() and data->>'door' = auth.uid()::text);
drop policy if exists items_update on public.items;
create policy items_update on public.items for update to authenticated
  using (public.is_beheer() or (public.is_member() and data->>'door' = auth.uid()::text))
  with check (public.is_beheer() or (public.is_member() and data->>'door' = auth.uid()::text
              and coalesce((data->>'gedaan')::boolean, false) = false));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.is_beheer());

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.members, public.projects, public.items to authenticated;
grant execute on function public.patch_doc(text, text, jsonb) to authenticated;
revoke all on public.members, public.projects, public.items from anon;

-- Live updates
do $$ begin
  begin alter publication supabase_realtime add table public.members;  exception when others then null; end;
  begin alter publication supabase_realtime add table public.projects; exception when others then null; end;
  begin alter publication supabase_realtime add table public.items;    exception when others then null; end;
end $$;

-- EERSTE UITVOERDER (eenmalig, nadat die zich in de app heeft geregistreerd en een keer ingelogd is):
--   update public.members
--      set data = data || '{"status":"approved","role":"beheerder"}'
--    where id = (select id::text from auth.users where email = 'quinten@jouwdomein.be');
