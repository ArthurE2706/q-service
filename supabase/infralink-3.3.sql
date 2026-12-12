-- InfraLink 3.3 — single upgrade for existing installations.
-- BACK UP database + Storage first. Test on a clone. Run the entire file once.
-- Earlier base/auth/role migrations are prerequisites, not replayed.
-- The four additive modules below are refreshed atomically; no projects,
-- members, access codes, costs, files, rental records or historical items deleted.
begin;
do $il_preflight$
begin
 if to_regclass('public.items') is null or to_regclass('public.projects') is null or to_regclass('public.members') is null
 or to_regprocedure('public.is_member()') is null or to_regprocedure('public.is_beheer()') is null
 or to_regprocedure('public.is_leiding()') is null or to_regprocedure('public.member_roster()') is null
 or to_regprocedure('public.patch_doc(text,text,jsonb)') is null then
  raise exception 'Basismigraties ontbreken; update 3.3 is gestopt';
 end if;
 if not exists(select 1 from storage.buckets where id='fotos') then raise exception 'Foto-opslag ontbreekt; update 3.3 is gestopt'; end if;
end;
$il_preflight$;

-- Finance
-- Q Service 1.7: private additional costs, only approved leadership.
-- Prerequisite: existing schema / alles.sql, including public.is_leiding().
-- Apply in Supabase SQL Editor on the intended database after backup.

-- Existing installations may have items.id without a primary/unique key.
-- PostgreSQL requires a non-partial, immediate unique index for a foreign key.
-- Never delete or rewrite existing items to make the migration succeed.
do $qs_check$
declare
  item_id_att smallint;
begin
  select attnum into item_id_att
  from pg_catalog.pg_attribute
  where attrelid = 'public.items'::regclass
    and attname = 'id' and not attisdropped;

  if item_id_att is null then
    raise exception 'Q Service: public.items.id ontbreekt; controleer het databaseschema.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_index i
    where i.indrelid = 'public.items'::regclass
      and i.indisunique and i.indisvalid and i.indisready and i.indimmediate
      and i.indpred is null and i.indexprs is null
      and i.indnkeyatts = 1 and i.indkey[0] = item_id_att
  ) then
    if exists (select 1 from public.items where id is null) then
      raise exception 'Q Service: items.id bevat NULL-waarden. Migratie gestopt zonder gegevens te wijzigen.';
    end if;
    if exists (select 1 from public.items group by id having count(*) > 1) then
      raise exception 'Q Service: items.id bevat dubbele waarden. Migratie gestopt zonder gegevens te wijzigen.';
    end if;
    -- The unique index also checks for duplicates created by concurrent writes.
    create unique index qs_items_id_unique on public.items (id);
  end if;
end;
$qs_check$;

create table if not exists public.qs_costs (
  item_id text primary key references public.items(id) on delete cascade,
  materiaal numeric(12,2) check (materiaal >= 0 and materiaal <= 999999999),
  machine numeric(12,2) check (machine >= 0 and machine <= 999999999),
  transport numeric(12,2) check (transport >= 0 and transport <= 999999999),
  overig numeric(12,2) check (overig >= 0 and overig <= 999999999),
  omzet numeric(12,2) check (omzet >= 0 and omzet <= 999999999),
  updated_at timestamptz not null default now(),
  updated_by uuid not null default auth.uid()
);
alter table public.qs_costs enable row level security;
revoke all on public.qs_costs from public, anon, authenticated;
grant select,insert,update on public.qs_costs to authenticated;
drop policy if exists qs_costs_select on public.qs_costs;
create policy qs_costs_select on public.qs_costs for select to authenticated using (public.is_leiding());
drop policy if exists qs_costs_insert on public.qs_costs;
create policy qs_costs_insert on public.qs_costs for insert to authenticated with check (
  public.is_leiding() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak')
);
drop policy if exists qs_costs_update on public.qs_costs;
create policy qs_costs_update on public.qs_costs for update to authenticated using (public.is_leiding()) with check (
  public.is_leiding() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak')
);

-- Verify as a leiding role and an uitvoerder before entering real financial data.
-- Do not run broad reset scripts just to install this table.

-- Project documents
-- Q Service 2.1 — private algemene projectdocumenten.
-- Vereist bestaande members/projects/items tabellen. Geen wijzigingen aan bestaande rijen.
-- Voer uit via Supabase SQL Editor na back-up; test met leiding en uitvoerder.

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('qs-project-docs','qs-project-docs',false,52428800,array[
  'application/pdf','application/zip','image/jpeg','image/png','image/webp',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/octet-stream','text/plain'
])
on conflict (id) do update set public=false,file_size_limit=52428800,allowed_mime_types=excluded.allowed_mime_types;

-- Verify membership and project existence without relying on broad legacy items RLS.
-- For an executor, only an assignment to their actual auth.uid() grants access.
create or replace function public.qs_project_doc_access(project_id text, write_access boolean)
returns boolean language sql stable security definer set search_path = ''
as $qs_docs$
  select auth.uid() is not null
    and project_id is not null
    and exists (
      select 1 from public.projects p
      where p.id=project_id and coalesce(p.data->>'verwijderd','false')<>'true'
    )
    and exists (
      select 1 from public.members m
      where m.id=auth.uid()::text and m.data->>'status'='approved'
        and (
          m.data->>'role' in ('beheerder','werfleider','medewerker')
          or (
            not write_access and m.data->>'role' in ('uitvoerder','zelfstandige')
            and exists(select 1 from public.items i
              where i.data->>'pid'=project_id and i.data->>'kind'='vak'
                and i.data->>'genomen'=auth.uid()::text and coalesce(i.data->>'ilRetired','false')<>'true' and i.data->>'qsDeletedAt' is null)
          )
        )
    );
$qs_docs$;
revoke all on function public.qs_project_doc_access(text,boolean) from public,anon;
grant execute on function public.qs_project_doc_access(text,boolean) to authenticated;

-- Restrictive policies also constrain any older permissive storage policies.
drop policy if exists qs_pd_read_guard on storage.objects;
create policy qs_pd_read_guard on storage.objects as restrictive for select to authenticated
using (bucket_id<>'qs-project-docs' or public.qs_project_doc_access((storage.foldername(name))[1],false));
drop policy if exists qs_pd_read on storage.objects;
create policy qs_pd_read on storage.objects for select to authenticated
using (bucket_id='qs-project-docs' and public.qs_project_doc_access((storage.foldername(name))[1],false));

drop policy if exists qs_pd_insert_guard on storage.objects;
create policy qs_pd_insert_guard on storage.objects as restrictive for insert to authenticated
with check (bucket_id<>'qs-project-docs' or (
  cardinality(storage.foldername(name))=1
  and public.qs_project_doc_access((storage.foldername(name))[1],true)
));
drop policy if exists qs_pd_insert on storage.objects;
create policy qs_pd_insert on storage.objects for insert to authenticated
with check (bucket_id='qs-project-docs' and cardinality(storage.foldername(name))=1
  and public.qs_project_doc_access((storage.foldername(name))[1],true));

drop policy if exists qs_pd_delete_guard on storage.objects;
create policy qs_pd_delete_guard on storage.objects as restrictive for delete to authenticated
using (bucket_id<>'qs-project-docs' or public.qs_project_doc_access((storage.foldername(name))[1],true));
drop policy if exists qs_pd_delete on storage.objects;
create policy qs_pd_delete on storage.objects for delete to authenticated
using (bucket_id='qs-project-docs' and public.qs_project_doc_access((storage.foldername(name))[1],true));

-- No overwrites/moves by clients; replacement is a new object (version retained).
drop policy if exists qs_pd_no_update on storage.objects;
create policy qs_pd_no_update on storage.objects as restrictive for update to authenticated
using (bucket_id<>'qs-project-docs') with check (bucket_id<>'qs-project-docs');

drop policy if exists qs_pd_no_anon on storage.objects;
create policy qs_pd_no_anon on storage.objects as restrictive for all to anon
using (bucket_id<>'qs-project-docs') with check (bucket_id<>'qs-project-docs');

-- Verify storage list/download with actual assigned and unassigned executor accounts.
-- No public URLs; keep a separate backup of this bucket.

-- Concept planning
-- Q Service 2.7: private shared draft planning, transactional publication.
-- Run in Supabase SQL Editor after backup. Existing assignments are unchanged.

do $qs_id$
begin
 if exists(select 1 from public.items where id is null) or exists(select id from public.items group by id having count(*)>1) then raise exception 'Dubbele of lege opdracht-ID; migratie gestopt'; end if;
end;
$qs_id$;
create unique index if not exists qs_plan_items_id_unique on public.items(id);
create table if not exists public.qs_plan_drafts (
 item_id text primary key,
 action text not null check (action in ('update','create','delete')),
 patch jsonb not null,
 expected jsonb not null,
 revision text not null,
 updated_at timestamptz not null default now()
);
alter table public.qs_plan_drafts enable row level security;
revoke all on public.qs_plan_drafts from public,anon,authenticated;
grant select on public.qs_plan_drafts to authenticated;
drop policy if exists qs_plan_admin_read on public.qs_plan_drafts;
create policy qs_plan_admin_read on public.qs_plan_drafts for select to authenticated using (public.is_beheer());

-- Expected values treat absent JSON keys like JSON null (same as the app).
create or replace function public.qs_plan_matches(p_data jsonb,p_expected jsonb) returns boolean
language sql immutable set search_path=public as $qs_match$
 select not exists(select 1 from jsonb_each(p_expected) e where coalesce(p_data->e.key,'null'::jsonb) is distinct from e.value)
$qs_match$;

create or replace function public.qs_stage_plan(p_id text,p_action text,p_patch jsonb,p_expected jsonb,p_revision text)
returns jsonb language plpgsql security definer set search_path=public as $qs_stage$
declare d public.qs_plan_drafts%rowtype; cur jsonb; rev text; merged jsonb;
begin
 if not public.is_beheer() then raise exception 'Alleen management maakt de planning'; end if;
 if p_id is null or length(p_id)>200 or p_action is null or p_patch is null or p_expected is null or p_action not in ('update','create','delete') or jsonb_typeof(p_patch)<>'object' or jsonb_typeof(p_expected)<>'object' then raise exception 'Ongeldige conceptwijziging'; end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 select * into d from public.qs_plan_drafts where item_id=p_id;
 if d.revision is distinct from p_revision then raise exception 'Concept intussen gewijzigd'; end if;
 select data into cur from public.items where id=p_id for update;
 if p_action='create' then
   if cur is not null or (d.revision is not null and d.action<>'create') or p_patch->>'kind' is distinct from 'plan' or nullif(btrim(p_patch->>'titel'),'') is null then raise exception 'Ongeldige agendaopdracht'; end if;
   if exists(select 1 from jsonb_object_keys(p_patch) k where k not in ('kind','titel','datum','uur','pid','nota','gedaan','tijd','door','voor','voorNaam','volg','doorNaam')) then raise exception 'Ongeldige agendavelden'; end if;
   if p_patch->>'door' is distinct from auth.uid()::text and d.revision is null then raise exception 'Ongeldige auteur'; end if;
   merged:=p_patch;
 else
   if cur is null or cur->>'kind' not in ('vak','plan') or coalesce(cur->>'gedaan','false')='true' or cur->>'qsDeletedAt' is not null or cur->>'ilRetired'='true' or (cur->>'startOp' is not null and cur->>'eindOp' is null) then raise exception 'Opdracht niet beschikbaar of in uitvoering'; end if;
   if not public.qs_plan_matches(cur,p_expected) then raise exception 'Opdracht intussen gewijzigd'; end if;
   if d.revision is not null and not public.qs_plan_matches(cur,d.expected) then raise exception 'Verwerp verouderde conceptwijziging eerst'; end if;
   if p_action='delete' and cur->>'kind'<>'plan' then raise exception 'Alleen agendaopdracht kan hier verwijderd worden'; end if;
   if exists(select 1 from jsonb_object_keys(p_patch) k where k not in ('genomen','genomenNaam','genomenOp','gepland','toegewezenDoor','toegewezenNaam','volg','ingeschreven','inschrGezien','datum','voor','voorNaam','uur','qsHold','qsHoldReason','qsReplanRequested','terugGezien')) then raise exception 'Ongeldige planningsvelden'; end if;
   if p_patch ?| array['qsHold','qsHoldReason','qsReplanRequested','terugGezien'] then
      if cur->>'qsReplanRequested' is distinct from 'true' or p_patch->>'qsHold' is not null or p_patch->>'qsHoldReason' is not null or p_patch->>'qsReplanRequested' is distinct from 'false' or p_patch->>'terugGezien' is distinct from 'true' then raise exception 'Ongeldige herplanning'; end if;
   end if;
   merged:=case when p_action='delete' then '{}'::jsonb else coalesce(d.patch,'{}'::jsonb)||p_patch end;
 end if;
 rev:=md5(clock_timestamp()::text||random()::text||p_id);
 insert into public.qs_plan_drafts(item_id,action,patch,expected,revision) values(p_id,p_action,merged,p_expected,rev)
 on conflict(item_id) do update set action=excluded.action,patch=excluded.patch,expected=excluded.expected,revision=excluded.revision,updated_at=now() returning * into d;
 return to_jsonb(d);
end;
$qs_stage$;

create or replace function public.qs_discard_plan(p_id text,p_revision text) returns boolean
language plpgsql security definer set search_path=public as $qs_discard$
begin
 if not public.is_beheer() then raise exception 'Alleen management'; end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 delete from public.qs_plan_drafts where item_id=p_id and revision=p_revision;
 if not found then raise exception 'Concept intussen gewijzigd'; end if;
 return true;
end;
$qs_discard$;

create or replace function public.qs_publish_plan(p_versions jsonb) returns integer
language plpgsql security definer set search_path=public as $qs_publish$
declare d public.qs_plan_drafts%rowtype; cur jsonb; nextdata jsonb; actual jsonb; n integer:=0; assignee text; projectdata jsonb;
begin
 if not public.is_beheer() then raise exception 'Alleen management publiceert'; end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 select coalesce(jsonb_object_agg(item_id,revision),'{}'::jsonb) into actual from public.qs_plan_drafts;
 if actual is distinct from p_versions or actual='{}'::jsonb then raise exception 'Concept intussen gewijzigd of leeg'; end if;
 perform set_config('qs.plan_publishing','on',true);
 -- All mutations below are in one transaction. Any exception rolls them all back.
 for d in select * from public.qs_plan_drafts order by item_id loop
   select data into cur from public.items where id=d.item_id for update;
   if d.action='create' then
      if cur is not null then raise exception 'Agenda-ID bestaat al'; end if;
      nextdata:=d.patch;
   else
      if cur is null or cur->>'qsDeletedAt' is not null or cur->>'ilRetired'='true' or coalesce(cur->>'gedaan','false')='true' or (cur->>'startOp' is not null and cur->>'eindOp' is null) or not public.qs_plan_matches(cur,d.expected) then raise exception 'Opdracht gewijzigd: %',d.item_id; end if;
      nextdata:=cur||d.patch;
   end if;
   if d.action<>'delete' then
     if nextdata->>'pid' is not null then
        select data into projectdata from public.projects where id=nextdata->>'pid' for share;
        if projectdata is null or projectdata->>'status' is distinct from 'open' or projectdata->>'verwijderdOp' is not null then raise exception 'Project niet open: %',d.item_id; end if;
     end if;
     assignee:=case when nextdata->>'kind'='plan' then coalesce(nextdata->>'voor',nextdata->>'door') else nextdata->>'genomen' end;
     if assignee is not null and not exists(select 1 from public.members where id=assignee and data->>'status' in ('approved','uitgelogd')) then raise exception 'Uitvoerder niet beschikbaar'; end if;
   end if;
   if d.action<>'delete' then nextdata:=nextdata||jsonb_build_object('qsPublishedAt',floor(extract(epoch from clock_timestamp())*1000)::bigint,'qsPublishedBy',auth.uid()::text); end if;
   if d.action='create' then insert into public.items(id,data,updated_at) values(d.item_id,nextdata,now());
   elsif d.action='delete' then delete from public.items where id=d.item_id;
   else update public.items set data=nextdata,updated_at=now() where id=d.item_id;
   end if;
   n:=n+1;
 end loop;
 delete from public.qs_plan_drafts;
 perform set_config('qs.plan_publishing','off',true);
 return n;
end;
$qs_publish$;
revoke all on function public.qs_stage_plan(text,text,jsonb,jsonb,text),public.qs_discard_plan(text,text),public.qs_publish_plan(jsonb) from public,anon,authenticated;
grant execute on function public.qs_stage_plan(text,text,jsonb,jsonb,text),public.qs_discard_plan(text,text),public.qs_publish_plan(jsonb) to authenticated;

-- Prevent old clients or direct API requests from changing scheduling fields as non-management.
-- Service/admin SQL sessions without auth.uid() keep their existing maintenance access.
create or replace function public.qs_guard_planning_role() returns trigger
language plpgsql security definer set search_path=public as $qs_guard$
declare k text; prev jsonb:='{}'::jsonb;
begin
 if auth.uid() is null or (public.is_beheer() and current_setting('qs.plan_publishing',true)='on') or (tg_op='INSERT' and public.is_leiding() and current_setting('il.direct_order',true)='on') then return new; end if;
 if tg_op='UPDATE' then prev:=old.data; end if;
 if coalesce(new.data->>'kind',prev->>'kind','') not in ('vak','plan') then return new; end if;
 foreach k in array array['genomen','genomenNaam','genomenOp','gepland','toegewezenDoor','toegewezenNaam','volg','ingeschreven','inschrGezien','datum','voor','voorNaam','uur'] loop
   if coalesce(new.data->k,'null'::jsonb) is distinct from coalesce(prev->k,'null'::jsonb) then raise exception 'Wijzig de planning via concept en publicatie'; end if;
 end loop;
 return new;
end;
$qs_guard$;
drop trigger if exists qs_guard_planning_role on public.items;
create trigger qs_guard_planning_role before insert or update on public.items for each row execute function public.qs_guard_planning_role();
-- Private costs: management only if the optional finance migration is installed.
do $qs_fin$
begin
 if to_regclass('public.qs_costs') is not null then
   execute 'drop policy if exists qs_costs_select on public.qs_costs';
   execute 'create policy qs_costs_select on public.qs_costs for select to authenticated using (public.is_beheer())';
   execute 'drop policy if exists qs_costs_insert on public.qs_costs';
   execute 'create policy qs_costs_insert on public.qs_costs for insert to authenticated with check (public.is_beheer() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>''kind''=''vak''))';
   execute 'drop policy if exists qs_costs_update on public.qs_costs';
   execute 'create policy qs_costs_update on public.qs_costs for update to authenticated using (public.is_beheer()) with check (public.is_beheer() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>''kind''=''vak''))';
 end if;
end;
$qs_fin$;

-- Machine park
-- InfraLink 3.2 — own fleet, internal project hire. Apply after backup in a test DB first.
-- Requires existing projects/members schema and approved roles. No reset or data deletion.

create table if not exists public.il_fleet_categories (
 id text primary key, name text not null unique, types text[] not null,
 archived boolean not null default false, revision integer not null default 1,
 check (length(btrim(name)) between 1 and 100 and cardinality(types) between 1 and 50)
);
insert into public.il_fleet_categories(id,name,types) values
 ('gm','Graafmachines',array['Rupsgraafmachine','Mobiele graafmachine','Minigraver']),
 ('km','Klein materieel',array['Trilplaat','Trilstamper','Vloerzaag','Kernboormachine','Compressor','Stroomgroep']),
 ('wl','Wielladers',array['Compacte wiellader','Middelgrote wiellader','Zware wiellader']),
 ('zi','Zeefinstallaties',array['Grondzeef','Trommelzeef','Vlakdekzeef']),
 ('wa','Walsen',array['Tandemwals','Grondverdichtingswals','Bandenwals','Sleuvenwals']),
 ('vm','Veegmachines',array['Veegwagen','Veegzuigwagen','Compacte veegmachine']),
 ('bd','Bulldozers',array['Rupsbulldozer (mesbull)','GPS-gestuurde bulldozer'])
 on conflict(id) do nothing;
create table if not exists public.il_fleet_machines (
 id text primary key, code text not null unique, category_id text not null references public.il_fleet_categories(id),
 machine_type text not null, brand text not null, model text not null, serial text not null default '',
 depot text not null default '', note text not null default '',
 state text not null default 'available' check(state in ('available','maintenance','out','archived')),
 day_rate numeric(12,2) not null check(day_rate>=0),
 hour_rate numeric(12,2) check(hour_rate>=0), week_rate numeric(12,2) check(week_rate>=0),
 weekends boolean not null default true,
 revision integer not null default 1
);
create table if not exists public.il_fleet_rentals (
 id text primary key, machine_id text not null references public.il_fleet_machines(id),
 project_id text not null references public.projects(id) on delete restrict,
 project_name text not null, machine_label text not null,
 start_date date not null, end_date date not null,
 status text not null default 'requested' check(status in ('requested','reserved','active','returned','cancelled')),
 unit text not null default 'day' check(unit in ('hour','day','week')),
 weekends boolean, rate numeric(12,2) check(rate>=0),
 planned_hours numeric(10,2) check(planned_hours>0),
 actual_hours numeric(10,2) check(actual_hours>=0),
 actual_start date, actual_end date, final_cost numeric(14,2) check(final_cost>=0),
 note text not null default '', return_note text not null default '',
 requested_by uuid not null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 revision integer not null default 1,
 check(end_date>=start_date and end_date-start_date<=1095),
 check(actual_end is null or (actual_start is not null and actual_end>=actual_start)),
 check(status not in ('reserved','active','returned') or (rate is not null and weekends is not null)),
 check(status not in ('active','returned') or actual_start is not null),
 check(status<>'returned' or (actual_end is not null and final_cost is not null))
);
create index if not exists il_fleet_rental_machine on public.il_fleet_rentals(machine_id,status,start_date,end_date);
create index if not exists il_fleet_rental_project on public.il_fleet_rentals(project_id,status);
create table if not exists public.il_fleet_events (
 id bigint generated always as identity primary key, entity_id text not null,
 entity_kind text not null, action text not null, actor uuid not null, at timestamptz not null default now(),
 snapshot jsonb not null
);
-- No direct reads or writes even for authenticated users; RPC explicitly redacts finance.
alter table public.il_fleet_categories enable row level security;
alter table public.il_fleet_machines enable row level security;
alter table public.il_fleet_rentals enable row level security;
alter table public.il_fleet_events enable row level security;
revoke all on public.il_fleet_categories,public.il_fleet_machines,public.il_fleet_rentals,public.il_fleet_events from public,anon,authenticated;

create or replace function public.il_fleet_role() returns text
language sql stable security definer set search_path=public,pg_temp as $$
 select case when data->>'role'='medewerker' then 'werfleider' else data->>'role' end
 from public.members where id=auth.uid()::text and data->>'status'='approved'
$$;
create or replace function public.il_fleet_charge(a date,b date,u text,r numeric,w boolean,h numeric)
returns numeric language sql immutable set search_path=public,pg_temp as $$
 select case when a is null or b is null or b<a or r is null then null
 when u='hour' then round(r*h,2)
 else round(r*(case when u='week' then ceil(n/7.0) else n end),2) end
 from (select count(*)::numeric n from generate_series(0,b-a) g(i) where w or extract(isodow from a+g.i)<6) d
$$;
create or replace function public.il_fleet_read() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare role_name text:=public.il_fleet_role(); admin boolean:=role_name='beheerder'; result jsonb;
begin
 if role_name is null or role_name not in ('beheerder','werfleider') then raise exception 'Geen toegang tot machinepark'; end if;
 select jsonb_build_object(
 'categories',coalesce((select jsonb_agg(to_jsonb(c) order by c.name) from public.il_fleet_categories c),'[]'::jsonb),
 'machines',coalesce((select jsonb_agg(case when admin then to_jsonb(m) else (to_jsonb(m)-array['day_rate','hour_rate','week_rate','weekends'])||jsonb_build_object('hour_enabled',m.hour_rate is not null,'week_enabled',m.week_rate is not null) end order by m.code) from public.il_fleet_machines m),'[]'::jsonb),
 'rentals',coalesce((select jsonb_agg(case when admin then to_jsonb(r) else to_jsonb(r)-array['rate','weekends','final_cost'] end order by r.created_at desc) from public.il_fleet_rentals r),'[]'::jsonb),
 'events',case when admin then coalesce((select jsonb_agg(to_jsonb(e) order by e.id desc) from (select * from public.il_fleet_events order by id desc limit 300) e),'[]'::jsonb) else '[]'::jsonb end
 ) into result;
 return result;
end;
$$;
-- All operations take the same transaction advisory lock; no concurrent confirm/issue/extend can bypass the overlap check.
create or replace function public.il_fleet_write(op text,p jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare role_name text:=public.il_fleet_role(); admin boolean:=role_name='beheerder';
 m public.il_fleet_machines%rowtype; r public.il_fleet_rentals%rowtype; c public.il_fleet_categories%rowtype;
 projdata jsonb; rid text:=p->>'id'; rev integer:=(p->>'revision')::integer;
 a date; b date; nowday date:=(clock_timestamp() at time zone 'Europe/Brussels')::date;
 u text; rate_value numeric; hours_value numeric; weekend_value boolean; typelist text[];
 snap jsonb; entity text;
begin
 if role_name is null or role_name not in ('beheerder','werfleider') then raise exception 'Geen toegang tot machinepark'; end if;
 if p is null or jsonb_typeof(p)<>'object' or rid is null or length(rid) not between 1 and 100 then raise exception 'Ongeldige aanvraag'; end if;
 perform pg_advisory_xact_lock(321032,987);
 if op='category' then
   if not admin then raise exception 'Alleen management beheert categorieën'; end if;
   select * into c from public.il_fleet_categories where id=rid;
   if c.revision is distinct from rev then raise exception 'Categorie intussen gewijzigd'; end if;
   select array_agg(distinct btrim(x)) into typelist from jsonb_array_elements_text(p->'types') x where length(btrim(x)) between 1 and 100;
   if typelist is null or cardinality(typelist)>50 then raise exception 'Vul minstens één geldig machinetype in'; end if;
   if exists(select 1 from public.il_fleet_machines q where q.category_id=rid and q.state<>'archived' and (not(q.machine_type=any(typelist)) or coalesce((p->>'archived')::boolean,false))) then raise exception 'Verplaats actieve machines vóór archiveren of verwijderen van hun type'; end if;
   insert into public.il_fleet_categories(id,name,types,archived,revision) values(rid,btrim(p->>'name'),typelist,coalesce((p->>'archived')::boolean,false),coalesce(rev,0)+1)
   on conflict(id) do update set name=excluded.name,types=excluded.types,archived=excluded.archived,revision=excluded.revision returning * into c;
   snap:=to_jsonb(c);entity:='category';
 elsif op='machine' then
   if not admin then raise exception 'Alleen management beheert machines'; end if;
   select * into m from public.il_fleet_machines where id=rid;
   if m.revision is distinct from rev then raise exception 'Machine intussen gewijzigd'; end if;
   if not exists(select 1 from public.il_fleet_categories q where q.id=p->>'category_id' and not q.archived and p->>'machine_type'=any(q.types)) then raise exception 'Kies een actief machinetype'; end if;
   if p->>'state'<>'available' and exists(select 1 from public.il_fleet_rentals q where q.machine_id=rid and q.status in ('requested','reserved','active')) then raise exception 'Handel openstaande verhuur eerst af'; end if;
   if length(btrim(coalesce(p->>'code',''))) not between 1 and 50 or length(btrim(coalesce(p->>'brand',''))) not between 1 and 100 or length(btrim(coalesce(p->>'model',''))) not between 1 and 100 then raise exception 'Nummer, merk en model zijn verplicht'; end if;
   insert into public.il_fleet_machines(id,code,category_id,machine_type,brand,model,serial,depot,note,state,day_rate,hour_rate,week_rate,weekends,revision)
   values(rid,upper(btrim(p->>'code')),p->>'category_id',p->>'machine_type',btrim(p->>'brand'),btrim(p->>'model'),left(coalesce(p->>'serial',''),100),left(coalesce(p->>'depot',''),200),left(coalesce(p->>'note',''),2000),p->>'state',(p->>'day_rate')::numeric,(p->>'hour_rate')::numeric,(p->>'week_rate')::numeric,coalesce((p->>'weekends')::boolean,true),coalesce(rev,0)+1)
   on conflict(id) do update set code=excluded.code,category_id=excluded.category_id,machine_type=excluded.machine_type,brand=excluded.brand,model=excluded.model,serial=excluded.serial,depot=excluded.depot,note=excluded.note,state=excluded.state,day_rate=excluded.day_rate,hour_rate=excluded.hour_rate,week_rate=excluded.week_rate,weekends=excluded.weekends,revision=excluded.revision returning * into m;
   snap:=to_jsonb(m);entity:='machine';
 elsif op='request' then
   select * into r from public.il_fleet_rentals where id=rid;
   if found then
     if r.requested_by=auth.uid() and r.machine_id=p->>'machine_id' and r.project_id=p->>'project_id' and r.start_date=(p->>'start_date')::date and r.end_date=(p->>'end_date')::date and r.unit=p->>'unit' and r.planned_hours is not distinct from (p->>'planned_hours')::numeric and r.note=left(coalesce(p->>'note',''),2000) then return jsonb_build_object('id',rid,'revision',r.revision); end if;
     raise exception 'Aanvraag-ID bestaat al';
   end if;
   a:=(p->>'start_date')::date;b:=(p->>'end_date')::date;u:=p->>'unit';hours_value:=(p->>'planned_hours')::numeric;
   if a is null or b is null or a<nowday or b<a or b-a>1095 or u is null or u not in ('day','week','hour') or (u='hour' and (hours_value is null or hours_value<=0)) then raise exception 'Ongeldige innameperiode of tariefvorm'; end if;
   select * into m from public.il_fleet_machines where id=p->>'machine_id';
   if m.id is null or m.state<>'available' then raise exception 'Machine niet beschikbaar'; end if;
   if (u='hour' and m.hour_rate is null) or (u='week' and m.week_rate is null) then raise exception 'Tariefvorm niet ingesteld'; end if;
   select data into projdata from public.projects where id=p->>'project_id' for update;
   if projdata is null or projdata->>'status'='klaar' or coalesce(projdata->>'verwijderd','false')='true' then raise exception 'Project niet actief'; end if;
   if exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.status in ('reserved','active') and (q.status='active' and q.end_date<nowday or daterange(case when q.status='active' then least(q.start_date,q.actual_start) else q.start_date end,q.end_date,'[]') && daterange(a,b,'[]'))) then raise exception 'Machine reeds gereserveerd of niet tijdig retour'; end if;
   insert into public.il_fleet_rentals(id,machine_id,project_id,project_name,machine_label,start_date,end_date,unit,planned_hours,note,requested_by)
   values(rid,m.id,p->>'project_id',coalesce(projdata->>'naam','Project'),m.code||' · '||m.brand||' '||m.model,a,b,u,case when u='hour' then hours_value else null end,left(coalesce(p->>'note',''),2000),auth.uid()) returning * into r;
   update public.projects set data=data||'{"ilFleetUsed":true}'::jsonb,updated_at=now() where id=r.project_id and data->>'ilFleetUsed' is distinct from 'true';
   snap:=to_jsonb(r);entity:='rental';
 elsif op in ('approve','cancel','issue','resize','return') then
   select * into r from public.il_fleet_rentals where id=rid;
   if r.id is null or r.revision is distinct from rev then raise exception 'Verhuur intussen gewijzigd; vernieuw'; end if;
   select * into m from public.il_fleet_machines where id=r.machine_id;
   if op='cancel' then
     if r.status not in ('requested','reserved') or (not admin and (r.status<>'requested' or r.requested_by<>auth.uid())) then raise exception 'Annuleren niet toegestaan'; end if;
     update public.il_fleet_rentals set status='cancelled',revision=revision+1,updated_at=now() where id=rid returning * into r;
   elsif op='return' then
     if r.status<>'active' then raise exception 'Machine is niet uitgegeven'; end if;
     hours_value:=(p->>'actual_hours')::numeric;
     if r.unit='hour' and (hours_value is null or hours_value<0) then raise exception 'Werkelijke gebruiksuren verplicht'; end if;
     update public.il_fleet_rentals set status='returned',actual_end=nowday,actual_hours=case when unit='hour' then hours_value else null end,
     final_cost=public.il_fleet_charge(actual_start,nowday,unit,rate,weekends,hours_value),return_note=left(coalesce(p->>'return_note',''),2000),revision=revision+1,updated_at=now() where id=rid returning * into r;
   else
     if m.state<>'available' then raise exception 'Machine buiten dienst'; end if;
     if op in ('approve','resize') and not admin then raise exception 'Alleen management bevestigt of wijzigt reserveringen'; end if;
     if (op='approve' and r.status<>'requested') or (op='issue' and r.status<>'reserved') or (op='resize' and r.status not in ('reserved','active')) then raise exception 'Ongeldige verhuurstatus'; end if;
     select data into projdata from public.projects where id=r.project_id for share;
     if projdata is null or projdata->>'status'='klaar' or coalesce(projdata->>'verwijderd','false')='true' then raise exception 'Project niet actief'; end if;
     a:=case when op='resize' and r.status='reserved' then (p->>'start_date')::date when op='issue' then nowday when r.status='active' then least(r.actual_start,r.start_date) else r.start_date end;
     b:=case when op='resize' then (p->>'end_date')::date else r.end_date end;
     if a is null or b is null or b<a or b<nowday or b-a>1095 or (op='resize' and r.status='reserved' and a<nowday) or (op='approve' and a<nowday) or (op='issue' and nowday<r.start_date) then raise exception 'Ongeldige innameperiode; wijzig zo nodig eerst de reservering'; end if;
     if exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.id<>rid and q.status in ('reserved','active') and ((q.status='active' and (op='issue' or q.end_date<nowday)) or daterange(case when q.status='active' then least(q.start_date,q.actual_start) else q.start_date end,q.end_date,'[]') && daterange(a,b,'[]'))) then raise exception 'Dubbele reservering of machine nog niet retour'; end if;
     if op='approve' then
       rate_value:=case r.unit when 'hour' then m.hour_rate when 'week' then m.week_rate else m.day_rate end;
       if rate_value is null then raise exception 'Tarief niet ingesteld'; end if;
       update public.il_fleet_rentals set status='reserved',rate=rate_value,weekends=m.weekends,revision=revision+1,updated_at=now() where id=rid returning * into r;
     elsif op='issue' then
       update public.il_fleet_rentals set status='active',actual_start=nowday,revision=revision+1,updated_at=now() where id=rid returning * into r;
     else
       update public.il_fleet_rentals set start_date=case when status='reserved' then a else start_date end,end_date=b,revision=revision+1,updated_at=now() where id=rid returning * into r;
     end if;
   end if;
   snap:=to_jsonb(r);entity:='rental';
 else raise exception 'Onbekende actie';
 end if;
 insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(rid,entity,op,auth.uid(),snap);
 -- Do not return privileged snapshots to non-management.
 return jsonb_build_object('id',rid,'revision',(snap->>'revision')::integer);
end;
$$;
-- Preserve project links/history. Closing requires all requests/reservations resolved.
create or replace function public.il_fleet_guard_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if exists(select 1 from public.il_fleet_rentals where project_id=old.id) then
   if tg_op='DELETE' then raise exception 'Project heeft materieelhistoriek; definitief verwijderen niet toegestaan'; end if;
   if new.data->>'samengevoegdMet' is distinct from old.data->>'samengevoegdMet' then raise exception 'Project heeft materieelhistoriek; samenvoegen geblokkeerd'; end if;
   if (new.data->>'status'='klaar' or coalesce(new.data->>'verwijderd','false')='true') and exists(select 1 from public.il_fleet_rentals where project_id=old.id and status in ('requested','reserved','active')) then raise exception 'Handel openstaande machineverhuur eerst af'; end if;
   new.data:=new.data||'{"ilFleetUsed":true}'::jsonb;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;
drop trigger if exists il_fleet_guard_project on public.projects;
create trigger il_fleet_guard_project before update or delete on public.projects for each row execute function public.il_fleet_guard_project();
revoke all on function public.il_fleet_role(),public.il_fleet_charge(date,date,text,numeric,boolean,numeric),public.il_fleet_guard_project(),public.il_fleet_read(),public.il_fleet_write(text,jsonb) from public,anon,authenticated;
grant execute on function public.il_fleet_read(),public.il_fleet_write(text,jsonb) to authenticated;

-- 3.3: retain obsolete order data, but retire it from the active model.
-- Remove only pending draft changes for these obsolete records. Costs stay linked.
lock table public.qs_plan_drafts in share row exclusive mode;
lock table public.items in share row exclusive mode;
with recursive retired(id) as (
 select id from public.items where data ? 'qsZones' or nullif(data->>'qsGroupId','') is not null or data->>'ilRetired'='true'
 union
 select i.id from public.items i join retired r on i.data->>'bron'=r.id
)
update public.items i set data=i.data||'{"ilRetired":true}'::jsonb,updated_at=now()
where i.id in (select id from retired) and i.data->>'ilRetired' is distinct from 'true';
delete from public.qs_plan_drafts d using public.items i where d.item_id=i.id and i.data->>'ilRetired'='true';

-- Approved employees only for new direct assignments. Return type unchanged.
create or replace function public.member_roster() returns table(id text,naam text,role text)
language sql stable security definer set search_path=public,pg_temp as $$
 select m.id,m.data->>'naam',m.data->>'role' from public.members m
 where public.is_leiding() and m.data->>'status'='approved' and coalesce(m.data->>'naam','')<>''
$$;
revoke all on function public.member_roster() from public,anon;
grant execute on function public.member_roster() to authenticated;

create or replace function public.il_order_hours(p jsonb) returns numeric
language plpgsql immutable set search_path=public,pg_temp as $$
declare n numeric;
begin
 if coalesce(p->>'uren','') ~ '^[0-9]{1,6}([.][0-9]{1,8})?$' then
  n:=(p->>'uren')::numeric;if n>0 then return n;end if;
 end if;
 return 1;
end;
$$;
create or replace function public.il_order_validate(p jsonb) returns void
language plpgsql stable security definer set search_path=public,pg_temp as $
declare n numeric; t text:=p->>'taak';
begin
 if p->>'kind' is distinct from 'vak' or not coalesce(t in ('Voegvullen','Zagen','Boren','Signalisatie','Overige'),false) then raise exception 'Ongeldig opdrachttype';end if;
 if coalesce(p->>'uren','') !~ '^[0-9]{1,3}([.][0-9]{1,8})?-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;if n<>trunc(n) or n<1 or n>8 then raise exception 'Kies 1 tot 8 uur';end if;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then
  if exists(select 1 from public.items x where x.id<>old.id and x.data->>'qsDeletedAt' is null and x.data->>'ilRetired' is distinct from 'true' and (x.data->>'ilPlaceId'=old.id or x.data->>'ilRemoveId'=old.id or x.data->>'ilSignalFor'=old.id)) then raise exception 'Maak eerst de signalisatiekoppeling los';end if;
  return old;end if;
 j:=new.data;
 if tg_op='UPDATE' and j->>'qsDeletedAt' is not null and prev->>'qsDeletedAt' is null and exists(select 1 from public.items x where x.id<>new.id and x.data->>'qsDeletedAt' is null and x.data->>'ilRetired' is distinct from 'true' and (x.data->>'ilPlaceId'=new.id or x.data->>'ilRemoveId'=new.id or x.data->>'ilSignalFor'=new.id)) then raise exception 'Maak eerst de signalisatiekoppeling los';end if;
 if tg_op='UPDATE' and prev->>'gedaan'='true' and j->>'gedaan' is distinct from 'true' and exists(select 1 from public.items x where x.id=prev->>'ilRemoveId' and (x.data->>'gedaan'='true' or x.data->>'startOp' is not null)) then raise exception 'Signalisatie is al weggehaald of in uitvoering';end if;
 if tg_op='UPDATE' and j->>'ilRemoveId' is distinct from prev->>'ilRemoveId' and exists(select 1 from public.items x where x.id in (prev->>'ilRemoveId',j->>'ilRemoveId') and (x.data->>'gedaan'='true' or x.data->>'startOp' is not null)) then raise exception 'Signalisatie is al weggehaald of in uitvoering';end if;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
   if coalesce(j->>'uren','') !~ '^[1-8]
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'ilRemoveId' is not null and exists(select 1 from public.items s where s.id=j->>'ilRemoveId' and (s.data->>'gedaan'='true' or s.data->>'startOp' is not null)) then raise exception 'Signalisatie al weggehaald of in uitvoering';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and exists(select 1 from public.items w where w.data->>'ilRemoveId'=new.id and w.data->>'pid'=j->>'pid' and w.data->>'ilRetired' is distinct from 'true' and w.data->>'qsDeletedAt' is null and w.data->>'gedaan' is distinct from 'true') then raise exception 'Eerst alle gekoppelde werkzaamheden afronden';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

 then raise exception 'Kies 1 tot 8 uur';end if;
   if j->>'ilRemoveId' is not null and exists(select 1 from public.items s where s.id=j->>'ilRemoveId' and (s.data->>'gedaan'='true' or s.data->>'startOp' is not null)) then raise exception 'Signalisatie is al weggehaald of in uitvoering';end if;
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
 then raise exception 'Vul de geschatte werkduur in';end if;
 n:=(p->>'uren')::numeric;if n<=0 or n>168 then raise exception 'Werkduur buiten bereik';end if;
 if nullif(btrim(coalesce(p->>'adres','')),'') is null then
  if jsonb_typeof(p->'lat') is distinct from 'number' or jsonb_typeof(p->'lng') is distinct from 'number' then raise exception 'Locatie ontbreekt';end if;
  if abs((p->>'lat')::numeric)>90 or abs((p->>'lng')::numeric)>180 then raise exception 'Ongeldige GPS-locatie';end if;
 end if;
 if t='Boren' then
  if jsonb_typeof(p->'gemarkeerd') is distinct from 'boolean' then raise exception 'Markering ontbreekt';end if;
  if p->>'ilDrillType'='kern' then
   if jsonb_typeof(p->'ilMaterials') is distinct from 'array' then raise exception 'Materialen ontbreken';end if;
   if jsonb_array_length(p->'ilMaterials')=0 or exists(select 1 from jsonb_array_elements_text(p->'ilMaterials') m where m not in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel')) then raise exception 'Ongeldige materialen';end if;
   if p->>'ilDiameter' is not null or p->>'ilDepth' is not null then raise exception 'Geen diameter of diepte bij kernboringen';end if;
  elsif p->>'ilDrillType'='functioneel' then
   if not coalesce(p->>'ilPurpose' in ('Deuvels','Splijten'),false) then raise exception 'Kies het doel van functionele boringen';end if;
   if coalesce(p->'ilMaterials','[]'::jsonb)<>'[]'::jsonb then raise exception 'Geen materiaalkeuze bij functionele boringen';end if;
  else raise exception 'Ongeldig type boring';end if;
 end if;
 if t='Signalisatie' and not coalesce(p->>'actie' in ('plaatsen','weghalen','aanpassen'),false) then raise exception 'Ongeldig signalisatietype';end if;
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$;

-- Direct creation: one new ID, one atomic insert, never move an existing task.
-- Lock order matches the concept publication. Strict capacity (no override by foreman).
-- Day capacity is checked against BOTH the published and effective draft schedule.
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;

-- Flat-order integrity: retire old format, protect ownership and core evidence.
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare prev jsonb:='{}'::jsonb; j jsonb; parent_data jsonb; actor text; k text; staff boolean; start_or_finish boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then prev:=old.data;end if;
 if prev->>'ilRetired'='true' or prev ? 'qsZones' or nullif(prev->>'qsGroupId','') is not null then raise exception 'Historische opdracht buiten gebruik';end if;
 if tg_op='DELETE' then return old;end if;
 j:=new.data;
 if j ? 'qsZones' or nullif(j->>'qsGroupId','') is not null or j->>'ilRetired'='true' then raise exception 'Verouderd opdrachtformaat. Vernieuw InfraLink';end if;
 actor:=public.il_fleet_role();staff:=coalesce(actor in ('beheerder','werfleider'),false);
 if prev->>'ilOrderVersion'='1' and j->>'ilOrderVersion' is distinct from '1' then raise exception 'Opdrachtformaat wijzigen niet toegestaan';end if;
 if prev->>'kind'='core' and j->>'kind' is distinct from 'core' then raise exception 'Kernformaat wijzigen niet toegestaan';end if;
 if j ? 'ilCores' then raise exception 'Gebruik afzonderlijke kernregistraties';end if;
 if j->>'ilOrderVersion'='1' then
  if tg_op='INSERT' then
   if not staff or j->>'door' is distinct from auth.uid()::text or j->>'gedaan' is distinct from 'false' then raise exception 'Geen rechten om een opdracht te maken';end if;
   if j->>'ilDirectAt' is not null and current_setting('il.direct_order',true) is distinct from 'on' then raise exception 'Gebruik rechtstreekse toewijzing';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   perform public.il_order_validate(j);
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then raise exception 'Opdracht niet aan jou toegewezen';end if;
    if exists(select 1 from jsonb_object_keys(prev||j) f(key) where f.key not in ('adres','nota','ilOrderRev','ilActualDepth','ilActualDiameter','qsActualQty','qsQtyUnit','startOp','startDoor','startNaam','eindOp','duur','duurMan','qsVorigMin','qsTimeHistory','qsStatusOp','qsStatusDoor','qsPrepared','gedaan','klaarOp','klaarDoor','klaarNaam','klaarNota','klaarNotaDoor','qsTarief','qsHold','qsHoldReason','qsReviewOp','qsReviewDoor','qsReviewNaam','qsReplanRequested','terugReden','terugNaam','terugOp','terugGezien','gezaagd','gezaagdOp','gezaagdDoor','gezaagdAuto','zUren','zPrijs','zOp','zDoor','zNaam') and coalesce(prev->f.key,'null'::jsonb) is distinct from coalesce(j->f.key,'null'::jsonb)) then raise exception 'Alleen uitvoeringsgegevens mogen gewijzigd worden';end if;
    if j->>'qsReviewOp' is not null and j->>'qsReviewOp' is distinct from prev->>'qsReviewOp' then raise exception 'Alleen leiding controleert het werk';end if;
   elsif prev->>'ilOrderVersion' is distinct from '1' or j->>'ilOrderRev' is distinct from prev->>'ilOrderRev' then
    perform public.il_order_validate(j);
   end if;
  end if;
 end if;
 if j->>'kind'='core' then
  if tg_op='INSERT' then
   if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or j->>'door' is distinct from auth.uid()::text or nullif(j->>'bron','') is null then raise exception 'Enkel de toegewezen uitvoerder registreert boorkernen';end if;
   select data into parent_data from public.items where id=j->>'bron' for update;
   if parent_data is null or parent_data->>'kind' is distinct from 'vak' or parent_data->>'taak' is distinct from 'Boren' or parent_data->>'ilDrillType'='functioneel' or parent_data->>'genomen' is distinct from auth.uid()::text or parent_data->>'pid' is distinct from j->>'pid' or parent_data->>'gedaan'='true' or parent_data->>'ilRetired'='true' or parent_data->>'qsDeletedAt' is not null or parent_data ? 'qsZones' then raise exception 'Booropdracht niet beschikbaar';end if;
   if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
   if parent_data->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=parent_data->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=j->>'bron' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if nullif(j->>'foto','') is null or nullif(j->>'foto2','') is null or j->>'foto'=j->>'foto2' or jsonb_typeof(j->'lat') is distinct from 'number' or jsonb_typeof(j->'lng') is distinct from 'number' then raise exception 'Twee verschillende foto’s en GPS zijn verplicht';end if;
   if abs((j->>'lat')::numeric)>90 or abs((j->>'lng')::numeric)>180 or not coalesce(j->>'material' in ('Schraalbeton','Rijke beton','Zandcement','Asfalt','Greppel'),false) then raise exception 'Ongeldige kerngegevens';end if;
   if parent_data->>'ilOrderVersion'='1' and not coalesce((parent_data->'ilMaterials') ? (j->>'material'),false) then raise exception 'Materiaal niet geselecteerd in de opdracht';end if;
  elsif prev->>'ilOrderRev' is not null then
   if not staff and prev->>'door' is distinct from auth.uid()::text then raise exception 'Kern niet van jou';end if;
   if (prev-'adres'-'nota') is distinct from (j-'adres'-'nota') then raise exception 'Geregistreerde kerngegevens blijven behouden';end if;
  end if;
  return new;
 end if;
 start_or_finish:=(j->>'startOp' is not null and j->>'startOp' is distinct from prev->>'startOp') or (j->>'gedaan'='true' and prev->>'gedaan' is distinct from 'true');
 if j->>'ilOrderVersion'='1' and start_or_finish then
  if not exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true') then raise exception 'Project niet open';end if;
  if j->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=j->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items s where s.data->>'ilSignalFor'=new.id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if j->>'taak'='Signalisatie' and j->>'actie'='weghalen' and j->>'ilSignalFor' is not null and not exists(select 1 from public.items w where w.id=j->>'ilSignalFor' and w.data->>'gedaan'='true' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
  if j->>'gedaan'='true' and j->>'taak'='Voegvullen' and j->>'zagen'='true' and j->>'gezaagd' is distinct from 'true' then raise exception 'Zaagwerk eerst voltooien';end if;
  if j->>'gedaan'='true' and j->>'taak'='Boren' then
   if j->>'ilDrillType'='kern' and not exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and nullif(x.data->>'foto','') is not null and nullif(x.data->>'foto2','') is not null and x.data->>'foto'<>x.data->>'foto2' and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Registreer eerst een boorkern';end if;
   if j->>'ilDrillType'='kern' and exists(select 1 from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true' and (nullif(x.data->>'foto','') is null or nullif(x.data->>'foto2','') is null or x.data->>'foto'=x.data->>'foto2')) then raise exception 'Onvolledige kernfoto’s';end if;
   if j->>'ilDrillType'='kern' then new.data:=j||jsonb_build_object('qsActualQty',(select count(*) from public.items x where x.data->>'bron'=new.id and x.data->>'kind'='core' and x.data->>'ilRetired' is distinct from 'true'),'qsQtyUnit','stuks');end if;
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

-- Prevent destructive project purges of retired history by old clients.
create or replace function public.il_guard_retired_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is not null and exists(select 1 from public.items where data->>'pid'=old.id and data->>'ilRetired'='true') then raise exception 'Project bevat historische opdrachten; definitief verwijderen geblokkeerd';end if;
 return old;
end;
$$;
drop trigger if exists il_guard_retired_project on public.projects;
create trigger il_guard_retired_project before delete on public.projects for each row execute function public.il_guard_retired_project();
revoke all on function public.il_order_hours(jsonb),public.il_order_validate(jsonb),public.il_guard_flat_order(),public.il_guard_retired_project(),public.il_create_direct_order(text,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_direct_order(text,jsonb,text,date) to authenticated;
-- Atomic linked-order creation; reuse the 3.3 direct publication and its machine/capacity checks.
create or replace function public.il_create_linked_order(p_id text,p_order jsonb,p_signals jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $il_linked$
declare actor text; e jsonb; d jsonb; sid text; ids text[]; old_data jsonb; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id) not between 1 and 200 or jsonb_typeof(p_order) is distinct from 'object' or jsonb_typeof(p_signals) is distinct from 'array' or (p_assignee is null)<>(p_day is null) then raise exception 'Ongeldige opdracht';end if;
 if jsonb_array_length(p_signals)>2 or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' or coalesce(p_order->>'uren','') !~ '^[1-8]$' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 ids:=array[p_id];
 for e in select value from jsonb_array_elements(p_signals) loop
  sid:=e->>'id';d:=e->'data';
  if sid is null or length(sid) not between 1 and 200 or sid=any(ids) or jsonb_typeof(d) is distinct from 'object'
   or d->>'pid' is distinct from p_order->>'pid' or d->>'kind' is distinct from 'vak' or d->>'taak' is distinct from 'Signalisatie' or coalesce(d->>'actie','') not in ('plaatsen','weghalen')
   or d->>'door' is distinct from auth.uid()::text or d->>'gedaan' is distinct from 'false' or d->>'ilOrderVersion' is distinct from '1' or d->>'ilOrderRev' is distinct from p_order->>'ilOrderRev' or coalesce(d->>'uren','') !~ '^[1-8]$'
   or (case when d->>'actie'='plaatsen' then p_order->>'ilPlaceId' else p_order->>'ilRemoveId' end) is distinct from sid
   or exists(select 1 from jsonb_object_keys(d) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','ilSignalMaterials','plan','planNaam','foto','zagen','qsPrepared','ilOrderVersion','ilOrderRev','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige gekoppelde signalisatie';end if;
  ids:=array_append(ids,sid);
 end loop;
 machine:=nullif(p_order->>'ilMachineId','');
 if p_assignee is not null and machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into old_data from public.items where id=p_id;
 if found then
  if old_data @> p_order and (case when p_assignee is null then old_data->>'ilDirectAt' is null else old_data->>'ilDirectAssignee'=p_assignee and old_data->>'ilDirectDay'=p_day::text end)
   and not exists(select 1 from jsonb_array_elements(p_signals) x where not exists(select 1 from public.items i where i.id=x->>'id' and i.data @> (x->'data'))) then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al of is gewijzigd';end if;
 if exists(select 1 from public.items where id=any(ids)) or exists(select 1 from public.qs_plan_drafts where item_id=any(ids)) then raise exception 'Opdracht-ID bestaat al';end if;
 if not exists(select 1 from public.projects p where p.id=p_order->>'pid' and p.data->>'status'='open' and coalesce(p.data->>'verwijderd','false')<>'true' and p.data->>'verwijderdOp' is null) then raise exception 'Project niet open';end if;
 for e in select value from jsonb_array_elements(p_signals) loop
  insert into public.items(id,data,updated_at) values(e->>'id',e->'data',now());
 end loop;
 if p_assignee is not null then return public.il_create_direct_order(p_id,p_order,p_assignee,p_day);end if;
 insert into public.items(id,data,updated_at) values(p_id,p_order,now());
 return p_id;
end;
$il_linked$;
revoke all on function public.il_create_linked_order(text,jsonb,jsonb,text,date) from public,anon,authenticated;
grant execute on function public.il_create_linked_order(text,jsonb,jsonb,text,date) to authenticated;

commit;
-- Check after migration (read only):
select 'Planning' as onderdeel,to_regprocedure('public.qs_publish_plan(jsonb)') is not null as ok
union all select 'Machinepark',to_regprocedure('public.il_fleet_read()') is not null
union all select 'Direct inplannen',to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is not null
union all select 'Opdrachtbeveiliging',exists(select 1 from pg_trigger where tgname='il_guard_flat_order' and tgrelid='public.items'::regclass and tgenabled in ('O','A'));
