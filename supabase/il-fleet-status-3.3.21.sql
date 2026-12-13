-- InfraLink 3.3.21: status-only update, including imported machines with incomplete metadata.
begin;
create or replace function public.il_fleet_set_machine_state(p_id text,p_revision integer,p_state text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare m public.il_fleet_machines%rowtype;
begin
 if public.il_fleet_role() is distinct from 'beheerder' then raise exception 'Alleen management beheert machines';end if;
 if p_state is null or p_state not in ('available','out','maintenance') then raise exception 'Ongeldige status';end if;
 perform pg_advisory_xact_lock(321032,987);
 select * into m from public.il_fleet_machines where id=p_id for update;
 if not found or m.state='archived' then raise exception 'Machine niet gevonden of gearchiveerd';end if;
 if m.revision is distinct from p_revision then raise exception 'Machine intussen gewijzigd; vernieuw';end if;
 if m.state=p_state then return jsonb_build_object('id',m.id,'revision',m.revision);end if;
 if p_state<>'available' and exists(select 1 from public.il_fleet_rentals q where q.machine_id=m.id and q.status in ('requested','reserved','active')) then
  raise exception 'Handel openstaande verhuur eerst af';
 end if;
 update public.il_fleet_machines set state=p_state,revision=revision+1 where id=p_id returning * into m;
 insert into public.il_fleet_events(entity_id,entity_kind,action,actor,snapshot) values(m.id,'machine','machine_state',auth.uid(),to_jsonb(m));
 return jsonb_build_object('id',m.id,'revision',m.revision);
end;
$$;
revoke all on function public.il_fleet_set_machine_state(text,integer,text) from public,anon,authenticated;
grant execute on function public.il_fleet_set_machine_state(text,integer,text) to authenticated;
commit;
