# InfraLink 3.3 — Opdrachtbeheer & Planning Pro

## Installatie
**Na een volledige database- en Storage-back-up**: voer uitsluitend
[supabase/infralink-3.3.sql](../supabase/infralink-3.3.sql) integraal uit in
Supabase SQL Editor. Deze upgrade gaat uit van de bestaande basis-, rollen- en
authenticatiemigraties. Finance, projectdocumenten, conceptplanning en machinepark
worden in dezelfde transactie opgefrist. Geen oudere basismigraties opnieuw
uitvoeren. Het script stopt bij ontbrekende basisfuncties. Test op een kopie
voordat de productiedatabase wordt bijgewerkt.

- Opdrachten zijn rechtstreeks gekoppeld aan een project, één locatie, één
  werkduur, één timer en één planningsrecord. Nieuwe opdrachten staan standaard
  direct in de planbare wachtrij.
- Dringende opdracht: werfleider of management kan tijdens aanmaken een
  uitvoerder en dag kiezen. De SQL-functie controleert de gepubliceerde én
  conceptcapaciteit en (indien een machine is geselecteerd) bevestigde
  machineverhuur en mogelijke dubbele dagtoewijzing van die machine. Geen bestaande opdracht wordt verplaatst. Directe opdrachten
  zijn onmiddellijk gepubliceerd; zichtbaar in het actiecentrum.
- Management: dag-, week- en maandweergave, project- en personeelsfilters,
  groepering per project, klik/tik-toewijzing en drag-and-drop op desktop.
  Optioneel startuur bij één opdracht, visuele dagtijdlijn met aparte opdrachten
  zonder startuur, waarschuwing voor tijdsoverlap en gekoppelde machine. Slepen wist het optionele startuur. Geen automatische
  routeberekening of reistijd. Maand is een overzicht per dag, geen Gantt.
- Conceptplanning blijft een afzonderlijke databasevoorziening; één
  transactionele publicatie. Overbelasting door management blijft een bewuste
  waarschuwing, geen harde blokkade. Directe toewijzing is strikt.
- Kernregistratie: materialen meerkeuze op opdracht, twee verschillende foto's
  en GPS per kern door toegewezen uitvoerder; bestaande afzonderlijke kernrecords uit 3.2.1 blijven behouden, dikte optioneel, PDF-rapport.
  Functioneel boren: doel Deuvels/Splijten, geen materiaalkeuze, aantal bij
  uitvoering.
- Signalisatie: onafhankelijke opdrachten, optionele rechtstreekse
  opdrachtkoppeling voor plaatsen/weghalen. Selecteer een bestaande plaatsing
  bij het werk of maak een afzonderlijke signalisatieopdracht met koppeling.
  Geen automatische signalisatie-aanvraag op basis van vrije tekst.
- Oude gegroepeerde opdrachten en hun gekoppelde records worden met
  ilRetired gemarkeerd (niet verwijderd); ze verdwijnen uit de actieve
  planning, projecttotalen en prullenbak. Alleen conceptwijzigingen die naar
  deze historische records verwijzen worden gewist. Niet-gegroepeerde
  opdrachten blijven. De historische foto's blijven in Storage. De ZIP uit de
  app is geen volledige back-up van historische geneste media of database.
- De werkzone-uitvoeringscode is verwijderd; uitsluitend detectie van het oude
  formaat bij inlezen en migreren blijft behouden om historische records niet
  als nieuwe opdrachten uit te voeren. Tests voor het verwijderde formaat
  vervangen door tests voor het nieuwe model.
- De nieuwe opdracht- en planningsmodule zijn afzonderlijke JS-bestanden.
  De overige applicatieonderdelen zijn nog niet volledig gemodulariseerd.

## Controle vóór gebruik
Voer na migratie de SQL-eindcontrole uit. Test met beheerder, werfleider,
uitvoerder en zelfstandige: normale aanmaak, directe aanmaak bij vrije dag,
directe weigering bij overbelasting of afwezigheid, concept verplaatsen en
publiceren, kern met ontbrekende/twee foto's, signalisatieafhankelijkheid,
machinehuur, calculatie, PDF, herplanning, prullenbak en tabletbediening.
De migratie is niet uitgevoerd op de productiedatabase tijdens deze release.
De browser, Supabase-RLS, echte gelijktijdige transacties, Storage en Vercel
moeten afzonderlijk worden getest.
