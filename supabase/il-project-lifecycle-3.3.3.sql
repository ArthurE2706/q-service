-- InfraLink 3.3.3: reversible project removal. Apply after 3.3/3.3.1, backup first.
begin;
do $il_preflight$ begin
 if to_regprocedure('public.il_create_linked_order(text,jsonb,jsonb,text,date)') is null or to_regclass('public.il_fleet_rentals') is null then raise exception 'Installeer eerst de gecorrigeerde 3.3/3.3.1-migratie';end if;
end $il_preflight$;
create or replace function public.il_create_direct_order(p_id text,p_order jsonb,p_assignee text,p_day date)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor text; who jsonb; pr jsonb; existing jsonb; n numeric; cap numeric; pub numeric; draft numeric; stamp bigint; day_now date:=(now() at time zone 'Europe/Brussels')::date; machine text;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) then raise exception 'Alleen management of werfleider';end if;
 if p_id is null or length(p_id)>200 or jsonb_typeof(p_order) is distinct from 'object' or p_order->>'ilOrderVersion' is distinct from '1' or p_order->>'door' is distinct from auth.uid()::text or p_order->>'gedaan' is distinct from 'false' or jsonb_typeof(p_order->'ilOrderRev') is distinct from 'number' then raise exception 'Ongeldige nieuwe opdracht';end if;
 if exists(select 1 from jsonb_object_keys(p_order) k where k not in ('pid','kind','taak','actie','uren','adres','lat','lng','nota','spoed','qsDesiredDate','zagen','zaagType','voeg','materiaal','gemarkeerd','lengte','ilDrillType','ilMaterials','ilPurpose','ilPlannedCount','ilDiameter','ilDepth','ilSignalMaterials','ilPlaceId','ilRemoveId','ilSignalFor','sigNodig','ilEquipment','ilPickup','ilMachineId','qsMachine','ilPhotos','foto','plan','planNaam','ilOrderVersion','ilOrderRev','qsPrepared','door','doorNaam','tijd','aangevraagd','gedaan')) then raise exception 'Ongeldige opdrachtvelden';end if;
 machine:=nullif(p_order->>'ilMachineId','');
 -- Serialize against machine rental mutations before project locks.
 if machine is not null then perform pg_advisory_xact_lock(321032,987);end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into existing from public.items where id=p_id;
 if found then
  if existing->>'door'=auth.uid()::text and existing->>'ilDirectAt' is not null and existing->>'ilDirectAssignee'=p_assignee and existing->>'ilDirectDay'=p_day::text and existing->>'ilOrderRev'=p_order->>'ilOrderRev' then return p_id;end if;
  raise exception 'Opdracht-ID bestaat al. Controleer het project';
 end if;
 if p_day is null or p_day<day_now then raise exception 'Kies vandaag of een toekomstige datum';end if;
 select data into pr from public.projects where id=p_order->>'pid' for share;
 if pr is null or pr->>'status' is distinct from 'open' or coalesce(pr->>'verwijderd','false')='true' or pr->>'verwijderdOp' is not null then raise exception 'Project niet open';end if;
 select data into who from public.members where id=p_assignee for share;
 if who is null or who->>'status' is distinct from 'approved' or not coalesce(who->>'role' in ('uitvoerder','zelfstandige'),false) then raise exception 'Uitvoerder niet beschikbaar';end if;
 perform public.il_order_validate(p_order);
 n:=(p_order->>'uren')::numeric;if n<>trunc(n) or n<1 or n>8 then raise exception 'Kies 1 tot 8 uur';end if;
 select coalesce(min(case when coalesce(i.data->>'qsCapacityHours','')~'^[0-9]{1,2}([.][0-9]{1,8})?$' then least(24,(i.data->>'qsCapacityHours')::numeric) end),8) into cap
 from public.items i where i.data->>'kind'='cfg' and i.data->>'qsCapacityFor'=p_assignee and i.data->>'qsCapacityDate'=p_day::text;
 select coalesce(sum(public.il_order_hours(i.data)),0) into pub from public.items i
 where (i.data->>'pid' is null or exists(select 1 from public.projects p where p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true' and coalesce(i.data->>'gedaan','false')<>'true'
 and ((i.data->>'kind'='vak' and i.data->>'genomen'=p_assignee and i.data->>'gepland'=p_day::text) or (i.data->>'kind'='plan' and coalesce(i.data->>'voor',i.data->>'door')=p_assignee and i.data->>'datum'=p_day::text));
 with effective as (
  select i.data||coalesce(d.patch,'{}'::jsonb) as j from public.items i left join public.qs_plan_drafts d on d.item_id=i.id
  where d.action is distinct from 'delete' and i.data->>'qsDeletedAt' is null and i.data->>'ilRetired' is distinct from 'true'
  union all select d.patch from public.qs_plan_drafts d where d.action='create' and not exists(select 1 from public.items i where i.id=d.item_id)
 )
 select coalesce(sum(public.il_order_hours(j)),0) into draft from effective where (j->>'pid' is null or exists(select 1 from public.projects p where p.id=j->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and coalesce(j->>'gedaan','false')<>'true' and
 ((j->>'kind'='vak' and j->>'genomen'=p_assignee and j->>'gepland'=p_day::text) or (j->>'kind'='plan' and coalesce(j->>'voor',j->>'door')=p_assignee and j->>'datum'=p_day::text));
 if greatest(pub,draft)+n>cap then raise exception 'Onvoldoende capaciteit (gepubliceerd of concept). Kies een andere uitvoerder of dag';end if;
 if machine is not null then
  if not exists(select 1 from public.il_fleet_machines m where m.id=machine and m.state='available') then raise exception 'Machine niet beschikbaar';end if;
  if exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.status='active' and r.end_date<day_now and r.project_id<>p_order->>'pid') then raise exception 'Machine is nog op een ander project';end if;
  if not exists(select 1 from public.il_fleet_rentals r where r.machine_id=machine and r.project_id=p_order->>'pid' and r.status in ('reserved','active') and coalesce(r.actual_start,r.start_date)<=p_day and r.end_date>=p_day) then raise exception 'Machine niet bevestigd voor dit project op die dag';end if;
  if exists(select 1 from public.items i left join public.qs_plan_drafts d on d.item_id=i.id where (i.data->>'pid' is null or exists(select 1 from public.projects p where p.id=i.data->>'pid' and p.data->>'verwijderd' is distinct from 'true')) and i.data->>'ilMachineId'=machine and i.data->>'ilRetired' is distinct from 'true' and i.data->>'qsDeletedAt' is null and i.data->>'gedaan' is distinct from 'true' and ((i.data->>'gepland'=p_day::text and i.data->>'genomen' is not null) or (d.action is distinct from 'delete' and (i.data||coalesce(d.patch,'{}'::jsonb))->>'gepland'=p_day::text and (i.data||coalesce(d.patch,'{}'::jsonb))->>'genomen' is not null))) then raise exception 'Machine is al aan een opdracht toegewezen op die dag. Laat management de tijdsindeling controleren';end if;
 end if;
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 perform set_config('il.direct_order','on',true);
 insert into public.items(id,data,updated_at) values(p_id,p_order||jsonb_build_object('genomen',p_assignee,'genomenNaam',who->>'naam','genomenOp',stamp,'gepland',p_day::text,'toegewezenDoor',auth.uid()::text,'toegewezenNaam',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectAt',stamp,'ilDirectBy',auth.uid()::text,'ilDirectName',coalesce((select data->>'naam' from public.members where id=auth.uid()::text),''),'ilDirectDay',p_day::text,'ilDirectAssignee',p_assignee,'ilDirectAssigneeName',who->>'naam','qsPublishedAt',stamp,'qsPublishedBy',auth.uid()::text),now());
 perform set_config('il.direct_order','off',true);
 return p_id;
end;
$$;
create or replace function public.qs_stage_plan(p_id text,p_action text,p_patch jsonb,p_expected jsonb,p_revision text)
returns jsonb language plpgsql security definer set search_path=public as $qs_stage$
declare d public.qs_plan_drafts%rowtype; cur jsonb; rev text; merged jsonb;
begin
 if not public.is_beheer() then raise exception 'Alleen management maakt de planning'; end if;
 if p_id is null or length(p_id)>200 or p_action is null or p_patch is null or p_expected is null or p_action not in ('update','create','delete') or jsonb_typeof(p_patch)<>'object' or jsonb_typeof(p_expected)<>'object' then raise exception 'Ongeldige conceptwijziging'; end if;
 lock table public.qs_plan_drafts in share row exclusive mode;
 select * into d from public.qs_plan_drafts where item_id=p_id;
 if d.revision is distinct from p_revision then raise exception 'Concept intussen gewijzigd'; end if;
 select data into cur from public.items where id=p_id for update;
 if p_action='create' then
   if cur is not null or (d.revision is not null and d.action<>'create') or p_patch->>'kind' is distinct from 'plan' or nullif(btrim(p_patch->>'titel'),'') is null then raise exception 'Ongeldige agendaopdracht'; end if;
   if exists(select 1 from jsonb_object_keys(p_patch) k where k not in ('kind','titel','datum','uur','pid','nota','gedaan','tijd','door','voor','voorNaam','volg','doorNaam')) then raise exception 'Ongeldige agendavelden'; end if;
   if p_patch->>'door' is distinct from auth.uid()::text and d.revision is null then raise exception 'Ongeldige auteur'; end if;
   merged:=p_patch;
 else
   if cur is null or cur->>'kind' not in ('vak','plan') or coalesce(cur->>'gedaan','false')='true' or cur->>'qsDeletedAt' is not null or cur->>'ilRetired'='true' or (cur->>'startOp' is not null and cur->>'eindOp' is null) then raise exception 'Opdracht niet beschikbaar of in uitvoering'; end if;
   if not public.qs_plan_matches(cur,p_expected) then raise exception 'Opdracht intussen gewijzigd'; end if;
   if d.revision is not null and not public.qs_plan_matches(cur,d.expected) then raise exception 'Verwerp verouderde conceptwijziging eerst'; end if;
   if p_action='delete' and cur->>'kind'<>'plan' then raise exception 'Alleen agendaopdracht kan hier verwijderd worden'; end if;
   if exists(select 1 from jsonb_object_keys(p_patch) k where k not in ('genomen','genomenNaam','genomenOp','gepland','toegewezenDoor','toegewezenNaam','volg','ingeschreven','inschrGezien','datum','voor','voorNaam','uur','qsHold','qsHoldReason','qsReplanRequested','terugGezien')) then raise exception 'Ongeldige planningsvelden'; end if;
   if p_patch ?| array['qsHold','qsHoldReason','qsReplanRequested','terugGezien'] then
      if cur->>'qsReplanRequested' is distinct from 'true' or p_patch->>'qsHold' is not null or p_patch->>'qsHoldReason' is not null or p_patch->>'qsReplanRequested' is distinct from 'false' or p_patch->>'terugGezien' is distinct from 'true' then raise exception 'Ongeldige herplanning'; end if;
   end if;
   merged:=case when p_action='delete' then '{}'::jsonb else coalesce(d.patch,'{}'::jsonb)||p_patch end;
 end if;
 if coalesce(merged->>'pid',cur->>'pid') is not null and not exists(select 1 from public.projects p where p.id=coalesce(merged->>'pid',cur->>'pid') and p.data->>'verwijderd' is distinct from 'true') then raise exception 'Project is verwijderd';end if;
 rev:=md5(clock_timestamp()::text||random()::text||p_id);
 insert into public.qs_plan_drafts(item_id,action,patch,expected,revision) values(p_id,p_action,merged,p_expected,rev)
 on conflict(item_id) do update set action=excluded.action,patch=excluded.patch,expected=excluded.expected,revision=excluded.revision,updated_at=now() returning * into d;
 return to_jsonb(d);
end;
$qs_stage$;
create or replace function public.il_project_lifecycle(p_id text,p_action text)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $il_lifecycle$
declare actor text; p jsonb; stamp bigint;
begin
 actor:=public.il_fleet_role();
 if not coalesce(actor in ('beheerder','werfleider'),false) or p_id is null or not coalesce(p_action in ('trash','restore','purge'),false) then raise exception 'Geen rechten of ongeldige actie';end if;
 if p_action='purge' and actor<>'beheerder' then raise exception 'Alleen management kan definitief verwijderen';end if;
 perform pg_advisory_xact_lock(321032,987);
 lock table public.qs_plan_drafts in share row exclusive mode;
 lock table public.items in share row exclusive mode;
 select data into p from public.projects where id=p_id for update;
 if not found then if p_action='purge' then return true;end if;raise exception 'Project niet gevonden';end if;
 if p_action='restore' then
  if p->>'verwijderd' is distinct from 'true' then return true;end if;
  update public.projects set data=data||jsonb_build_object('verwijderd',false,'verwijderdOp',null,'verwijderdDoor',null),updated_at=now() where id=p_id;
  return true;
 end if;
 if p_action='purge' then
  if p->>'verwijderd' is distinct from 'true' then raise exception 'Plaats het project eerst in de prullenbak';end if;
  if exists(select 1 from public.items where data->>'pid'=p_id) or exists(select 1 from public.il_fleet_rentals where project_id=p_id) or p->>'qsDocsUsed'='true' or p->>'ilFleetUsed'='true' or exists(select 1 from storage.objects where bucket_id='qs-project-docs' and (storage.foldername(name))[1]=p_id) or exists(select 1 from public.qs_plan_drafts where patch->>'pid'=p_id) then raise exception 'Project bevat historiek; bewaar het in de prullenbak';end if;
  delete from public.projects where id=p_id;
  return true;
 end if;
 if p->>'verwijderd'='true' then return true;end if;
 if exists(select 1 from public.items where data->>'pid'=p_id and data->>'startOp' is not null and data->>'eindOp' is null and data->>'gedaan' is distinct from 'true' and data->>'qsDeletedAt' is null and data->>'ilRetired' is distinct from 'true') then raise exception 'Pauzeer eerst lopende werktimers';end if;
 if exists(select 1 from public.il_fleet_rentals where project_id=p_id and status in ('requested','reserved','active')) then raise exception 'Handel openstaande machineverhuur eerst af';end if;
 if actor<>'beheerder' and exists(select 1 from public.qs_plan_drafts d where d.patch->>'pid'=p_id or exists(select 1 from public.items i where i.id=d.item_id and i.data->>'pid'=p_id)) then raise exception 'Laat management eerst de conceptplanning controleren';end if;
 delete from public.qs_plan_drafts d where d.patch->>'pid'=p_id or exists(select 1 from public.items i where i.id=d.item_id and i.data->>'pid'=p_id);
 stamp:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 update public.projects set data=data||jsonb_build_object('verwijderd',true,'verwijderdOp',stamp,'verwijderdDoor',auth.uid()::text),updated_at=now() where id=p_id;
 return true;
end;
$il_lifecycle$;
revoke all on function public.il_project_lifecycle(text,text) from public,anon,authenticated;
grant execute on function public.il_project_lifecycle(text,text) to authenticated;
commit;
select 'Projectbeheer beschikbaar' as onderdeel,to_regprocedure('public.il_project_lifecycle(text,text)') is not null as ok;
