# Q Service 2.6 — Overige werkzaamheden

- Negen types: materiaal ophalen/leveren, materieel verplaatsen, herstellingswerken, opbraakwerken, reinigingswerken, opruimwerken, voorbereidende en overige werkzaamheden. Geen slijp- of freeswerk.
- Meerdere werkzones met verplichte omschrijving, locatie, optioneel materieel, foto's en uitvoeringsplan (PDF/JPG/PNG tot 10 MB). Transport vereist afzonderlijke gegeocodeerde ophaal- en afleverlocaties; de afleverlocatie is de hoofdlocatie voor planning en signalisatie.
- Werfleider bepaalt volgorde met pijlen. Uitvoerder kan alleen de eerstvolgende onafgewerkte werkzone bedienen. Begonnen zones en voorafgaande volgorde blijven behouden. Heropenen van eerdere zone met latere uitvoeringshistorie geblokkeerd; voeg dan een nieuwe zone toe.
- Eén totale geschatte duur, timer per zone, herplanning, dossier, archiveren en gekoppelde signalisatie via gedeelde engine. Geen fictieve meters. Legacy overige opdrachten blijven beschikbaar.
- Uitvoeringsplannen mee in ZIP-backup; bestanden via bestaande opslag (zoals signalisatieplannen). Mogelijke ongebruikte uploads bij annulering. Geen SQL-migratie. Volgordecontrole in de app, guarded updates tegen gelijktijdige wijzigingen; geen nieuwe server-RLS-regel. Oude clients vernieuwen.
- 270 gesimuleerde testcontroles (47 nieuw), JavaScript-syntax OK. Geen fysieke toestel-, GPS-, productie-DB- of uploadtest uitgevoerd.
