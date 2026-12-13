-- InfraLink 3.3.30: machine arrival from completion of a machine-linked work order.
-- Requires 3.3.29. No backfill and no historical rate changes.
begin;
do $$ begin
 if to_regprocedure('public.il_fleet_transport_arrival()') is null or not exists(select 1 from information_schema.columns where table_schema='public' and table_name='il_fleet_machines' and column_name='current_location') then
  raise exception 'Installeer eerst il-fleet-logistics-3.3.29.sql';
 end if;
end $$;
create or replace function public.il_fleet_work_arrival() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $arrival$
declare
 m public.il_fleet_machines%rowtype;
 r public.il_fleet_rentals%rowtype;
 p jsonb;
 site text;
 mid text;
 pid text;
 recorded timestamptz;
 today date:=(clock_timestamp() at time zone 'Europe/Brussels')::date;
 workday date;
 workend timestamptz;
begin
 -- Only a real transition from open to completed; not approval, editing or reopening.
 if new.data->>'kind' is distinct from 'vak'
  or new.data->>'taak'='Transport'
  or new.data->>'gedaan' is distinct from 'true'
  or old.data->>'gedaan'='true'
  or new.data->>'qsDeletedAt' is not null
  or new.data->>'ilRetired'='true' then return new;end if;
 mid:=nullif(btrim(coalesce(new.data->>'ilMachineId','')),'');
 pid:=nullif(btrim(coalesce(new.data->>'pid','')),'');
 if mid is null or pid is null then return new;end if;
 -- A completion must not also silently change the linked machine or work location.
 if old.data->>'ilMachineId' is distinct from new.data->>'ilMachineId'
  or old.data->>'pid' is distinct from new.data->>'pid'
  or old.data->>'adres' is distinct from new.data->>'adres' then return new;end if;
 select data into p from public.projects where id=pid;
 if p is null or p->>'verwijderd'='true' then return new;end if;
 site:=coalesce(nullif(btrim(new.data->>'adres'),''),nullif(btrim(p->>'adres'),''));
 if site is null then return new;end if;
 -- Planned day is only a conservative staleness check, never proof of a physical arrival time.
 if coalesce(new.data->>'gepland','')~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
  begin workday:=(new.data->>'gepland')::date;exception when datetime_field_overflow or invalid_datetime_format then workday:=null;end;
 end if;
 if workday>today then return new;end if;
 if coalesce(new.data->>'eindOp','')~'^[0-9]{13}$' then
  workend:=to_timestamp((new.data->>'eindOp')::numeric/1000);
  if workend>clock_timestamp() then workend:=null;end if;
 end if;
 -- Same lock order as transport completion. Do not acquire the global fleet lock inside an item trigger.
 select * into m from public.il_fleet_machines where id=mid for update;
 if m.id is null or m.state='archived' then return new;end if;
 -- Do not contradict a different active booking, or a more recent registered movement.
 if exists(select 1 from public.il_fleet_rentals q where q.machine_id=mid and q.status='active' and q.project_id<>pid) then return new;end if;
 if m.location_recorded_at is not null and (m.current_project_id is distinct from pid or m.current_location is distinct from site) then
  if workend is not null and m.location_recorded_at>workend then return new;end if;
  if workday is not null and (m.location_recorded_at at time zone 'Europe/Brussels')::date>workday then return new;end if;
  -- Without trustworthy work timing, do not overwrite a different recorded location based on an unplanned task.
  if workday is null and workend is null then return new;end if;
  -- A same-day completed transport to a different project/location is stronger evidence than a late checkbox.
  if m.location_source='transport' and workend is null and (m.location_recorded_at at time zone 'Europe/Brussels')::date=today then return new;end if;
 end if;
 recorded:=clock_timestamp();
 update public.il_fleet_machines set current_location=site,current_project_id=pid,location_recorded_at=recorded,location_source='work_completion' where id=mid;
 -- No reservation required to record the last known physical site. Activate only a matching current period.
 select * into r from public.il_fleet_rentals q where q.machine_id=mid and q.project_id=pid and q.status='reserved' and today between q.start_date and q.end_date and (workday is null or workday between q.start_date and q.end_date) order by q.start_date,q.id limit 1 for update;
 if r.id is not null and m.state='available' and not exists(select 1 from public.il_fleet_rentals q where q.machine_id=mid and q.status='active') then
  update public.il_fleet_rentals set status='active',actual_start=today,revision=revision+1,updated_at=now() where id=r.id returning * into r;
  if auth.uid() is not null then
   insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(r.id,'rental','work_arrival',auth.uid(),to_jsonb(r)||jsonb_build_object('order_id',new.id));
  end if;
 end if;
 return new;
end;
$arrival$;
drop trigger if exists il_fleet_work_arrival on public.items;
create trigger il_fleet_work_arrival after update on public.items for each row execute function public.il_fleet_work_arrival();
revoke all on function public.il_fleet_work_arrival() from public,anon,authenticated;
commit;
