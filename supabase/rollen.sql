-- Q Service – 3 rollen met elk een eigen inlogcode (idempotent). Voer uit ALS LAATSTE, na schema.sql, codes.sql,
-- werfleider.sql, logboek.sql, opslag.sql en whatsapp.sql. Voer het opnieuw uit als je een van die scripts herhaalt.
--
--  beheerder  : alles, plus inlogcodes, rollen en instellingen
--  werfleider : alles zien, projecten en aanvragen aanmaken, bewerken en verwijderen (geen codes/instellingen)
--  uitvoerder : opdrachten en route zien, afvinken en foto's toevoegen (signalisatie / afgewerkt werk);
--               geen projecten of aanvragen aanmaken en niets verwijderen
-- De oude rol "medewerker" (betonploeg) wordt werfleider.

alter table public.access_codes drop constraint if exists access_codes_role_check;
alter table public.access_codes add constraint access_codes_role_check check (role in ('beheerder','werfleider','uitvoerder','medewerker'));

-- oude betonploeg-code en -leden omzetten naar werfleider
delete from public.access_codes where role = 'medewerker' and exists (select 1 from public.access_codes w where w.role = 'werfleider');
update public.access_codes set role = 'werfleider', label = 'Werfleider' where role = 'medewerker';
update public.members set data = data || '{"role":"werfleider"}' where data->>'role' = 'medewerker';

-- leiding = beheerder of werfleider
create or replace function public.is_leiding() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved' and data->>'role' in ('beheerder','werfleider','medewerker')) $$;
grant execute on function public.is_leiding() to authenticated;

-- PROJECTEN: iedereen leest; enkel leiding maakt, wijzigt en verwijdert
drop policy if exists projects_insert on public.projects;
create policy projects_insert on public.projects for insert to authenticated with check (public.is_leiding());
drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
  using (public.is_leiding()) with check (public.is_leiding());
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated using (public.is_leiding());

-- OPDRACHTEN/FOTO'S: iedereen leest en vinkt af; leiding maakt alles; een uitvoerder voegt enkel foto's (kind 'sig') en boorkernen van een boorsessie (kind 'core' met 'bron') toe
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (data->>'door' = auth.uid()::text and (public.is_leiding() or (public.is_staff() and (data->>'kind' = 'sig' or (data->>'kind' = 'core' and coalesce(data->>'bron','') <> '')))));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.is_leiding());

drop policy if exists fotos_delete on storage.objects;
create policy fotos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and public.is_leiding());

-- Inlogcodes beheren (enkel beheerders): 3 rollen
create or replace function public.set_code(r text, c text) returns text
  language plpgsql security definer set search_path = public as $$
declare nc text := btrim(coalesce(c,''));
begin
  if not public.is_beheer() then raise exception 'niet toegestaan'; end if;
  if r not in ('beheerder','werfleider','uitvoerder') then return 'ongeldige rol'; end if;
  if length(nc) < 4 then return 'te kort'; end if;
  if exists (select 1 from public.access_codes where code = nc and role <> r) then return 'in gebruik'; end if;
  delete from public.access_codes where role = r or (r = 'werfleider' and role = 'medewerker');
  insert into public.access_codes(code, role, label)
    values (nc, r, case r when 'beheerder' then 'Beheerder' when 'werfleider' then 'Werfleider' else 'Uitvoerder' end);
  return 'ok';
end $$;
revoke all on function public.set_code(text, text) from public, anon;
grant execute on function public.set_code(text, text) to authenticated;
