# Eenmalige projectreset
Dit is geen automatische release of database-installatie. De gebruiker vroeg uitsluitend verwijdering van eerder aangemaakte projecten en hun bestanden.
1. Sluit InfraLink op alle toestellen en maak desgewenst een back-up.
2. Voer supabase/il-projectbestanden-lijst.sql uit in SQL Editor. Verwijder uitsluitend de geretourneerde bestanden in de Storage-buckets fotos en qs-project-docs via Storage UI/API. Verwijder geen buckets of storage.objects-rijen via SQL. Een foto die ook in een behouden item, concept of member-profiel voorkomt wordt niet geselecteerd. Niet meer aan een project gekoppelde, verweesde bestanden kunnen niet betrouwbaar worden toegeschreven en blijven staan.
3. Voer supabase/il-projecten-wissen.sql uit. De transactie stopt als nog gekoppelde bestanden bestaan of er kruisverwijzingen naar behouden items zijn. Verwijdert alle bestaande projectrijen inclusief prullenbak, hun items (ook inline foto's), projectgebonden concepten, kosten, huurregistraties en projectlogboek/meldingen. Accounts, uitnodigingen, machinepark, categorieën, niet-projectgebonden instellingen en planning blijven behouden.
4. Vernieuw de app; resterende_projecten moet 0 zijn.
Geen rechtstreekse toegang tot Supabase; beide scripts zijn niet op productie uitgevoerd. SQL is op bronstructuur gecontroleerd, niet op live PostgreSQL.
