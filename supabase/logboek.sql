-- Q Service – logboek van aangemaakte en verwijderde projecten (idempotent).
-- Voer uit NA schema.sql, codes.sql en werfleider.sql. De database schrijft het logboek zelf (triggers):
-- de app kan er niets in toevoegen, wijzigen of wissen.

create table if not exists public.project_log (
  id        bigserial primary key,
  at        timestamptz not null default now(),
  actie     text not null,
  pid       text,
  naam      text,
  soort     text,
  door      text,
  door_naam text
);
alter table public.project_log drop constraint if exists project_log_actie_check;
alter table public.project_log add constraint project_log_actie_check
  check (actie in ('aangemaakt','verwijderd','hersteld','definitief verwijderd'));
alter table public.project_log enable row level security;
revoke all on public.project_log from anon, authenticated;
grant select on public.project_log to authenticated;
drop policy if exists log_select on public.project_log;
create policy log_select on public.project_log for select to authenticated using (public.is_leiding());

create or replace function public.log_project() returns trigger
  language plpgsql security definer set search_path = public as $$
declare d jsonb; who text := auth.uid()::text; nm text; lbl text; act text; pid text;
begin
  if tg_op = 'INSERT' then d := new.data; act := 'aangemaakt'; pid := new.id;
  elsif tg_op = 'DELETE' then d := old.data; act := 'definitief verwijderd'; pid := old.id;
  else d := new.data; pid := new.id;
    act := case when coalesce(new.data->>'verwijderd','false') = 'true' then 'verwijderd' else 'hersteld' end;
  end if;
  select data->>'naam' into nm from public.members where id = who;
  lbl := case when d->>'soort' = 'overig' and coalesce(d->>'label','') <> '' then d->>'label' else d->>'soort' end;
  insert into public.project_log(actie, pid, naam, soort, door, door_naam) values (act, pid, d->>'naam', lbl, who, nm);
  return null;
end $$;

drop trigger if exists log_project_ins on public.projects;
create trigger log_project_ins after insert on public.projects for each row execute function public.log_project();
drop trigger if exists log_project_del on public.projects;
create trigger log_project_del after delete on public.projects for each row execute function public.log_project();
drop trigger if exists log_project_upd on public.projects;
create trigger log_project_upd after update on public.projects for each row
  when (coalesce(old.data->>'verwijderd','false') is distinct from coalesce(new.data->>'verwijderd','false'))
  execute function public.log_project();

-- Bestaande projecten eenmalig opnemen (met hun aanmaakdatum)
insert into public.project_log(at, actie, pid, naam, soort, door, door_naam)
select to_timestamp(coalesce((p.data->>'datum')::bigint, extract(epoch from now())*1000)/1000.0), 'aangemaakt', p.id, p.data->>'naam',
       case when p.data->>'soort' = 'overig' and coalesce(p.data->>'label','') <> '' then p.data->>'label' else p.data->>'soort' end,
       p.data->>'door', (select m.data->>'naam' from public.members m where m.id = p.data->>'door')
from public.projects p
where not exists (select 1 from public.project_log);
