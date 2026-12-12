-- InfraLink 3.3.13: persistent execution checklists and completion checks.
-- Apply after 3.3.12; does not change existing rows or financial calculations.
begin;
do $prereq$
declare def text; anchor text:='''ilActualDiameter'',''qsActualQty''';
begin
 if to_regprocedure('public.il_crew_action(text,text,text,text)') is null then raise exception 'Installeer eerst migratie 3.3.12';end if;
 def:=pg_get_functiondef('public.il_guard_flat_order()'::regprocedure);
 if position('''ilSignalChecked''' in def)=0 then
  if position(anchor in def)=0 then raise exception 'Onverwachte opdrachtbeveiliging';end if;
  execute replace(def,anchor,'''ilActualDiameter'',''ilSignalChecked'',''ilTransportStep'',''qsActualQty''');
 end if;
end;
$prereq$;
create or replace function public.il_exec_progress_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $guard$
declare a jsonb:='{}'::jsonb;b jsonb:=new.data;entry record;materials jsonb;changed boolean;manual boolean;step text;
begin
 if tg_op='UPDATE' then a:=old.data;end if;
 if b->>'kind' is distinct from 'vak' or b->>'ilOrderVersion' is distinct from '1' then return new;end if;
 changed:=a->'ilSignalChecked' is distinct from b->'ilSignalChecked' or a->'ilTransportStep' is distinct from b->'ilTransportStep';
 if changed then
  if tg_op='INSERT' or a->>'gedaan'='true' or (auth.uid() is not null and a->>'genomen' is distinct from auth.uid()::text and not public.is_leiding()) then raise exception 'Alleen toegewezen hoofduitvoerder registreert de uitvoering';end if;
  if b->>'qsHold' is not null or not exists(select 1 from public.projects p where p.id=b->>'pid' and p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true') then raise exception 'Opdracht onderbroken of project gesloten';end if;
  if a->'ilSignalChecked' is distinct from b->'ilSignalChecked' then
   if b->>'taak' is distinct from 'Signalisatie' or jsonb_typeof(b->'ilSignalChecked') is distinct from 'object' then raise exception 'Ongeldige signalisatiechecklist';end if;
   materials:=case when jsonb_typeof(b->'ilSignalMaterials')='array' then b->'ilSignalMaterials' else '[]'::jsonb end;
   for entry in select * from jsonb_each(b->'ilSignalChecked') loop
    if not exists(select 1 from jsonb_array_elements(materials) m where m->>'id'=entry.key and m->'qty'=entry.value) then raise exception 'Signalisatiemateriaal gewijzigd';end if;
   end loop;
  end if;
  if a->'ilTransportStep' is distinct from b->'ilTransportStep' then
   step:=b->>'ilTransportStep';
   if b->>'taak' is distinct from 'Transport' or jsonb_typeof(b->'ilTransportStep') is distinct from 'number' or not coalesce(step in ('0','1','2'),false) then raise exception 'Ongeldige transportregistratie';end if;
   if step='2' and coalesce(a->>'ilTransportStep','0') not in ('1','2') then raise exception 'Bevestig eerst het ophalen';end if;
  end if;
  if b->>'ilPlaceId' is not null and not exists(select 1 from public.items x where x.id=b->>'ilPlaceId' and x.data->>'gedaan'='true' and x.data->>'qsDeletedAt' is null and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if exists(select 1 from public.items x where x.data->>'ilSignalFor'=new.id and x.data->>'taak'='Signalisatie' and x.data->>'actie'='plaatsen' and x.data->>'gedaan' is distinct from 'true' and x.data->>'qsDeletedAt' is null and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst signalisatie plaatsen';end if;
  if b->>'taak'='Signalisatie' and b->>'actie'='weghalen' and exists(select 1 from public.items x where (x.data->>'ilRemoveId'=new.id or x.id=b->>'ilSignalFor') and x.data->>'gedaan' is distinct from 'true' and x.data->>'qsDeletedAt' is null and x.data->>'ilRetired' is distinct from 'true') then raise exception 'Eerst gekoppelde werkzaamheden afronden';end if;
 end if;
 if b->>'gedaan'='true' and a->>'gedaan' is distinct from 'true' then
  manual:=coalesce(public.is_leiding() and b->>'ilManualAt' is not null and b->>'ilManualAt' is distinct from a->>'ilManualAt',false);
  if not manual then
   if b->>'taak' in ('Voegvullen','Zagen','Krimpzagen') then
    if jsonb_typeof(b->'qsActualQty') is distinct from 'number' then raise exception 'Registreer de werkelijk uitgevoerde meters';end if;
    if (b->>'qsActualQty')::numeric<=0 then raise exception 'Registreer de werkelijk uitgevoerde meters';end if;
   end if;
   if b->>'taak'='Signalisatie' and exists(select 1 from jsonb_array_elements(case when jsonb_typeof(b->'ilSignalMaterials')='array' then b->'ilSignalMaterials' else '[]'::jsonb end) m where b->'ilSignalChecked'->(m->>'id') is distinct from m->'qty') then raise exception 'Vink eerst alle signalisatiematerialen af';end if;
   if b->>'taak'='Transport' and b->>'ilTransportStep' is distinct from '2' then raise exception 'Bevestig eerst het ophalen en afleveren';end if;
  end if;
 end if;
 return new;
end;
$guard$;
drop trigger if exists il_exec_progress_guard on public.items;
create trigger il_exec_progress_guard before insert or update on public.items for each row execute function public.il_exec_progress_guard();
revoke all on function public.il_exec_progress_guard() from public,anon,authenticated;
commit;
