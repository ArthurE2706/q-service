-- InfraLink 3.3.9: instructions and remarks optional for all order types.
-- Apply after 3.3.8. No changes to existing rows.
begin;
do $$ begin
 if to_regprocedure('public.il_order_validate(jsonb)') is null or position('ilTransportMachineId' in pg_get_functiondef('public.il_order_validate(jsonb)'::regprocedure))=0 then raise exception 'Installeer eerst migratie 3.3.8';end if;
end $$;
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
commit;
