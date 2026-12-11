# QS-002 — projecten correct afsluiten en heropenen

- Beide afsluitknoppen en de suggestie na de laatste afgeronde opdracht gebruiken dezelfde afsluitcontrole. Geen opdracht wordt automatisch uitgevoerd door een projectafsluiting.
- Lokale controle plus gepagineerde actuele databasecontrole op open opdrachten. Bij lees- of schrijffout geen afsluiting bevestigen. WhatsApp pas aanbieden na bevestigde projectopslag.
- Projectvoortgang op de detailpagina: uitgevoerde en open opdrachten. Foto's en betonvakken zonder opdracht tellen niet mee.
- Heropenen van een project wijzigt geen opdrachten of tijden. Afronden van een individuele opdracht wacht op bevestigde opslag.
- Bestaande afgesloten projecten met open werk worden gesignaleerd, niet automatisch gemigreerd.

Test: inline JavaScript syntax en 8 gesimuleerde scenario's uitgevoerd; herhaalbaar met node --test tests/project-lifecycle.test.cjs. Geen echte Supabase- of browsertest uitgevoerd. De servercontrole gebruikt de bestaande RLS en is nog niet atomair met de statuswijziging; gelijktijdige nieuwe opdrachten blijven een afzonderlijk server-side verbeterpunt. Heropenen van individuele opdrachten en hun tijdhistorie blijft QS-009. AT-11 blijft open tot praktijktest. Geen SQL-migratie nodig voor deze frontendwijziging.
