-- Q Service – planning (idempotent). Voer uit NA alles.sql.
-- Een beheerder zet per gebruiker "planning" aan (members.data.planning = true).
-- Planningsitems zijn items met kind 'plan'.

-- Heeft de ingelogde gebruiker planning? (ook als hij op een ander toestel met dezelfde naam is aangemeld)
create or replace function public.has_planning() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.members me join public.members m
      on lower(btrim(coalesce(m.data->>'naam',''))) = lower(btrim(coalesce(me.data->>'naam','')))
      and coalesce(me.data->>'naam','') <> ''
    where me.id = auth.uid()::text and coalesce((m.data->>'planning')::boolean, false)
  ) or exists (select 1 from public.members where id = auth.uid()::text and coalesce((data->>'planning')::boolean, false)) $$;
revoke all on function public.has_planning() from public, anon;
grant execute on function public.has_planning() to authenticated;

-- Iedereen die ingelogd is mag eigen planningsitems toevoegen en verwijderen.
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (data->>'door' = auth.uid()::text and (public.is_leiding() or (public.is_staff() and (
    data->>'kind' in ('sig','plan') or (data->>'kind' = 'core' and coalesce(data->>'bron','') <> '')))));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated
  using (public.is_leiding() or (public.is_staff() and data->>'kind' = 'plan' and data->>'door' = auth.uid()::text));
