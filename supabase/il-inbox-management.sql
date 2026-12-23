-- Personal inbox management. Apply after the existing inbox/work-sheet migrations.
begin;
alter table public.il_notices add column if not exists dismissed_at timestamptz;
create index if not exists il_notices_visible_recipient on public.il_notices(recipient,id desc) where dismissed_at is null;
create or replace function public.il_notice_read() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(n) order by n.id desc),'[]'::jsonb)
 from (select id,kind,title,body,order_id,project_id,created_at,read_at,order_ids
 from public.il_notices where recipient=auth.uid()::text and public.is_member()
 and dismissed_at is null order by id desc limit 200) n
$$;
create or replace function public.il_notice_seen_all() returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer;
begin
 if auth.uid() is null or not coalesce(public.is_member(),false) then raise exception 'Geen toegang';end if;
 update public.il_notices set read_at=now()
 where recipient=auth.uid()::text and dismissed_at is null and read_at is null;
 get diagnostics n = row_count;return n;
end;
$$;
create or replace function public.il_notice_clear() returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer;
begin
 if auth.uid() is null or not coalesce(public.is_member(),false) then raise exception 'Geen toegang';end if;
 update public.il_notices set dismissed_at=now()
 where recipient=auth.uid()::text and dismissed_at is null;
 get diagnostics n = row_count;return n;
end;
$$;
create or replace function public.il_notice_dismiss(p_id text) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is null or not coalesce(public.is_member(),false) then raise exception 'Geen toegang';end if;
 update public.il_notices set dismissed_at=coalesce(dismissed_at,now())
 where recipient=auth.uid()::text and id::text=p_id;
 return found;
end;
$$;
create or replace function public.il_notice_restore(p_id text) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if auth.uid() is null or not coalesce(public.is_member(),false) then raise exception 'Geen toegang';end if;
 update public.il_notices set dismissed_at=null
 where recipient=auth.uid()::text and id::text=p_id and dismissed_at is not null;
 return found;
end;
$$;
revoke all on function public.il_notice_read(), public.il_notice_seen_all(), public.il_notice_clear(), public.il_notice_dismiss(text), public.il_notice_restore(text) from public,anon,authenticated;
grant execute on function public.il_notice_read(), public.il_notice_seen_all(), public.il_notice_clear(), public.il_notice_dismiss(text), public.il_notice_restore(text) to authenticated;
commit;
