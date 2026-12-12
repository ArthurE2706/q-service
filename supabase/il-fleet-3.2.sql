-- InfraLink 3.2 — own fleet, internal project hire. Apply after backup in a test DB first.
-- Requires existing projects/members schema and approved roles. No reset or data deletion.
begin;
create table if not exists public.il_fleet_categories (
 id text primary key, name text not null unique, types text[] not null,
 archived boolean not null default false, revision integer not null default 1,
 check (length(btrim(name)) between 1 and 100 and cardinality(types) between 1 and 50)
);
insert into public.il_fleet_categories(id,name,types) values
 ('gm','Graafmachines',array['Rupsgraafmachine','Mobiele graafmachine','Minigraver']),
 ('km','Klein materieel',array['Trilplaat','Trilstamper','Vloerzaag','Kernboormachine','Compressor','Stroomgroep']),
 ('wl','Wielladers',array['Compacte wiellader','Middelgrote wiellader','Zware wiellader']),
 ('zi','Zeefinstallaties',array['Grondzeef','Trommelzeef','Vlakdekzeef']),
 ('wa','Walsen',array['Tandemwals','Grondverdichtingswals','Bandenwals','Sleuvenwals']),
 ('vm','Veegmachines',array['Veegwagen','Veegzuigwagen','Compacte veegmachine']),
 ('bd','Bulldozers',array['Rupsbulldozer (mesbull)','GPS-gestuurde bulldozer'])
 on conflict(id) do nothing;
create table if not exists public.il_fleet_machines (
 id text primary key, code text not null unique, category_id text not null references public.il_fleet_categories(id),
 machine_type text not null, brand text not null, model text not null, serial text not null default '',
 depot text not null default '', note text not null default '',
 state text not null default 'available' check(state in ('available','maintenance','out','archived')),
 day_rate numeric(12,2) not null check(day_rate>=0),
 hour_rate numeric(12,2) check(hour_rate>=0), week_rate numeric(12,2) check(week_rate>=0),
 weekends boolean not null default true,
 revision integer not null default 1
);
create table if not exists public.il_fleet_rentals (
 id text primary key, machine_id text not null references public.il_fleet_machines(id),
 project_id text not null references public.projects(id) on delete restrict,
 project_name text not null, machine_label text not null,
 start_date date not null, end_date date not null,
 status text not null default 'requested' check(status in ('requested','reserved','active','returned','cancelled')),
 unit text not null default 'day' check(unit in ('hour','day','week')),
 weekends boolean, rate numeric(12,2) check(rate>=0),
 planned_hours numeric(10,2) check(planned_hours>0),
 actual_hours numeric(10,2) check(actual_hours>=0),
 actual_start date, actual_end date, final_cost numeric(14,2) check(final_cost>=0),
 note text not null default '', return_note text not null default '',
 requested_by uuid not null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 revision integer not null default 1,
 check(end_date>=start_date and end_date-start_date<=1095),
 check(actual_end is null or (actual_start is not null and actual_end>=actual_start)),
 check(status not in ('reserved','active','returned') or (rate is not null and weekends is not null)),
 check(status not in ('active','returned') or actual_start is not null),
 check(status<>'returned' or (actual_end is not null and final_cost is not null))
);
create index if not exists il_fleet_rental_machine on public.il_fleet_rentals(machine_id,status,start_date,end_date);
create index if not exists il_fleet_rental_project on public.il_fleet_rentals(project_id,status);
create table if not exists public.il_fleet_events (
 id bigint generated always as identity primary key, entity_id text not null,
 entity_kind text not null, action text not null, actor uuid not null, at timestamptz not null default now(),
 snapshot jsonb not null
);
-- No direct reads or writes even for authenticated users; RPC explicitly redacts finance.
alter table public.il_fleet_categories enable row level security;
alter table public.il_fleet_machines enable row level security;
alter table public.il_fleet_rentals enable row level security;
alter table public.il_fleet_events enable row level security;
revoke all on public.il_fleet_categories,public.il_fleet_machines,public.il_fleet_rentals,public.il_fleet_events from public,anon,authenticated;

create or replace function public.il_fleet_role() returns text
language sql stable security definer set search_path=public,pg_temp as $$
 select case when data->>'role'='medewerker' then 'werfleider' else data->>'role' end
 from public.members where id=auth.uid()::text and data->>'status'='approved'
$$;
create or replace function public.il_fleet_charge(a date,b date,u text,r numeric,w boolean,h numeric)
returns numeric language sql immutable set search_path=public,pg_temp as $$
 select case when a is null or b is null or b<a or r is null then null
 when u='hour' then round(r*h,2)
 else round(r*(case when u='week' then ceil(n/7.0) else n end),2) end
 from (select count(*)::numeric n from generate_series(0,b-a) g(i) where w or extract(isodow from a+g.i)<6) d
$$;
create or replace function public.il_fleet_read() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare role_name text:=public.il_fleet_role(); admin boolean:=role_name='beheerder'; result jsonb;
begin
 if role_name is null or role_name not in ('beheerder','werfleider') then raise exception 'Geen toegang tot machinepark'; end if;
 select jsonb_build_object(
 'categories',coalesce((select jsonb_agg(to_jsonb(c) order by c.name) from public.il_fleet_categories c),'[]'::jsonb),
 'machines',coalesce((select jsonb_agg(case when admin then to_jsonb(m) else (to_jsonb(m)-array['day_rate','hour_rate','week_rate','weekends'])||jsonb_build_object('hour_enabled',m.hour_rate is not null,'week_enabled',m.week_rate is not null) end order by m.code) from public.il_fleet_machines m),'[]'::jsonb),
 'rentals',coalesce((select jsonb_agg(case when admin then to_jsonb(r) else to_jsonb(r)-array['rate','weekends','final_cost'] end order by r.created_at desc) from public.il_fleet_rentals r),'[]'::jsonb),
 'events',case when admin then coalesce((select jsonb_agg(to_jsonb(e) order by e.id desc) from (select * from public.il_fleet_events order by id desc limit 300) e),'[]'::jsonb) else '[]'::jsonb end
 ) into result;
 return result;
end;
$$;
-- All operations take the same transaction advisory lock; no concurrent confirm/issue/extend can bypass the overlap check.
create or replace function public.il_fleet_write(op text,p jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare role_name text:=public.il_fleet_role(); admin boolean:=role_name='beheerder';
 m public.il_fleet_machines%rowtype; r public.il_fleet_rentals%rowtype; c public.il_fleet_categories%rowtype;
 projdata jsonb; rid text:=p->>'id'; rev integer:=(p->>'revision')::integer;
 a date; b date; nowday date:=(clock_timestamp() at time zone 'Europe/Brussels')::date;
 u text; rate_value numeric; hours_value numeric; weekend_value boolean; typelist text[];
 snap jsonb; entity text;
begin
 if role_name is null or role_name not in ('beheerder','werfleider') then raise exception 'Geen toegang tot machinepark'; end if;
 if p is null or jsonb_typeof(p)<>'object' or rid is null or length(rid) not between 1 and 100 then raise exception 'Ongeldige aanvraag'; end if;
 perform pg_advisory_xact_lock(321032,987);
 if op='category' then
   if not admin then raise exception 'Alleen management beheert categorieën'; end if;
   select * into c from public.il_fleet_categories where id=rid;
   if c.revision is distinct from rev then raise exception 'Categorie intussen gewijzigd'; end if;
   select array_agg(distinct btrim(x)) into typelist from jsonb_array_elements_text(p->'types') x where length(btrim(x)) between 1 and 100;
   if typelist is null or cardinality(typelist)>50 then raise exception 'Vul minstens één geldig machinetype in'; end if;
   if exists(select 1 from public.il_fleet_machines q where q.category_id=rid and q.state<>'archived' and (not(q.machine_type=any(typelist)) or coalesce((p->>'archived')::boolean,false))) then raise exception 'Verplaats actieve machines vóór archiveren of verwijderen van hun type'; end if;
   insert into public.il_fleet_categories(id,name,types,archived,revision) values(rid,btrim(p->>'name'),typelist,coalesce((p->>'archived')::boolean,false),coalesce(rev,0)+1)
   on conflict(id) do update set name=excluded.name,types=excluded.types,archived=excluded.archived,revision=excluded.revision returning * into c;
   snap:=to_jsonb(c);entity:='category';
 elsif op='machine' then
   if not admin then raise exception 'Alleen management beheert machines'; end if;
   select * into m from public.il_fleet_machines where id=rid;
   if m.revision is distinct from rev then raise exception 'Machine intussen gewijzigd'; end if;
   if not exists(select 1 from public.il_fleet_categories q where q.id=p->>'category_id' and not q.archived and p->>'machine_type'=any(q.types)) then raise exception 'Kies een actief machinetype'; end if;
   if p->>'state'<>'available' and exists(select 1 from public.il_fleet_rentals q where q.machine_id=rid and q.status in ('requested','reserved','active')) then raise exception 'Handel openstaande verhuur eerst af'; end if;
   if length(btrim(coalesce(p->>'code',''))) not between 1 and 50 or length(btrim(coalesce(p->>'brand',''))) not between 1 and 100 or length(btrim(coalesce(p->>'model',''))) not between 1 and 100 then raise exception 'Nummer, merk en model zijn verplicht'; end if;
   insert into public.il_fleet_machines(id,code,category_id,machine_type,brand,model,serial,depot,note,state,day_rate,hour_rate,week_rate,weekends,revision)
   values(rid,upper(btrim(p->>'code')),p->>'category_id',p->>'machine_type',btrim(p->>'brand'),btrim(p->>'model'),left(coalesce(p->>'serial',''),100),left(coalesce(p->>'depot',''),200),left(coalesce(p->>'note',''),2000),p->>'state',(p->>'day_rate')::numeric,(p->>'hour_rate')::numeric,(p->>'week_rate')::numeric,coalesce((p->>'weekends')::boolean,true),coalesce(rev,0)+1)
   on conflict(id) do update set code=excluded.code,category_id=excluded.category_id,machine_type=excluded.machine_type,brand=excluded.brand,model=excluded.model,serial=excluded.serial,depot=excluded.depot,note=excluded.note,state=excluded.state,day_rate=excluded.day_rate,hour_rate=excluded.hour_rate,week_rate=excluded.week_rate,weekends=excluded.weekends,revision=excluded.revision returning * into m;
   snap:=to_jsonb(m);entity:='machine';
 elsif op='request' then
   select * into r from public.il_fleet_rentals where id=rid;
   if found then
     if r.requested_by=auth.uid() and r.machine_id=p->>'machine_id' and r.project_id=p->>'project_id' and r.start_date=(p->>'start_date')::date and r.end_date=(p->>'end_date')::date and r.unit=p->>'unit' and r.planned_hours is not distinct from (p->>'planned_hours')::numeric and r.note=left(coalesce(p->>'note',''),2000) then return jsonb_build_object('id',rid,'revision',r.revision); end if;
     raise exception 'Aanvraag-ID bestaat al';
   end if;
   a:=(p->>'start_date')::date;b:=(p->>'end_date')::date;u:=p->>'unit';hours_value:=(p->>'planned_hours')::numeric;
   if a is null or b is null or a<nowday or b<a or b-a>1095 or u is null or u not in ('day','week','hour') or (u='hour' and (hours_value is null or hours_value<=0)) then raise exception 'Ongeldige innameperiode of tariefvorm'; end if;
   select * into m from public.il_fleet_machines where id=p->>'machine_id';
   if m.id is null or m.state<>'available' then raise exception 'Machine niet beschikbaar'; end if;
   if (u='hour' and m.hour_rate is null) or (u='week' and m.week_rate is null) then raise exception 'Tariefvorm niet ingesteld'; end if;
   select data into projdata from public.projects where id=p->>'project_id' for update;
   if projdata is null or projdata->>'status'='klaar' or coalesce(projdata->>'verwijderd','false')='true' then raise exception 'Project niet actief'; end if;
   if exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.status in ('reserved','active') and (q.status='active' and q.end_date<nowday or daterange(case when q.status='active' then least(q.start_date,q.actual_start) else q.start_date end,q.end_date,'[]') && daterange(a,b,'[]'))) then raise exception 'Machine reeds gereserveerd of niet tijdig retour'; end if;
   insert into public.il_fleet_rentals(id,machine_id,project_id,project_name,machine_label,start_date,end_date,unit,planned_hours,note,requested_by)
   values(rid,m.id,p->>'project_id',coalesce(projdata->>'naam','Project'),m.code||' · '||m.brand||' '||m.model,a,b,u,case when u='hour' then hours_value else null end,left(coalesce(p->>'note',''),2000),auth.uid()) returning * into r;
   update public.projects set data=data||'{"ilFleetUsed":true}'::jsonb,updated_at=now() where id=r.project_id and data->>'ilFleetUsed' is distinct from 'true';
   snap:=to_jsonb(r);entity:='rental';
 elsif op in ('approve','cancel','issue','resize','return') then
   select * into r from public.il_fleet_rentals where id=rid;
   if r.id is null or r.revision is distinct from rev then raise exception 'Verhuur intussen gewijzigd; vernieuw'; end if;
   select * into m from public.il_fleet_machines where id=r.machine_id;
   if op='cancel' then
     if r.status not in ('requested','reserved') or (not admin and (r.status<>'requested' or r.requested_by<>auth.uid())) then raise exception 'Annuleren niet toegestaan'; end if;
     update public.il_fleet_rentals set status='cancelled',revision=revision+1,updated_at=now() where id=rid returning * into r;
   elsif op='return' then
     if r.status<>'active' then raise exception 'Machine is niet uitgegeven'; end if;
     hours_value:=(p->>'actual_hours')::numeric;
     if r.unit='hour' and (hours_value is null or hours_value<0) then raise exception 'Werkelijke gebruiksuren verplicht'; end if;
     update public.il_fleet_rentals set status='returned',actual_end=nowday,actual_hours=case when unit='hour' then hours_value else null end,
     final_cost=public.il_fleet_charge(actual_start,nowday,unit,rate,weekends,hours_value),return_note=left(coalesce(p->>'return_note',''),2000),revision=revision+1,updated_at=now() where id=rid returning * into r;
   else
     if m.state<>'available' then raise exception 'Machine buiten dienst'; end if;
     if op in ('approve','resize') and not admin then raise exception 'Alleen management bevestigt of wijzigt reserveringen'; end if;
     if (op='approve' and r.status<>'requested') or (op='issue' and r.status<>'reserved') or (op='resize' and r.status not in ('reserved','active')) then raise exception 'Ongeldige verhuurstatus'; end if;
     select data into projdata from public.projects where id=r.project_id for share;
     if projdata is null or projdata->>'status'='klaar' or coalesce(projdata->>'verwijderd','false')='true' then raise exception 'Project niet actief'; end if;
     a:=case when op='resize' and r.status='reserved' then (p->>'start_date')::date when op='issue' then nowday when r.status='active' then least(r.actual_start,r.start_date) else r.start_date end;
     b:=case when op='resize' then (p->>'end_date')::date else r.end_date end;
     if a is null or b is null or b<a or b<nowday or b-a>1095 or (op='resize' and r.status='reserved' and a<nowday) or (op='approve' and a<nowday) or (op='issue' and nowday<r.start_date) then raise exception 'Ongeldige innameperiode; wijzig zo nodig eerst de reservering'; end if;
     if exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.id<>rid and q.status in ('reserved','active') and ((q.status='active' and (op='issue' or q.end_date<nowday)) or daterange(case when q.status='active' then least(q.start_date,q.actual_start) else q.start_date end,q.end_date,'[]') && daterange(a,b,'[]'))) then raise exception 'Dubbele reservering of machine nog niet retour'; end if;
     if op='approve' then
       rate_value:=case r.unit when 'hour' then m.hour_rate when 'week' then m.week_rate else m.day_rate end;
       if rate_value is null then raise exception 'Tarief niet ingesteld'; end if;
       update public.il_fleet_rentals set status='reserved',rate=rate_value,weekends=m.weekends,revision=revision+1,updated_at=now() where id=rid returning * into r;
     elsif op='issue' then
       update public.il_fleet_rentals set status='active',actual_start=nowday,revision=revision+1,updated_at=now() where id=rid returning * into r;
     else
       update public.il_fleet_rentals set start_date=case when status='reserved' then a else start_date end,end_date=b,revision=revision+1,updated_at=now() where id=rid returning * into r;
     end if;
   end if;
   snap:=to_jsonb(r);entity:='rental';
 else raise exception 'Onbekende actie';
 end if;
 insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(rid,entity,op,auth.uid(),snap);
 -- Do not return privileged snapshots to non-management.
 return jsonb_build_object('id',rid,'revision',(snap->>'revision')::integer);
end;
$$;
-- Preserve project links/history. Closing requires all requests/reservations resolved.
create or replace function public.il_fleet_guard_project() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if exists(select 1 from public.il_fleet_rentals where project_id=old.id) then
   if tg_op='DELETE' then raise exception 'Project heeft materieelhistoriek; definitief verwijderen niet toegestaan'; end if;
   if new.data->>'samengevoegdMet' is distinct from old.data->>'samengevoegdMet' then raise exception 'Project heeft materieelhistoriek; samenvoegen geblokkeerd'; end if;
   if (new.data->>'status'='klaar' or coalesce(new.data->>'verwijderd','false')='true') and exists(select 1 from public.il_fleet_rentals where project_id=old.id and status in ('requested','reserved','active')) then raise exception 'Handel openstaande machineverhuur eerst af'; end if;
   new.data:=new.data||'{"ilFleetUsed":true}'::jsonb;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;
drop trigger if exists il_fleet_guard_project on public.projects;
create trigger il_fleet_guard_project before update or delete on public.projects for each row execute function public.il_fleet_guard_project();
revoke all on function public.il_fleet_role(),public.il_fleet_charge(date,date,text,numeric,boolean,numeric),public.il_fleet_guard_project(),public.il_fleet_read(),public.il_fleet_write(text,jsonb) from public,anon,authenticated;
grant execute on function public.il_fleet_read(),public.il_fleet_write(text,jsonb) to authenticated;
commit;
