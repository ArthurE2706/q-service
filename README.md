# InfraLink – werfopvolging

Versie 3.3.1: [compact opdrachtformulier en signalisatie](docs/release-3.3.1.md).

Versie 3.3: [Opdrachtbeheer & Planning Pro](docs/release-3.3.md). **Upgrade bestaande installatie:** [één SQL-migratie](supabase/infralink-3.3.sql) na volledige database- en Storage-back-up. Zie ook [Machinepark](docs/release-3.2.md), [actiecentrum](docs/release-3.1.md) en [interface](docs/release-3.0.md).

Website voor InfraLink: de betonploeg vraagt een voegvulling aan met een foto (locatie automatisch), de uitvoerder
ziet de opdrachten met Google Maps-link, combineert ze tot een route vanuit het depot in Ophasselt en maakt rapporten.

- **Website:** één statische pagina (`index.html`), gehost op Vercel.
- **Database, inloggen en live updates:** Supabase (inloggen met toegangscode, beveiliging via Row Level Security).
- Geen build-stap nodig.

## Opzetten (±20 minuten)

### 1. Supabase
1. Maak een project op supabase.com (Europese regio, bv. Frankfurt).
2. **SQL Editor > New query**: plak `supabase/schema.sql` en klik **Run**.
3. **SQL Editor > New query**: plak `supabase/codes.sql` en klik **Run** (inloggen met toegangscode).
4. **Authentication > Sign In / Providers**: zet **Allow anonymous sign-ins** AAN. (Iedereen krijgt zo een anoniem account; de code bepaalt of ze binnen mogen en met welke rol.)
5. **Authentication > URL Configuration**: *Site URL* = `https://qservice.arthureveraert.com`, en voeg die toe bij *Redirect URLs*.
6. **Project Settings > API**: kopieer de *Project URL* en de *publishable* (anon) sleutel naar `js/config.js`. Gebruik **nooit** de `secret`/`service_role` sleutel in de website.

### 2. Toegangscodes instellen
Codes staan in de database, niet in de website of in GitHub. Zet ze in Supabase (SQL Editor) met:
```sql
insert into public.access_codes (code, role, label) values
  ('KIES-EEN-CODE-VOOR-DE-UITVOERDER', 'beheerder',  'uitvoerder'),
  ('KIES-EEN-CODE-VOOR-DE-BETONPLOEG', 'medewerker', 'betonploeg')
on conflict (code) do update set role = excluded.role;
```
Een code wijzigen of intrekken: `delete from public.access_codes where code = '...';` (mensen die al binnen zijn, blijven binnen tot je hun toegang intrekt in het tabblad **Beheer**).
Kies liefst codes van minstens 6 tekens. Na 10 foute pogingen in 10 minuten is inloggen 10 minuten geblokkeerd (voor iedereen).

### 3. GitHub en Vercel
1. Zet deze map in een GitHub-repository (bv. `q-service`).
2. Op vercel.com: **Add New > Project**, kies de repository. *Framework Preset*: **Other**; laat build command en output directory leeg. **Deploy**.
3. **Settings > Domains**: voeg `qservice.arthureveraert.com` toe. Vercel toont dan een DNS-record (meestal een `CNAME` met naam `qservice`). Zet dat bij de plek waar `arthureveraert.com` beheerd wordt. De exacte waarde staat in Vercel.
4. Elke wijziging die je naar `main` pusht, komt automatisch online.

## Rollen
| Rol | Ziet | Kan |
|---|---|---|
| Betonploeg (`medewerker`, via de betonploegcode) | alleen eigen aanvragen | foto + locatie nemen, voegvulling aanvragen |
| Uitvoerder (`beheerder`, via de uitvoerderscode) | alles | opdrachten, routes, projecten, dashboard, rapporten, gebruikers beheren |

De regels worden afgedwongen in de database (zie `supabase/schema.sql`), niet alleen in de app.

## Bestanden
- `index.html`: de app
- `js/qsdb.js`: koppeling met Supabase-tabellen en live updates
- `js/config.js`: URL en publieke sleutel van je Supabase-project
- `supabase/schema.sql`: tabellen, beveiligingsregels en live updates
- `supabase/codes.sql`: inloggen met toegangscode
- `vercel.json`, `manifest.webmanifest`, `icon.svg`: hosting en installeerbaar op het startscherm

## Adressen
Bij elke foto met locatie zoekt de app automatisch het adres erbij (OpenStreetMap Nominatim, gratis, max. 1 aanvraag per seconde) en bewaart het bij het betonvak. Oudere items krijgen hun adres automatisch achteraf. Bij "Locatie invullen" kan je ook een adres typen. Voor zeer veel gebruik: een eigen geocoder of betaalde dienst nemen (zie het gebruiksbeleid van Nominatim).

## Bekende beperkingen / volgende stappen
- Foto's staan (verkleind tot 900 px) in de database. Voor veel volume: verhuizen naar Supabase Storage.
- Rijtijden zijn geschat (hemelsbreed +30%). Echte rijtijden vragen een routedienst (bv. OpenRouteService of Google Routes).
- De kaart is schematisch (zonder straten). Een echte kaart kan met Leaflet + OpenStreetMap.
- Meldingen (e-mail/WhatsApp bij een nieuwe aanvraag) vragen een Supabase Edge Function.

## Vercel Hobby
Op het gratis Hobby-plan worden deployments van een privé-repository enkel gebouwd als de auteur van de commit het GitHub-account is dat aan Vercel gekoppeld is. Commit dus met dat account (of maak de repository publiek).

## Werfleider (3e rol)
Voer `supabase/werfleider.sql` uit in de SQL Editor. De werfleider ziet en bewerkt alle projecten en foto's (ook foto's uit de galerij toevoegen), maar heeft geen opdrachten, route of beheer. Stel de code in via Beheer, Toegangscodes.

## Logboek
Voer `supabase/logboek.sql` uit. De database houdt zelf bij wie wanneer een project aanmaakt of verwijdert (niet aan te passen vanuit de app). Zichtbaar onderaan het Dashboard voor uitvoerder en werfleider.

## Foto's in opslag, back-up en prullenbak
- Voer `supabase/opslag.sql` uit (maakt de bucket `fotos` met rechten) en daarna opnieuw `supabase/logboek.sql` (logt ook herstellen en definitief verwijderen).
- Nieuwe foto's gaan automatisch naar Supabase Storage. Bestaande foto's verplaats je met één knop onder Beheer, Gegevens.
- Beheer, Gegevens, "Back-up downloaden" geeft een zip met alle gegevens (`gegevens.json`) en de foto's.
- Verwijderde projecten gaan 30 dagen naar de prullenbak (Projecten, Prullenbak). Daarna worden ze automatisch gewist wanneer een uitvoerder de app opent.

## WhatsApp-melding bij een nieuwe aanvraag
Voer `supabase/whatsapp.sql` uit. Elke ontvanger activeert eenmalig CallMeBot (https://www.callmebot.com) voor zijn eigen nummer en krijgt een persoonlijke apikey. Voeg daarna per persoon een rij toe aan `notify_whatsapp` (zie onderaan het script) en test met `select public.test_whatsapp();`. De apikeys staan enkel in de database, nooit in de code of in de app.

## Rollen (één app, drie inlogcodes)
Historische installatie-instructie: voer `supabase/rollen.sql` uitsluitend uit bij de oorspronkelijke basisinstallatie, vóór de nieuwere migraties. Bij een bestaande InfraLink-installatie gebruik je de upgrade hierboven; herhaal geen oude rollen- of reset-scripts. De beheerder stelt de codes in onder Beheer, Toegangscodes.
- **Beheerder**: alles, plus inlogcodes, rollen en instellingen.
- **Werfleider**: alles zien, projecten en aanvragen aanmaken, bewerken en verwijderen.
- **Uitvoerder**: opdrachten en route zien, afvinken, foto's van signalisatie en afgewerkt werk toevoegen in projecten. Geen projecten of aanvragen aanmaken, niets verwijderen.
De oude betonploeg-code wordt werfleider.

Vorige tussenrelease: [3.2.1](docs/release-3.2.1.md).
