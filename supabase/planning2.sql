-- Q Service – planning maken voor uitvoerders (idempotent). Voer uit NA planning.sql.
-- Werfleiders en beheerders zien de lijst van gebruikers (naam + rol) om opdrachten toe te wijzen.
create or replace function public.member_roster() returns table(id text, naam text, role text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'naam', m.data->>'role' from public.members m
  where public.is_leiding() and coalesce(m.data->>'status','') in ('approved','uitgelogd') and coalesce(m.data->>'naam','') <> '' $$;
revoke all on function public.member_roster() from public, anon;
grant execute on function public.member_roster() to authenticated;
