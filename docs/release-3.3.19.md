# InfraLink 3.3.19

- Separate tijdsoverlap en reistijd; geen reistijdconflict bij nul minuten of overlappende tijdsblokken.
- Duidelijke conflictdialoog met betrokken opdrachten, volgend passend kwartier voor alle gekozen uitvoerders, en mogelijkheid tot aanpassen. Bij waarschuwingen bewust toch inplannen; bij ongeldige signalisatievolgorde of afwezigheid niet.
- Tijdchronologie van gekoppelde signalisatie op dezelfde dag bij inplannen en versturen via de app, ook over verschillende uitvoerders. Bestaande database-datumbeveiliging blijft behouden; geen nieuwe SQL nodig. Geen automatische wijziging van andere opdrachten.
- JavaScript-syntax en gesimuleerde scenario’s gecontroleerd. Geen live tablet/database-test.
