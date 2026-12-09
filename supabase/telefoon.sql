-- Q Service – telefoonnummers + plannen (PDF) uploaden (idempotent).
-- Voer uit NA alles.sql.

-- Eigen telefoonnummer opslaan (iedereen die ingelogd is, enkel voor zichzelf).
create or replace function public.set_my_tel(t text) returns void
  language sql security definer set search_path = public as $$
  update public.members set data = data || jsonb_build_object('tel', left(regexp_replace(coalesce(t,''), '\D', '', 'g'), 20)), updated_at = now()
  where id = auth.uid()::text $$;
revoke all on function public.set_my_tel(text) from public, anon;
grant execute on function public.set_my_tel(text) to authenticated;

-- Telefoonnummers van collega's (voor de WhatsApp naar de aanmaker als een project klaar is).
create or replace function public.member_tels() returns table(id text, tel text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'tel' from public.members m
  where public.is_member() and coalesce(m.data->>'tel','') <> '' $$;
revoke all on function public.member_tels() from public, anon;
grant execute on function public.member_tels() to authenticated;

-- Plannen: naast foto's ook PDF toestaan, max 10 MB.
update storage.buckets set file_size_limit = 10485760,
  allowed_mime_types = array['image/jpeg','image/png','image/webp','application/pdf']
where id = 'fotos';
