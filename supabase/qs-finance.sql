-- Q Service 1.7: private additional costs, only approved leadership.
-- Prerequisite: existing schema / alles.sql, including public.is_leiding().
-- Apply in Supabase SQL Editor on the intended database after backup.
begin;
-- Existing installations may have items.id without a primary/unique key.
-- PostgreSQL requires a non-partial, immediate unique index for a foreign key.
-- Never delete or rewrite existing items to make the migration succeed.
do $qs_check$
declare
  item_id_att smallint;
begin
  select attnum into item_id_att
  from pg_catalog.pg_attribute
  where attrelid = 'public.items'::regclass
    and attname = 'id' and not attisdropped;

  if item_id_att is null then
    raise exception 'Q Service: public.items.id ontbreekt; controleer het databaseschema.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_index i
    where i.indrelid = 'public.items'::regclass
      and i.indisunique and i.indisvalid and i.indisready and i.indimmediate
      and i.indpred is null and i.indexprs is null
      and i.indnkeyatts = 1 and i.indkey[0] = item_id_att
  ) then
    if exists (select 1 from public.items where id is null) then
      raise exception 'Q Service: items.id bevat NULL-waarden. Migratie gestopt zonder gegevens te wijzigen.';
    end if;
    if exists (select 1 from public.items group by id having count(*) > 1) then
      raise exception 'Q Service: items.id bevat dubbele waarden. Migratie gestopt zonder gegevens te wijzigen.';
    end if;
    -- The unique index also checks for duplicates created by concurrent writes.
    create unique index qs_items_id_unique on public.items (id);
  end if;
end;
$qs_check$;

create table if not exists public.qs_costs (
  item_id text primary key references public.items(id) on delete cascade,
  materiaal numeric(12,2) check (materiaal >= 0 and materiaal <= 999999999),
  machine numeric(12,2) check (machine >= 0 and machine <= 999999999),
  transport numeric(12,2) check (transport >= 0 and transport <= 999999999),
  overig numeric(12,2) check (overig >= 0 and overig <= 999999999),
  omzet numeric(12,2) check (omzet >= 0 and omzet <= 999999999),
  updated_at timestamptz not null default now(),
  updated_by uuid not null default auth.uid()
);
alter table public.qs_costs enable row level security;
revoke all on public.qs_costs from public, anon, authenticated;
grant select,insert,update on public.qs_costs to authenticated;
drop policy if exists qs_costs_select on public.qs_costs;
create policy qs_costs_select on public.qs_costs for select to authenticated using (public.is_leiding());
drop policy if exists qs_costs_insert on public.qs_costs;
create policy qs_costs_insert on public.qs_costs for insert to authenticated with check (
  public.is_leiding() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak')
);
drop policy if exists qs_costs_update on public.qs_costs;
create policy qs_costs_update on public.qs_costs for update to authenticated using (public.is_leiding()) with check (
  public.is_leiding() and updated_by=auth.uid() and exists(select 1 from public.items i where i.id=item_id and i.data->>'kind'='vak')
);
commit;
-- Verify as a leiding role and an uitvoerder before entering real financial data.
-- Do not run broad reset scripts just to install this table.
