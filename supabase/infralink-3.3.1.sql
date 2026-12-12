-- InfraLink 3.3.1: only after successful original 3.3 migration. Backup first.
begin;
do $$ begin if to_regprocedure('public.il_create_direct_order(text,jsonb,text,date)') is null then raise exception 'Installeer eerst infralink-3.3.sql';end if;end $$;
create or replace function public.il_order_validate(p jsonb) returns void
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare n numeric; t text:=p->>'taak';
begin
 if p->>'kind' is distinct from 'vak' or not coalesce(t in ('Voegvullen','Zagen','Boren','Signalisatie','Overige'),false) then raise exception 'Ongeldig opdrachttype';end if;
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
 if t='Overige' and nullif(btrim(coalesce(p->>'nota','')),'') is null then raise exception 'Omschrijving ontbreekt';end if;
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
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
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
   if j->>'ilDrillType'='functioneel' and coalesce(j->>'qsActualQty','') !~ '^[0-9]+$' then raise exception 'Registreer eerst het werkelijk aantal boringen';end if;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_guard_flat_order on public.items;
create trigger il_guard_flat_order before insert or update or delete on public.items for each row execute function public.il_guard_flat_order();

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
