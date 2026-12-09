-- Q Service – foto's in Supabase Storage i.p.v. in de database (idempotent).
-- Voer uit NA schema.sql, codes.sql en werfleider.sql (die maakt is_staff() aan).
-- De bucket is "public": een foto is enkel bereikbaar via zijn lange, willekeurige link (niet te raden of op te lijsten).
-- Uploaden en verwijderen kan enkel een ingelogd lid.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists fotos_insert on storage.objects;
create policy fotos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and public.is_staff());
drop policy if exists fotos_delete on storage.objects;
create policy fotos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and public.is_staff());
