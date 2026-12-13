-- InfraLink 3.3.31: private append-only tariff history, no operational data changes.
begin;
do $$ begin
 if to_regprocedure('public.il_fleet_role()') is null or to_regclass('public.qs_costs') is null then raise exception 'Installeer eerst machinepark 3.2 en qs-finance.sql';end if;
end $$;
create table if not exists public.il_nc_rates (
 id bigint generated always as identity primary key,
 kind text not null check(kind in ('order','machine','category')),
 target text not null check(length(target) between 1 and 200),
 project_id text not null default '' check(length(project_id)<=200),
 effective_from date not null,
 cost_rate numeric(12,2) not null check(cost_rate>=0 and cost_rate<=999999999),
 cost_unit text not null check(cost_unit in ('hour','day','week')),
 sale_rate numeric(12,2) check(sale_rate>=0 and sale_rate<=999999999),
 sale_unit text check(sale_unit in ('hour','meter','piece','fixed')),
 weekends boolean not null default true,
 created_at timestamptz not null default now(),
 created_by uuid not null default auth.uid(),
 check((kind='order' and cost_unit='hour') or (kind<>'order' and sale_rate is null and sale_unit is null))
);
create index if not exists il_nc_rates_lookup on public.il_nc_rates(kind,target,project_id,effective_from desc,id desc);
alter table public.il_nc_rates enable row level security;
revoke all on public.il_nc_rates from public,anon,authenticated;
grant select,insert on public.il_nc_rates to authenticated;
grant usage,select on sequence public.il_nc_rates_id_seq to authenticated;
drop policy if exists il_nc_read on public.il_nc_rates;
create policy il_nc_read on public.il_nc_rates for select to authenticated using (public.is_beheer());
drop policy if exists il_nc_insert on public.il_nc_rates;
create policy il_nc_insert on public.il_nc_rates for insert to authenticated with check (
 public.is_beheer() and created_by=auth.uid() and effective_from>=(now() at time zone 'Europe/Brussels')::date
 and (project_id='' or exists(select 1 from public.projects p where p.id=project_id))
 and ((kind='order' and target in ('voeg','krimp','breed','zagen','kern','functioneel','signa','transport','werfwerk')) or kind in ('machine','category'))
);
-- Additional costs are management-only, not just hidden in the UI.
drop policy if exists qs_costs_select on public.qs_costs;
create policy qs_costs_select on public.qs_costs for select to authenticated using (public.is_beheer());
drop policy if exists qs_costs_insert on public.qs_costs;
create policy qs_costs_insert on public.qs_costs for insert to authenticated with check(public.is_beheer() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak'));
drop policy if exists qs_costs_update on public.qs_costs;
create policy qs_costs_update on public.qs_costs for update to authenticated using(public.is_beheer()) with check(public.is_beheer() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak'));
commit;
select 'Nacalculatie 3.3.31' as onderdeel,to_regclass('public.il_nc_rates') is not null as ok;
