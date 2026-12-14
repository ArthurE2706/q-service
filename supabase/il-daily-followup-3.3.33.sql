-- InfraLink 3.3.33: detailed daily follow-up and management-wide operational notices.
-- Apply after 3.3.5 and 3.3.26. Existing notice history and cron remain unchanged.
begin;
do $pre$ begin
 if to_regclass('public.il_notices') is null or to_regprocedure('public.il_work_daily()') is null or to_regprocedure('public.il_inbox_event()') is null then
  raise exception 'Installeer eerst migraties 3.3.5 en 3.3.26';
 end if;
end $pre$;
create or replace function public.il_work_recipients(p jsonb) returns table(id text)
language sql stable security definer set search_path=public,pg_temp as $$
 with staff as (select m.id,m.data from public.members m where m.data->>'role' in ('beheerder','werfleider','medewerker') and m.data->>'status' in ('approved','uitgelogd')),
 direct as (select s.id from staff s where s.id=p->>'ilLeaderId'),
 named as (select s.id from staff s where lower(btrim(s.data->>'naam'))=lower(btrim(p->>'qsLeader')) and nullif(btrim(p->>'qsLeader'),'') is not null),
 owner as (select s.id from staff s where s.id=p->>'door'),
 chosen as (select id from direct union all select id from named where not exists(select 1 from direct) and (select count(*) from named)=1 union all select id from owner where not exists(select 1 from direct) and (select count(*) from named)<>1)
 select distinct c.id from chosen c union select s.id from staff s where s.data->>'role'='beheerder'
$$;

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
 if p->>'verwijderd'='true' or p->>'status' is distinct from 'open' then return new;end if;
 if lab in ('Handmatig afgewerkt','Opdracht afgewerkt') then
  for r in select * from public.il_work_recipients(p) loop perform public.il_notice_add(r.id,'work:'||eid,'completed','Opdracht afgewerkt',coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||' · '||coalesce(b->>'genomenNaam',nm,'Uitvoerder')||'. Werkfiche te controleren.',new.id,b->>'pid');end loop;
 elsif lab in ('Opdracht afgekeurd','Herplanning aangevraagd','Opvolging geregistreerd') and b->>'qsReplanRequested'='true' then
  for r in select m.id from public.members m where m.data->>'role'='beheerder' and m.data->>'status' in ('approved','uitgelogd') loop perform public.il_notice_add(r.id,'work:'||eid,'replan','Herplanning vereist',coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||' · '||coalesce(note,'Controleer werkfiche'),new.id,b->>'pid');end loop;
 elsif (lab='Opdracht aangepast' and public.is_leiding() or lab='Planning gepubliceerd' or tg_op='INSERT' and b->>'qsPublishedAt' is not null) and b->>'genomen' is not null then
  for r in select b->>'genomen' as id union select id from public.il_work_recipients(p) where lab='Opdracht aangepast' loop
   perform public.il_notice_add(r.id,'work:'||eid,'changed',case when lab='Opdracht aangepast' then 'Opdracht gewijzigd' else 'Planning gepubliceerd' end,coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||'. Bekijk de actuele werkfiche.',new.id,b->>'pid');
  end loop;
 elsif lab in ('Uitvoering gestart','Uitvoering gepauzeerd','Opvolging geregistreerd','Status aangepast','Werkduur aangepast','Goedgekeurd','Opdracht heropend') then
  for r in select id from public.il_work_recipients(p) loop
   perform public.il_notice_add(r.id,'work:'||eid,'work_status',lab,coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak','Opdracht')||' · '||coalesce(b->>'genomenNaam','Uitvoerder')||case when nullif(note,'') is null then '' else ' · '||note end,new.id,b->>'pid');
  end loop;
 end if;
 if lab in ('Handmatig afgewerkt','Opdracht afgewerkt','Goedgekeurd') and not exists(select 1 from public.items i where i.data->>'pid'=b->>'pid' and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and (i.data->>'gedaan' is distinct from 'true' or (lab='Goedgekeurd' and i.data->>'qsReviewOp' is null))) then
  for r in select * from public.il_work_recipients(p) loop perform public.il_notice_add(r.id,'project:'||eid,'project',case when lab='Goedgekeurd' then 'Project klaar voor afsluiting' else 'Alle opdrachten uitgevoerd' end,coalesce(p->>'naam','Project')||'. Controleer het projectdossier.',new.id,b->>'pid');end loop;
 end if;
 return new;
end;
$$;

create or replace function public.il_daily_status(v jsonb) returns text
language sql immutable set search_path=public,pg_temp as $status$
 select case
  when v->>'gedaan'='true' then case when v->>'qsReviewOp' is null then 'review' else 'done' end
  when v->>'qsHold'='blocked' then 'blocked'
  when v->>'qsHold'='partial' then 'partial'
  when v->>'qsHold'='deferred' or v->>'qsReplanRequested'='true' then 'replan'
  when v->>'startOp' is not null and v->>'eindOp' is null then 'ongoing'
  else 'unreported'
 end
$status$;
create or replace function public.il_work_daily() returns integer
language plpgsql security definer set search_path=public,pg_temp as $daily$
declare localnow timestamp:=clock_timestamp() at time zone 'Europe/Brussels'; day text; r record; n integer:=0;
begin
 if extract(hour from localnow)<16 then return 0;end if;
 day:=localnow::date::text;
 for r in
 with scoped as (
  select recipient.id as recipient,i.id,p.id as pid,i.data as v,
   coalesce(nullif(p.data->>'naam',''),'Project') as project,
   i.data->>'gepland' as planned,
   public.il_daily_status(i.data) as state,
   concat_ws(' · ',coalesce(nullif(p.data->>'naam',''),'Project'),
    concat_ws(' ',coalesce(nullif(i.data->>'taak',''),'Opdracht'),nullif(i.data->>'actie','')),
    coalesce(nullif(i.data->>'genomenNaam',''),nullif(m.data->>'naam',''),'Uitvoerder niet bekend')) as label
  from public.items i join public.projects p on p.id=i.data->>'pid'
  left join public.members m on m.id=i.data->>'genomen'
  cross join lateral public.il_work_recipients(p.data) recipient
  where p.data->>'status'='open' and p.data->>'verwijderd' is distinct from 'true'
   and i.data->>'kind'='vak' and i.data->>'taak' is not null and i.data->>'genomen' is not null
   and i.data->>'gepland' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and i.data->>'gepland'<=day
   and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
 ), stats as (
  select recipient,count(*) filter(where planned=day) as today_total,
   count(*) filter(where planned=day and state in ('review','done')) as today_done
  from scoped group by recipient
 ), attention as (
  select *,case when state='review' then 7 when planned<day then 6
   when state='unreported' then 1 when state='ongoing' then 2 when state='partial' then 3
   when state='blocked' then 4 when state='replan' then 5 end as category
  from scoped where state<>'done'
 ), lines as (
  select *, '• '||label||' · gepland '||planned||
   case when nullif(v->>'uur','') is not null then ' om '||(v->>'uur') else '' end||
   case when category=6 then ' · '||case state when 'ongoing' then 'nog in uitvoering' when 'partial' then 'gedeeltelijk uitgevoerd' when 'blocked' then 'geblokkeerd' when 'replan' then 'herplanning vereist' else 'niet afgemeld' end else '' end||
   case when state in ('partial','blocked','replan') and nullif(coalesce(v->>'qsHoldReason',v->>'terugReden',v->>'ilFollowNote'),'') is not null then ' · Reden: '||left(coalesce(v->>'qsHoldReason',v->>'terugReden',v->>'ilFollowNote'),500) else '' end as detail
  from attention
 ), sections as (
  select recipient,category,count(*) as amount,
   case category
    when 1 then 'Niet afgemeld — Deze opdrachten stonden vandaag ingepland, maar werden niet als afgewerkt geregistreerd.'
    when 2 then 'Nog in uitvoering — Deze opdrachten zijn gestart, maar nog niet afgemeld.'
    when 3 then 'Gedeeltelijk uitgevoerd — Deze opdrachten zijn slechts gedeeltelijk uitgevoerd.'
    when 4 then 'Geblokkeerd — Deze opdrachten konden niet worden afgewerkt.'
    when 5 then 'Herplanning vereist — Voor deze opdrachten moet een nieuwe planning worden voorzien.'
    when 6 then 'Achterstallig — Deze opdrachten van eerdere dagen staan nog open.'
    when 7 then 'Goedkeuring ontbreekt — Deze opdrachten zijn afgewerkt, maar moeten nog gecontroleerd worden.'
   end||' ('||count(*)||')'||E'\n'||string_agg(detail,E'\n' order by project,planned,v->>'uur' nulls last,id) as section
  from lines group by recipient,category
 ), summaries as (
  select recipient,string_agg(section,E'\n\n' order by category) as body,sum(amount) as amount from sections group by recipient
 ), links as (
  select recipient,jsonb_agg(id order by category,project,planned,id) as ids from attention group by recipient
 )
 select s.recipient,s.amount,st.today_total,st.today_done,s.body,l.ids
 from summaries s join stats st using(recipient) join links l using(recipient)
 loop
  insert into public.il_notices(recipient,event_key,kind,title,body,order_ids)
  values(r.recipient,'daily:'||day,'daily','Dagelijkse werfopvolging · '||r.amount||case when r.amount=1 then ' aandachtspunt' else ' aandachtspunten' end,
   to_char(localnow::date,'DD/MM/YYYY')||' · Vandaag ingepland: '||r.today_total||' · Afgewerkt: '||r.today_done||E'\n\n'||r.body,r.ids)
  on conflict(recipient,event_key) do nothing;
  if found then n:=n+1;end if;
 end loop;
 return n;
end;
$daily$;
revoke all on function public.il_daily_status(jsonb),public.il_work_recipients(jsonb),public.il_work_event_trigger(),public.il_work_daily() from public,anon,authenticated;
commit;
select 'Dagelijkse werfopvolging 3.3.33' as onderdeel,to_regprocedure('public.il_daily_status(jsonb)') is not null as ok;
