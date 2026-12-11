# Q Service — release 1.3–1.8 (basis voor 2.0)

## 1.3 Opdrachtstatus
Afgeleid uit bestaande data + qs-velden. Nieuwe opdrachten kunnen aangevraagd, te plannen, ingepland, in uitvoering, uitgevoerd, gecontroleerd, afgesloten, geblokkeerd, uitgesteld en gedeeltelijk uitgevoerd zijn. Status aanpassen met verplichte reden bij onderbreking. Onderbreking bewaart actieve tijd; bestaande planning blijft staan totdat de planner deze wijzigt. Werfleider controleert werk; verplichte controle is een projectoptie (standaard uit). Controle door server op afsluitmoment, nog niet atomair met andere writes. RLS voor bestaande items onveranderd.

## 1.4 Project
Stabiel project-ID (bestaande ID), vrije interne referentie, verantwoordelijke als naam, deadline, notitie, HTTPS-documentlink en telling van locaties / taakplannen. De documentlink is geen nieuwe private opslag. Meerdere werklocaties blijven per opdracht gekoppeld.

## 1.5 Uitvoering
Dagoverzicht, rechtstreeks opdracht openen vanuit planning, foto afwerking, bestaande start/afrondknoppen. Timer pauzeren bewaart minuten, hervatten telt op. Heropenen bewaart tijd en controlehistorie; nieuw werk telt op bij eerder werk. Oude handmatige tijd wordt als voorgaand totaal behandeld. Geen duurzame offlinequeue, geen iOS- of browsertest.

## 1.6 Capaciteit
Instelbare uren per persoon/datum (standaard 8, 0 voor afwezigheid), weekbord, daglijst en toewijzingswaarschuwingen. Machinekenmerk en signalering van meerdere opdrachten met dezelfde machine op dezelfde dag; geen exacte uurconflictberekening, machine-inventaris, reistijden of automatische optimalisatie. Capaciteit blijft een waarschuwing, geen harde serverregel. Bestaande naamgebaseerde roster blijft.

## 1.7 Nacalculatie
Gewerkte tijd × vast uurtarief (nieuwe afgeronde opdrachten als tarief ingesteld); legacy zonder vast tarief gebruikt actuele tarief. Alle bestaande arbeidskostberekeningen en CSV gebruiken de vastgelegde rate als die er is. Aanvullende materiaal-, machine-, transport- en overige kosten en omzet worden uitsluitend in een aparte tabel qs_costs opgeslagen. Onbekend is niet 0. Resultaat alleen bij ingevulde omzet en complete kosten incl. arbeid. Uitgebreide CSV; historische kostprijs vóór deze release kan niet worden gereconstrueerd. Niet bedoeld als boekhoudpakket; geen BTW/facturatie of automatische materiaalberekening. **Voer supabase/qs-finance.sql uit in Supabase SQL Editor om de uitgebreide kosten te activeren.** Zonder migratie laat de UI een melding zien en bestaande arbeidskost blijft werken. Nieuwe tabel niet opgenomen in bestaande back-up: test een aparte databaseback-up/herstelprocedure voor financiële data vóór ingebruikname. Controleer RLS (leiding tegenover uitvoerder). Bestaande tariefvelden waren al op de gedeelde gegevenslaag; alleen aanvullende kosten zijn apart beschermd.

## 1.8 Dashboard
Actieve projecten, open werk, uitvoeringsgraad, niet toegewezen, achterstallig, onderbroken, nog te controleren, deadlines, uren/arbeid van afgeronde taken deze maand, activiteit 28 dagen en verdeling per activiteit. Gebaseerd op zichtbare projecten en bestaande tijdstempels; geen volledige historische event analytics.

## 2.0 Releasepoort — NOG OPEN
Geïsoleerde JS-tests en syntaxcontrole zijn geen echte praktijktest. Geen productiegegevens gewijzigd door tests. SQL-migratie niet uitgevoerd. Controleer bestaande Supabase RLS, CAS met twee echte gebruikers, alle rollen, iOS/desktop, foto's/WhatsApp en historische calculatie. Controleer onderbreken/hervatten/heropenen, reviewplicht en capacity 0, CSV en rapportage. Test oude appversies, offline en reconnect. Pas na geslaagde praktijkproef 2.0 stabiel noemen.

Herhaalbare tests: node --test tests/*.test.cjs. Zie tests/operations.test.cjs, tests/capacity.test.cjs, tests/cost-dashboard.test.cjs en eerdere testbestanden. Zie docs/functionele-inventarisatie.md voor AT-01 t/m AT-24. Geïsoleerde runtime: 60 controles geslaagd. Browser/UI, SQL en echte database niet getest.
