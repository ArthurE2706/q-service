# Q Service — Functionele inventarisatie en acceptatieplan

Datum: 11 december 2026. Statische analyse van main (0f5fb5de81263fa26bec1bbc6ed840e1b19191e7). De ontwikkelbranch bevat inmiddels ook een interface-update (963da48cc6f31cfb5d706a999fca49014738df89). Alle acceptatietests staan nog open.

## Scope
Eerst bestaande operationele workflows stabiliseren, daarna uitbreiden. Gebruik afzonderlijke testdata en Supabase-testomgeving; geen echte meldingen. Geen herbouw of commercialisering in deze fase.

## Inventarisatie
| Module | Bestaande werking | Acceptatiecriterium |
|---|---|---|
| Login en rollen | Toegangscode, drie rollen, planningstoegang | Rechten en intrekking correct |
| Navigatie | Mobiel/desktop, rolafhankelijke tabs | Alle toegelaten schermen bereikbaar |
| Projecten | Adres, GPS, zoeken, spoed, wijzigen, samenvoegen, prullenbak | Geen verloren of dubbele gegevens |
| Projectdetails | Activiteitstabbladen, foto's, PDF, WhatsApp | Volledige gekoppelde informatie |
| Opdracht aanmaken | Voegvullen, zagen, krimpzagen, signalisatie, boren, overige, betonvak | Correcte velden en één opdracht per bedoelde actie |
| Voegvulling | Zaagtype, signalisatie, foto, locatie, aanvraag | Gegevens consistent doorheen workflow |
| Zagen | Type, materiaal, markering | Correcte voorbereiding en status |
| Boren | Boorsessies, kernen, twee foto's en locatie | Herkenbare kernen en correcte rapportage |
| Signalisatie | Plaatsen/weghalen, plan, afhankelijkheden | Juiste opdracht en locatie vrijgegeven |
| Overige | Ophalen, afhalen, andere | Omschrijving behouden |
| Opdrachtenlijst | Filters, kaart/lijst, nabijheid | Correcte tellingen en filters |
| Planning | Weekbord, persoonlijke planning, toewijzen, inschrijven, capaciteit | Eén eigenaar, correcte datum, conflictcontrole |
| Uitvoering | Timer, foto's, notities, afronden, heropenen | Correcte tijd en status |
| Route | Selectie, nabijheid, spoed, depot, Maps | Alle stops en correcte eindtijd |
| Calculatie | Tijd, tarieven, project- en periodefilters, CSV | Historische bedragen betrouwbaar |
| Dashboard | Projectstatus, foto's, logboek | KPI's stemmen overeen met brongegevens |
| Rapporten | Project-PDF, planning-PDF, delen | Correcte en volledige selectie |
| Instellingen | Telefoon, meldingen, route, depots | Geldige en correct afgebakende instellingen |
| Beheer | Codes, rollen, back-up, fotomigratie | Correcte bevoegdheden en herstel |
| Synchronisatie | Supabase Realtime en cache | Volledige gegevens en betrouwbare bevestiging |

## Prioriteiten
P0: betrouwbaarheid en data-integriteit. P1: kernworkflow. P2: uitbreiding.
- QS-001 (P0): betrouwbare opslagbevestiging, concept behouden bij fouten, veilige retry. Eerste sprint.
- QS-002 (P0): expliciet beleid bij afsluiten van projecten met open werk.
- QS-003 (P0): gelijktijdige inschrijvingen en toewijzingen conflictvrij maken.
- QS-004 (P0): volledige dataset, paginering en realtime-reconciliatie.
- QS-005 (P1): herhaald klikken en gedeeltelijke batches veilig afhandelen.
- QS-006 (P1): signalisatieafhankelijkheden per relevante locatie/werkfase.
- QS-007 (P1): historisch tariefbeleid vastleggen.
- QS-008 (P1): projectmerge betrouwbaar en herstelbaar maken.
- QS-009 (P1): tijdhistorie bij heropenen behouden volgens bedrijfsafspraak.
- QS-010 (P1): back-up inclusief documenten en geteste herstelprocedure.
- QS-011 (P1): route-eindtijd en individuele werkduur controleren.
- QS-012 (P1): documentatie en actuele aanvraagroute op elkaar afstemmen.
- QS-013 (P2): offlinewerking, machineplanning, stabiele persoons-ID's, werkelijke hoeveelheden en goedkeuringsfase na validatie.

## Acceptatietests
Alle onderstaande tests zijn nog niet uitgevoerd.
- [ ] AT-01: drie rollen en toegang intrekken.
- [ ] AT-02: project aanmaken, adres, GPS geweigerd, handmatige locatie.
- [ ] AT-03: voegvulling met normaal/breed/niet zagen, nota en spoed.
- [ ] AT-04: vereiste signalisatie verhindert voortijdige uitvoering.
- [ ] AT-05: dubbel tikken veroorzaakt geen dubbele opdracht.
- [ ] AT-06: verbindings- of schrijffout geeft geen succesmelding; invoer behouden.
- [ ] AT-07: twee gelijktijdige inschrijvingen leveren één eigenaar.
- [ ] AT-08: weekbord, verplaatsen, teruggeven, overbelasting.
- [ ] AT-09: timer starten, verversen en afronden.
- [ ] AT-10: heropenen met correcte tijdhistorie.
- [ ] AT-11: project afsluiten met open werk volgens afgesproken procedure.
- [ ] AT-12: zagen en krimpzagen, materiaal en markering.
- [ ] AT-13: boorsessie met drie kernen en twee foto's per kern.
- [ ] AT-14: signalisatieplan PDF/foto, plaatsen en weghalen.
- [ ] AT-15: route één/meerdere stops met/zonder depot.
- [ ] AT-16: tarief wijzigen na afgesloten opdracht.
- [ ] AT-17: project- en planning-PDF op iOS en desktop.
- [ ] AT-18: back-up en herstel inclusief foto's en PDF-plannen.
- [ ] AT-19: meer dan 1000 zichtbare records per tabel, wijziging tijdens laden.
- [ ] AT-20: samenvoegen met gesimuleerde schrijffout.
- [ ] AT-21: twee medewerkers met dezelfde naam.
- [ ] AT-22: reconnect na offlineperiode.
- [ ] AT-23: dashboard en CSV reconciliëren met bekende dataset.
- [ ] AT-24: verwijderen, herstellen en prullenbak.

## Sprintvolgorde
1. Schrijfbetrouwbaarheid en testbasis; daarna overige P0-punten.
2. Voegvulling van aanvraag tot uitvoering.
3. Planning, route en uitvoerdersinterface.
4. Zagen, boren, signalisatie en overige.
5. Calculatie, rapporten, dashboard en back-up.
6. Integrale praktijkproef en gefaseerde productie-update.

Open bedrijfsbeslissingen: verplichte foto's, geplande/werkelijke meters, wie mag afronden/heropenen, kwaliteitscontrole, signalisatie per locatie, tijd per persoon of ploeg, historische tarieven.
Releasepoort: relevante P0-tests geslaagd, geen open data-integriteitsprobleem, akkoord verantwoordelijke, herstelplan en afzonderlijke testomgeving.

## Bron
- [index.html](https://github.com/ArthurE2706/q-service/blob/0f5fb5de81263fa26bec1bbc6ed840e1b19191e7/index.html)
- [js/qsdb.js](https://github.com/ArthurE2706/q-service/blob/0f5fb5de81263fa26bec1bbc6ed840e1b19191e7/js/qsdb.js)
- [README.md](https://github.com/ArthurE2706/q-service/blob/0f5fb5de81263fa26bec1bbc6ed840e1b19191e7/README.md)

Deze publieke versie bevat functionele acceptatiecriteria en prioriteiten, geen gedetailleerde beveiligingsaudit. De ingelogde productieomgeving en daadwerkelijke SQL-configuratie zijn niet getest.
