-- Q SERVICE: ALLES VAN VANDAAG IN 1 KEER (idempotent, veilig om opnieuw uit te voeren).
-- Vereist dat schema.sql en codes.sql al eerder uitgevoerd zijn. Plak dit hele bestand in de Supabase SQL Editor en klik Run.

-- ======================= werfleider.sql =======================
-- Q Service – rol "Werfleider" (idempotent). Voer uit NA schema.sql en codes.sql.
-- Werfleider en betonploeg: zien en bewerken alle projecten en foto's en kunnen aanvragen doen (voegvulling/signalisatie).
-- Enkel de uitvoerder beheert leden en codes en ziet in de app de opdrachten, route en instellingen.

alter table public.access_codes drop constraint if exists access_codes_role_check;
alter table public.access_codes add constraint access_codes_role_check check (role in ('beheerder','werfleider','uitvoerder','medewerker'));

-- is_staff = elk goedgekeurd lid (alle rollen). is_leiding = uitvoerder of werfleider (zien het logboek).
create or replace function public.is_staff() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where id = auth.uid()::text and data->>'status' = 'approved') $$;
grant execute on function public.is_staff() to authenticated;
create or replace function public.is_leiding() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved' and data->>'role' in ('beheerder','werfleider')) $$;
grant execute on function public.is_leiding() to authenticated;

drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated using (public.is_staff());

drop policy if exists items_select on public.items;
create policy items_select on public.items for select to authenticated
  using (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text));
drop policy if exists items_update on public.items;
create policy items_update on public.items for update to authenticated
  using (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text))
  with check (public.is_staff() or (public.is_member() and data->>'door' = auth.uid()::text
              and coalesce((data->>'gedaan')::boolean, false) = false));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.is_staff());

-- Codes beheren: nu met 3 rollen (enkel uitvoerders)
create or replace function public.set_code(r text, c text) returns text
  language plpgsql security definer set search_path = public as $$
declare nc text := btrim(coalesce(c,''));
begin
  if not public.is_beheer() then raise exception 'niet toegestaan'; end if;
  if r not in ('beheerder','werfleider','medewerker') then return 'ongeldige rol'; end if;
  if length(nc) < 4 then return 'te kort'; end if;
  if exists (select 1 from public.access_codes where code = nc and role <> r) then return 'in gebruik'; end if;
  delete from public.access_codes where role = r;
  insert into public.access_codes(code, role, label)
    values (nc, r, case r when 'beheerder' then 'Uitvoerder' when 'werfleider' then 'Werfleider' else 'Betonploeg' end);
  return 'ok';
end $$;
revoke all on function public.set_code(text, text) from public, anon;
grant execute on function public.set_code(text, text) to authenticated;

-- ======================= logboek.sql =======================
-- Q Service – logboek van aangemaakte en verwijderde projecten (idempotent).
-- Voer uit NA schema.sql, codes.sql en werfleider.sql. De database schrijft het logboek zelf (triggers):
-- de app kan er niets in toevoegen, wijzigen of wissen.

create table if not exists public.project_log (
  id        bigserial primary key,
  at        timestamptz not null default now(),
  actie     text not null,
  pid       text,
  naam      text,
  soort     text,
  door      text,
  door_naam text
);
alter table public.project_log drop constraint if exists project_log_actie_check;
alter table public.project_log add constraint project_log_actie_check
  check (actie in ('aangemaakt','verwijderd','hersteld','definitief verwijderd'));
alter table public.project_log enable row level security;
revoke all on public.project_log from anon, authenticated;
grant select on public.project_log to authenticated;
drop policy if exists log_select on public.project_log;
create policy log_select on public.project_log for select to authenticated using (public.is_leiding());

create or replace function public.log_project() returns trigger
  language plpgsql security definer set search_path = public as $$
declare d jsonb; who text := auth.uid()::text; nm text; lbl text; act text; pid text;
begin
  if tg_op = 'INSERT' then d := new.data; act := 'aangemaakt'; pid := new.id;
  elsif tg_op = 'DELETE' then d := old.data; act := 'definitief verwijderd'; pid := old.id;
  else d := new.data; pid := new.id;
    act := case when coalesce(new.data->>'verwijderd','false') = 'true' then 'verwijderd' else 'hersteld' end;
  end if;
  select data->>'naam' into nm from public.members where id = who;
  lbl := case when d->>'soort' = 'overig' and coalesce(d->>'label','') <> '' then d->>'label' else d->>'soort' end;
  insert into public.project_log(actie, pid, naam, soort, door, door_naam) values (act, pid, d->>'naam', lbl, who, nm);
  return null;
end $$;

drop trigger if exists log_project_ins on public.projects;
create trigger log_project_ins after insert on public.projects for each row execute function public.log_project();
drop trigger if exists log_project_del on public.projects;
create trigger log_project_del after delete on public.projects for each row execute function public.log_project();
drop trigger if exists log_project_upd on public.projects;
create trigger log_project_upd after update on public.projects for each row
  when (coalesce(old.data->>'verwijderd','false') is distinct from coalesce(new.data->>'verwijderd','false'))
  execute function public.log_project();

-- Bestaande projecten eenmalig opnemen (met hun aanmaakdatum)
insert into public.project_log(at, actie, pid, naam, soort, door, door_naam)
select to_timestamp(coalesce((p.data->>'datum')::bigint, extract(epoch from now())*1000)/1000.0), 'aangemaakt', p.id, p.data->>'naam',
       case when p.data->>'soort' = 'overig' and coalesce(p.data->>'label','') <> '' then p.data->>'label' else p.data->>'soort' end,
       p.data->>'door', (select m.data->>'naam' from public.members m where m.id = p.data->>'door')
from public.projects p
where not exists (select 1 from public.project_log);

-- ======================= opslag.sql =======================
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

-- ======================= whatsapp.sql =======================
-- Q Service – WhatsApp-bericht bij een nieuwe aanvraag (voegvulling of signalisatie). Idempotent.
-- Voer uit NA schema.sql, codes.sql en werfleider.sql.
--
-- Werking: zodra de betonploeg of werfleider een werk aanvraagt, stuurt de database zelf een WhatsApp-bericht
-- naar de nummers in de tabel notify_whatsapp. Aanvragen die de uitvoerder zelf aanmaakt geven geen bericht.
-- Verzenden gebeurt via de gratis dienst CallMeBot (https://www.callmebot.com): elke ontvanger activeert dit
-- eenmalig voor zijn eigen nummer en krijgt een persoonlijke apikey. Het bericht (straat, soort werk, naam van de
-- aanvrager) loopt dus via CallMeBot. Het is geen officiële WhatsApp Business-koppeling.

create extension if not exists pg_net;

create table if not exists public.notify_whatsapp (
  id     bigserial primary key,
  naam   text,
  phone  text not null,           -- internationaal, zonder + of 00, bv. 32470123456
  apikey text not null,           -- van CallMeBot
  actief boolean not null default true
);
alter table public.notify_whatsapp enable row level security;
revoke all on public.notify_whatsapp from anon, authenticated;   -- de app kan dit nooit lezen of wijzigen

create or replace function public.notify_aanvraag() returns trigger
  language plpgsql security definer set search_path = public as $$
declare d jsonb := new.data; wrole text; wname text; pnaam text; msg text; r record;
begin
  if coalesce(d->>'kind','') <> 'vak' or coalesce(d->>'taak','') = '' then return null; end if;
  select data->>'role', data->>'naam' into wrole, wname from public.members where id = d->>'door';
  if wrole = 'beheerder' then return null; end if;
  select data->>'naam' into pnaam from public.projects where id = d->>'pid';
  msg := case when coalesce(d->>'spoed','false') = 'true' then 'SPOED: ' else '' end
      || 'Nieuwe aanvraag ' || lower(d->>'taak')
      || coalesce(' - ' || nullif(d->>'adres',''), coalesce(' - ' || pnaam, ''))
      || coalesce(' (' || nullif(d->>'lengte','') || ' m)', '')
      || coalesce(' door ' || nullif(wname,''), '')
      || coalesce('. Opmerking: ' || nullif(d->>'nota',''), '')
      || '. Open: https://qservice.arthureveraert.com';
  for r in select phone, apikey from public.notify_whatsapp where actief loop
    perform net.http_get(url := 'https://api.callmebot.com/whatsapp.php',
      params := jsonb_build_object('phone', r.phone, 'text', msg, 'apikey', r.apikey));
  end loop;
  return null;
exception when others then
  return null;   -- een mislukt bericht mag het opslaan van een aanvraag nooit blokkeren
end $$;
revoke all on function public.notify_aanvraag() from public, anon, authenticated;

drop trigger if exists notify_aanvraag_ins on public.items;
create trigger notify_aanvraag_ins after insert on public.items for each row execute function public.notify_aanvraag();
drop trigger if exists notify_aanvraag_upd on public.items;
create trigger notify_aanvraag_upd after update on public.items for each row
  when (coalesce(old.data->>'taak','') = '' and coalesce(new.data->>'taak','') <> '')
  execute function public.notify_aanvraag();

-- Testbericht naar alle actieve nummers (uitvoeren in de SQL Editor): select public.test_whatsapp();
create or replace function public.test_whatsapp() returns integer
  language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
begin
  for r in select phone, apikey from public.notify_whatsapp where actief loop
    perform net.http_get(url := 'https://api.callmebot.com/whatsapp.php',
      params := jsonb_build_object('phone', r.phone, 'text', 'Q Service: testbericht. De meldingen werken.', 'apikey', r.apikey));
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.test_whatsapp() from public, anon, authenticated;

-- Nummers toevoegen (pas aan en voer uit, ook later nog, per persoon):
-- insert into public.notify_whatsapp (naam, phone, apikey) values ('Quinten', '32470000000', 'APIKEY-VAN-QUINTEN');
-- insert into public.notify_whatsapp (naam, phone, apikey) values ('Arthur',  '32470000001', 'APIKEY-VAN-ARTHUR');
-- Uitschakelen voor iemand: update public.notify_whatsapp set actief = false where naam = 'Arthur';

-- ======================= rollen.sql =======================
-- Q Service – 3 rollen met elk een eigen inlogcode (idempotent). Voer uit ALS LAATSTE, na schema.sql, codes.sql,
-- werfleider.sql, logboek.sql, opslag.sql en whatsapp.sql. Voer het opnieuw uit als je een van die scripts herhaalt.
--
--  beheerder  : alles, plus inlogcodes, rollen en instellingen
--  werfleider : alles zien, projecten en aanvragen aanmaken, bewerken en verwijderen (geen codes/instellingen)
--  uitvoerder : opdrachten en route zien, afvinken en foto's toevoegen (signalisatie / afgewerkt werk);
--               geen projecten of aanvragen aanmaken en niets verwijderen
-- De oude rol "medewerker" (betonploeg) wordt werfleider.

alter table public.access_codes drop constraint if exists access_codes_role_check;
alter table public.access_codes add constraint access_codes_role_check check (role in ('beheerder','werfleider','uitvoerder','medewerker'));

-- oude betonploeg-code en -leden omzetten naar werfleider
delete from public.access_codes where role = 'medewerker' and exists (select 1 from public.access_codes w where w.role = 'werfleider');
update public.access_codes set role = 'werfleider', label = 'Werfleider' where role = 'medewerker';
update public.members set data = data || '{"role":"werfleider"}' where data->>'role' = 'medewerker';

-- leiding = beheerder of werfleider
create or replace function public.is_leiding() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members
                 where id = auth.uid()::text and data->>'status' = 'approved' and data->>'role' in ('beheerder','werfleider','medewerker')) $$;
grant execute on function public.is_leiding() to authenticated;

-- PROJECTEN: iedereen leest; enkel leiding maakt, wijzigt en verwijdert
drop policy if exists projects_insert on public.projects;
create policy projects_insert on public.projects for insert to authenticated with check (public.is_leiding());
drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
  using (public.is_leiding()) with check (public.is_leiding());
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated using (public.is_leiding());

-- OPDRACHTEN/FOTO'S: iedereen leest en vinkt af; leiding maakt alles; een uitvoerder voegt enkel foto's (kind 'sig') en boorkernen van een boorsessie (kind 'core' met 'bron') toe
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (data->>'door' = auth.uid()::text and (public.is_leiding() or (public.is_staff() and (data->>'kind' = 'sig' or (data->>'kind' = 'core' and coalesce(data->>'bron','') <> '')))));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.is_leiding());

drop policy if exists fotos_delete on storage.objects;
create policy fotos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and public.is_leiding());

-- Inlogcodes beheren (enkel beheerders): 3 rollen
create or replace function public.set_code(r text, c text) returns text
  language plpgsql security definer set search_path = public as $$
declare nc text := btrim(coalesce(c,''));
begin
  if not public.is_beheer() then raise exception 'niet toegestaan'; end if;
  if r not in ('beheerder','werfleider','uitvoerder') then return 'ongeldige rol'; end if;
  if length(nc) < 4 then return 'te kort'; end if;
  if exists (select 1 from public.access_codes where code = nc and role <> r) then return 'in gebruik'; end if;
  delete from public.access_codes where role = r or (r = 'werfleider' and role = 'medewerker');
  insert into public.access_codes(code, role, label)
    values (nc, r, case r when 'beheerder' then 'Beheerder' when 'werfleider' then 'Werfleider' else 'Uitvoerder' end);
  return 'ok';
end $$;
revoke all on function public.set_code(text, text) from public, anon;
grant execute on function public.set_code(text, text) to authenticated;


-- ======================= namen.sql =======================
-- Q Service – namen van gebruikers zichtbaar voor alle leden (idempotent).
-- Gewone leden zien in de tabel members enkel zichzelf. Deze functie geeft elk goedgekeurd lid
-- enkel de id en de naam van de andere leden (geen rol, geen codes), zodat de app overal
-- "door Jan" kan tonen in plaats van "Onbekende gebruiker".
create or replace function public.member_names() returns table(id text, naam text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'naam' from public.members m
  where public.is_member() and coalesce(m.data->>'naam','') <> '' $$;
revoke all on function public.member_names() from public, anon;
grant execute on function public.member_names() to authenticated;

-- Bij uitloggen wordt de aanmelding op "uitgelogd" gezet: ze verdwijnt uit de lijst bij Beheer
-- (geen dubbele blokken als iemand met een andere rol opnieuw inlogt), maar de naam blijft gekend
-- bij oudere opdrachten.
create or replace function public.sign_off() returns void
  language sql security definer set search_path = public as $$
  update public.members set data = data || '{"status":"uitgelogd"}'::jsonb, updated_at = now()
  where id = auth.uid()::text $$;
revoke all on function public.sign_off() from public, anon;
grant execute on function public.sign_off() to authenticated;

-- ===================== telefoon.sql =====================

-- Eigen telefoonnummer opslaan (iedereen die ingelogd is, enkel voor zichzelf).
create or replace function public.set_my_tel(t text) returns void
  language sql security definer set search_path = public as $$
  update public.members set data = data || jsonb_build_object('tel', left(regexp_replace(coalesce(t,''), '\D', '', 'g'), 20)), updated_at = now()
  where id = auth.uid()::text $$;
revoke all on function public.set_my_tel(text) from public, anon;
grant execute on function public.set_my_tel(text) to authenticated;

-- Telefoonnummers van collega's (voor de WhatsApp naar de aanmaker als een project klaar is).
create or replace function public.member_tels() returns table(id text, tel text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'tel' from public.members m
  where public.is_member() and coalesce(m.data->>'tel','') <> '' $$;
revoke all on function public.member_tels() from public, anon;
grant execute on function public.member_tels() to authenticated;

-- Plannen: naast foto's ook PDF toestaan, max 10 MB.
update storage.buckets set file_size_limit = 10485760,
  allowed_mime_types = array['image/jpeg','image/png','image/webp','application/pdf']
where id = 'fotos';

-- ===================== planning.sql =====================

-- Heeft de ingelogde gebruiker planning? (ook als hij op een ander toestel met dezelfde naam is aangemeld)
create or replace function public.has_planning() returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.members me join public.members m
      on lower(btrim(coalesce(m.data->>'naam',''))) = lower(btrim(coalesce(me.data->>'naam','')))
      and coalesce(me.data->>'naam','') <> ''
    where me.id = auth.uid()::text and coalesce((m.data->>'planning')::boolean, false)
  ) or exists (select 1 from public.members where id = auth.uid()::text and coalesce((data->>'planning')::boolean, false)) $$;
revoke all on function public.has_planning() from public, anon;
grant execute on function public.has_planning() to authenticated;

-- Iedereen die ingelogd is mag eigen planningsitems toevoegen en verwijderen.
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (data->>'door' = auth.uid()::text and (public.is_leiding() or (public.is_staff() and (
    data->>'kind' in ('sig','plan') or (data->>'kind' = 'core' and coalesce(data->>'bron','') <> '')))));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated
  using (public.is_leiding() or (public.is_staff() and data->>'kind' = 'plan' and data->>'door' = auth.uid()::text));

-- ===================== planning2.sql =====================
create or replace function public.member_roster() returns table(id text, naam text, role text)
  language sql stable security definer set search_path = public as $$
  select m.id, m.data->>'naam', m.data->>'role' from public.members m
  where public.is_leiding() and coalesce(m.data->>'status','') in ('approved','uitgelogd') and coalesce(m.data->>'naam','') <> '' $$;
revoke all on function public.member_roster() from public, anon;
grant execute on function public.member_roster() to authenticated;
