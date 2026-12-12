-- InfraLink 3.3.11: new site work choices and linked signage chronology.
-- Apply after 3.3.10. No data migration or deletion; legacy categories stay readable.
begin;
do $il_prereq$
begin
 if to_regprocedure('public.il_order_validate(jsonb)') is null then raise exception 'Installeer eerst migratie 3.3.10';end if;
 if position('Gewenste uitvoeringsdatum verplicht' in pg_get_functiondef('public.il_order_validate(jsonb)'::regprocedure))=0 then raise exception 'Installeer eerst migratie 3.3.10';end if;
end;
$il_prereq$;
create or replace function public.il_order_validate(p jsonb) returns void
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare n numeric; t text:=p->>'taak'; desired_date date;
begin
 if p->>'kind' is distinct from 'vak' or not coalesce(t in ('Voegvullen','Zagen','Boren','Signalisatie','Transport','Werfwerkzaamheden'),false) then raise exception 'Ongeldig opdrachttype';end if;
 if coalesce(p->>'qsDesiredDate','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Gewenste uitvoeringsdatum verplicht';end if;
 begin
  desired_date:=(p->>'qsDesiredDate')::date;
  if to_char(desired_date,'YYYY-MM-DD') is distinct from (p->>'qsDesiredDate') then raise exception 'Ongeldige gewenste uitvoeringsdatum';end if;
 exception when invalid_datetime_format or datetime_field_overflow then
  raise exception 'Ongeldige gewenste uitvoeringsdatum';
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
 if t='Werfwerkzaamheden' and not coalesce(p->>'actie' in ('voorbereiden','betonvakken','voetpadwerk','riolering','wegenisherstel'),false) then raise exception 'Ongeldige werfwerkzaamheden';end if;
 if p->>'ilPlaceId' is not null and not exists(select 1 from public.items s where s.id=p->>'ilPlaceId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and coalesce(s.data->>'actie','plaatsen')='plaatsen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true') then raise exception 'Signalisatieopdracht niet beschikbaar';end if;
 if p->>'ilRemoveId' is not null and (t='Signalisatie' or not exists(select 1 from public.items s where s.id=p->>'ilRemoveId' and s.data->>'pid'=p->>'pid' and s.data->>'taak'='Signalisatie' and s.data->>'actie'='weghalen' and s.data->>'qsDeletedAt' is null and s.data->>'ilRetired' is distinct from 'true')) then raise exception 'Signalisatie voor weghalen niet beschikbaar';end if;
 if p->>'ilSignalFor' is not null and (t<>'Signalisatie' or not exists(select 1 from public.items w where w.id=p->>'ilSignalFor' and w.data->>'pid'=p->>'pid' and w.data->>'kind'='vak' and w.data->>'taak'<>'Signalisatie' and w.data->>'qsDeletedAt' is null and w.data->>'ilRetired' is distinct from 'true')) then raise exception 'Gekoppelde opdracht niet beschikbaar';end if;
end;
$$;

-- Deferred to transaction end so publishing several planning changes together is atomic.
create or replace function public.il_check_signal_chronology() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $il_dates$
declare current_row jsonb; edge record; wd text; sd text;
begin
 if TG_OP='UPDATE' then
  if (new.data->'qsDesiredDate',new.data->'gepland',new.data->'ilPlaceId',new.data->'ilRemoveId',new.data->'ilSignalFor',new.data->'bron',new.data->'actie',new.data->'taak',new.data->'pid',new.data->'qsDeletedAt',new.data->'ilRetired')
    is not distinct from
     (old.data->'qsDesiredDate',old.data->'gepland',old.data->'ilPlaceId',old.data->'ilRemoveId',old.data->'ilSignalFor',old.data->'bron',old.data->'actie',old.data->'taak',old.data->'pid',old.data->'qsDeletedAt',old.data->'ilRetired') then return null;end if;
 end if;
 select data into current_row from public.items where id=new.id;
 if not found or current_row->>'kind' is distinct from 'vak' or current_row->>'taak' is null or current_row->>'qsDeletedAt' is not null or current_row->>'ilRetired'='true' then return null;end if;
 for edge in
  select w.data as work,s.data as signal,coalesce(s.data->>'actie','plaatsen') as action
  from public.items w join public.items s on s.data->>'pid'=w.data->>'pid'
   and ((coalesce(s.data->>'actie','plaatsen')='plaatsen' and w.data->>'ilPlaceId'=s.id)
    or (s.data->>'actie'='weghalen' and w.data->>'ilRemoveId'=s.id)
    or (coalesce(s.data->>'ilSignalFor',s.data->>'bron')=w.id and coalesce(s.data->>'actie','plaatsen') in ('plaatsen','weghalen')))
  where (w.id=new.id or s.id=new.id) and w.data->>'kind'='vak' and s.data->>'kind'='vak'
   and w.data->>'taak'<>'Signalisatie' and s.data->>'taak'='Signalisatie'
   and w.data->>'qsDeletedAt' is null and s.data->>'qsDeletedAt' is null
   and w.data->>'ilRetired' is distinct from 'true' and s.data->>'ilRetired' is distinct from 'true'
 loop
  wd:=edge.work->>'qsDesiredDate';sd:=edge.signal->>'qsDesiredDate';
  if wd ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and sd ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
   if (edge.action='plaatsen' and sd>wd) or (edge.action='weghalen' and sd<wd) then raise exception 'Gewenste uitvoeringsdatum strijdig met gekoppelde signalisatie (%)',edge.action;end if;
  end if;
  if nullif(edge.work->>'gepland','') is not null or nullif(edge.signal->>'gepland','') is not null then
   wd:=coalesce(nullif(edge.work->>'gepland',''),edge.work->>'qsDesiredDate');
   sd:=coalesce(nullif(edge.signal->>'gepland',''),edge.signal->>'qsDesiredDate');
   if wd ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and sd ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    if (edge.action='plaatsen' and sd>wd) or (edge.action='weghalen' and sd<wd) then raise exception 'Planning strijdig met gekoppelde signalisatie (%)',edge.action;end if;
   end if;
  end if;
 end loop;
 return null;
end;
$il_dates$;
revoke all on function public.il_check_signal_chronology() from public,anon,authenticated;
drop trigger if exists il_signal_chronology on public.items;
create constraint trigger il_signal_chronology after insert or update on public.items
 deferrable initially deferred for each row execute function public.il_check_signal_chronology();
commit;
