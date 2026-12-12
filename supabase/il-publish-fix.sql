-- InfraLink 3.3.2 — repair planning publication without deleting existing drafts.
-- Compatible with the original 2.7 and 3.3 publication functions.
-- No data is modified by installing this patch.
begin;
do $il_publish_fix$
declare
  definition text;
  original_clause constant text := 'delete from public.qs_plan_drafts;';
  fixed_clause constant text := 'delete from public.qs_plan_drafts as draft where p_versions->>draft.item_id = draft.revision;';
begin
  if to_regprocedure('public.qs_publish_plan(jsonb)') is null then
    raise exception 'Publicatiefunctie ontbreekt. Installeer eerst de planningmigratie.';
  end if;
  select pg_get_functiondef('public.qs_publish_plan(jsonb)'::regprocedure) into definition;
  if strpos(definition,original_clause)>0 then
    if (length(definition)-length(replace(definition,original_clause,'')))<>length(original_clause) then
      raise exception 'Onverwachte publicatiefunctie: controleer de definitie.';
    end if;
    execute replace(definition,original_clause,fixed_clause);
  elsif strpos(regexp_replace(definition,'[[:space:]]+',' ','g'),fixed_clause)=0 then
    raise exception 'Onbekende publicatiefunctie: geen wijzigingen uitgevoerd.';
  end if;
end;
$il_publish_fix$;
commit;
select 'Publicatiefunctie hersteld' as onderdeel,
 strpos(regexp_replace(pg_get_functiondef('public.qs_publish_plan(jsonb)'::regprocedure),'[[:space:]]+',' ','g'),
 'delete from public.qs_plan_drafts as draft where p_versions->>draft.item_id = draft.revision;')>0 as ok
union all select 'Conceptplanning aanwezig',to_regclass('public.qs_plan_drafts') is not null;
