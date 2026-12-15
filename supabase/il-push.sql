-- InfraLink Web Push. Eerst 3.3.18, 3.3.26 en 3.3.33 installeren.
begin;
create extension if not exists pg_cron;
create extension if not exists pg_net;
do $$ begin
 if to_regprocedure('public.il_daily_status(jsonb)') is null then raise exception 'Installeer eerst 3.3.33'; end if;
end $$;

create table if not exists public.il_push_devices(
 id uuid primary key default gen_random_uuid(), owner_id text not null,
 endpoint text unique not null, keys jsonb not null, checked_at timestamptz default now(),
 expired_at timestamptz, last_accepted timestamptz
);
create table if not exists public.il_push_jobs(
 id bigint generated always as identity primary key,
 device uuid references public.il_push_devices on delete cascade not null,
 recipient text not null, notice bigint references public.il_notices on delete cascade,
 created_at timestamptz default now(), due timestamptz default now(),
 attempts int default 0, finished timestamptz, result text, unique(device,notice)
);
create index if not exists il_push_due on public.il_push_jobs(due) where finished is null;
create index if not exists il_push_owner on public.il_push_devices(owner_id);
alter table public.il_push_devices enable row level security;
alter table public.il_push_jobs enable row level security;
revoke all on public.il_push_jobs,public.il_push_devices from public,anon,authenticated;

create or replace function public.il_push_device(op text, sub jsonb default '{}') returns text
language plpgsql security definer set search_path=public,pg_temp as $$
declare uid text:=auth.uid()::text; ep text:=sub->>'endpoint'; d public.il_push_devices; pub text;
begin
 if uid is null then raise exception 'Aanmelden vereist'; end if;
 if op='remove' then
  delete from public.il_push_devices where owner_id=uid and endpoint=ep; return 'ok';
 end if;
 if not exists(select 1 from public.members where id=uid and data->>'status'='approved') then raise exception 'Geen toegang'; end if;
 select decrypted_secret into pub from vault.decrypted_secrets where name='il_push_public';
 if pub is null or not exists(select 1 from vault.decrypted_secrets where name='il_push_token')
 or not exists(select 1 from vault.decrypted_secrets where name='il_push_url') then return 'offline'; end if;
 if op='key' then return pub; end if;
 select * into d from public.il_push_devices where endpoint=ep and owner_id=uid;
 if op='status' then
  return case when d.id is null then 'off' when d.expired_at is not null then 'expired' else 'active' end;
 elsif op='register' then
  if ep is null or length(ep)>2048 or ep !~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)*notify\.windows\.com)/[^[:space:]]+$'
  or coalesce(sub#>>'{keys,p256dh}','') !~ '^[A-Za-z0-9_-]{87}$' or coalesce(sub#>>'{keys,auth}','') !~ '^[A-Za-z0-9_-]{22}$'
  or length(sub::text)>4096 then raise exception 'Ongeldige registratie'; end if;
  delete from public.il_push_devices where endpoint=ep and owner_id<>uid;
  insert into public.il_push_devices(owner_id,endpoint,keys) values(uid,ep,sub->'keys')
   on conflict(endpoint) do update set keys=excluded.keys,checked_at=now(),expired_at=null
   where il_push_devices.owner_id=uid;
  return 'active';
 elsif op='test' and d.id is not null and d.expired_at is null then
  if exists(select 1 from public.il_push_jobs where device=d.id and notice is null and created_at>now()-interval '1 minute') then return 'wait'; end if;
  insert into public.il_push_jobs(device,recipient) values(d.id,uid); return 'queued';
 end if;
 raise exception 'Geen actief toestel';
end $$;

create or replace function public.il_push_overview() returns table(person text,state text)
language sql stable security definer set search_path=public,pg_temp as $$
 select m.id::text,case when count(d.id) filter(where d.expired_at is null)>0 then 'Geregistreerd'
 when count(d.id)>0 then 'Verlopen' else 'Geen registratie' end
 from public.members m left join public.il_push_devices d on d.owner_id=m.id
 where m.data->>'status' in ('approved','uitgelogd') and exists(
 select 1 from public.members a where a.id=auth.uid()::text and a.data->>'role'='beheerder' and a.data->>'status'='approved')
 group by m.id
$$;

create or replace function public.il_push_enqueue() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 insert into public.il_push_jobs(device,recipient,notice)
 select id,new.recipient,new.id from public.il_push_devices where owner_id=new.recipient and expired_at is null
 on conflict do nothing;
 return new;
end $$;
drop trigger if exists il_push_enqueue on public.il_notices;
create trigger il_push_enqueue after insert on public.il_notices for each row execute function public.il_push_enqueue();

create or replace function public.il_push_take() returns table(job text,attempt int,endpoint text,keys jsonb,notice_id text,title text)
language sql security definer set search_path=public,pg_temp as $$
 with batch as (
 select j.id from public.il_push_jobs j join public.il_push_devices d on d.id=j.device and d.owner_id=j.recipient
 join public.members m on m.id=j.recipient and m.data->>'status'='approved'
 where j.finished is null and j.due<=now() and d.expired_at is null and j.attempts<6
 and j.created_at>now()-interval '24 hours'
 order by j.due,j.id limit 50 for update of j skip locked
 ), claimed as (
 update public.il_push_jobs j set attempts=attempts+1,due=now()+interval '3 minutes' from batch where j.id=batch.id returning j.*
 )
 select j.id::text,j.attempts,d.endpoint,d.keys,j.notice::text,case when j.notice is null then 'Testmelding' else left(n.title,100) end
 from claimed j join public.il_push_devices d on d.id=j.device left join public.il_notices n on n.id=j.notice
$$;

create or replace function public.il_push_finish(job bigint,attempt int,code int) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare dev uuid;
begin
 update public.il_push_jobs set result=code::text,
 finished=case when code between 200 and 299 or code in(404,410,413) or attempt>=6 then now() end,
 due=now()+make_interval(mins=>least(60, power(2,attempt-1)::int))
 where id=job and attempts=attempt and finished is null returning device into dev;
 if code in(404,410) then update public.il_push_devices set expired_at=now() where id=dev;
 elsif code between 200 and 299 then update public.il_push_devices set last_accepted=now() where id=dev; end if;
end $$;

create or replace function public.il_push_tick() returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare url text; token text;
begin
 if extract(hour from now() at time zone 'Europe/Brussels')=16 and extract(minute from now())=0
 and not exists(select 1 from cron.job where jobname='infralink-daily-followup' and active) then
  perform public.il_work_daily();
 end if;
 update public.il_push_jobs j set finished=now(),result='expired'
 where j.finished is null and (j.created_at<now()-interval '24 hours' or (j.attempts>=6 and j.due<=now())
 or exists(select 1 from public.il_push_devices d where d.id=j.device and d.expired_at is not null));
 delete from public.il_push_jobs where created_at<now()-interval '7 days';
 delete from public.il_push_devices d where not exists(select 1 from public.members m where m.id=d.owner_id and m.data->>'status'='approved');
 if not exists(select 1 from public.il_push_jobs where finished is null and due<=now() and attempts<6 and created_at>now()-interval '24 hours') then return; end if;
 select decrypted_secret into url from vault.decrypted_secrets where name='il_push_url';
 select decrypted_secret into token from vault.decrypted_secrets where name='il_push_token';
 if url is not null and token is not null then
 perform net.http_post(url:=url,headers:=jsonb_build_object('Content-Type','application/json','x-il-token',token),body:='{}'::jsonb,timeout_milliseconds:=60000);
 end if;
end $$;
revoke all on function public.il_push_device(text,jsonb),public.il_push_overview(),public.il_push_enqueue(),public.il_push_take(),public.il_push_finish(bigint,int,int),public.il_push_tick() from public,anon,authenticated;
grant execute on function public.il_push_device(text,jsonb),public.il_push_overview() to authenticated;
grant execute on function public.il_push_take(),public.il_push_finish(bigint,int,int) to service_role;
select cron.schedule('il-push-minute','* * * * *','select public.il_push_tick()');
commit;
