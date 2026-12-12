# ADR 0003 · Poziția este stare înlocuibilă, nu mesaj

- **Stare:** acceptată
- **Data:** 12 decembrie 2026

## Context

Utilizatorii vor să vadă prietenii mișcându-se pe hartă aproape în timp real. Prima variantă trimitea fiecare poziție ca pe un mesaj obișnuit. La o poziție pe secundă către fiecare prieten au apărut două probleme:

- Fiecare telefon care ducea pachetele aduna câte unul la fiecare mișcare a fiecărui om.
- Pozițiile consumau bugetul de pachete al expeditorului, iar mesajele și cererile de prietenie ale aceluiași telefon erau aruncate de limita de rată. Am găsit defectul pe telefoane și l-am reprodus într-un test.

## Decizie

Poziția este tratată ca stare: contează doar ultima.

- Copiile unei poziții (una pentru grup, câte una pentru fiecare prieten) și beaconul telefonului pleacă împreună, într-un singur eveniment înlocuibil.
- La fiecare releu, evenimentul nou îl înlocuiește pe cel vechi.
- Evenimentul este valabil două minute. O poziție nereîmprospătată 30 de secunde nu mai este trimisă.
- O poziție pleacă la o mișcare de peste 2 m, cel mult o dată pe secundă, și la 9 secunde cât timp telefonul stă pe loc.
- Limita de rată a aplicației este dimensionată pentru acest ritm: 120 de pachete în rafală, 20 pe secundă.

## Consecințe

- Numărul de evenimente stocate pe un releu nu crește cu mișcarea, ci doar cu numărul de telefoane.
- Mesajele nu mai concurează cu pozițiile pentru același buget.
- O poziție poate fi pierdută fără nicio pagubă: următoarea o înlocuiește. Protocolul nu garantează livrarea stării, doar a mesajelor.
- Un telefon cu foarte mulți prieteni poate depăși mărimea unui eveniment. În acest caz pleacă întâi copiile cele mai recente.
