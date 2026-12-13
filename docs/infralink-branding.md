# InfraLink — domein, uitnodigingen en authenticatie

## Productidentiteit

Naam: InfraLink. Payoff: Projecten. Planning. Uitvoering.
Beschrijving: InfraLink is het digitale platform voor projectbeheer, personeelsplanning, opdrachtbeheer en materieelbeheer in de infrastructuursector.

## Officieel adres (nog te configureren)

1. Kies een InfraLink-domein of subdomein dat je beheert. Voeg het aan het **bestaande** Vercel-project toe; gebruik de DNS-records die Vercel voor dat domein geeft.
2. Controleer HTTPS en de productieapp op het nieuwe domein. Bewaar het oude domein voorlopig als compatibiliteitsadres; bestaande uitnodigingen kunnen er nog naar verwijzen. Een redirect moet het URL-fragment met uitnodiging intact laten. Test dit vóór een eventuele redirect.
3. Supabase → Authentication → URL Configuration: voeg de nieuwe productie-URL met het juiste pad toe aan de Redirect URLs. Sta de callbacks voor `?il-auth=invite`, `?il-auth=recovery` en `?il-auth=link` toe. Behoud tijdelijk de oude callbacks. Zet Site URL op het nieuwe, geverifieerde adres.
4. Vul pas daarna `publicAppUrl` in `js/config.js` in. Nieuwe uitnodigingen en gedeelde projectlinks gebruiken dan het officiële adres. Auth-callbacks blijven op de oorsprong waar de gebruiker de flow begon.
5. Test een nieuwe uitnodiging, e-mailbevestiging, persoonlijke login, wachtwoordherstel en een oude uitnodiging. Browseropslag en aanmeldsessies zijn per domein; gebruikers kunnen opnieuw moeten inloggen. Verwijder oude toegestane URL's pas na een gecontroleerde overgang.

De GitHub-repository en Vercel-projectnaam kunnen later hernoemd worden, maar controleer eerst de deploymentkoppeling. Dit is niet nodig voor de zichtbare branding. Interne bestaande identifiers zoals QS_CONFIG, qs_* en de IndexedDB-naam niet blind hernoemen: ze ondersteunen de bestaande database en lokale voorkeuren.

## Supabase e-mailtemplates (handmatig)

Authentication → Email Templates. De volgende twee voorbeelden behouden Supabase's bestaande tokenmechanisme. Pas de afzender aan naar InfraLink via een geverifieerd SMTP-domein; verzin geen afzenderadres. De standaard e-mailprovider en de werkelijke afzender zijn niet vanuit de repository gecontroleerd.

### Confirm signup

Onderwerp: Bevestig je InfraLink-account

```html
<div style="font-family:Arial,sans-serif;max-width:560px;margin:0 auto;color:#1E293B">
  <div style="background:#151D28;color:#A3D65C;padding:24px;font-size:23px;font-weight:bold">InfraLink</div>
  <div style="padding:24px">
    <h2>Welkom bij InfraLink</h2>
    <p>Bevestig je e-mailadres om je persoonlijke account te activeren.</p>
    <p><a href="{{ .ConfirmationURL }}" style="display:inline-block;background:#A3D65C;color:#151D28;padding:13px 20px;border-radius:6px;text-decoration:none;font-weight:bold">E-mailadres bevestigen</a></p>
    <p>Na bevestiging kun je inloggen en aan de slag met je projecten, planning en opdrachten.</p>
    <p style="color:#64748B;font-size:12px">Geen account aangevraagd? Negeer deze e-mail.</p>
  </div>
</div>
```

### Reset password

Onderwerp: Stel je InfraLink-wachtwoord opnieuw in

```html
<div style="font-family:Arial,sans-serif;max-width:560px;margin:0 auto;color:#1E293B">
  <div style="background:#151D28;color:#A3D65C;padding:24px;font-size:23px;font-weight:bold">InfraLink</div>
  <div style="padding:24px">
    <h2>Wachtwoord opnieuw instellen</h2>
    <p>Via onderstaande link kun je een nieuw wachtwoord voor je persoonlijke InfraLink-account instellen.</p>
    <p><a href="{{ .ConfirmationURL }}" style="display:inline-block;background:#A3D65C;color:#151D28;padding:13px 20px;border-radius:6px;text-decoration:none;font-weight:bold">Nieuw wachtwoord instellen</a></p>
    <p style="color:#64748B;font-size:12px">Heb je dit niet aangevraagd? Negeer deze e-mail.</p>
  </div>
</div>
```

De gebruikersuitnodiging wordt vanuit InfraLink gedeeld en gebruikt de bestaande eenmalige tokenregistratie. Gebruik niet per ongeluk Supabase's aparte admin-invite flow als vervanging. Laat bestaande account- en uitnodigingstriggers intact. Test de werkelijke ontvangen e-mail vóór ingebruikname.
