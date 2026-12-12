# ADR 0004 · O singură bază de cod, cu nativ doar pentru radio și senzori

- **Stare:** acceptată
- **Data:** 12 decembrie 2026

## Context

Planul inițial era o aplicație nativă pentru iOS. O rețea din telefoanele mulțimii are însă sens doar dacă merge pe cât mai multe telefoane, deci și pe Android. Echipa are șase oameni, trei cu Mac, și o singură noapte.

## Decizie

Aplicația este scrisă în Flutter. În Dart sunt interfața, criptarea, formatele binare, rutarea, stocarea și nucleul protocolului. Nativ (Kotlin și Swift) este doar ce nu se poate altfel: legăturile Bluetooth LE, GPS-ul și busola.

Aceeași aplicație rulează pe web și pe desktop peste un simulator care produce pachete reale.

## Consecințe

- Un singur format binar și o singură implementare a criptării, deci iPhone și Android se înțeleg prin construcție. Vectorii de test verifică acest lucru.
- Aproape tot codul poate fi testat pe orice calculator, fără telefon: 133 de teste rulează în mai puțin de un minut.
- Oricine din echipă poate lucra, inclusiv cei fără Mac sau fără telefon de test.
- Partea nativă este mică, dar este singura fără teste automate. Se confirmă doar pe telefoane.
- Funcțiile specifice unei platforme (de exemplu măsurarea precisă a distanței prin UWB) nu sunt incluse.
