# InfraLink 3.3.32 — directe registratie via uitnodiging

## Vereiste productie-instelling
In het bestaande Supabase-project: Authentication → Sign In / Providers → Email → **Confirm email uit**. Dit is een externe instelling en verandert niet door een GitHub- of Vercel-deploy. De projectbeheerder kan ook de Management API gebruiken met `mailer_autoconfirm: true` en de vereiste rechten. Zie [Supabase Auth configuration](https://supabase.com/docs/guides/auth/general-configuration).

De bestaande migratie `supabase/il-uitnodigingen-3.3.15.sql` moet al actief zijn. Geen nieuwe SQL-migratie nodig: Supabase vult bij automatische bevestiging de interne bevestigingstijd in; de bestaande trigger maakt het lid met de toegewezen rol aan. Deze instelling bewijst niet dat de gebruiker eigenaar is van het e-mailadres. Deel de eenmalige link uitsluitend met de bedoelde persoon. Wachtwoordherstel blijft beschikbaar, maar vereist toegang tot het opgegeven adres.

## Werking
- Geldige uitnodiging + eigen gegevens + wachtwoord van minimaal 12 tekens.
- Een echte Supabase-sessie wordt meteen geopend; de bestaande ledencontrole bepaalt de toegang.
- Zonder sessie wordt geen toegang gefingeerd. Als de oude bevestigingsinstelling nog actief is, blijft een duidelijke bevestigingsfallback beschikbaar.
- Geen wijzigingen aan rollen, bestaande accounts, uitnodigingstriggers, RLS of wachtwoordherstel.
- Oude onbevestigde registraties worden niet automatisch geactiveerd.

## Acceptatie op productie
Maak als management een nieuwe uitnodiging voor een testuitvoerder en open deze in een privévenster. Registreer met een eigen testadres; controleer dat er geen bevestigingsmail nodig is, het profiel onder de toegewezen rol zichtbaar wordt, uitloggen en opnieuw inloggen werken, en de uitnodiging niet opnieuw kan worden gebruikt. Controleer dat een ongeldige, verlopen of ingetrokken uitnodiging geen toegang geeft. Blokkeer het testaccount na afloop indien gewenst.

Automatische regressietests: `node --test tests/invitation-registration.test.cjs`.
