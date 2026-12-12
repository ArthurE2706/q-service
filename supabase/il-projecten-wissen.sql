-- ONE-TIME reset of existing projects only. NOT a schema migration.
-- First remove the files listed by il-projectbestanden-lijst.sql via Storage.
-- Close InfraLink on all devices. Execute this ENTIRE single DO block in SQL Editor.
-- Preserves accounts, invitations, standalone planning, tariffs/capacity settings,
-- machines, categories and other non-project data. No temporary tables.
do $project_reset$
declare
 v_project_ids text[];
 v_item_ids text[];
 v_draft_ids text[];
 v_rental_ids text[];
 v_deleted_projects bigint;
 v_deleted_items bigint;
 v_deleted_rentals bigint;
begin
 if auth.uid() is not null then
  raise exception 'Voer dit eenmalige script uit in de Supabase SQL Editor';
 end if;
 lock table public.qs_plan_drafts,public.items,public.projects,public.qs_costs,
  public.il_fleet_rentals,public.il_fleet_events,public.il_work_events,
  public.il_notices,public.project_log in share row exclusive mode;
 if exists(
with project_ids as (select id from public.projects),
target_items as (select i.id,i.data from public.items i where i.data->>'pid' in(select id from project_ids)),
target_drafts as (select d.item_id,d.patch,d.expected from public.qs_plan_drafts d where d.item_id in(select id from target_items) or d.patch->>'pid' in(select id from project_ids)),
target_json as (
 select data as doc from public.projects
 union all select data from target_items
 union all select patch from target_drafts
 union all select expected from target_drafts
),
keep_json as (
 select i.data as doc from public.items i where not exists(select 1 from target_items t where t.id=i.id)
 union all select d.patch from public.qs_plan_drafts d where not exists(select 1 from target_drafts t where t.item_id=d.item_id)
 union all select d.expected from public.qs_plan_drafts d where not exists(select 1 from target_drafts t where t.item_id=d.item_id)
 union all select data from public.members
),
target_names as (
 select distinct substring(v.val #>> '{}' from '/storage/v1/object/public/fotos/(.*)$') as name
 from target_json j cross join lateral jsonb_path_query(j.doc,'strict $.** ? (@.type() == "string")') as v(val)
),
keep_names as (
 select distinct substring(v.val #>> '{}' from '/storage/v1/object/public/fotos/(.*)$') as name
 from keep_json j cross join lateral jsonb_path_query(j.doc,'strict $.** ? (@.type() == "string")') as v(val)
)
select o.bucket_id as bucket,o.name as bestand
from storage.objects o
where (o.bucket_id='fotos' and exists(select 1 from target_names t where t.name=o.name) and not exists(select 1 from keep_names k where k.name=o.name))
   or (o.bucket_id='qs-project-docs' and split_part(o.name,'/',1) in(select id from project_ids))
 ) then raise exception 'Er zijn nog projectbestanden in Storage. Verwijder eerst de bestanden uit il-projectbestanden-lijst.sql. Geen projectgegevens gewist.';end if;

 select coalesce(array_agg(p.id),array[]::text[]) into v_project_ids from public.projects p;
 select coalesce(array_agg(i.id),array[]::text[]) into v_item_ids
 from public.items i where i.data->>'pid'=any(v_project_ids);
 select coalesce(array_agg(d.item_id),array[]::text[]) into v_draft_ids
 from public.qs_plan_drafts d where d.item_id=any(v_item_ids) or d.patch->>'pid'=any(v_project_ids);
 select coalesce(array_agg(r.id),array[]::text[]) into v_rental_ids
 from public.il_fleet_rentals r where r.project_id=any(v_project_ids);

 -- Abort rather than affect any retained order or its draft.
 if exists(select 1 from public.items i where i.id=any(v_draft_ids) and not(i.id=any(v_item_ids))) then
  raise exception 'Conceptplanning verwijst naar behouden opdracht; controleer de koppeling. Geen wijzigingen.';
 end if;
 if exists(select 1 from public.items i where not(i.id=any(v_item_ids)) and
  (i.data->>'bron'=any(v_item_ids) or i.data->>'ilPlaceId'=any(v_item_ids) or
   i.data->>'ilRemoveId'=any(v_item_ids) or i.data->>'ilSignalFor'=any(v_item_ids))) then
  raise exception 'Een te behouden item verwijst naar een projectopdracht. Controleer de koppeling. Geen wijzigingen.';
 end if;

 delete from public.qs_plan_drafts d where d.item_id=any(v_draft_ids);
 delete from public.qs_costs c where c.item_id=any(v_item_ids);
 delete from public.il_fleet_events e where e.entity_kind='rental' and
  (e.entity_id=any(v_rental_ids) or e.snapshot->>'project_id'=any(v_project_ids));
 delete from public.il_fleet_rentals r where r.id=any(v_rental_ids);
 get diagnostics v_deleted_rentals=row_count;
 delete from public.il_work_events e where e.project_id=any(v_project_ids) or e.order_id=any(v_item_ids);
 delete from public.il_notices n where n.project_id=any(v_project_ids)
  or n.order_id=any(v_item_ids)
  or exists(select 1 from jsonb_array_elements_text(case when jsonb_typeof(n.order_ids)='array' then n.order_ids else '[]'::jsonb end) v(id) where v.id=any(v_item_ids));
 delete from public.items i where i.id=any(v_item_ids);
 get diagnostics v_deleted_items=row_count;
 delete from public.projects p where p.id=any(v_project_ids);
 get diagnostics v_deleted_projects=row_count;
 -- After project deletion because the legacy trigger logs that deletion.
 delete from public.project_log l where l.pid=any(v_project_ids);

 if exists(select 1 from public.projects) then
  raise exception 'Niet alle projecten zijn verwijderd; transactie afgebroken';
 end if;
 raise notice 'Projectreset geslaagd: % projecten, % projectitems, % projectverhuren verwijderd.',v_deleted_projects,v_deleted_items,v_deleted_rentals;
 raise notice 'Resterende projecten: 0. Behouden gebruikers: %. Behouden machines: %.',
  (select count(*) from public.members),(select count(*) from public.il_fleet_machines);
end;
$project_reset$;
