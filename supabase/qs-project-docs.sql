-- Q Service 2.1 — private algemene projectdocumenten.
-- Vereist bestaande members/projects/items tabellen. Geen wijzigingen aan bestaande rijen.
-- Voer uit via Supabase SQL Editor na back-up; test met leiding en uitvoerder.
begin;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('qs-project-docs','qs-project-docs',false,52428800,array[
  'application/pdf','application/zip','image/jpeg','image/png','image/webp',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/octet-stream','text/plain'
])
on conflict (id) do update set public=false,file_size_limit=52428800,allowed_mime_types=excluded.allowed_mime_types;

-- Verify membership and project existence without relying on broad legacy items RLS.
-- For an executor, only an assignment to their actual auth.uid() grants access.
create or replace function public.qs_project_doc_access(project_id text, write_access boolean)
returns boolean language sql stable security definer set search_path = ''
as $qs_docs$
  select auth.uid() is not null
    and project_id is not null
    and exists (
      select 1 from public.projects p
      where p.id=project_id and coalesce(p.data->>'verwijderd','false')<>'true'
    )
    and exists (
      select 1 from public.members m
      where m.id=auth.uid()::text and m.data->>'status'='approved'
        and (
          m.data->>'role' in ('beheerder','werfleider','medewerker')
          or (
            not write_access and m.data->>'role'='uitvoerder'
            and exists(select 1 from public.items i
              where i.data->>'pid'=project_id and i.data->>'kind'='vak'
                and i.data->>'genomen'=auth.uid()::text)
          )
        )
    );
$qs_docs$;
revoke all on function public.qs_project_doc_access(text,boolean) from public,anon;
grant execute on function public.qs_project_doc_access(text,boolean) to authenticated;

-- Restrictive policies also constrain any older permissive storage policies.
drop policy if exists qs_pd_read_guard on storage.objects;
create policy qs_pd_read_guard on storage.objects as restrictive for select to authenticated
using (bucket_id<>'qs-project-docs' or public.qs_project_doc_access((storage.foldername(name))[1],false));
drop policy if exists qs_pd_read on storage.objects;
create policy qs_pd_read on storage.objects for select to authenticated
using (bucket_id='qs-project-docs' and public.qs_project_doc_access((storage.foldername(name))[1],false));

drop policy if exists qs_pd_insert_guard on storage.objects;
create policy qs_pd_insert_guard on storage.objects as restrictive for insert to authenticated
with check (bucket_id<>'qs-project-docs' or (
  cardinality(storage.foldername(name))=1
  and public.qs_project_doc_access((storage.foldername(name))[1],true)
));
drop policy if exists qs_pd_insert on storage.objects;
create policy qs_pd_insert on storage.objects for insert to authenticated
with check (bucket_id='qs-project-docs' and cardinality(storage.foldername(name))=1
  and public.qs_project_doc_access((storage.foldername(name))[1],true));

drop policy if exists qs_pd_delete_guard on storage.objects;
create policy qs_pd_delete_guard on storage.objects as restrictive for delete to authenticated
using (bucket_id<>'qs-project-docs' or public.qs_project_doc_access((storage.foldername(name))[1],true));
drop policy if exists qs_pd_delete on storage.objects;
create policy qs_pd_delete on storage.objects for delete to authenticated
using (bucket_id='qs-project-docs' and public.qs_project_doc_access((storage.foldername(name))[1],true));

-- No overwrites/moves by clients; replacement is a new object (version retained).
drop policy if exists qs_pd_no_update on storage.objects;
create policy qs_pd_no_update on storage.objects as restrictive for update to authenticated
using (bucket_id<>'qs-project-docs') with check (bucket_id<>'qs-project-docs');

drop policy if exists qs_pd_no_anon on storage.objects;
create policy qs_pd_no_anon on storage.objects as restrictive for all to anon
using (bucket_id<>'qs-project-docs') with check (bucket_id<>'qs-project-docs');
commit;
-- Verify storage list/download with actual assigned and unassigned executor accounts.
-- No public URLs; keep a separate backup of this bucket.
