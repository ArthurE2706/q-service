-- Q Service – rol "Werfleider" (idempotent). Voer uit NA schema.sql en codes.sql.
-- Werfleider en betonploeg: zien en bewerken alle projecten en foto's en kunnen aanvragen doen (voegvulling/signalisatie).
-- Enkel de uitvoerder beheert leden en codes en ziet in de app de opdrachten, route en instellingen.

alter table public.access_codes drop constraint if exists access_codes_role_check;
alter table public.access_codes add constraint access_codes_role_check check (role in ('beheerder','werfleider','uitvoerder','medewerker'));

-- is_staff = elk goedgekeurd lid (alle rollen). is_leiding = uitvoerder of werfleider (zien het logboek).
create or replace function public.is_staff() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where id = auth.uid()::text and data->>'status' = 'approved') $$;
grant execute on function public.is_staff() to authenticated;
create or replace function public.is_leiding() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved' and data->>'role' in ('beheerder','werfleider')) $$;
grant execute on function public.is_leiding() to authenticated;

drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated using (public.is_staff());

drop policy if exists items_select on public.items;
create policy items_select on public.items for select to authenticated
  using (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text));
drop policy if exists items_update on public.items;
create policy items_update on public.items for update to authenticated
  using (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text))
  with check (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text
              and coalesce((data->>'gedaan')::boolean, false) = false));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.is_staff());

-- Codes beheren: nu met 3 rollen (enkel uitvoerders)
create or replace function public.set_code(r text, c text) returns text
  language plpgsql security definer set search_path = public as $$
declare nc text := btrim(coalesce(c,''));
begin
  if not public.is_beheer() then raise exception 'niet toegestaan'; end if;
  if r not in ('beheerder','werfleider','medewerker') then return 'ongeldige rol'; end if;
  if length(nc) < 4 then return 'te kort'; end if;
  if exists (select 1 from public.access_codes where code = nc and role <> r) then return 'in gebruik'; end if;
  delete from public.access_codes where role = r;
  insert into public.access_codes(code, role, label)
    values (nc, r, case r when 'beheerder' then 'Uitvoerder' when 'werfleider' then 'Werfleider' else 'Betonploeg' end);
  return 'ok';
end $$;
revoke all on function public.set_code(text, text) from public, anon;
grant execute on function public.set_code(text, text) to authenticated;
