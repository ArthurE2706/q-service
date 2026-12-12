# 3.3.14 — Persoonlijk account, fase 1
1. Maak een databaseback-up. Laat het huidige managementaccount ingelogd.
2. Voer supabase/il-persoonlijk-account-3.3.14.sql uit. Deze wijzigt alleen functies, geen bestaande rijen.
3. Supabase Authentication: schakel Email provider en bevestiging in, Manual linking aan. Laat Anonymous sign-ins voorlopig aan. Controleer de Site URL en toegestane redirect URL's: de productie-app met ?il-auth=link en ?il-auth=recovery. Controleer SMTP (standaard mailservice heeft beperkingen). Geen openbare registratie nodig; geen signUp in de app.
4. App Instellingen → Persoonlijk account / wachtwoord. Koppel email aan bestaande anonieme account, bevestig email, stel wachtwoord in. Test op tweede toestel met persoonlijk inloggen; controleer managementrol en opdrachten. Uitloggen op één toestel mag het andere niet blokkeren.
5. Herstelmail testen. Laat toegangscodes actief tot alles geverifieerd is; wijzig of verwijder geen bestaande gebruikers.
Geen uitnodigingsfunctie, 2FA of automatische migratie van oude dubbele accounts in deze fase. De bestaande realtime synchronisatie blijft ongewijzigd. Geen productie-auth tests mogelijk zonder Supabase toegang.
