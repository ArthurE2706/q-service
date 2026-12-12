-- 3.3.16 — executor sheets and single-assignee transport.
-- Apply after 3.3.13 (and preferably 3.3.15). No data deletion or financial changes.
begin;
do $require$
begin
 if to_regprocedure('public.il_crew_map(jsonb)') is null or to_regprocedure('public.il_exec_progress_guard()') is null then raise exception 'Installeer eerst migraties 3.3.12 en 3.3.13';end if;
end;
$require$;
-- Enforce the transport restriction for direct assignments and published planning.
create or replace function public.il_transport_one_executor() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $guard$
begin
 if new.data->>'kind'='vak' and new.data->>'taak'='Transport' and public.il_crew_map(new.data)<>'{}'::jsonb then
  raise exception 'Transport heeft maximaal één uitvoerder';
 end if;
 return new;
end;
$guard$;
drop trigger if exists il_transport_one_executor on public.items;
create trigger il_transport_one_executor before insert or update on public.items for each row execute function public.il_transport_one_executor();
-- Reject invalid concept assignments before publication.
create or replace function public.il_transport_draft_one_executor() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $draft$
declare current_order jsonb; effective jsonb;
begin
 select data into current_order from public.items where id=new.item_id;
 effective:=coalesce(current_order,'{}'::jsonb)||coalesce(new.patch,'{}'::jsonb);
 if new.action<>'delete' and effective->>'kind'='vak' and effective->>'taak'='Transport' and public.il_crew_map(effective)<>'{}'::jsonb then
  raise exception 'Transport heeft maximaal één uitvoerder';
 end if;
 return new;
end;
$draft$;
drop trigger if exists il_transport_draft_one_executor on public.qs_plan_drafts;
create trigger il_transport_draft_one_executor before insert or update on public.qs_plan_drafts for each row execute function public.il_transport_draft_one_executor();
-- Read only the machine label of an order the caller is allowed to see.
-- No fleet inventory, rates, cost or rental details are exposed.
create or replace function public.il_exec_machine_label(p_id text) returns text
language sql stable security definer set search_path=public,pg_temp as $label$
 select concat_ws(' · ',m.code,trim(concat_ws(' ',m.brand,m.model)))
 from public.items i
 join public.projects p on p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true'
 join public.il_fleet_machines m on (m.id=i.data->>'ilMachineId' or (nullif(i.data->>'ilMachineId','') is null and m.code=i.data->>'qsMachine'))
 where i.id=p_id and public.is_member()
 and i.data->>'kind'='vak' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
 and (public.is_leiding() or i.data->>'genomen'=auth.uid()::text or public.il_crew_map(i.data) ? auth.uid()::text)
 limit 1;
$label$;
revoke all on function public.il_transport_one_executor(),public.il_transport_draft_one_executor(),public.il_exec_machine_label(text) from public,anon,authenticated;
grant execute on function public.il_exec_machine_label(text) to authenticated;
commit;
