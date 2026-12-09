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
