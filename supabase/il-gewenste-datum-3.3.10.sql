-- InfraLink 3.3.10: desired execution date required for every new or edited order.
-- Apply after 3.3.9. No changes to existing rows. Historical dates are not invented.
begin;
do $$ begin
 if to_regprocedure('public.il_order_validate(jsonb)') is null or position('ilTransportMachineId' in pg_get_functiondef('public.il_order_validate(jsonb)'::regprocedure))=0 or position('Omschrijving ontbreekt' in pg_get_functiondef('public.il_order_validate(jsonb)'::regprocedure))>0 then raise exception 'Installeer eerst migratie 3.3.9';end if;
end $$;
create or replace function public.il_order_validate(p jsonb) returns void
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare n numeric; t text:=p->>'taak'; desired_date date;
begin
 if p->>'kind' is distinct from 'vak' or not coalesce(t in ('Voegvullen','Zagen','Boren','Signalisatie','Transport','Werfwerkzaamheden'),false) then raise exception 'Ongeldig opdrachttype';end if;
 if coalesce(p->>'qsDesiredDate','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} '^[0-9]{1,3}([.][0-9]{1,8})?$' then raise exception 'Vul de geschatte werkduur in';end if;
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
 if t='Transport' then
  if not coalesce(p->>'actie' in ('ophalen','leveren','machine'),false) then raise exception 'Ongeldig transporttype';end if;
  if nullif(btrim(coalesce(p->>'ilPickup','')),'') is null or nullif(btrim(coalesce(p->>'adres','')),'') is null then raise exception 'Ophaal- en afleveradres zijn verplicht';end if;
 end if;
 if t='Transport' and p->>'actie'='machine' then
  if nullif(btrim(coalesce(p->>'ilTransportMachineId','')),'') is null or nullif(btrim(coalesce(p->>'ilTransportMachineLabel','')),'') is null then raise exception 'Kies de te transporteren machine';end if;
  if not exists(select 1 from public.il_fleet_machines m where m.id=p->>'ilTransportMachineId' and m.state<>'archived') then raise exception 'Te transporteren machine niet beschikbaar';end if;
  if p->>'ilMachineId' is not null then raise exception 'Gebruik de afzonderlijke transportmachinekoppeling';end if;
 elsif p->>'ilTransportMachineId' is not null or p->>'ilTransportMachineLabel' is not null then raise exception 'Transportmachine alleen bij machinetransport';
 end if;
 if t='Werfwerkzaamheden' and not coalesce(p->>'actie' in ('herstellen','opbraak','reinigen','opruimen','voorbereiden','afwerking','overig'),false) then raise exception 'Ongeldige werfwerkzaamheden';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$$; then raise exception 'Gewenste uitvoeringsdatum verplicht';end if;
 begin
  desired_date:=(p->>'qsDesiredDate')::date;
  if to_char(desired_date,'YYYY-MM-DD') is distinct from p->>'qsDesiredDate' then raise exception 'Ongeldige gewenste uitvoeringsdatum';end if;
 exception when invalid_datetime_format or datetime_field_overflow then raise exception 'Ongeldige gewenste uitvoeringsdatum';
 end;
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
 if t='Transport' then
  if not coalesce(p->>'actie' in ('ophalen','leveren','machine'),false) then raise exception 'Ongeldig transporttype';end if;
  if nullif(btrim(coalesce(p->>'ilPickup','')),'') is null or nullif(btrim(coalesce(p->>'adres','')),'') is null then raise exception 'Ophaal- en afleveradres zijn verplicht';end if;
 end if;
 if t='Transport' and p->>'actie'='machine' then
  if nullif(btrim(coalesce(p->>'ilTransportMachineId','')),'') is null or nullif(btrim(coalesce(p->>'ilTransportMachineLabel','')),'') is null then raise exception 'Kies de te transporteren machine';end if;
  if not exists(select 1 from public.il_fleet_machines m where m.id=p->>'ilTransportMachineId' and m.state<>'archived') then raise exception 'Te transporteren machine niet beschikbaar';end if;
  if p->>'ilMachineId' is not null then raise exception 'Gebruik de afzonderlijke transportmachinekoppeling';end if;
 elsif p->>'ilTransportMachineId' is not null or p->>'ilTransportMachineLabel' is not null then raise exception 'Transportmachine alleen bij machinetransport';
 end if;
 if t='Werfwerkzaamheden' and not coalesce(p->>'actie' in ('herstellen','opbraak','reinigen','opruimen','voorbereiden','afwerking','overig'),false) then raise exception 'Ongeldige werfwerkzaamheden';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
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
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilPickupLat','ilPickupLng','ilTransportMachineId','ilTransportMachineLabel','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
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
commit;
