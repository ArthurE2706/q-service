-- InfraLink 3.3.5 — work sheets, audit, persistent notices and closing checks.
-- Apply after corrected 3.3/3.3.1 and 3.3.3; backup first.
begin;
do $pre$ begin
 if to_regprocedure('public.il_project_lifecycle(text,text)') is null then raise exception 'Installeer eerst projectmigratie 3.3.3';end if;
end $pre$;
create table if not exists public.il_work_events(
 id bigint generated always as identity primary key, order_id text not null, project_id text not null,
 created_at timestamptz not null default now(), actor_id text, actor_name text, label text not null, note text, snapshot jsonb not null default '{}'::jsonb
);
create index if not exists il_work_events_order on public.il_work_events(order_id,id desc);
create table if not exists public.il_notices(
 id bigint generated always as identity primary key, recipient text not null, event_key text not null,
 kind text not null,title text not null,body text not null,order_id text,project_id text,
 created_at timestamptz not null default now(),read_at timestamptz,order_ids jsonb not null default '[]'::jsonb,unique(recipient,event_key)
);
alter table public.il_notices add column if not exists order_ids jsonb not null default '[]'::jsonb;
create index if not exists il_notices_recipient on public.il_notices(recipient,id desc);
alter table public.il_work_events enable row level security;
alter table public.il_notices enable row level security;
revoke all on public.il_work_events,public.il_notices from public,anon,authenticated;

create or replace function public.il_work_leaders() returns table(id text,name text)
language sql stable security definer set search_path=public,pg_temp as $$
 select m.id,coalesce(m.data->>'naam',m.id) from public.members m where public.is_leiding() and m.data->>'role' in ('beheerder','werfleider','medewerker') and m.data->>'status' in ('approved','uitgelogd') order by m.data->>'naam',m.id
$$;
create or replace function public.il_work_recipients(p jsonb) returns table(id text)
language sql stable security definer set search_path=public,pg_temp as $$
 with staff as (select m.id,m.data from public.members m where m.data->>'role' in ('beheerder','werfleider','medewerker') and m.data->>'status' in ('approved','uitgelogd')),
 direct as (select s.id from staff s where s.id=p->>'ilLeaderId'),
 named as (select s.id from staff s where lower(btrim(s.data->>'naam'))=lower(btrim(p->>'qsLeader')) and nullif(btrim(p->>'qsLeader'),'') is not null),
 owner as (select s.id from staff s where s.id=p->>'door'),
 chosen as (select id from direct union all select id from named where not exists(select 1 from direct) and (select count(*) from named)=1 union all select id from owner where not exists(select 1 from direct) and (select count(*) from named)<>1)
 select distinct c.id from chosen c union select s.id from staff s where not exists(select 1 from chosen) and s.data->>'role'='beheerder'
$$;
create or replace function public.il_notice_add(p_recipient text,p_key text,p_kind text,p_title text,p_body text,p_order text,p_project text)
returns void language sql security definer set search_path=public,pg_temp as $$
 insert into public.il_notices(recipient,event_key,kind,title,body,order_id,project_id)
 select p_recipient,p_key,p_kind,p_title,p_body,p_order,p_project
 where p_recipient is not null and exists(select 1 from public.members m where m.id=p_recipient and m.data->>'status' in ('approved','uitgelogd'))
 on conflict(recipient,event_key) do nothing
$$;
create or replace function public.il_notice_read() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(n) order by n.id desc),'[]'::jsonb) from (select id,kind,title,body,order_id,project_id,created_at,read_at,order_ids from public.il_notices where recipient=auth.uid()::text and public.is_member() order by id desc limit 200) n
$$;
create or replace function public.il_notice_seen(p_id text) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not public.is_member() then raise exception 'Geen toegang';end if;
 update public.il_notices set read_at=coalesce(read_at,now()) where id::text=p_id and recipient=auth.uid()::text;
 return found;
end;
$$;
create or replace function public.il_work_history(p_id text) returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(e) order by e.id desc),'[]'::jsonb) from
 (select x.id,x.created_at,x.actor_name,x.label,x.note from public.il_work_events x
 where x.order_id=p_id and public.is_member() and (public.is_leiding() or exists(select 1 from public.items i where i.id=p_id and i.data->>'genomen'=auth.uid()::text)) order by x.id desc limit 200) e
$$;
-- Protect new workflow fields and reviews from arbitrary executor writes; existing flat-order trigger remains active.
create or replace function public.il_work_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare a jsonb; b jsonb; k text;
begin
 if auth.uid() is null or tg_op<>'UPDATE' then return new;end if;
 a:=old.data;b:=new.data;
 if a->>'kind'<>'vak' then return new;end if;
 if not public.is_leiding() then
  foreach k in array array['ilManualReason','ilManualBy','ilManualAt','ilFollowNote','ilFollowAt','ilFollowBy','ilFollowKind'] loop
   if a->k is distinct from b->k then raise exception 'Alleen werfleiding registreert opvolging';end if;
  end loop;
  if (a->>'qsReviewOp' is not null or b->>'qsReviewOp' is not null) and (a->'qsReviewOp' is distinct from b->'qsReviewOp' or a->'qsReviewDoor' is distinct from b->'qsReviewDoor' or a->'qsReviewNaam' is distinct from b->'qsReviewNaam') then raise exception 'Alleen werfleiding keurt goed';end if;
  if a->>'qsReviewOp' is not null and a->>'gedaan'='true' and b->>'gedaan' is distinct from 'true' then raise exception 'Goedgekeurd werk kan alleen door werfleiding worden heropend';end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_work_guard on public.items;
create trigger il_work_guard before update on public.items for each row execute function public.il_work_guard();
create or replace function public.il_work_action(p_id text,p_action text,p_expected jsonb,p_reason text,p_note text,p_minutes integer,p_saw boolean) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v jsonb;p jsonb;patch jsonb:='{}'; stamp bigint; actor text; nm text; hist jsonb; minutes numeric; label text;
begin
 if not public.is_leiding() then raise exception 'Alleen werfleiding';end if;
 if p_action is null or p_action not in ('complete','approve','reject','follow') or p_expected is null or jsonb_typeof(p_expected)<>'object' or length(coalesce(p_note,''))>1000 or (p_minutes is not null and (p_minutes<0 or p_minutes>10080)) then raise exception 'Ongeldige actie';end if;
 actor:=auth.uid()::text;select coalesce(data->>'naam','Werfleiding') into nm from public.members where id=actor;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 select data into v from public.items where id=p_id for update;
 if v is null or v->>'kind' is distinct from 'vak' or v->>'qsDeletedAt' is not null or v->>'ilRetired'='true' or not public.qs_plan_matches(v,p_expected) then raise exception 'Opdracht gewijzigd of niet beschikbaar';end if;
 select data into p from public.projects where id=v->>'pid' for share;
 if p is null or p->>'status' is distinct from 'open' or p->>'verwijderd'='true' then raise exception 'Project niet open';end if;
 if p_action='approve' then
  if v->>'gedaan' is distinct from 'true' or v->>'qsReviewOp' is not null then raise exception 'Opdracht niet klaar voor goedkeuring';end if;
  patch:=jsonb_build_object('qsReviewOp',stamp,'qsReviewDoor',actor,'qsReviewNaam',nm);
 elsif p_action='complete' then
  if v->>'gedaan'='true' then raise exception 'Opdracht reeds afgewerkt';end if;
  label:=case p_reason when 'forgot' then 'Vergeten af te melden' when 'checked' then 'Ter plaatse gecontroleerd' when 'phone' then 'Telefonisch bevestigd' when 'other' then 'Andere reden' end;
  if label is null or (p_reason='other' and nullif(btrim(p_note),'') is null) then raise exception 'Geef een reden';end if;
  if v->>'startOp' is not null and v->>'eindOp' is null and p_minutes is null then raise exception 'Geef de werkelijke minuten op';end if;
  patch:=jsonb_build_object('gedaan',true,'klaarOp',stamp,'klaarDoor',actor,'klaarNaam',nm,'qsReviewOp',null,'qsReviewDoor',null,'qsReviewNaam',null,'qsHold',null,'qsHoldReason',null,'qsReplanRequested',false,'terugGezien',true,'qsStatusOp',stamp,'ilManualAt',stamp,'ilManualBy',actor,'ilManualReason',label||case when nullif(btrim(p_note),'') is null then '' else ' — '||btrim(p_note) end);
  if p_minutes is not null then patch:=patch||jsonb_build_object('duurMan',p_minutes,'qsMetaOp',stamp);end if;
  if v->>'startOp' is not null and v->>'eindOp' is null then patch:=patch||jsonb_build_object('eindOp',stamp);end if;
  if v->>'taak'='Voegvullen' and v->>'zagen'='true' and coalesce(p_saw,false) then patch:=patch||jsonb_build_object('gezaagd',true,'gezaagdOp',stamp,'gezaagdDoor',actor);end if;
 elsif p_action='reject' then
  if v->>'gedaan' is distinct from 'true' or nullif(btrim(p_note),'') is null then raise exception 'Geef de reden van afkeuring';end if;
  if v->>'taak'='Signalisatie' and v->>'actie'='plaatsen' and exists(select 1 from public.items i where (i.data->>'ilPlaceId'=p_id or i.id=v->>'ilSignalFor') and (i.data->>'startOp' is not null or i.data->>'gedaan'='true')) then raise exception 'Gekoppeld werk reeds gestart; controleer eerst veilige situatie';end if;
  hist:=case when jsonb_typeof(v->'qsTimeHistory')='array' then v->'qsTimeHistory' else '[]'::jsonb end;
  minutes:=case when coalesce(v->>'duurMan',v->>'duur',v->>'qsVorigMin','')~'^[0-9]+([.][0-9]+)?$' then coalesce(v->>'duurMan',v->>'duur',v->>'qsVorigMin')::numeric else null end;
  patch:=jsonb_build_object('gedaan',false,'klaarOp',null,'klaarDoor',null,'klaarNaam',null,'startOp',null,'startDoor',null,'startNaam',null,'eindOp',null,'duurMan',null,'duur',minutes,'qsVorigMin',minutes,'qsReviewOp',null,'qsReviewDoor',null,'qsReviewNaam',null,'qsHold','partial','qsHoldReason',btrim(p_note),'qsReplanRequested',true,'terugReden',btrim(p_note),'terugNaam',nm,'terugOp',stamp,'terugGezien',false,'qsStatusOp',stamp,'qsTimeHistory',hist||jsonb_build_array(jsonb_build_object('type','reject','at',stamp,'by',actor,'previousMinutes',minutes,'previousCompletedAt',v->'klaarOp','previousReviewAt',v->'qsReviewOp')),'ilFollowKind','rejected','ilFollowAt',stamp,'ilFollowBy',actor,'ilFollowNote',btrim(p_note));
 else
  if v->>'gedaan'='true' or (p_reason is null or p_reason not in ('ongoing','partial','blocked','deferred')) or nullif(btrim(p_note),'') is null then raise exception 'Geef een geldige opvolging';end if;
  if p_reason<>'ongoing' and v->>'startOp' is not null and v->>'eindOp' is null then raise exception 'Pauzeer eerst de lopende timer';end if;
  patch:=jsonb_build_object('ilFollowKind',p_reason,'ilFollowAt',stamp,'ilFollowBy',actor,'ilFollowNote',btrim(p_note),'qsStatusOp',stamp);
  if p_reason<>'ongoing' then patch:=patch||jsonb_build_object('qsHold',p_reason,'qsHoldReason',btrim(p_note),'qsReplanRequested',true,'terugReden',btrim(p_note),'terugNaam',nm,'terugOp',stamp,'terugGezien',false);end if;
 end if;
 update public.items set data=data||patch,updated_at=now() where id=p_id returning data into v;
 return v;
end;
$$;
-- Append-only history and notices for all existing execution/planning flows.
create or replace function public.il_work_event_trigger() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare a jsonb:='{}';b jsonb;p jsonb;actor text;nm text;lab text;note text;eid bigint;r record;fields text[]:=array['adres','lat','lng','nota','plan','planNaam','taak','actie','zaagType','zagen','ilMaterials','ilPurpose','ilDepth','ilDiameter','ilMachineId','ilPhotos','uren','ilPlaceId','ilRemoveId'];changed boolean:=false;k text;
begin
 b:=new.data;if b->>'kind' is distinct from 'vak' or b->>'ilRetired'='true' or b->>'qsDeletedAt' is not null then return new;end if;
 if tg_op='UPDATE' then a:=old.data;end if;
 select data into p from public.projects where id=b->>'pid';if p is null then return new;end if;
 actor:=auth.uid()::text;select data->>'naam' into nm from public.members where id=actor;
 foreach k in array fields loop if a->k is distinct from b->k then changed:=true;end if;end loop;
 lab:=case when tg_op='INSERT' then 'Opdracht aangemaakt'
 when b->>'gedaan'='true' and a->>'gedaan' is distinct from 'true' then case when b->>'ilManualAt' is distinct from a->>'ilManualAt' then 'Handmatig afgewerkt' else 'Opdracht afgewerkt' end
 when a->>'gedaan'='true' and b->>'gedaan' is distinct from 'true' then case when b->>'ilFollowKind'='rejected' then 'Opdracht afgekeurd' else 'Opdracht heropend' end
 when b->>'qsReviewOp' is not null and b->>'qsReviewOp' is distinct from a->>'qsReviewOp' then 'Goedgekeurd'
 when b->>'ilFollowAt' is distinct from a->>'ilFollowAt' then 'Opvolging geregistreerd'
 when b->>'qsPublishedAt' is distinct from a->>'qsPublishedAt' then 'Planning gepubliceerd'
 when b->>'startOp' is not null and b->>'startOp' is distinct from a->>'startOp' then 'Uitvoering gestart'
 when a->>'startOp' is not null and b->>'startOp' is null then 'Uitvoering gepauzeerd'
 when b->>'qsReplanRequested'='true' and a->>'qsReplanRequested' is distinct from 'true' then 'Herplanning aangevraagd'
 when changed then 'Opdracht aangepast'
 when b->'duurMan' is distinct from a->'duurMan' then 'Werkduur aangepast'
 when b->'qsHold' is distinct from a->'qsHold' then 'Status aangepast' end;
 if lab is null then return new;end if;
 note:=case when lab='Handmatig afgewerkt' then b->>'ilManualReason' when lab in ('Opdracht afgekeurd','Opvolging geregistreerd') then b->>'ilFollowNote' when lab='Herplanning aangevraagd' then b->>'terugReden' when lab='Opdracht afgewerkt' then b->>'klaarNota' when lab='Status aangepast' then b->>'qsHoldReason' end;
 insert into public.il_work_events(order_id,project_id,actor_id,actor_name,label,note,snapshot) values(new.id,b->>'pid',actor,nm,lab,note,jsonb_build_object('previous_done',a->'gedaan','previous_completion',a->'klaarOp','previous_review',a->'qsReviewOp','previous_minutes',coalesce(a->'duurMan',a->'duur'),'status',b->'gedaan','planned',b->'gepland','assignee',b->'genomen')) returning id into eid;
 if p->>'verwijderd'='true' then return new;end if;
 if lab in ('Handmatig afgewerkt','Opdracht afgewerkt') then
  for r in select * from public.il_work_recipients(p) loop perform public.il_notice_add(r.id,'work:'||eid,'completed','Opdracht afgewerkt',coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||' · '||coalesce(b->>'genomenNaam',nm,'Uitvoerder')||'. Werkfiche te controleren.',new.id,b->>'pid');end loop;
 elsif lab in ('Opdracht afgekeurd','Herplanning aangevraagd','Opvolging geregistreerd') and b->>'qsReplanRequested'='true' then
  for r in select m.id from public.members m where m.data->>'role'='beheerder' and m.data->>'status' in ('approved','uitgelogd') loop perform public.il_notice_add(r.id,'work:'||eid,'replan','Herplanning vereist',coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||' · '||coalesce(note,'Controleer werkfiche'),new.id,b->>'pid');end loop;
 elsif (lab='Opdracht aangepast' and public.is_leiding() or lab='Planning gepubliceerd' or tg_op='INSERT' and b->>'qsPublishedAt' is not null) and b->>'genomen' is not null then
  perform public.il_notice_add(b->>'genomen','work:'||eid,'changed',case when lab='Opdracht aangepast' then 'Opdracht gewijzigd' else 'Planning gepubliceerd' end,coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||'. Bekijk de actuele werkfiche.',new.id,b->>'pid');
 end if;
 if lab in ('Handmatig afgewerkt','Opdracht afgewerkt','Goedgekeurd') and not exists(select 1 from public.items i where i.data->>'pid'=b->>'pid' and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and (i.data->>'gedaan' is distinct from 'true' or (lab='Goedgekeurd' and i.data->>'qsReviewOp' is null))) then
  for r in select * from public.il_work_recipients(p) loop perform public.il_notice_add(r.id,'project:'||eid,'project',case when lab='Goedgekeurd' then 'Project klaar voor afsluiting' else 'Alle opdrachten uitgevoerd' end,coalesce(p->>'naam','Project')||'. Controleer het projectdossier.',new.id,b->>'pid');end loop;
 end if;
 return new;
end;
$$;
drop trigger if exists il_work_event_trigger on public.items;
create trigger il_work_event_trigger after insert or update on public.items for each row execute function public.il_work_event_trigger();

create or replace function public.il_work_daily() returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare localnow timestamp:=clock_timestamp() at time zone 'Europe/Brussels'; day text; r record; n integer:=0;
begin
 if extract(hour from localnow)<16 then return 0;end if;
 day:=localnow::date::text;
 for r in
 select recipient.id as recipient,count(*) as amount,count(distinct p.id) as projects,jsonb_agg(i.id order by i.id) as ids
 from public.items i join public.projects p on p.id=i.data->>'pid'
 cross join lateral public.il_work_recipients(p.data) recipient
 where p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true' and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'genomen' is not null and i.data->>'gepland'<=day and i.data->>'gedaan' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
 group by recipient.id
 loop
 insert into public.il_notices(recipient,event_key,kind,title,body,order_ids) values(r.recipient,'daily:'||day,'daily','Dagelijkse werfopvolging',r.amount||' openstaande ingeplande opdrachten in '||r.projects||' project(en). Controleer niet afgemelde, lopende en geblokkeerde opdrachten.',r.ids) on conflict(recipient,event_key) do nothing;if found then n:=n+1;end if;
 end loop;
 return n;
end;
$$;
-- Project closure: enforce reviews, registered time and mandatory core evidence in the database.
create or replace function public.il_work_close_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if new.data->>'status'='klaar' and old.data->>'status' is distinct from 'klaar' and auth.uid() is not null then
  if not public.is_leiding() then raise exception 'Alleen werfleiding sluit projecten af';end if;
  if exists(select 1 from public.items i where i.data->>'pid'=old.id and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and (i.data->>'gedaan' is distinct from 'true' or i.data->>'qsReviewOp' is null or i.data->>'qsReplanRequested'='true' or i.data->>'qsHold' is not null)) then raise exception 'Voer alle opdrachten uit en keur ze goed; werk herplanning af';end if;
  if exists(select 1 from public.items i where i.data->>'pid'=old.id and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'duurMan',i.data->>'duur',i.data->>'qsVorigMin',i.data->>'zUren') is null and (i.data->>'startOp' is null or i.data->>'eindOp' is null)) then raise exception 'Bij een of meer opdrachten ontbreken werkuren';end if;
  if exists(select 1 from public.items i where i.data->>'pid'=old.id and i.data->>'kind'='vak' and i.data->>'taak'='Boren' and i.data->>'ilDrillType'='kern' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and (not exists(select 1 from public.items c where c.data->>'bron'=i.id and c.data->>'kind'='core' and c.data->>'ilRetired' is distinct from 'true' and c.data->>'qsDeletedAt' is null) or exists(select 1 from public.items c where c.data->>'bron'=i.id and c.data->>'kind'='core' and c.data->>'ilRetired' is distinct from 'true' and c.data->>'qsDeletedAt' is null and (nullif(c.data->>'foto','') is null or nullif(c.data->>'foto2','') is null or c.data->>'foto'=c.data->>'foto2')))) then raise exception 'Verplichte kernfoto’s ontbreken';end if;
  if exists(select 1 from public.qs_plan_drafts d where d.patch->>'pid'=old.id or exists(select 1 from public.items i where i.id=d.item_id and i.data->>'pid'=old.id)) then raise exception 'Conceptplanning van dit project eerst afhandelen';end if;
 end if;
 return new;
end;
$$;
drop trigger if exists il_work_close_guard on public.projects;
create trigger il_work_close_guard before update on public.projects for each row execute function public.il_work_close_guard();
revoke all on function public.il_work_leaders(),public.il_work_recipients(jsonb),public.il_notice_add(text,text,text,text,text,text,text),public.il_notice_read(),public.il_notice_seen(text),public.il_work_history(text),public.il_work_guard(),public.il_work_action(text,text,jsonb,text,text,integer,boolean),public.il_work_event_trigger(),public.il_work_daily(),public.il_work_close_guard() from public,anon,authenticated;
grant execute on function public.il_work_leaders(),public.il_notice_read(),public.il_notice_seen(text),public.il_work_history(text),public.il_work_action(text,text,jsonb,text,text,integer,boolean) to authenticated;
commit;
-- Separate optional cron setup. On hosted Supabase enable pg_cron under Database > Extensions if absent.
do $cron_setup$
begin
 begin
  create extension if not exists pg_cron;
  -- Hourly UTC, local-time gate handles CET/CEST; unique recipient/day prevents duplicates.
  execute 'select cron.schedule(''infralink-daily-followup'',''0 * * * *'',''select public.il_work_daily()'')';
 exception when others then raise warning 'Dagelijkse cron niet ingesteld: %',sqlerrm;end;
end;
$cron_setup$;
select 'Werkfiches en meldingen' as onderdeel,to_regprocedure('public.il_work_action(text,text,jsonb,text,text,integer,boolean)') is not null as ok
union all select 'pg_cron aanwezig',exists(select 1 from pg_extension where extname='pg_cron');
do $cron_check$
declare ok boolean:=false;
begin
 if to_regclass('cron.job') is not null then
  execute 'select exists(select 1 from cron.job where jobname=''infralink-daily-followup'' and active)' into ok;
 end if;
 if ok then raise notice 'Dagelijkse opvolging: cron actief';else raise warning 'Dagelijkse opvolging: cron NIET actief. Activeer pg_cron en plan de job.';end if;
end;
$cron_check$;
