# Test local Ditto pe două telefoane

Din acest director, cu Flutter stable și un SDK Dart compatibil cu pubspec.lock, rulează `flutter doctor -v`, `flutter pub get`, `flutter analyze` și `flutter test`.

- iOS — activează Developer Mode, conectează prin USB și acceptă Trust. Deschide `ios/Runner.xcworkspace` și selectează Runner → Signing & Capabilities → echipa ta. Dacă identificatorul ro.crowdhops.app este ocupat, alege unul unic.
- Android — activează USB debugging și autorizează Mac-ul. Pentru un APK local, build-ul release folosește semnătura de debug a proiectului.

Rulează `flutter devices`, apoi `./run-device.sh ID` pentru fiecare telefon fizic. Scriptul folosește implicit `../../demoapp-chat/.env`. Pentru altă cale, setează DITTO_ENV_FILE. Folosește doar un fișier dedicat cu DITTO_DATABASE_ID, DITTO_DEVELOPMENT_TOKEN și DITTO_SERVER_URL. Tokenul de dezvoltare este inclus în aplicația compilată. Folosește build-ul doar pentru test intern.

La prima lansare lasă internetul activ și acordă permisiunile. Închide DittoChat pe dispozitivele din test ca să nu numeri și alte instanțe Ditto. Verifică bara de sus pe ambele telefoane. Cu două instanțe în aceeași rețea mesh, fiecare ar trebui să vadă un peer. Repetă cu mod avion și doar Bluetooth activ, apoi dezactivează Bluetooth pe unul și așteaptă actualizarea grafului.

Indicatorul numără peer-ii la distanță din graful Presence, inclusiv conexiunile indirecte.

## Ce trece prin Ditto

Când build-ul primește fișierul `.env` (`./run-device.sh` îl dă automat), aplicația folosește `DittoMeshTransport`: mesajele, pozițiile, SOS-ul și beacon-urile sunt documente Ditto în colecțiile `ch_packets` și `ch_beacons`. Fără `.env`, aplicația pornește transportul propriu (Nearby / Multipeer + BLE). Nu pornesc niciodată amândouă.

Tot ce ajunge în Ditto este deja criptat sau semnat de aplicație. Orice telefon cu aplicația primește toate documentele și le dă mai departe, dar le poate citi doar cine are cheia:

| Ce | Cine citește |
|---|---|
| Mesaj privat | doar prietenul adăugat prin QR |
| Mesaj de grup | doar cine a intrat în grup prin QR |
| Poziția exactă | prietenii QR și membrii grupurilor |
| Beacon | oricine; conține doar zona, nu poziția |
| SOS | oricine îl transportă; îl afișează doar prietenii QR, care îi pot verifica semnătura |

## Cum știi că rulezi pe Ditto

Bara de sus spune care transport e pornit:

| Ce scrie sus | Ce înseamnă |
|---|---|
| `Mesh · N vizibile` | Ditto e pornit; N telefoane în rețea |
| `Fără Ditto · N în jur` | build fără `.env`: rulează transportul propriu (Multipeer/Nearby + BLE), cu N telefoane conectate |
| `Eroare autentificare` | prima pornire fără internet, sau token greșit |
| `Verifică permisiunile` | Bluetooth sau rețea locală refuzate |

Pentru un test cu transportul propriu, fără Ditto: `MESH_TRANSPORT=native ./run-device.sh ID` (sau `flutter run --release -d ID`, fără `--dart-define-from-file`). Toate telefoanele din test trebuie să ruleze același transport; iPhone și Android nu se văd între ele pe transportul propriu.

Setările stau în `app/.env` (copiază `app/.env.template`; fișierul nu ajunge în git). `./run-device.sh ID` îl folosește singur. Pentru Android de pe Windows/Linux: `flutter run --release -d ID --dart-define-from-file=.env`.

## Harta și poziția

- Harta implicită este **Romexpo, București** (aprox. 3,3 km în jur), ca GPS-ul real să cadă pe hartă la test. Pentru Costinești: adaugă `--dart-define=MAP_REGION=costinesti`. Toate telefoanele trebuie construite cu aceeași hartă.
- Harta de aglomerație (heatmap) este oprită deocamdată; revine cu `--dart-define=SHOW_HEATMAP=true`.
- Plăcile hărții se desenează local cu `tool/render_map_tiles.py`, din date OpenStreetMap (© OpenStreetMap contributors, ODbL).
- Poziția pleacă la fiecare mișcare, cel mult o dată pe secundă, și la 10 secunde când stai pe loc. O atingere pe hartă mută poziția proprie (util în interior, unde GPS-ul e slab); următoarea citire GPS o înlocuiește.

## De verificat pe telefoane

La testul pe telefoane din 12 decembrie au mers prietenia prin QR, mesajele private, grupurile și SOS-ul. De reverificat după schimbările de mai sus, cu mod avion și doar Bluetooth pornit:

1. **Două telefoane:** fiecare își pune numele, apoi își scanează reciproc codul QR de prieten. Un mesaj privat ajunge în ambele sensuri.
2. **Poziția:** pe hartă apare prietenul, la Romexpo. Mergi 20 m; punctul lui se mută în câteva secunde și nu mai dispare de pe hartă.
3. **Grup:** unul creează un grup și arată invitația QR, celălalt o scanează. Mesajele ajung în ambele sensuri, în același grup.
4. **Trei telefoane, A–B–C (testul T5):** A și C sunt prieteni, B e străin. A și C stau prea departe ca să se vadă direct, B e la mijloc. Mesajul de la A ajunge la C, iar pe B nu apare nimic.
5. **SOS:** apăsat pe A, apare pe celelalte telefoane în canalul oficial, cu distanța, direcția, coordonatele și fișa medicală.
6. **Mesaj fără nimeni în jur:** trimis în mod avion fără Bluetooth, pleacă singur când pornești Bluetooth lângă alt telefon.

Dacă pasul 1 nu merge, uită-te în consolă după `mesh store write failed` sau `Ditto startup failed`.
