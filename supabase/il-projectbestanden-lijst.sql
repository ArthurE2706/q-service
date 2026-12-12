-- Read-only: list existing files linked to existing projects (including trash).
-- Delete ONLY these bucket/name entries through Supabase Storage, NOT SQL.
-- Shared files referenced by retained records are excluded.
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
order by o.bucket_id,o.name;
