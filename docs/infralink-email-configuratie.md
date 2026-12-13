# InfraLink — e-mailconfiguratie

De HTML-bestanden zijn kant-en-klare Supabase Auth-templates. Een GitHub-deployment activeert ze niet automatisch.

## 1. Afleverbaarheid

Kies een bestaand verzenddomein dat InfraLink mag gebruiken, bij voorkeur een geverifieerd subdomein van het eigen domein. Controleer eerst welke DNS-records al bestaan; overschrijf geen mailinstellingen. Voeg het domein toe in Resend (https://resend.com/domains) en plaats exact de aangegeven SPF- en DKIM-records bij de DNS-provider. Controleer DMARC en afstemming met de bestaande mailconfiguratie; begin indien passend met monitoring. Wacht op Verified in Resend. Maak een verzend-API-key voor het geverifieerde domein.

Supabase Authentication > SMTP Settings: enable custom SMTP. Sender name: InfraLink. Sender email: een adres op het geverifieerde domein (bijv. accounts@infralink.be, alleen als dit domein echt beheerd en geverifieerd is). Host smtp.resend.com; port 587 (STARTTLS); username resend; password de Resend API-key. Bewaar deze uitsluitend in Supabase, nooit in GitHub of frontendcode. Schakel click- en open-tracking uit voor authenticatiemails; kliktracking kan verificatielinks beschadigen.

Resend biedt ook een integratie: https://resend.com/supabase.

## 2. Templates

Supabase Authentication > Email Templates. Kopieer de volledige HTML-bron naar de body en gebruik het betreffende onderwerp. Bewaar eerst de bestaande template en onderwerp. Schakel geen bevestigingsvereisten of veiligheidsinstellingen uit.

| Supabase template | Bestand | Onderwerp |
|---|---|---|
| Confirm sign up | [confirmation.html](../supabase/email-templates/confirmation.html) | Activeer je InfraLink-account |
| Reset password | [recovery.html](../supabase/email-templates/recovery.html) | Stel je InfraLink-wachtwoord opnieuw in |
| Change email address | [email-change.html](../supabase/email-templates/email-change.html) | Bevestig je e-mailadres voor InfraLink |
| Invite user | [invite.html](../supabase/email-templates/invite.html) | Je bent uitgenodigd voor InfraLink |
| Magic link | [magic-link.html](../supabase/email-templates/magic-link.html) | Je persoonlijke InfraLink-inloglink |
| Reauthentication | [reauthentication.html](../supabase/email-templates/reauthentication.html) | Je InfraLink-verificatiecode |
| Password changed notification | [password-changed.html](../supabase/email-templates/password-changed.html) | Je InfraLink-wachtwoord is gewijzigd |
| Email address changed notification | [email-changed.html](../supabase/email-templates/email-changed.html) | Je InfraLink-e-mailadres is gewijzigd |

De InfraLink-uitnodigingsflow gebruikt een eigen eenmalig token en daarna Confirm sign up. De Invite user-template is alleen voor eventuele Supabase-adminuitnodigingen; gebruik die niet als vervanging voor de bestaande registratieflow. Magic link en reauthentication behouden de bestaande token/link-mechanismen. De twee beveiligingsmeldingen worden alleen verstuurd als die afzonderlijk aanstaan. Overige beveiligingstemplates zijn hier niet aangepast.

## 3. Test vóór verdere uitnodigingen

Controleer bij een apart testaccount: registratie via de bestaande InfraLink-uitnodiging, bevestigen, inloggen, wachtwoordherstel en eventuele e-mailwijziging. Test in Gmail en Outlook; inspecteer Authentication-Results (SPF, DKIM, DMARC) en de Resend-log. Vermijd testmails aan alle gebruikers. Indien een mailgateway een eenmalige link vooraf opent, is een afzonderlijke bevestigingspagina of OTP-flow nodig; dat is geen onderdeel van deze templatewijziging. Spamvrije aflevering kan niet gegarandeerd worden.

Bronnen: https://supabase.com/docs/guides/auth/auth-email-templates ; https://supabase.com/docs/guides/auth/auth-smtp ; https://resend.com/supabase .
