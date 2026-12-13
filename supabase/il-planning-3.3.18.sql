-- InfraLink 3.3.18: planned duration, separate from estimated and actual time;
-- day-start notice for every affected person/day after sending. No deletion.
begin;
do $require$
declare definition text; anchor text;
begin
 if to_regprocedure('public.il_plan_publication_guard()') is null or to_regclass('public.il_notices') is null then raise exception 'Installeer eerst migraties 3.3.5 en 3.3.17';end if;
 select pg_get_functiondef('public.qs_stage_plan(text,text,jsonb,jsonb,text)'::regprocedure) into definition;
 anchor:='''terugGezien'',''ilCrew''';
 if strpos(definition,anchor||',''ilPlanDuration''')=0 then
  if strpos(definition,anchor)=0 then raise exception 'Onverwachte conceptfunctie; installeer 3.3.12';end if;
  execute replace(definition,anchor,anchor||',''ilPlanDuration''');
 end if;
 select pg_get_functiondef('public.qs_guard_planning_role()'::regprocedure) into definition;
 anchor:='''voorNaam'',''uur'',''ilCrew''';
 if strpos(definition,anchor||',''ilPlanDuration''')=0 then
  if strpos(definition,anchor)=0 then raise exception 'Onverwachte planningsbeveiliging; installeer 3.3.12';end if;
  execute replace(definition,anchor,anchor||',''ilPlanDuration''');
 end if;
end;
$require$;
create or replace function public.il_plan_validate_duration(j jsonb) returns void
language plpgsql immutable set search_path=public,pg_temp as $validate$
declare mins integer; h text;
begin
 if j->>'kind' is distinct from 'vak' or j->>'ilPlanDuration' is null then return;end if;
 if jsonb_typeof(j->'ilPlanDuration') is distinct from 'number' or (j->>'ilPlanDuration') !~ '^[0-9]{1,3}$' then raise exception 'Ongeldige geplande duur';end if;
 mins:=(j->>'ilPlanDuration')::integer;
 if mins<15 or mins>720 then raise exception 'Geplande duur moet tussen 15 minuten en 12 uur liggen';end if;
 h:=nullif(j->>'uur','');
 if h is not null then
  if h !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Ongeldig startuur';end if;
  if substring(h,1,2)::integer*60+substring(h,4,2)::integer+mins>1440 then raise exception 'Tijdsblok loopt voorbij middernacht';end if;
 end if;
end;
$validate$;
create or replace function public.il_plan_duration_draft() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $draft$
declare current_order jsonb;
begin
 if new.action='update' then
  select data into current_order from public.items where id=new.item_id;
  perform public.il_plan_validate_duration(coalesce(current_order,'{}'::jsonb)||coalesce(new.patch,'{}'::jsonb));
 end if;
 return new;
end;
$draft$;
drop trigger if exists il_plan_duration_draft on public.qs_plan_drafts;
create trigger il_plan_duration_draft before insert or update on public.qs_plan_drafts for each row execute function public.il_plan_duration_draft();
create or replace function public.il_plan_duration_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $guard$
begin
 perform public.il_plan_validate_duration(new.data);
 return new;
end;
$guard$;
drop trigger if exists il_plan_duration_guard on public.items;
create trigger il_plan_duration_guard before insert or update on public.items for each row execute function public.il_plan_duration_guard();

-- Durable in-app notification. Deferred: reads the final state of the complete send.
-- One notice per recipient/day/transaction, including crew and removed assignments.
create or replace function public.il_plan_day_notice() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $notice$
declare a jsonb:='{}'::jsonb; b jsonb:=new.data; rec record; first_hour text; first_title text; first_addr text; amount integer; ids jsonb; text_body text;
begin
 if tg_op='UPDATE' then a:=old.data;end if;
 if b->>'kind' is distinct from 'vak' then return new;end if;
 if not ((b->>'qsPublishedAt' is not null and b->>'qsPublishedAt' is distinct from a->>'qsPublishedAt') or (b->>'ilDirectAt' is not null and b->>'ilDirectAt' is distinct from a->>'ilDirectAt')) then return new;end if;
 for rec in
  select distinct d.person,d.day from (
    select a->>'genomen' as person,a->>'gepland' as day union all
    select jsonb_object_keys(public.il_crew_map(a)),a->>'gepland' union all
    select b->>'genomen',b->>'gepland' union all
    select jsonb_object_keys(public.il_crew_map(b)),b->>'gepland'
  ) d join public.members m on m.id=d.person and m.data->>'status' in ('approved','uitgelogd')
  where d.person is not null and d.day ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and d.day>=(now() at time zone 'Europe/Brussels')::date::text
 loop
  select count(*)::integer,coalesce(jsonb_agg(i.id order by i.data->>'uur' nulls last,i.id),'[]'::jsonb) into amount,ids
  from public.items i join public.projects p on p.id=i.data->>'pid' and p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true'
  where i.data->>'kind'='vak' and i.data->>'gepland'=rec.day and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  and (i.data->>'genomen'=rec.person or public.il_crew_map(i.data) ? rec.person);
  select i.data->>'uur',i.data->>'taak',case when i.data->>'taak'='Transport' then i.data->>'ilPickup' else i.data->>'adres' end into first_hour,first_title,first_addr
  from public.items i join public.projects p on p.id=i.data->>'pid' and p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true'
  where i.data->>'kind'='vak' and i.data->>'gepland'=rec.day and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  and (i.data->>'genomen'=rec.person or public.il_crew_map(i.data) ? rec.person) and coalesce(i.data->>'uur','') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
  order by i.data->>'uur',i.id limit 1;
  text_body:=to_char(rec.day::date,'DD/MM/YYYY')||' · '||amount||' opdracht(en). '||case when amount=0 then 'Geen opdrachten meer ingepland.' when first_hour is null then 'Startuur nog niet vastgelegd.' else 'Jouw eerste geplande opdracht start om '||first_hour||'. '||coalesce(first_title,'Opdracht')||case when nullif(first_addr,'') is null then '' else ' · '||first_addr end end;
  insert into public.il_notices(recipient,event_key,kind,title,body,order_ids)
  values(rec.person,'planning-day:'||txid_current()||':'||rec.day,'planning_day','Je dagplanning is bijgewerkt',text_body,ids)
  on conflict(recipient,event_key) do update set body=excluded.body,order_ids=excluded.order_ids;
 end loop;
 return new;
end;
$notice$;
drop trigger if exists il_plan_day_notice on public.items;
create constraint trigger il_plan_day_notice after insert or update on public.items deferrable initially deferred for each row execute function public.il_plan_day_notice();
revoke all on function public.il_plan_validate_duration(jsonb),public.il_plan_duration_draft(),public.il_plan_duration_guard(),public.il_plan_day_notice() from public,anon,authenticated;
commit;
