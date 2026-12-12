-- 3.3.7: DESTRUCTIVE for legacy Overige orders only. Backup first. Run in SQL Editor before using the new app.
begin;
do $$ begin
 if to_regclass('public.il_work_events') is null or to_regclass('public.il_notices') is null or to_regprocedure('public.il_create_linked_order(text,jsonb,jsonb,text,date)') is null then raise exception 'Installeer eerst migraties tot 3.3.5';end if;
 if auth.uid() is not null then raise exception 'Voer uit als databasebeheerder in SQL Editor';end if;
end $$;
lock table public.qs_plan_drafts in share row exclusive mode;
lock table public.items in share row exclusive mode;
-- Keep the entire cleanup in one PL/pgSQL block: no session-local temporary table.
do $il_cleanup$
declare
 removed_ids text[] := array[]::text[];
 added_ids text[] := array[]::text[];
begin
 select coalesce(array_agg(id),array[]::text[]) into removed_ids
 from public.items where data->>'taak'='Overige' and data->>'kind'='vak';

 -- Delete exclusively linked signage, preserving signage shared with other work.
 select coalesce(array_agg(s.id),array[]::text[]) into added_ids
 from public.items s where s.data->>'taak'='Signalisatie'
 and (s.data->>'ilSignalFor'=any(removed_ids) or exists(
   select 1 from public.items o where o.id=any(removed_ids)
   and s.id in (o.data->>'ilPlaceId',o.data->>'ilRemoveId')))
 and not exists(
   select 1 from public.items o where not(o.id=any(removed_ids)) and o.id<>s.id
   and (s.id in (o.data->>'ilPlaceId',o.data->>'ilRemoveId') or s.data->>'ilSignalFor'=o.id));
 removed_ids := removed_ids || added_ids;

 -- Include dependent item rows (e.g. photos), recursively.
 loop
  select coalesce(array_agg(i.id),array[]::text[]) into added_ids
  from public.items i where i.data->>'bron'=any(removed_ids) and not(i.id=any(removed_ids));
  exit when cardinality(added_ids)=0;
  removed_ids := removed_ids || added_ids;
 end loop;

 -- Shared signage stays; only remove its obsolete reference.
 update public.items i set data=i.data-'ilSignalFor',updated_at=now()
 where i.data->>'ilSignalFor'=any(removed_ids) and not(i.id=any(removed_ids));

 delete from public.qs_plan_drafts where item_id=any(removed_ids) or patch->>'taak'='Overige';
 delete from public.il_work_events where order_id=any(removed_ids);
 delete from public.il_notices where order_id=any(removed_ids);
 -- Discard daily notices only if they actually refer exclusively to deleted orders.
 delete from public.il_notices n where n.kind='daily'
 and exists(select 1 from jsonb_array_elements_text(n.order_ids) x(val) where x.val=any(removed_ids))
 and not exists(select 1 from jsonb_array_elements_text(n.order_ids) x(val) where not(x.val=any(removed_ids)));
 update public.il_notices n set order_ids=(
  select coalesce(jsonb_agg(x.val order by x.ord),'[]'::jsonb)
  from jsonb_array_elements_text(n.order_ids) with ordinality x(val,ord)
  where not(x.val=any(removed_ids)))
 where n.kind='daily' and exists(
  select 1 from jsonb_array_elements_text(n.order_ids) x(val) where x.val=any(removed_ids));
 -- qs_costs has ON DELETE CASCADE; storage objects are not deleted by SQL.
 delete from public.items where id=any(removed_ids);
 update public.items set data=jsonb_set(data,'{tarieven}',(data->'tarieven')-'overig'),updated_at=now()
 where id='cfg-tarieven' and jsonb_typeof(data->'tarieven')='object' and (data->'tarieven')?'overig';
 raise notice 'Aantal oude opdracht-/afhankelijke itemrijen geselecteerd voor verwijdering: %',cardinality(removed_ids);
end;
$il_cleanup$;
create or replace function public.il_order_validate(p jsonb) returns void
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare n numeric; t text:=p->>'taak';
begin
 if p->>'kind' is distinct from 'vak' or not coalesce(t in ('Voegvullen','Zagen','Boren','Signalisatie','Transport','Werfwerkzaamheden'),false) then raise exception 'Ongeldig opdrachttype';end if;
 if coalesce(p->>'uren','') !~ '^[0-9]{1,3}([.][0-9]{1,8})?$' then raise exception 'Vul de geschatte werkduur in';end if;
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
 if t in ('Transport','Werfwerkzaamheden') and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
 if t='Transport' then
  if not coalesce(p->>'actie' in ('ophalen','leveren','machine'),false) then raise exception 'Ongeldig transporttype';end if;
  if nullif(btrim(coalesce(p->>'ilPickup','')),'') is null or nullif(btrim(coalesce(p->>'adres','')),'') is null then raise exception 'Ophaal- en afleveradres zijn verplicht';end if;
 end if;
 if t='Werfwerkzaamheden' and not coalesce(p->>'actie' in ('herstellen','opbraak','reinigen','opruimen','voorbereiden','afwerking','overig'),false) then raise exception 'Ongeldige werfwerkzaamheden';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$$;
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilPickupLat','ilPickupLng','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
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
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where (i.data->>'pid' is null or exists(select 1 from public.projects p where p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where (j->>'pid' is null or exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where (i.data->>'pid' is null or exists(select 1 from public.projects p where p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;
create or replace function public.il_create_linked_order(p_id text,p_order jsonb,p_signals jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $il_linked$
declare actor text; e jsonb; d jsonb; sid text; ids text[]; old_data jsonb; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id) not between 1 and 200 or jsonb_typeof(p_order) is distinct from 'object' or jsonb_typeof(p_signals) is distinct from 'array' or (p_assignee is null)<>(p_day is null) then raise exception 'Ongeldige opdracht';end if;
 if jsonb_array_length(p_signals)>2 or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' or coalesce(p_order->>'uren','') !~ '^[1-8]$' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilPickupLat','ilPickupLng','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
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
commit;
