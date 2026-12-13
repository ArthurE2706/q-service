-- InfraLink 3.3.29: operational material planning, atomic linked transport, recorded location.
-- Apply after 3.3.20/21 and the current order/crew/planning migrations. No historical prices deleted.
begin;
select pg_advisory_xact_lock(321032,987);
do $$ begin
 if to_regprocedure('public.il_fleet_write(text,jsonb)') is null or to_regprocedure('public.il_create_linked_order(text,jsonb,jsonb,text,date)') is null or to_regprocedure('public.il_order_validate(jsonb)') is null or to_regclass('public.qs_plan_drafts') is null then raise exception 'Installeer eerst de bestaande materieel- en opdrachtmigraties';end if;
 if to_regprocedure('public.il_fleet_write_legacy_3329(text,jsonb)') is null then
  alter function public.il_fleet_write(text,jsonb) rename to il_fleet_write_legacy_3329;
 end if;
end $$;
revoke all on function public.il_fleet_write_legacy_3329(text,jsonb) from public,anon,authenticated;
alter table public.il_fleet_machines add column if not exists current_location text;
alter table public.il_fleet_machines add column if not exists current_project_id text;
alter table public.il_fleet_machines add column if not exists location_recorded_at timestamptz;
alter table public.il_fleet_machines add column if not exists location_source text;
alter table public.il_fleet_rentals add column if not exists destination text;
alter table public.il_fleet_rentals add column if not exists transport_mode text;
alter table public.il_fleet_rentals add column if not exists inbound_order_id text;
alter table public.il_fleet_rentals add column if not exists outbound_order_id text;
alter table public.il_fleet_rentals add column if not exists billing_disabled boolean not null default false;
create unique index if not exists il_fleet_inbound_unique on public.il_fleet_rentals(inbound_order_id) where inbound_order_id is not null;
-- Rate-pending remains available for a future billing release, but never blocks logistics.
drop trigger if exists il_fleet_pending_rate_guard on public.il_fleet_rentals;

create or replace function public.il_fleet_transport_create(p_id text,p_project text,p_machine text,p_from text,p_to text,p_date date,p_hours integer)
returns text language plpgsql security definer set search_path=public,pg_temp as $transport$
declare m public.il_fleet_machines%rowtype; stamp bigint; v jsonb; actor_name text;
begin
 if not coalesce(public.il_fleet_role() in ('beheerder','werfleider'),false) then raise exception 'Geen toegang';end if;
 if length(coalesce(btrim(p_from),'')) not between 1 and 400 or length(coalesce(btrim(p_to),'')) not between 1 and 400 or p_date is null or p_date<(now() at time zone 'Europe/Brussels')::date or p_hours is null or p_hours not between 1 and 8 then raise exception 'Vul geldige transportadressen, datum en duur (1–8 uur) in';end if;
 select * into m from public.il_fleet_machines where id=p_machine;
 if m.id is null or m.state='archived' then raise exception 'Machine niet beschikbaar';end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 select coalesce(data->>'naam','') into actor_name from public.members where id=auth.uid()::text;
 v:=jsonb_build_object('pid',p_project,'kind','vak','taak','Transport','actie','machine','uren',p_hours,'adres',btrim(p_to),'ilPickup',btrim(p_from),'ilTransportMachineId',m.id,'ilTransportMachineLabel',m.code||' · '||m.brand||' '||m.model,'nota','Machinetransport · '||m.code,'qsDesiredDate',p_date::text,'qsPrepared',true,'spoed',false,'zagen',false,'ilOrderVersion',1,'ilOrderRev',stamp,'door',auth.uid()::text,'doorNaam',coalesce(actor_name,''),'tijd',stamp,'aangevraagd',stamp,'gedaan',false);
 perform public.il_order_validate(v);
 return public.il_create_linked_order(p_id,v,'[]'::jsonb,null,null);
end;
$transport$;

create or replace function public.il_fleet_write(op text,p jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $logistics$
declare role_name text:=public.il_fleet_role(); rid text:=p->>'id'; r public.il_fleet_rentals%rowtype; nxt public.il_fleet_rentals%rowtype; m public.il_fleet_machines%rowtype; project_data jsonb; answer jsonb; mode text; dest text; oid text; td date; today date:=(clock_timestamp() at time zone 'Europe/Brussels')::date; from_addr text; existing_order jsonb; expected_rev integer;
begin
 if not coalesce(role_name in ('beheerder','werfleider'),false) then raise exception 'Geen toegang tot machinepark';end if;
 if p is null or jsonb_typeof(p)<>'object' or length(coalesce(rid,'')) not between 1 and 100 then raise exception 'Ongeldige aanvraag';end if;
 perform pg_advisory_xact_lock(321032,987);
 -- Use the same lock order as linked orders and the central planning engine.
 if op in ('request','return','cancel','resize','issue') then
  lock table public.qs_plan_drafts in share row exclusive mode;
  lock table public.items in share row exclusive mode;
 end if;
 if op='machine' then
  select * into m from public.il_fleet_machines where id=rid for update;
  -- Existing rates remain exactly as stored, regardless of client payload.
  return public.il_fleet_write_legacy_3329(op,p||jsonb_build_object('day_rate',coalesce(m.day_rate,0),'hour_rate',m.hour_rate,'week_rate',m.week_rate,'weekends',coalesce(m.weekends,true)));
 elsif op='request' then
  select * into m from public.il_fleet_machines where id=p->>'machine_id' for update;
  mode:=coalesce(p->>'transport_mode','later');
  if mode not in ('create','already','later') then raise exception 'Kies hoe het transport geregeld wordt';end if;
  select data into project_data from public.projects where id=p->>'project_id';
  dest:=left(btrim(coalesce(nullif(p->>'destination',''),project_data->>'adres','')),400);
  -- The legacy RPC enforces role, active project, valid dates, technical status, overlap and request idempotency.
  answer:=public.il_fleet_write_legacy_3329('request',p||jsonb_build_object('unit','day','planned_hours',null));
  select * into r from public.il_fleet_rentals where id=rid for update;
  if r.status<>'requested' then
   if r.transport_mode is distinct from mode or coalesce(r.destination,'') is distinct from dest then raise exception 'Reservering bestaat al met andere transportgegevens';end if;
   if mode='create' then
    select data into existing_order from public.items where id=r.inbound_order_id;
    if r.inbound_order_id is distinct from rid||'-in' or existing_order->>'ilPickup' is distinct from btrim(p->>'pickup') or existing_order->>'adres' is distinct from dest or existing_order->>'qsDesiredDate' is distinct from p->>'transport_date' or existing_order->>'uren' is distinct from p->>'transport_hours' then raise exception 'Transport bestaat al; controleer de gekoppelde opdracht';end if;
   end if;
   return jsonb_build_object('id',r.id,'revision',r.revision,'transport_id',r.inbound_order_id);
  end if;
  if mode='create' then
   td:=(p->>'transport_date')::date;
   if td is null or td>r.start_date then raise exception 'Transport moet uiterlijk op de eerste gebruiksdag gebeuren';end if;
   oid:=public.il_fleet_transport_create(rid||'-in',r.project_id,r.machine_id,p->>'pickup',dest,td,(p->>'transport_hours')::integer);
  end if;
  update public.il_fleet_rentals set status='reserved',unit='day',rate=0,weekends=true,billing_disabled=true,destination=dest,transport_mode=mode,inbound_order_id=oid,revision=revision+1,updated_at=now() where id=rid returning * into r;
  if mode='already' and r.start_date=today and dest<>'' and not exists(select 1 from public.il_fleet_rentals q where q.machine_id=r.machine_id and q.status='active') then
   answer:=public.il_fleet_write_legacy_3329('issue',jsonb_build_object('id',r.id,'revision',r.revision));
   select * into r from public.il_fleet_rentals where id=rid;
   update public.il_fleet_machines set current_location=dest,current_project_id=r.project_id,location_recorded_at=now(),location_source='arrival' where id=r.machine_id;
  end if;
  insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(rid,'rental','plan',auth.uid(),to_jsonb(r));
  return jsonb_build_object('id',rid,'revision',r.revision,'transport_id',oid);
 elsif op in ('approve','cancel','issue','resize','return') then
  select * into r from public.il_fleet_rentals where id=rid;
  if r.id is null then raise exception 'Reservering niet beschikbaar';end if;
  select * into m from public.il_fleet_machines where id=r.machine_id for update;
  select * into r from public.il_fleet_rentals where id=rid for update;
  expected_rev:=(p->>'revision')::integer;
  if r.revision is distinct from expected_rev then raise exception 'Reservering intussen gewijzigd; vernieuw';end if;
  select data into project_data from public.projects where id=r.project_id;
  dest:=coalesce(nullif(r.destination,''),nullif(project_data->>'adres',''));
  select data into existing_order from public.items where id=r.inbound_order_id;
  if op='approve' then
   if role_name<>'beheerder' or r.status<>'requested' then raise exception 'Ongeldige oude aanvraag';end if;
   update public.il_fleet_rentals set unit='day',planned_hours=null where id=rid;
   answer:=public.il_fleet_write_legacy_3329(op,p);
   update public.il_fleet_rentals set rate=0,weekends=true,billing_disabled=true,destination=coalesce(dest,''),transport_mode='later',revision=revision+1 where id=rid returning * into r;
   insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(rid,'rental','plan',auth.uid(),to_jsonb(r));
   return jsonb_build_object('id',rid,'revision',r.revision);
  elsif op='cancel' then
   if existing_order is not null and existing_order->>'qsDeletedAt' is null and existing_order->>'ilRetired' is distinct from 'true' and existing_order->>'gedaan' is distinct from 'true' then raise exception 'Annuleer eerst de gekoppelde open transportopdracht';end if;
   return public.il_fleet_write_legacy_3329(op,p);
  elsif op='resize' then
   if r.status='reserved' and existing_order is not null and existing_order->>'qsDeletedAt' is null and existing_order->>'gedaan' is distinct from 'true' and greatest(coalesce(existing_order->>'gepland',''),coalesce(existing_order->>'qsDesiredDate',''))>coalesce(p->>'start_date','') then raise exception 'Pas eerst de transportdatum aan';end if;
   return public.il_fleet_write_legacy_3329(op,p);
  elsif op='issue' then
   if existing_order is not null and existing_order->>'qsDeletedAt' is null and existing_order->>'ilRetired' is distinct from 'true' and existing_order->>'gedaan' is distinct from 'true' then raise exception 'Werk eerst het gekoppelde transport af';end if;
   if dest is null then raise exception 'Vul eerst het werfadres in';end if;
   answer:=public.il_fleet_write_legacy_3329(op,p);
   update public.il_fleet_machines set current_location=dest,current_project_id=r.project_id,location_recorded_at=now(),location_source='arrival' where id=r.machine_id;
   return answer;
  else
   mode:=coalesce(p->>'finish_mode','stay');
   if mode not in ('stay','depot','next') then raise exception 'Kies de volgende bestemming';end if;
   if r.status<>'active' then raise exception 'Machine is niet op de werf geregistreerd';end if;
   if mode<>'stay' then
    from_addr:=btrim(coalesce(nullif(p->>'pickup',''),m.current_location,dest,''));
    td:=(p->>'transport_date')::date;
    if mode='next' then
     select * into nxt from public.il_fleet_rentals q where q.id=p->>'next_id' and q.machine_id=r.machine_id and q.status='reserved' and q.id<>rid and q.end_date>=today for update;
     if nxt.id is null then raise exception 'Volgende reservering niet beschikbaar';end if;
     if nxt.inbound_order_id is not null then
      select data into existing_order from public.items where id=nxt.inbound_order_id;
      if existing_order is not null and existing_order->>'qsDeletedAt' is null and existing_order->>'ilRetired' is distinct from 'true' and existing_order->>'gedaan' is distinct from 'true' then oid:=nxt.inbound_order_id;end if;
     end if;
     if oid is null then
      if td is null or td>nxt.start_date then raise exception 'Transport moet uiterlijk op de eerste gebruiksdag gebeuren';end if;
      select data into project_data from public.projects where id=nxt.project_id;
      dest:=coalesce(nullif(p->>'destination',''),nullif(nxt.destination,''),project_data->>'adres');
      oid:=public.il_fleet_transport_create(rid||'-out',nxt.project_id,r.machine_id,from_addr,dest,td,(p->>'transport_hours')::integer);
      update public.il_fleet_rentals set inbound_order_id=oid,transport_mode='create',destination=dest,revision=revision+1,updated_at=now() where id=nxt.id;
     end if;
    else
     dest:=coalesce(nullif(p->>'destination',''),m.depot);
     oid:=public.il_fleet_transport_create(rid||'-out',r.project_id,r.machine_id,from_addr,dest,td,(p->>'transport_hours')::integer);
    end if;
   end if;
   answer:=public.il_fleet_write_legacy_3329('return',p);
   update public.il_fleet_rentals set outbound_order_id=oid,revision=revision+1 where id=rid returning * into r;
   -- Ending a period does not move a machine; only actual transport completion does.
   return jsonb_build_object('id',rid,'revision',r.revision,'transport_id',oid);
  end if;
 end if;
 return public.il_fleet_write_legacy_3329(op,p);
end;
$logistics$;

-- Update last recorded location, not the fixed depot, on a real completion transition.
-- Serialize via machine row lock; never take the fleet advisory lock from an items trigger.
create or replace function public.il_fleet_transport_arrival() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $arrival$
declare m public.il_fleet_machines%rowtype; r public.il_fleet_rentals%rowtype; project_data jsonb; target_project text; dest text; today date:=(clock_timestamp() at time zone 'Europe/Brussels')::date;
begin
 if new.data->>'kind' is distinct from 'vak' or new.data->>'taak' is distinct from 'Transport' or new.data->>'actie' is distinct from 'machine' or new.data->>'gedaan' is distinct from 'true' or old.data->>'gedaan'='true' or new.data->>'qsDeletedAt' is not null or new.data->>'ilRetired'='true' then return new;end if;
 if new.data->>'ilTransportMachineId' is distinct from old.data->>'ilTransportMachineId' or new.data->>'adres' is distinct from old.data->>'adres' then raise exception 'Wijzig transportgegevens vóór het afwerken';end if;
 dest:=nullif(btrim(coalesce(new.data->>'adres','')),'');
 if dest is null then return new;end if;
 select * into m from public.il_fleet_machines where id=new.data->>'ilTransportMachineId' for update;
 if m.id is null then return new;end if;
 select * into r from public.il_fleet_rentals where inbound_order_id=new.id for update;
 if r.id is not null and r.machine_id=m.id and r.project_id=new.data->>'pid' and r.status in ('reserved','active') then
  target_project:=r.project_id;
 else
  select data into project_data from public.projects where id=new.data->>'pid';
  if lower(btrim(coalesce(project_data->>'adres','')))=lower(dest) then target_project:=new.data->>'pid';end if;
 end if;
 update public.il_fleet_machines set current_location=dest,current_project_id=target_project,location_recorded_at=clock_timestamp(),location_source='transport' where id=m.id;
 if r.id is not null and r.machine_id=m.id and r.status='reserved' and target_project=r.project_id and today between r.start_date and r.end_date and m.state='available' and not exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.status='active') then
  update public.il_fleet_rentals set status='active',actual_start=today,revision=revision+1,updated_at=now() where id=r.id returning * into r;
  if auth.uid() is not null then insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(r.id,'rental','transport_arrival',auth.uid(),to_jsonb(r));end if;
 end if;
 return new;
end;
$arrival$;
drop trigger if exists il_fleet_transport_arrival on public.items;
create trigger il_fleet_transport_arrival after update on public.items for each row execute function public.il_fleet_transport_arrival();
revoke all on function public.il_fleet_transport_create(text,text,text,text,text,date,integer),public.il_fleet_transport_arrival(),public.il_fleet_write(text,jsonb) from public,anon,authenticated;
grant execute on function public.il_fleet_write(text,jsonb) to authenticated;
commit;
