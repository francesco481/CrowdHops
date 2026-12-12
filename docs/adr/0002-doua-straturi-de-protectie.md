# ADR 0002 · Criptarea cap la cap rămâne în aplicație

- **Stare:** acceptată
- **Data:** 12 decembrie 2026

## Context

Protocolul mesh v1 are propriul model de grupuri, cu chei de epocă, listă de membri și rotație. Aplicația avea deja, înainte de integrare, criptare cap la cap: mesaje directe cu X25519, mesaje de grup cu AES-256-GCM, SOS semnat, coduri QR pentru schimbul de chei. Toate erau acoperite de teste și de vectori.

Aveam două căi:

1. Să mutăm prietenii și grupurile aplicației pe grupurile protocolului.
2. Să păstrăm criptarea aplicației și să folosim protocolul doar ca transport.

## Decizie

Am ales a doua cale. Toate telefoanele intră într-un singur „grup purtător” al protocolului, cu o cheie publică, în modul în care fiecare telefon duce totul. Pachetele aplicației, deja criptate sau semnate, călătoresc ca octeți opaci (tipurile de eveniment `APP` și `APP_STATE`).

## Consecințe

- Nimic din criptarea aplicației nu s-a schimbat la integrare; testele ei au rămas valabile.
- Transportul nu ține niciun secret. Un defect în stratul de transport nu poate dezvălui mesaje sau poziții.
- Fiecare telefon duce toate plicurile, deci nimeni nu își declară vecinilor interesele. Costul este traficul: nu folosim încă alegerea de relee a protocolului.
- Protocolul nu poate deosebi un SOS de un mesaj, pentru că ambele sunt opace. Prioritatea SOS se aplică doar pe telefonul expeditorului.
- Rotația cheilor și lista de membri ale protocolului rămân nefolosite de aplicație.
