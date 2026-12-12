-- 3.3.14: preserve member access across personal-account logouts.
-- Keep legacy access codes temporarily, only for anonymous accounts.
-- No data migration, deletion, or change of current administrator.
begin;
do $migration$
declare definition text; anchor text:='if auth.uid() is null then return ''ongeldig''; end if;';
begin
 if to_regprocedure('public.redeem_code(text,text)') is null then raise exception 'Bestaande toegangscodes ontbreken';end if;
 definition:=pg_get_functiondef('public.redeem_code(text,text)'::regprocedure);
 if position('il_personal_code_guard' in definition)=0 then
  if position(anchor in definition)=0 then raise exception 'Onverwachte redeem_code definitie; geen wijzigingen';end if;
  execute replace(definition,anchor,anchor||E'\n  -- il_personal_code_guard\n  if not exists(select 1 from auth.users u where u.id=auth.uid() and u.is_anonymous is true) then return ''ongeldig''; end if;');
 end if;
end;
$migration$;
create or replace function public.sign_off() returns void
language sql security definer set search_path=public,pg_temp as $signoff$
 update public.members set data=data||'{"status":"uitgelogd"}'::jsonb,updated_at=now()
 where id=auth.uid()::text and exists(select 1 from auth.users u where u.id=auth.uid() and u.is_anonymous is true);
$signoff$;
revoke all on function public.sign_off() from public,anon;
grant execute on function public.sign_off() to authenticated;
commit;
