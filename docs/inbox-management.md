# Inboxbeheer

Voer eenmalig `supabase/il-inbox-management.sql` uit in de SQL Editor van het bestaande Supabase-project. Deze migratie bewaart meldingen en bestaande event-keys; verwijderde meldingen worden alleen voor de ontvanger verborgen. Nieuwe meldingen blijven binnenkomen. Test als twee verschillende gebruikers: alles lezen, wissen, swipe, ongedaan maken en herladen. De app heeft de SQL-migratie nodig voor de nieuwe acties.
