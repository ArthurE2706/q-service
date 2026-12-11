# QS-001 — eerste functionele correctie

Scope: project aanmaken en opdrachten toevoegen vanuit project (incl. voegvullen). De bestaande legacy aanvraagroute en andere mutaties blijven buiten deze eerste wijziging.

- Project aanmaken: pas na bevestigde opslag openen, knop blokkeren tijdens schrijven, dezelfde ID bij opnieuw proberen in hetzelfde formulier.
- Opdrachten toevoegen: voorbereide batch met stabiele IDs, bevestigde onderdelen overslaan bij retry, geen succesmelding zolang een write niet bevestigd is. Concept blijft alleen in het geheugen van deze sessie; nog geen offline queue. Reeds opgeslagen onderdelen blijven bestaan als het concept gewist wordt.
- QSDB: afgewezen requests én API-fouten rollen optimistische mutaties terug; nieuwere realtime updates bij set/update blijven behouden.
- Geen misleidende offline-opslagmelding bij 'Bevestigen'. Annuleren van foto/planpicker en fout bij fotoverwerking afgehandeld.
- Geen schema-, RLS- of productiewijzigingen.

Gecontroleerd in een geïsoleerde JS-runtime: parsing van de inline scripts en QSDB; gesimuleerde adaptertests (11 scenario's/asserties) en batchtest (gedeeltelijke fout en retry). Herhaalbare adaptertest: node --test tests/qsdb.test.cjs. Nog niet uitgevoerd tegen echte Supabase, in een browser of op iOS. Concurrentie tussen gebruikers, onzekere serverbevestiging, transactionele batches, foto-opslag en duurzame offlinewerking blijven open. AT-05/AT-06 zijn daarom nog niet afgevinkt.
