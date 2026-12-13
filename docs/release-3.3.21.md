# InfraLink 3.3.21 – machinepark

- Volledige breedte, compacte machineblokken per inklapbare categorie; zoekfunctie en technische statusfilters.
- Actief = available, Niet actief = out, Onderhoud = maintenance. Verhuurstatus blijft afzonderlijk.
- Management kan technische status wijzigen via een status-only RPC met revisiecontrole, bestaande advisory lock en auditlog. Openstaande aanvragen, reserveringen en verhuur blokkeren deactivering/onderhoud; eerst afhandelen. Geen wijziging aan bestaande machinegegevens, tarieven of reserveringen.
- Voer na back-up `supabase/il-fleet-status-3.3.21.sql` uit in Supabase SQL Editor. De nieuwe statusknop vereist deze migratie. Geen herimport nodig.
