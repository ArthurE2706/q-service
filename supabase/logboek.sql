-- Q Service – logboek van aangemaakte en verwijderde projecten (idempotent).
-- Voer uit NA schema.sql, codes.sql en werfleider.sql. De database schrijft het logboek zelf (triggers):
-- de app kan er niets in toevoegen, wijzigen of wissen.

create table if not exists public.project_log (
  id        bigserial primary key,
  at        timestamptz not null default now(),
  actie     text not null check (actie in ('aangemaakt','verwijderd')),
  pid       text,
  naam      text,
  soort     text,
  door      text,
  door_naam text
);
alter table public.project_log enable row level security;
revoke all on public.project_log from anon, authenticated;
grant select on public.project_log to authenticated;
drop policy if exists log_select on public.project_log;
create policy log_select on public.project_log for select to authenticated using (public.is_leiding());

create or replace function public.log_project() returns trigger
  language plpgsql security definer set search_path = public as $$
declare d jsonb; who text := auth.uid()::text; nm text; lbl text;
begin
  d := case when tg_op = 'DELETE' then old.data else new.data end;
  select data->>'naam' into nm from public.members where id = who;
  lbl := case when d->>'soort' = 'overig' and coalesce(d->>'label','') <> '' then d->>'label' else d->>'soort' end;
  insert into public.project_log(actie, pid, naam, soort, door, door_naam)
    values (case when tg_op = 'DELETE' then 'verwijderd' else 'aangemaakt' end,
            case when tg_op = 'DELETE' then old.id else new.id end, d->>'naam', lbl, who, nm);
  return null;
end $$;

drop trigger if exists log_project_ins on public.projects;
create trigger log_project_ins after insert on public.projects for each row execute function public.log_project();
drop trigger if exists log_project_del on public.projects;
create trigger log_project_del after delete on public.projects for each row execute function public.log_project();

-- Bestaande projecten eenmalig opnemen (met hun aanmaakdatum)
insert into public.project_log(at, actie, pid, naam, soort, door, door_naam)
select to_timestamp(coalesce((p.data->>'datum')::bigint, extract(epoch from now())*1000)/1000.0), 'aangemaakt', p.id, p.data->>'naam',
       case when p.data->>'soort' = 'overig' and coalesce(p.data->>'label','') <> '' then p.data->>'label' else p.data->>'soort' end,
       p.data->>'door', (select m.data->>'naam' from public.members m where m.id = p.data->>'door')
from public.projects p
where not exists (select 1 from public.project_log);
