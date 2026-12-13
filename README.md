# InfraLink

**Projecten. Planning. Uitvoering.**

InfraLink is een digitaal werkplatform voor infrastructuur- en wegenbouwbedrijven. Het verbindt projectvoorbereiding, opdrachtfiches, personeelsplanning, uitvoering, materieelbeheer en calculatie.

## Modules

- Projecten en opdrachtfiches, inclusief documenten, foto's en werfopvolging.
- Dag-, week- en maandplanning; uurblokken, reistijd, capaciteit en slimme planningsondersteuning.
- Machinepark, aanvragen, reserveringen en materieelplanning.
- Persoonlijke inbox en actiecentrum.
- Calculatie, rapportages en historiek.
- Persoonlijke accounts met eenmalige, functiegebonden uitnodigingen.

## Gebruikersrollen

| Rol | Hoofdworkflow |
|---|---|
| Management | Dashboard, planning, actiecentrum, project- en machinebeheer, calculatie, gebruikersbeheer |
| Werfleider | Projecten voorbereiden, opdrachten aanmaken en opvolgen, materieel aanvragen |
| Uitvoerder | Mijn opdrachten, uitvoering registreren, inbox en afgewerkt werk |
| Zelfstandige | Eigen opdrachten, uitvoering, uren en prijsregistratie |

De bestaande database bepaalt de rechten. De app is geen vervanging van die beveiliging.

## Hosting en configuratie

- Statische webapp op Vercel, zonder buildstap.
- Supabase voor persoonlijke accounts, database, Storage, RLS en realtime updates.
- `js/config.js`: publieke Supabase-configuratie; gebruik nooit een service_role- of geheime sleutel in de browser.
- `publicAppUrl`: optionele officiële HTTPS-app-URL, pas instellen na verificatie van het domein en Supabase-authenticatie.
- `manifest.webmanifest`, `icon.svg` en `sw.js`: installatie en browsermeldingen.

## Bestaande installatie

Bewaar de bestaande Supabase-installatie, gebruikers-ID's, gegevens en migratiegeschiedenis. Maak een database- en Storage-back-up vóór migraties. Voer geen oude basis-, accountreset- of toegangscodescripts opnieuw uit op productie. Nieuwe gebruikers krijgen een persoonlijke uitnodiging via Beheer.

Zie de [rebranding- en domeinchecklist](docs/infralink-branding.md) voor de externe instellingen en [releasehistoriek](docs/) voor de migraties. De huidige update verandert geen databasegegevens of accountrechten.

## Ontwikkeling

`index.html` bevat de applicatieschil; modules staan in `js/` en styling in `css/infralink.css`. De SQL-migraties staan in `supabase/`. Bestaande technische namen blijven compatibel met de geïnstalleerde database.

Tests: `node --test tests/*.test.cjs`. Controleer wijzigingen ook met aparte testaccounts voor management, werfleider en uitvoerder.
