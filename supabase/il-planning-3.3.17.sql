-- InfraLink 3.3.17: period availability and hard checks on planning publication.
-- Requires 3.3.12 and 3.3.16. No existing records are modified by installing this migration.
begin;
do $require$
begin
 if to_regprocedure('public.il_crew_map(jsonb)') is null or to_regprocedure('public.il_transport_one_executor()') is null then raise exception 'Installeer eerst migraties 3.3.12 en 3.3.16';end if;
end;
$require$;
create or replace function public.il_plan_capacity_period(p_person text,p_from date,p_to date,p_hours numeric,p_reason text,p_weekend boolean default false) returns integer
language plpgsql security definer set search_path=public,pg_temp as $period$
declare day date; existing_id text; n integer:=0; hours numeric; stamp bigint:=floor(extract(epoch from clock_timestamp())*1000)::bigint; patch jsonb;
begin
 if not coalesce(public.is_beheer(),false) then raise exception 'Alleen management wijzigt beschikbaarheid';end if;
 if p_person is null or not exists(select 1 from public.members m where m.id=p_person and m.data->>'status' in ('approved','uitgelogd')) then raise exception 'Medewerker niet beschikbaar';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>365 or not coalesce(p_reason in ('hours','leave','sick','absent'),false) or p_hours is null or p_hours<0 or p_hours>24 then raise exception 'Ongeldige beschikbaarheid';end if;
 hours:=case when p_reason='hours' then p_hours else 0 end;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 for day in select g::date from generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') g loop
  if not coalesce(p_weekend,false) and p_from<>p_to and extract(isodow from day)>5 then continue;end if;
  patch:=jsonb_build_object('kind','cfg','qsCapacityFor',p_person,'qsCapacityDate',day::text,'qsCapacityHours',hours,'qsCapacityReason',p_reason,'qsCapacityUpdatedAt',stamp,'qsCapacityUpdatedBy',auth.uid()::text);
  -- Update all old records for this person/day, preserving any non-capacity fields.
  update public.items i set data=i.data||patch,updated_at=now() where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_person and i.data->>'qsCapacityDate'=day::text;
  if not found then
   existing_id:='cfg-cap-'||p_person||'-'||day::text;
   insert into public.items(id,data,updated_at) values(existing_id,patch||jsonb_build_object('door',auth.uid()::text,'tijd',stamp),now());
  end if;
  n:=n+1;
 end loop;
 return n;
end;
$period$;
-- Check every published changed order against current capacity and machine state.
-- Warnings such as overcapacity or time overlap remain management decisions.
create or replace function public.il_plan_publication_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $guard$
declare j jsonb:=new.data; day text; person text; persons text[]; machine text;
begin
 if current_setting('qs.plan_publishing',true) is distinct from 'on' then return new;end if;
 if j->>'gedaan'='true' or j->>'kind' not in ('vak','plan') then return new;end if;
 if j->>'kind'='vak' then
  day:=j->>'gepland';if day is null or j->>'genomen' is null then return new;end if;
  persons:=array[j->>'genomen']||array(select jsonb_object_keys(public.il_crew_map(j)));
 else
  day:=j->>'datum';persons:=array[coalesce(j->>'voor',j->>'door')];
 end if;
 if day is null then return new;end if;
 foreach person in array persons loop
  if person is null then continue;end if;
  if not exists(select 1 from public.members m where m.id=person and m.data->>'status' in ('approved','uitgelogd')) then raise exception 'Medewerker niet beschikbaar';end if;
  if exists(select 1 from public.items c where c.data->>'kind'='cfg' and c.data->>'qsCapacityFor'=person and c.data->>'qsCapacityDate'=day and case when coalesce(c.data->>'qsCapacityHours','')~'^[0-9]+([.][0-9]+)?$' then (c.data->>'qsCapacityHours')::numeric=0 else false end) then raise exception 'Medewerker afwezig op %',day;end if;
 end loop;
 machine:=nullif(j->>'ilMachineId','');
 if j->>'kind'='vak' and machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<(now() at time zone 'Europe/Brussels')::date and r.project_id is distinct from j->>'pid') then raise exception 'Machine nog bij ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=j->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=day::date and r.end_date>=day::date) then raise exception 'Geen bevestigde machineverhuur voor dit project / deze dag';end if;
 end if;
 return new;
end;
$guard$;
drop trigger if exists il_plan_publication_guard on public.items;
create trigger il_plan_publication_guard before insert or update on public.items for each row execute function public.il_plan_publication_guard();
revoke all on function public.il_plan_capacity_period(text,date,date,numeric,text,boolean),public.il_plan_publication_guard() from public,anon,authenticated;
grant execute on function public.il_plan_capacity_period(text,date,date,numeric,text,boolean) to authenticated;
commit;
