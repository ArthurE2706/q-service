-- InfraLink 3.3.12: a single order with a lead and optional co-executors.
-- Apply after 3.3.11. No existing data or finance changes.
begin;
do $prereq$
begin
 if to_regprocedure('public.il_check_signal_chronology()') is null then raise exception 'Installeer eerst migratie 3.3.11';end if;
end;
$prereq$;
create or replace function public.il_crew_map(p jsonb) returns jsonb language sql immutable as $map$
 select case when jsonb_typeof(p->'ilCrew')='object' then p->'ilCrew' else '{}'::jsonb end;
$map$;
create or replace function public.il_assigned_to(p jsonb,who text) returns boolean language sql immutable as $assigned$
 select coalesce(p->>'genomen'=who or public.il_crew_map(p) ? who,false);
$assigned$;
create or replace function public.il_crew_active(p jsonb) returns boolean language sql immutable as $active$
 select exists(select 1 from jsonb_each(case when jsonb_typeof(p->'ilCrewTimes')='object' then p->'ilCrewTimes' else '{}'::jsonb end) e where e.value->>'start' is not null);
$active$;
create or replace function public.il_crew_validate(crew jsonb,lead text) returns void language plpgsql stable security definer set search_path=public,pg_temp as $validate$
declare person record;
begin
 if jsonb_typeof(crew) is distinct from 'object' then raise exception 'Ongeldig uitvoeringsteam';end if;
 if crew='{}'::jsonb then return;end if;
 if lead is null or crew ? lead or (select count(*) from jsonb_object_keys(crew))>30 then raise exception 'Kies één hoofduitvoerder en geldige mede-uitvoerders';end if;
 for person in select * from jsonb_each(crew) loop
  if jsonb_typeof(person.value) is distinct from 'string' or not exists(select 1 from public.members m where m.id=person.key and m.data->>'status'='approved' and m.data->>'role' in ('uitvoerder','zelfstandige') and btrim(m.data->>'naam')=(person.value#>>'{}')) then raise exception 'Mede-uitvoerder niet beschikbaar';end if;
 end loop;
end;
$validate$;
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text; person text; crew jsonb;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilPickupLat','ilPickupLng','ilTransportMachineId','ilTransportMachineLabel','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','ilCrew','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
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
 crew:=public.il_crew_map(p_order);perform public.il_crew_validate(crew,p_assignee);
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;if n<>trunc(n) or n<1 or n>8 then raise exception 'Kies 1 tot 8 uur';end if;
 foreach person in array (array[p_assignee]||array(select jsonb_object_keys(crew))) loop
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=person and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where (i.data->>'pid' is null or exists(select 1 from public.projects p where p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and public.il_assigned_to(i.data,person) and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=person and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where (j->>'pid' is null or exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and public.il_assigned_to(j,person) and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=person and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 end loop;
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
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilPickupLat','ilPickupLng','ilTransportMachineId','ilTransportMachineLabel','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','ilCrew','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 if p_assignee is null and public.il_crew_map(p_order)<>'{}'::jsonb then raise exception 'Kies een hoofduitvoerder';end if;
 ids:=array[p_id];
 for e in select value from jsonb_array_elements(p_signals) loop
  sid:=e->>'id';d:=e->'data';
  if sid is null or length(sid) not between 1 and 200 or sid=any(ids) or jsonb_typeof(d) is distinct from 'object'
   or d->>'pid' is distinct from p_order->>'pid' or d->>'kind' is distinct from 'vak' or d->>'taak' is distinct from 'Signalisatie' or coalesce(d->>'actie','') not in ('plaatsen','weghalen')
   or d->>'door' is distinct from auth.uid()::text or d->>'gedaan' is distinct from 'false' or d->>'ilOrderVersion' is distinct from '1' or d->>'ilOrderRev' is distinct from p_order->>'ilOrderRev' or coalesce(d->>'uren','') !~ '^[1-8]$'
   or (case when d->>'actie'='plaatsen' then p_order->>'ilPlaceId' else p_order->>'ilRemoveId' end) is distinct from sid
   or exists(select 1 from jsonb_object_keys(d) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','ilSignalMaterials','plan','planNaam','foto','zagen','qsPrepared','ilOrderVersion','ilOrderRev','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige gekoppelde signalisatie';end if;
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
   if exists(select 1 from jsonb_object_keys(p_patch) k where k not in ('genomen','genomenNaam','genomenOp','gepland','toegewezenDoor','toegewezenNaam','volg','ingeschreven','inschrGezien','datum','voor','voorNaam','uur','qsHold','qsHoldReason','qsReplanRequested','terugGezien','ilCrew')) then raise exception 'Ongeldige planningsvelden'; end if;
   if p_patch ?| array['qsHold','qsHoldReason','qsReplanRequested','terugGezien'] then
      if cur->>'qsReplanRequested' is distinct from 'true' or p_patch->>'qsHold' is not null or p_patch->>'qsHoldReason' is not null or p_patch->>'qsReplanRequested' is distinct from 'false' or p_patch->>'terugGezien' is distinct from 'true' then raise exception 'Ongeldige herplanning'; end if;
   end if;
   merged:=case when p_action='delete' then '{}'::jsonb else coalesce(d.patch,'{}'::jsonb)||p_patch end;
 end if;
 if p_action='update' and cur->>'kind'='vak' and (p_patch ? 'ilCrew' or p_patch ? 'genomen') then perform public.il_crew_validate(public.il_crew_map(cur||merged),(cur||merged)->>'genomen');end if;
 if coalesce(merged->>'pid',cur->>'pid') is not null and not exists(select 1 from public.projects p where p.id=coalesce(merged->>'pid',cur->>'pid') and p.data->>'verwijderd' is distinct from 'true') then raise exception 'Project is verwijderd';end if;
 rev:=md5(clock_timestamp()::text||random()::text||p_id);
 insert into public.qs_plan_drafts(item_id,action,patch,expected,revision) values(p_id,p_action,merged,p_expected,rev)
 on conflict(item_id) do update set action=excluded.action,patch=excluded.patch,expected=excluded.expected,revision=excluded.revision,updated_at=now() returning * into d;
 return to_jsonb(d);
end;
$qs_stage$;
create or replace function public.il_guard_flat_order() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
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
   if coalesce(j->>'uren','') !~ '^[1-8]$' then raise exception 'Kies 1 tot 8 uur';end if;
   if j->>'ilRemoveId' is not null and exists(select 1 from public.items s where s.id=j->>'ilRemoveId' and (s.data->>'gedaan'='true' or s.data->>'startOp' is not null)) then raise exception 'Signalisatie is al weggehaald of in uitvoering';end if;
  else
   foreach k in array array['ilDirectAt','ilDirectBy','ilDirectName','ilDirectDay','ilDirectAssignee','ilDirectAssigneeName'] loop
    if coalesce(prev->k,'null'::jsonb) is distinct from coalesce(j->k,'null'::jsonb) then raise exception 'Historiek rechtstreekse planning blijft behouden';end if;
   end loop;
   if not staff then
    if not coalesce(actor in ('uitvoerder','zelfstandige'),false) or prev->>'genomen' is distinct from auth.uid()::text then
     if coalesce(actor in ('uitvoerder','zelfstandige'),false) and public.il_crew_map(prev) ? auth.uid()::text and current_setting('il.crew_write',true)='on' and (prev-'ilCrewTimes'-'nota')=(j-'ilCrewTimes'-'nota') then return new;end if;
     raise exception 'Opdracht niet aan jou toegewezen';end if;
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
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
create or replace function public.qs_guard_planning_role() returns trigger
language plpgsql security definer set search_path=public as $qs_guard$
declare k text; prev jsonb:='{}'::jsonb;
begin
 if auth.uid() is null or (public.is_beheer() and current_setting('qs.plan_publishing',true)='on') or (tg_op='INSERT' and public.is_leiding() and current_setting('il.direct_order',true)='on') then return new; end if;
 if tg_op='UPDATE' then prev:=old.data; end if;
 if coalesce(new.data->>'kind',prev->>'kind','') not in ('vak','plan') then return new; end if;
 foreach k in array array['genomen','genomenNaam','genomenOp','gepland','toegewezenDoor','toegewezenNaam','volg','ingeschreven','inschrGezien','datum','voor','voorNaam','uur','ilCrew'] loop
   if coalesce(new.data->k,'null'::jsonb) is distinct from coalesce(prev->k,'null'::jsonb) then raise exception 'Wijzig de planning via concept en publicatie'; end if;
 end loop;
 return new;
end;
$qs_guard$;

-- All writes to the extra time records are through a narrow RPC; no general crew write rights.
create or replace function public.il_crew_guard() returns trigger language plpgsql security definer set search_path=public,pg_temp as $guard$
declare a jsonb:='{}';b jsonb;who text; crew_changed boolean;
begin
 if tg_op='UPDATE' then a:=old.data;end if;
 b:=new.data;
 if b->>'kind' is distinct from 'vak' then return new;end if;
 if b ? 'ilCrew' and jsonb_typeof(b->'ilCrew') not in ('object','null') then raise exception 'Ongeldig uitvoeringsteam';end if;
 crew_changed:=public.il_crew_map(a) is distinct from public.il_crew_map(b);
 if crew_changed or a->>'genomen' is distinct from b->>'genomen' then
  if public.il_crew_map(b)<>'{}'::jsonb then perform public.il_crew_validate(public.il_crew_map(b),b->>'genomen');end if;
  if public.il_crew_active(a) then raise exception 'Stop eerst de actieve timers van de mede-uitvoerders';end if;
  if public.il_crew_map(a)<>'{}'::jsonb and a->>'genomen' is distinct from b->>'genomen' and (a->>'startOp' is not null or coalesce(nullif(a->>'duur',''),'0')::numeric>0 or coalesce(nullif(a->>'qsVorigMin',''),'0')::numeric>0) then raise exception 'Hoofduitvoerder kan niet gewijzigd worden nadat zijn tijd geregistreerd is';end if;
 end if;
 if crew_changed and auth.uid() is not null and not (coalesce(public.is_beheer() and current_setting('qs.plan_publishing',true)='on',false) or coalesce(tg_op='INSERT' and public.is_leiding() and current_setting('il.direct_order',true)='on',false)) then raise exception 'Wijzig uitvoeringsteam via planning';end if;
 if a->'ilCrewTimes' is distinct from b->'ilCrewTimes' and current_setting('il.crew_write',true) is distinct from 'on' then raise exception 'Gebruik individuele tijdregistratie';end if;
 if public.il_crew_active(a) and (b->>'gedaan'='true' or b->>'qsDeletedAt' is not null or b->>'gepland' is distinct from a->>'gepland' or b->>'pid' is distinct from a->>'pid' or b->>'qsHold' is not null and b->>'qsHold' is distinct from a->>'qsHold') then raise exception 'Stop eerst de actieve timers van de mede-uitvoerders';end if;
 if b->>'startOp' is not null and b->>'eindOp' is null and b->>'startOp' is distinct from a->>'startOp' then
  who:=coalesce(b->>'startDoor',b->>'genomen');
  if who is not null then
   perform pg_advisory_xact_lock(hashtext('il-time:'||who));
   if exists(select 1 from public.items i where i.data->>'gedaan' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and ((i.id<>new.id and i.data->>'startOp' is not null and i.data->>'eindOp' is null and coalesce(i.data->>'startDoor',i.data->>'genomen')=who) or i.data->'ilCrewTimes'->who->>'start' is not null)) then raise exception 'Er loopt al een andere werktimer';end if;
  end if;
 end if;
 return new;
end;
$guard$;
drop trigger if exists il_crew_guard on public.items;
create trigger il_crew_guard before insert or update on public.items for each row execute function public.il_crew_guard();

create or replace function public.il_crew_action(p_id text,p_action text,p_member text default null,p_note text default null)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $action$
declare v jsonb; me text:=auth.uid()::text; person text; tm jsonb; all_times jsonb; stamp bigint; minutes numeric; nm text; next_data jsonb;
begin
 if me is null or not public.is_member() or p_action is null or p_action not in ('start','stop','note') then raise exception 'Geen rechten of ongeldige actie';end if;
 person:=coalesce(p_member,me);
 if person<>me and (p_action<>'stop' or not public.is_leiding()) then raise exception 'Alleen werfleiding kan een andere timer stoppen';end if;
 perform pg_advisory_xact_lock(hashtext('il-time:'||person));
 select data into v from public.items where id=p_id for update;
 if v is null or v->>'kind' is distinct from 'vak' or v->>'gedaan'='true' or v->>'qsDeletedAt' is not null or v->>'ilRetired'='true' or not(public.il_crew_map(v) ? person) then raise exception 'Opdracht niet beschikbaar';end if;
 if not exists(select 1 from public.projects p where p.id=v->>'pid' and p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true') then raise exception 'Project niet open';end if;
 nm:=public.il_crew_map(v)->>person;stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 all_times:=case when jsonb_typeof(v->'ilCrewTimes')='object' then v->'ilCrewTimes' else '{}'::jsonb end;tm:=coalesce(all_times->person,'{}'::jsonb);
 if p_action='note' then
  if nullif(btrim(coalesce(p_note,'')),'') is null or length(p_note)>2000 then raise exception 'Vul een geldige notitie in';end if;
  next_data:=v||jsonb_build_object('nota',concat_ws(E'\n',nullif(v->>'nota',''),nm||' ('||to_char(clock_timestamp() at time zone 'Europe/Brussels','DD/MM HH24:MI')||'): '||btrim(p_note)));
 else
  minutes:=coalesce((tm->>'minutes')::numeric,0);
  if p_action='start' then
   if tm->>'start' is not null then return true;end if;
   if v->>'qsHold' is not null or v->>'qsReplanRequested'='true' then raise exception 'Opdracht onderbroken';end if;
   if v->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=v->>'ilPlaceId' and s.data->>'gedaan'='true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if exists(select 1 from public.items s where s.data->>'ilSignalFor'=p_id and s.data->>'taak'='Signalisatie' and s.data->>'actie'='plaatsen' and s.data->>'gedaan' is distinct from 'true' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
   if v->>'ilRemoveId' is not null and exists(select 1 from public.items s where s.id=v->>'ilRemoveId' and (s.data->>'gedaan'='true' or s.data->>'startOp' is not null or public.il_crew_active(s.data))) then raise exception 'Signalisatie al weggehaald of in uitvoering';end if;
   if v->>'taak'='Signalisatie' and v->>'actie'='weghalen' and exists(select 1 from public.items i where (i.data->>'ilRemoveId'=p_id or i.id=v->>'ilSignalFor') and i.data->>'gedaan' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
   if exists(select 1 from public.items i where i.data->>'gedaan' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and ((i.data->>'startOp' is not null and i.data->>'eindOp' is null and coalesce(i.data->>'startDoor',i.data->>'genomen')=person) or i.data->'ilCrewTimes'->person->>'start' is not null)) then raise exception 'Er loopt al een andere werktimer';end if;
   tm:=jsonb_build_object('name',nm,'minutes',minutes,'start',stamp);
  else
   if tm->>'start' is null then return true;end if;
   minutes:=minutes+greatest(0,round((stamp-(tm->>'start')::bigint)/60000.0));
   tm:=jsonb_build_object('name',nm,'minutes',minutes,'start',null,'lastStop',stamp,'stoppedBy',me);
  end if;
  next_data:=v||jsonb_build_object('ilCrewTimes',jsonb_set(all_times,array[person],tm,true));
 end if;
 perform set_config('il.crew_write','on',true);
 update public.items set data=next_data,updated_at=now() where id=p_id;
 perform set_config('il.crew_write','off',true);
 return true;
end;
$action$;

-- Do not strand individual running timers by closing or trashing the project.
create or replace function public.il_crew_project_guard() returns trigger language plpgsql security definer set search_path=public,pg_temp as $project_guard$
begin
 if (new.data->>'status' is distinct from old.data->>'status' and new.data->>'status' is distinct from 'open') or (new.data->>'verwijderd'='true' and old.data->>'verwijderd' is distinct from 'true') then
  if exists(select 1 from public.items i where i.data->>'pid'=old.id and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and public.il_crew_active(i.data)) then raise exception 'Stop eerst de actieve timers van de mede-uitvoerders';end if;
 end if;
 return new;
end;
$project_guard$;
drop trigger if exists il_crew_project_guard on public.projects;
create trigger il_crew_project_guard before update on public.projects for each row execute function public.il_crew_project_guard();
revoke all on function public.il_crew_project_guard() from public,anon,authenticated;

-- Additional read permissions, confined to assigned orders and their attached records.
create or replace function public.il_crew_read_order(p_id text) returns boolean language sql stable security definer set search_path=public,pg_temp as $read$
 select public.is_member() and exists(select 1 from public.items i join public.projects p on p.id=i.data->>'pid' where i.id=p_id and i.data->>'kind'='vak' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and p.data->>'verwijderd' is distinct from 'true' and public.il_assigned_to(i.data,auth.uid()::text));
$read$;
create or replace function public.il_crew_read_related(p_id text) returns boolean language sql stable security definer set search_path=public,pg_temp as $related$
 select public.is_member() and exists(
  select 1 from public.items target join public.items mine on mine.data->>'pid'=target.data->>'pid'
  join public.projects p on p.id=target.data->>'pid'
  where target.id=p_id and target.data->>'kind'='vak' and mine.data->>'kind'='vak'
   and target.data->>'qsDeletedAt' is null and mine.data->>'qsDeletedAt' is null and target.data->>'ilRetired' is distinct from 'true' and mine.data->>'ilRetired' is distinct from 'true'
   and p.data->>'verwijderd' is distinct from 'true' and public.il_assigned_to(mine.data,auth.uid()::text)
   and ((target.data->>'taak'='Signalisatie' and (target.id in (mine.data->>'ilPlaceId',mine.data->>'ilRemoveId') or coalesce(target.data->>'ilSignalFor',target.data->>'bron')=mine.id)) or (mine.data->>'taak'='Signalisatie' and (mine.id in (target.data->>'ilPlaceId',target.data->>'ilRemoveId') or coalesce(mine.data->>'ilSignalFor',mine.data->>'bron')=target.id)))
 );
$related$;
revoke all on function public.il_crew_read_related(text) from public,anon,authenticated;
grant execute on function public.il_crew_read_related(text) to authenticated;
drop policy if exists il_crew_read on public.items;
create policy il_crew_read on public.items for select to authenticated using (
 public.is_member() and ((data->>'kind'='vak' and (public.il_crew_read_order(id) or public.il_crew_read_related(id))) or (data->>'kind' in ('core','sig') and public.il_crew_read_order(data->>'bron')))
);
-- Extend the current installed document and history checks without replacing other revisions.
do $access$
declare def text; anchor text:='i.data->>''genomen''=auth.uid()::text';
begin
 if to_regprocedure('public.qs_project_doc_access(text,boolean)') is not null then
  def:=pg_get_functiondef('public.qs_project_doc_access(text,boolean)'::regprocedure);
  if position(anchor in def)>0 then execute replace(def,anchor,'public.il_assigned_to(i.data,auth.uid()::text)');end if;
 end if;
 if to_regprocedure('public.il_work_history(text)') is not null then
  def:=pg_get_functiondef('public.il_work_history(text)'::regprocedure);
  if position(anchor in def)>0 then execute replace(def,anchor,'public.il_assigned_to(i.data,auth.uid()::text)');end if;
 end if;
end;
$access$;
revoke all on function public.il_crew_validate(jsonb,text),public.il_crew_guard(),public.il_crew_action(text,text,text,text),public.il_crew_read_order(text) from public,anon,authenticated;
grant execute on function public.il_crew_action(text,text,text,text),public.il_crew_read_order(text) to authenticated;
commit;
