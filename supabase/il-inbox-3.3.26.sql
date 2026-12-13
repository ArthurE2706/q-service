-- InfraLink 3.3.26 — additional personal inbox events, no historical deletion.
begin;
do $$
begin
 if to_regclass('public.il_notices') is null or to_regprocedure('public.il_work_recipients(jsonb)') is null or to_regprocedure('public.il_plan_day_notice()') is null then raise exception 'Installeer eerst 3.3.5 en 3.3.18';end if;
end $$;
create or replace function public.il_inbox_event() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare a jsonb:='{}'; b jsonb:='{}'; p jsonb; actor text:=auth.uid()::text; oid text; pid text; rec record; wk date; d text; k text; label text; planned boolean; active_b boolean;
begin
 if actor is null then if tg_op='DELETE' then return old;else return new;end if;end if;
 if tg_op<>'INSERT' then a:=old.data;end if;
 if tg_op<>'DELETE' then b:=new.data;end if;
 oid:=case when tg_op='DELETE' then old.id else new.id end;
 pid:=coalesce(b->>'pid',a->>'pid');
 if coalesce(b->>'kind',a->>'kind') not in ('vak','plan') then if tg_op='DELETE' then return old;else return new;end if;end if;
 if pid is not null then select data into p from public.projects where id=pid;end if;
 if pid is not null and (p is null or p->>'verwijderd'='true' or p->>'status' is distinct from 'open') then if tg_op='DELETE' then return old;else return new;end if;end if;
 active_b:=tg_op<>'DELETE' and b->>'qsDeletedAt' is null and b->>'ilRetired' is distinct from 'true';
 label:=coalesce(p->>'naam','Project')||' · '||coalesce(b->>'taak',a->>'taak','Opdracht');
 if b->>'kind'='vak' and active_b and p is not null then
  if tg_op='INSERT' then
   for rec in select id from public.il_work_recipients(p) union select m.id from public.members m where m.data->>'role'='beheerder' and m.data->>'status' in ('approved','uitgelogd') loop
    if rec.id<>actor then perform public.il_notice_add(rec.id,'inbox:new:'||oid,'new_order','Nieuwe opdracht',label,oid,pid);end if;
   end loop;
  end if;
  if b->>'qsReplanRequested'='true' and (a->>'qsReplanRequested' is distinct from 'true' or a->>'terugOp' is distinct from b->>'terugOp') then
   for rec in select r.id from public.il_work_recipients(p) r where r.id<>actor and not exists(select 1 from public.members m where m.id=r.id and m.data->>'role'='beheerder') loop
    perform public.il_notice_add(rec.id,'inbox:replan:'||txid_current()||':'||oid,'replan','Herplanning gevraagd',label||' · '||coalesce(b->>'terugReden','Controleer de opdracht.'),oid,pid);
   end loop;
  end if;
  if b->>'ingeschreven'='true' and (a->>'ingeschreven' is distinct from 'true' or a->>'genomen' is distinct from b->>'genomen') then
   for rec in select m.id from public.members m where m.data->>'role'='beheerder' and m.data->>'status' in ('approved','uitgelogd') and m.id<>actor loop
    perform public.il_notice_add(rec.id,'inbox:signup:'||txid_current()||':'||oid,'signup','Nieuwe inschrijving',label||' · '||coalesce(b->>'genomenNaam','Uitvoerder'),oid,pid);
   end loop;
  end if;
 end if;
 planned:=(b->>'qsPublishedAt' is not null and b->>'qsPublishedAt' is distinct from a->>'qsPublishedAt') or (b->>'ilDirectAt' is not null and b->>'ilDirectAt' is distinct from a->>'ilDirectAt') or (tg_op='DELETE' and current_setting('qs.plan_publishing',true)='on') or (a->>'qsDeletedAt' is null and b->>'qsDeletedAt' is not null and a->>'gepland' is not null);
 if planned then
  if p is not null then
   for d in select distinct x.day from (values (coalesce(a->>'gepland',a->>'datum')),(coalesce(b->>'gepland',b->>'datum'))) x(day) where x.day ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' loop
    wk:=date_trunc('week',d::date)::date;
    for rec in select id from public.il_work_recipients(p) where id<>actor loop
     k:='inbox:week:'||txid_current()||':'||pid||':'||wk;
     insert into public.il_notices(recipient,event_key,kind,title,body,project_id,order_ids)
     values(rec.id,k,'planning_week','Weekplanning bijgewerkt',coalesce(p->>'naam','Project')||' · week van '||to_char(wk,'DD/MM/YYYY')||'. Bekijk de gewijzigde opdrachten en actuele planning.',pid,jsonb_build_array(oid))
     on conflict(recipient,event_key) do update set order_ids=(select coalesce(jsonb_agg(distinct x),'[]'::jsonb) from jsonb_array_elements(public.il_notices.order_ids||excluded.order_ids) x);
    end loop;
   end loop;
  end if;
  if coalesce(b->>'kind',a->>'kind')='plan' then
   for rec in select distinct x.person from (values (coalesce(a->>'voor',a->>'door')),(coalesce(b->>'voor',b->>'door'))) x(person) where x.person is not null and x.person<>actor loop
    perform public.il_notice_add(rec.person,'inbox:agenda:'||txid_current()||':'||oid,'agenda','Agenda bijgewerkt',coalesce(b->>'titel',a->>'titel','Agenda-item')||' · Bekijk je actuele planning.',null,pid);
   end loop;
  elsif tg_op='DELETE' or not active_b then
   for rec in select distinct x.person from (select a->>'genomen' as person union select jsonb_object_keys(public.il_crew_map(a))) x where x.person is not null and x.person<>actor loop
    perform public.il_notice_add(rec.person,'inbox:removed:'||txid_current()||':'||oid,'planning_day','Planning gewijzigd',label||' · Opdracht verwijderd uit de planning.',null,pid);
   end loop;
  end if;
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end;
$$;
drop trigger if exists il_inbox_event on public.items;
create trigger il_inbox_event after insert or update or delete on public.items for each row execute function public.il_inbox_event();
revoke all on function public.il_inbox_event() from public,anon,authenticated;
commit;
