-- InfraLink 3.3.20: generic protection for imported machines with no rate.
-- The private inventory SQL supplied separately includes this migration.
begin;
select pg_advisory_xact_lock(321032,987);
alter table public.il_fleet_machines add column if not exists rate_pending boolean not null default false;
create or replace function public.il_fleet_rate_confirmed() returns trigger
language plpgsql set search_path=public,pg_temp as $rate$
begin
 if old.rate_pending and new.day_rate>0 then new.rate_pending:=false;end if;
 return new;
end;
$rate$;
drop trigger if exists il_fleet_rate_confirmed on public.il_fleet_machines;
create trigger il_fleet_rate_confirmed before update on public.il_fleet_machines for each row execute function public.il_fleet_rate_confirmed();
create or replace function public.il_fleet_pending_rate_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $rate$
begin
 if new.status in ('reserved','active') and exists(select 1 from public.il_fleet_machines m where m.id=new.machine_id and m.rate_pending) then
  raise exception 'Intern dagtarief nog niet ingesteld. Vul eerst een positief dagtarief in bij de machine.';
 end if;
 return new;
end;
$rate$;
drop trigger if exists il_fleet_pending_rate_guard on public.il_fleet_rentals;
create trigger il_fleet_pending_rate_guard before insert or update on public.il_fleet_rentals for each row execute function public.il_fleet_pending_rate_guard();
revoke all on function public.il_fleet_rate_confirmed(),public.il_fleet_pending_rate_guard() from public,anon,authenticated;
commit;
