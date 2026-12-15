# InfraLink Web Push installeren

Gebruik het Supabase-project van de live InfraLink-app. De GitHub-commit alleen zet de server niet aan. De bestaande persoonlijke inbox blijft de bron. Alleen nieuwe inboxregels na registratie leveren een push op. Geen historische verzending. Het vergrendelscherm toont de titel, de inhoud blijft in de inbox.

## Eenmalig door de projectbeheerder

1. Controleer of de werkfiches, planningsmeldingen, inbox en dagelijkse opvolging tot en met 3.3.33 zijn geïnstalleerd. Activeer Vault, pg_net en Cron in Supabase. Voer in SQL Editor het volledige bestand [il-push.sql](../supabase/il-push.sql) uit als projecteigenaar.
2. Genereer lokaal één VAPID-sleutelpaar met `npx web-push generate-vapid-keys` en een apart willekeurig token met `openssl rand -hex 32`. Bewaar de waarden veilig. Deel ze niet via GitHub of chat. Houd het sleutelpaar stabiel.
3. Voeg onder Edge Functions → Secrets de volgende waarden toe.

| Naam | Waarde |
| --- | --- |
| IL_PUSH_PUBLIC | Publieke VAPID-sleutel |
| IL_PUSH_PRIVATE | Privé-VAPID-sleutel |
| IL_PUSH_CONTACT | mailto: gevolgd door het echte beheeradres |
| IL_PUSH_TOKEN | Het afzonderlijke willekeurige token |

4. Plaats [index.ts](../supabase/functions/il-push/index.ts) als Edge Function met naam `il-push`. Deploy vanuit de repository met de Supabase CLI na aanmelden, of via de dashboardeditor. De functie controleert zelf de geheime x-il-token header. Schakel JWT-verificatie alleen voor deze functie uit.

```sh
supabase functions deploy il-push --project-ref PROJECTREF --no-verify-jwt
```

5. Maak in Supabase Vault de drie onderstaande secrets aan. Voeg de publieke sleutel als laatste toe. De Edge Function gebruikt de standaard Supabase-servervariabelen. Er hoort geen service role key in de app.

| Vault-naam | Waarde |
| --- | --- |
| il_push_url | https://PROJECTREF.supabase.co/functions/v1/il-push met de eigen projectreferentie |
| il_push_token | Exact dezelfde waarde als IL_PUSH_TOKEN |
| il_push_public | Exact dezelfde waarde als IL_PUSH_PUBLIC |

6. Controleer dat de website deze commit via HTTPS aanbiedt, inclusief /sw.js en /js/il-push.js. Op iPhone via Delen → Zet op beginscherm installeren en via het icoon openen. Ga naar Instellingen → Pushmeldingen → Meldingen activeren op ieder toestel. Bij uitloggen wordt het abonnement verwijderd. Na opnieuw aanmelden weer activeren.

## Praktijkcontrole voor de uitrol

- Registreer eerst twee proefaccounts op aparte toestellen. Controleer Beheer → Pushmeldingen per gebruiker. Dit toont registratie, geen bewijs van ontvangst.
- Vraag één testmelding aan, sluit de app en vergrendel de telefoon. Reken bij een lege wachtrij op de volgende minuutronde plus transporttijd. Open de melding en controleer de inbox.
- Maak een concept zonder te publiceren. Controleer dat de uitvoerders geen planningspush ontvangen. Publiceer vervolgens voor een hoofd- en mede-uitvoerder. Controleer beide telefoons en een niet-betrokken account. Controleer ook een directe opdracht, wijziging, annulering, herplanning, inschrijving en afwerking. De ontvangers volgen de bestaande inboxregels, inclusief uitzonderingen voor de auteur.
- Controleer de dagelijkse opvolging om 16 uur Belgische tijd met een openstaande opdracht. De bestaande uurtaak heeft voorrang. Zonder die taak roept de nieuwe minuuttaak de dagfunctie om 16 uur aan.
- Test tijdelijk offline, geweigerde toestemming, uitloggen, wisselen van account en uitschakelen. Bij een push opent de app de bijbehorende inboxmelding als die nog beschikbaar is.

## Diagnose en pauzeren

```sql
select jobname,active,schedule from cron.job where jobname in ('il-push-minute','infralink-daily-followup');
select created_at,attempts,due,finished,result from public.il_push_jobs order by id desc limit 30;
```

Controleer ook Cron history en Edge Function logs. 2xx betekent aanvaard door de pushdienst. 404/410 maakt de registratie ongeldig. Controleer bij 401/403 de tokenwaarden en VAPID-sleutels. 0 betekent een transportfout. Er worden maximaal 50 taken per minuut opgehaald, met maximaal zes pogingen per taak. Een aanvaarde push kan tot een uur op een offline toestel wachten. Taken vervallen na 24 uur en worden na zeven dagen verwijderd. Bij een storing tussen verzending en registratie van het resultaat is een herhaling mogelijk.

Om verzending te pauzeren, deactiveer il-push-minute in Cron. Om ook de activering te verbergen, verwijder il_push_public in Vault. De inbox blijft beschikbaar. Bij hervatten kunnen nog geldige taken alsnog vertrekken.
