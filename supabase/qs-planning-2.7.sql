-- Q Service 2.7: private shared draft planning, transactional publication.
-- Run in Supabase SQL Editor after backup. Existing assignments are unchanged.
begin;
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
   if cur is null or cur->>'kind' not in ('vak','plan') or coalesce(cur->>'gedaan','false')='true' or cur->>'qsDeletedAt' is not null or (cur->>'startOp' is not null and cur->>'eindOp' is null) then raise exception 'Opdracht niet beschikbaar of in uitvoering'; end if;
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
      if cur is null or cur->>'qsDeletedAt' is not null or coalesce(cur->>'gedaan','false')='true' or (cur->>'startOp' is not null and cur->>'eindOp' is null) or not public.qs_plan_matches(cur,d.expected) then raise exception 'Opdracht gewijzigd: %',d.item_id; end if;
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
 delete from public.qs_plan_drafts as draft
 where p_versions->>draft.item_id = draft.revision;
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
 if auth.uid() is null or (public.is_beheer() and current_setting('qs.plan_publishing',true)='on') then return new; end if;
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
commit;
