-- Q Service – rol 'zelfstandige' (idempotent). Voer uit in de Supabase SQL Editor NA alles.sql.
-- Zelfstandigen krijgen een eigen inlogcode. Rechten in de database zijn dezelfde als die van een uitvoerder
-- (geen leiding: geen kosten, geen logboek, geen opdrachten aanmaken).
alter table public.access_codes drop constraint if exists access_codes_role_check;
alter table public.access_codes add constraint access_codes_role_check
  check (role in ('beheerder','werfleider','uitvoerder','zelfstandige','medewerker'));

create or replace function public.set_code(r text, c text) returns text
  language plpgsql security definer set search_path = public as $$
declare nc text := btrim(coalesce(c,''));
begin
  if not public.is_beheer() then raise exception 'niet toegestaan'; end if;
  if r not in ('beheerder','werfleider','uitvoerder','zelfstandige') then return 'ongeldige rol'; end if;
  if length(nc) < 4 then return 'te kort'; end if;
  if exists (select 1 from public.access_codes where code = nc and role <> r) then return 'in gebruik'; end if;
  delete from public.access_codes where role = r or (r = 'werfleider' and role = 'medewerker');
  insert into public.access_codes(code, role, label)
    values (nc, r, case r when 'beheerder' then 'Management' when 'werfleider' then 'Werfleider'
                          when 'zelfstandige' then 'Zelfstandige' else 'Uitvoerder' end);
  return 'ok';
end $$;
revoke all on function public.set_code(text, text) from public, anon;
grant execute on function public.set_code(text, text) to authenticated;
