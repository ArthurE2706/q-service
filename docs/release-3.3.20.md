# InfraLink 3.3.20 — inventarisimport

Voer het afzonderlijk verstrekte privé-importbestand in Supabase SQL Editor uit. Dat bestand bevat deze migratie en de geselecteerde machinegegevens. De openbare repository bevat uitsluitend generieke code en geen inventarisregels, serienummers, depots of uitleengegevens.

Import: bestaande machinecodes worden case-insensitief overgeslagen. Categorieën worden hergebruikt waar passend; ontbrekende types worden toegevoegd. Eén transactie onder dezelfde machineparklock. Geen bestaande machine, verhuur of tarief wordt overschreven. De import is herhaalbaar. Bronstatus en originele opmerkingen worden bewaard in het dossier. Historische beschikbaarheid en onderhoud controleren na import; er worden geen fictieve verhuurrecords gemaakt.

Ontbrekende tarieven: technische nulwaarde met rate_pending=true; UI toont 'Tarief nog niet ingesteld'. Verhuur kan pas worden bevestigd na invullen van een positief dagtarief. Bestaande machines behouden hun tariefgedrag. Historische nacalculatie ongewijzigd.

De private import omvat uitsluitend de eerder geselecteerde grote machines, niet optioneel materieel. SQL moet nog door de beheerder worden uitgevoerd. JS-syntax gecontroleerd; productie-import niet uitgevoerd vanuit GitHub.
