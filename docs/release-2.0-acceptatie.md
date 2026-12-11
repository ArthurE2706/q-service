# Q Service — 2.0 release candidate / acceptatieprotocol

Status: kandidaat voor praktijktest, niet vrijgegeven als stabiele 2.0.
Basis: c6b76d3d5fe456d2321c25e86dead672a472c757 (1.7–1.8; Vercel success geverifieerd).
Testdatum: 11 december 2026.

## Geautomatiseerde controle
60 bestaande testcontroles opnieuw uitgevoerd in een geïsoleerde JS-runtime, plus 19 aanvullende controles in tests/release-candidate.test.cjs. Inline JavaScript parseert. De aanvullende tests combineren aanvraag, planning, onderbreken, tijdregistratie, afronden, controle, afsluiten, historische kostprijs en heropenen. Ook gesimuleerde lokale/servercontrole, ontbreken van de kostentabel, verlies van UI-rol en statische SQL-policycontroles zijn getest. Totaal 79 controles geslaagd. Dit zijn geen echte browser-, SQL- of productieacceptatietests.

Herhalen vanuit repository: `node --test tests/*.test.cjs`.

## Voorbereiding
- [ ] Gebruik een afzonderlijke Supabase-testomgeving en testaccounts beheerder, werfleider en twee uitvoerders. Gebruik uitsluitend fictieve projectgegevens, foto's en bedragen. Schakel echte meldingen uit.
- [ ] Maak een database- en Storage-back-up; test herstel, inclusief de nieuwe financiële tabel.
- [ ] Controleer bestaande functie public.is_leiding(). Voer uitsluitend supabase/qs-finance.sql uit op de bedoelde database; geen reset of brede migratie. Controleer rechten via daadwerkelijke geauthenticeerde sessies, niet de SQL Editor als eigenaar.
- [ ] Test op iOS (Safari/PWA) en desktop, inclusief refresh na deployment.

## Praktijkproef — resultaten nog niet vastgesteld
| ID | Scenario | Verwacht resultaat |
|---|---|---|
| RC-01 | Project aanmaken, referentie, deadline, verantwoordelijke, locatie en documentlink | Gegevens na refresh aanwezig |
| RC-02 | Voegvullen, normaal/breed/niet zagen, signalisatie | Juiste opdrachtvelden en blokkering zolang signalisatie ontbreekt |
| RC-03 | Zagen, boren (meerdere kernen), signalisatie plaatsen/weghalen, overige | Alle activiteiten, foto's en plannen correct |
| RC-04 | Twee uitvoerders schrijven tegelijk in | Eén bevestigde eigenaar; verliezer krijgt geen succesmelding |
| RC-05 | Weekbord en mobiele planning, overdracht en teruggeven met reden | Datum, eigenaar en reden stemmen overeen na refresh |
| RC-06 | Capaciteit 0, 4 en 8 uur; dubbele machine op dezelfde dag | Waarschuwing volgens ingestelde norm; machineconflict is indicatief |
| RC-07 | Start 30 min, onderbreek, hervat 30 min, rond af | 60 minuten totaal, beide segmenten behouden |
| RC-08 | Uitstellen/blokkeren/gedeeltelijk; lege reden | Reden verplicht; hervatten expliciet; open status blijft |
| RC-09 | Project met controleplicht en uitgevoerde maar ongecontroleerde opdracht | Afsluiten geweigerd; na controle toegelaten |
| RC-10 | Heropen afgesloten project/opdracht | Eerdere tijd behouden, opdrachtcontrole vervalt |
| RC-11 | 60 min × €40, materiaal €10, machine €10, transport €5, overige €0, omzet €100 | Arbeid €40, totale kosten €65, resultaat €35; tariefwijziging naar €60 wijzigt vast bedrag niet |
| RC-12 | Verwijder ingevulde kostenpost (leeg i.p.v. nul) | Geen volledig resultaat; geen onterechte winst |
| RC-13 | Uitvoerder/anon vraagt qs_costs rechtstreeks via API op; leiding gebruikt normale app | Niet-leiding krijgt geen financiële rijen en kan niet schrijven; leiding kan lezen en opslaan |
| RC-14 | Dashboard, CSV, PDF en werkelijke gegevens vergelijken | Tellingen, tijd en tarieven overeen; export veilig |
| RC-15 | Offline, fout bij opslaan, reconnect, 1101 records en live mutatie | Geen foutieve succesmeldingen; bekende beperkingen documenteren |
| RC-16 | Back-up/herstel, prullenbak, projectmerge, foto en financiële tabel | Geen gegevensverlies, financiële data inbegrepen in herstel |
| RC-17 | iOS en desktop, navigatie, route, WhatsApp met testontvanger | Bedienbaar en juiste inhoud; geen echte klantmelding |
| RC-18 | Oude versie client en nieuwe versie gelijktijdig; projectafsluiting concurrent met nieuwe opdracht | Geen verlies of ongeldige afsluiting; bekende niet-atomaire routes corrigeren vóór stabiele release |

Leg per scenario vast: datum, tester, apparaat, testaccount/rol, resultaat PASS/FAIL, bewijs en issue. Zie ook AT-01–AT-24 in functionele-inventarisatie.md; alle echte acceptatietests blijven open.

## Releasebeslissing
- [ ] Alle P0/P1-acceptatietests geslaagd, geen open data-integriteits- of toegangsprobleem.
- [ ] Financiële migratie toegepast, RLS en herstel daadwerkelijk geverifieerd.
- [ ] Besluit over offlinequeue, verouderde clients, atomaire afsluiting en overige gedocumenteerde beperkingen.
- [ ] Verantwoordelijke geeft expliciet akkoord; rollbackplan beschikbaar.

Zolang deze voorwaarden niet vervuld zijn: versie 2.0 kandidaat, geen stabiele release. Geen productiedata gewijzigd door deze testuitvoering. De documentatie en testcode worden wel naar main gepusht; het bestaande Vercel-buildproces blijft ongewijzigd.
