-- ONE-TIME reset of existing projects only. NOT a schema migration.
-- First run il-projectbestanden-lijst.sql and remove the listed files using
-- Supabase Storage (do not delete storage.objects rows through SQL).
-- Close the app on all devices while doing the reset. Make a backup if needed.
-- Preserves accounts, invitations, standalone planning, tariffs/capacity
-- settings not linked to projects, machine records, categories and other settings.
-- Never use TRUNCATE/CASCADE or delete Auth users.
begin;
lock table public.qs_plan_drafts,public.items,public.projects,public.qs_costs,
 public.il_fleet_rentals,public.il_fleet_events,public.il_work_events,
 public.il_notices,public.project_log in share row exclusive mode;
do $guard$
begin
 if auth.uid() is not null then raise exception 'Voer dit eenmalige script uit in de Supabase SQL Editor';end if;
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
end;
$guard$;
create temp table il_reset_projects on commit drop as select id from public.projects;
create temp table il_reset_items on commit drop as select i.id from public.items i where i.data->>'pid' in(select id from il_reset_projects);
create temp table il_reset_drafts on commit drop as
 select d.item_id from public.qs_plan_drafts d where d.item_id in(select id from il_reset_items) or d.patch->>'pid' in(select id from il_reset_projects);
create temp table il_reset_rentals on commit drop as
 select id from public.il_fleet_rentals where project_id in(select id from il_reset_projects);
-- Stop if a project-linked draft targets a retained existing item.
do $scope$
begin
 if exists(select 1 from il_reset_drafts d join public.items i on i.id=d.item_id where not exists(select 1 from il_reset_items t where t.id=i.id)) then
  raise exception 'Conceptplanning verwijst naar behouden opdracht; controleer de koppeling. Geen wijzigingen.';
 end if;
 if exists(select 1 from public.items i where not exists(select 1 from il_reset_items t where t.id=i.id) and exists(select 1 from il_reset_items t where t.id in(i.data->>'bron',i.data->>'ilPlaceId',i.data->>'ilRemoveId',i.data->>'ilSignalFor'))) then
  raise exception 'Een te behouden item verwijst naar een projectopdracht. Controleer de koppeling. Geen wijzigingen.';
 end if;
end;
$scope$;
delete from public.qs_plan_drafts d using il_reset_drafts t where d.item_id=t.item_id;
delete from public.qs_costs c using il_reset_items t where c.item_id=t.id;
delete from public.il_fleet_events e where e.entity_kind='rental' and (e.entity_id in(select id from il_reset_rentals) or e.snapshot->>'project_id' in(select id from il_reset_projects));
delete from public.il_fleet_rentals r using il_reset_rentals t where r.id=t.id;
delete from public.il_work_events e where e.project_id in(select id from il_reset_projects) or e.order_id in(select id from il_reset_items);
-- Notices referencing removed projects/orders (including aggregated project notices).
delete from public.il_notices n where n.project_id in(select id from il_reset_projects)
 or n.order_id in(select id from il_reset_items)
 or exists(select 1 from jsonb_array_elements_text(case when jsonb_typeof(n.order_ids)='array' then n.order_ids else '[]'::jsonb end) v(id) where v.id in(select id from il_reset_items));
delete from public.items i using il_reset_items t where i.id=t.id;
delete from public.projects p using il_reset_projects t where p.id=t.id;
-- Run after project deletion because the legacy trigger logs that deletion.
delete from public.project_log l using il_reset_projects t where l.pid=t.id;
select (select count(*) from il_reset_projects) as verwijderde_projecten,
 (select count(*) from il_reset_items) as verwijderde_projectitems,
 (select count(*) from il_reset_rentals) as verwijderde_projectverhuren,
 (select count(*) from public.projects) as resterende_projecten,
 (select count(*) from public.items) as behouden_overige_items,
 (select count(*) from public.members) as behouden_gebruikers,
 (select count(*) from public.il_fleet_machines) as behouden_machines;
commit;
