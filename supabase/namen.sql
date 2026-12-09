-- Q Service – namen van gebruikers zichtbaar voor alle leden (idempotent).
-- Gewone leden zien in de tabel members enkel zichzelf. Deze functie geeft elk goedgekeurd lid
-- enkel de id en de naam van de andere leden (geen rol, geen codes), zodat de app overal
-- "door Jan" kan tonen in plaats van "Onbekende gebruiker".
create or replace function public.member_names() returns table(id text, naam text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'naam' from public.members m
  where public.is_member() and m.data->>'status' = 'approved' $$;
revoke all on function public.member_names() from public, anon;
grant execute on function public.member_names() to authenticated;
