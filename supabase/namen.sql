-- Q Service – namen van gebruikers zichtbaar voor alle leden (idempotent).
-- Gewone leden zien in de tabel members enkel zichzelf. Deze functie geeft elk goedgekeurd lid
-- enkel de id en de naam van de andere leden (geen rol, geen codes), zodat de app overal
-- "door Jan" kan tonen in plaats van "Onbekende gebruiker".
create or replace function public.member_names() returns table(id text, naam text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'naam' from public.members m
  where public.is_member() and coalesce(m.data->>'naam','') <> '' $$;
revoke all on function public.member_names() from public, anon;
grant execute on function public.member_names() to authenticated;

-- Bij uitloggen wordt de aanmelding op "uitgelogd" gezet: ze verdwijnt uit de lijst bij Beheer
-- (geen dubbele blokken als iemand met een andere rol opnieuw inlogt), maar de naam blijft gekend
-- bij oudere opdrachten.
create or replace function public.sign_off() returns void
  language sql security definer set search_path = public as $$
  update public.members set data = data || '{"status":"uitgelogd"}'::jsonb, updated_at = now()
  where id = auth.uid()::text $$;
revoke all on function public.sign_off() from public, anon;
grant execute on function public.sign_off() to authenticated;
