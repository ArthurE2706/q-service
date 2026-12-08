# Q Service – werfopvolging

Website voor Q Service: de betonploeg vraagt een voegvulling aan met een foto (locatie automatisch), de uitvoerder
ziet de opdrachten met Google Maps-link, combineert ze tot een route vanuit het depot in Ternat en maakt rapporten.

- **Website:** één statische pagina (`index.html`), gehost op Vercel.
- **Database, inloggen en live updates:** Supabase (e-mail + wachtwoord, beveiliging via Row Level Security).
- Geen build-stap nodig.

## Opzetten (±20 minuten)

### 1. Supabase
1. Maak een project op supabase.com (kies een Europese regio, bv. Frankfurt).
2. Ga naar **SQL Editor > New query**, plak de inhoud van `supabase/schema.sql` en klik **Run**.
3. Ga naar **Authentication > URL Configuration**: zet *Site URL* op je domein (`https://qservice.arthureveraert.com`) en voeg die ook toe bij *Redirect URLs*.
4. Ga naar **Project Settings > API** en kopieer de *Project URL* en de *anon public* sleutel.
   Zet ze in `js/config.js`. Gebruik **nooit** de `service_role` sleutel in de website.
5. Optioneel: zet bij **Authentication > Providers > Email** "Confirm email" aan (aanbevolen) en stel bij **Authentication > Emails** een eigen afzender in.

### 2. Eerste uitvoerder (Quinten)
1. Open de website en kies **Account aanvragen**. Registreer met Quintens e-mailadres en bevestig de e-mail.
2. Log één keer in (hij ziet "Aanvraag verstuurd").
3. Voer in Supabase **SQL Editor** uit (vervang het e-mailadres):
   ```sql
   update public.members
      set data = data || '{"status":"approved","role":"beheerder"}'
    where id = (select id::text from auth.users where email = 'quinten@jouwdomein.be');
   ```
4. Vanaf nu keurt Quinten alle nieuwe aanvragen goed in het tabblad **Beheer** (als *Betonploeg* of *Uitvoerder*).

### 3. GitHub en Vercel
1. Zet deze map in een GitHub-repository (bv. `q-service`).
2. Op vercel.com: **Add New > Project**, kies de repository. *Framework Preset*: **Other**; laat build command en output directory leeg. **Deploy**.
3. **Settings > Domains**: voeg `qservice.arthureveraert.com` toe. Vercel toont dan een DNS-record (meestal een `CNAME` met naam `qservice`). Zet dat bij de plek waar `arthureveraert.com` beheerd wordt. De exacte waarde staat in Vercel.
4. Elke wijziging die je naar `main` pusht, komt automatisch online.

## Rollen
| Rol | Ziet | Kan |
|---|---|---|
| Betonploeg (`medewerker`) | alleen eigen aanvragen | foto + locatie nemen, voegvulling aanvragen |
| Uitvoerder (`beheerder`) | alles | opdrachten, routes, projecten, dashboard, rapporten, gebruikers beheren |

De regels worden afgedwongen in de database (zie `supabase/schema.sql`), niet alleen in de app.

## Bestanden
- `index.html`: de app
- `js/qsdb.js`: koppeling met Supabase-tabellen en live updates
- `js/config.js`: URL en publieke sleutel van je Supabase-project
- `supabase/schema.sql`: tabellen, beveiligingsregels en live updates
- `vercel.json`, `manifest.webmanifest`, `icon.svg`: hosting en installeerbaar op het startscherm

## Bekende beperkingen / volgende stappen
- Foto's staan (verkleind tot 900 px) in de database. Voor veel volume: verhuizen naar Supabase Storage.
- Rijtijden zijn geschat (hemelsbreed +30%). Echte rijtijden vragen een routedienst (bv. OpenRouteService of Google Routes).
- De kaart is schematisch (zonder straten). Een echte kaart kan met Leaflet + OpenStreetMap.
- Meldingen (e-mail/WhatsApp bij een nieuwe aanvraag) vragen een Supabase Edge Function.
