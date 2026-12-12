# Test local Ditto pe două telefoane

Din acest director, cu Flutter stable și un SDK Dart compatibil cu pubspec.lock, rulează `flutter doctor -v`, `flutter pub get`, `flutter analyze` și `flutter test`.

- iOS — activează Developer Mode, conectează prin USB și acceptă Trust. Deschide `ios/Runner.xcworkspace` și selectează Runner → Signing & Capabilities → echipa ta. Dacă identificatorul ro.crowdhops.app este ocupat, alege unul unic.
- Android — activează USB debugging și autorizează Mac-ul. Pentru un APK local, build-ul release folosește semnătura de debug a proiectului.

Rulează `flutter devices`, apoi `./run-device.sh ID` pentru fiecare telefon fizic. Scriptul folosește implicit `../../demoapp-chat/.env`. Pentru altă cale, setează DITTO_ENV_FILE. Folosește doar un fișier dedicat cu DITTO_DATABASE_ID, DITTO_DEVELOPMENT_TOKEN și DITTO_SERVER_URL. Tokenul de dezvoltare este inclus în aplicația compilată. Folosește build-ul doar pentru test intern.

La prima lansare lasă internetul activ și acordă permisiunile. Închide DittoChat pe dispozitivele din test ca să nu numeri și alte instanțe Ditto. Verifică bara de sus pe ambele telefoane. Cu două instanțe în aceeași rețea mesh, fiecare ar trebui să vadă un peer. Repetă cu mod avion și doar Bluetooth activ, apoi dezactivează Bluetooth pe unul și așteaptă actualizarea grafului.

Indicatorul numără peer-ii la distanță din graful Presence, inclusiv conexiunile indirecte.

## Ce trece prin Ditto

Pe telefon, aplicația folosește întotdeauna `DittoMeshTransport`: mesajele, pozițiile, SOS-ul și beacon-urile sunt documente Ditto în colecțiile `ch_packets` și `ch_beacons`. Un build fără `.env` nu trece pe alt transport: scrie `Ditto · neconfigurat` în bara de sus și nu trimite nimic. Pe web și desktop rulează simulatorul.

Tot ce ajunge în Ditto este deja criptat sau semnat de aplicație. Orice telefon cu aplicația primește toate documentele și le dă mai departe, dar le poate citi doar cine are cheia:

| Ce | Cine citește |
|---|---|
| Mesaj privat | doar prietenul adăugat prin QR |
| Mesaj de grup | doar cine a intrat în grup prin QR |
| Poziția exactă | prietenii adăugați prin QR |
| Beacon | oricine; conține doar zona, nu poziția |
| SOS | oricine: poartă cheia publică a expeditorului, deci orice telefon îi verifică semnătura |

## Ce scrie în bara de sus

| Text | Ce înseamnă |
|---|---|
| `Mesh · N vizibile` | Ditto e pornit; N telefoane în rețea |
| `Ditto · neconfigurat` | build fără `.env`; nu se trimite nimic |
| `Eroare autentificare` | prima pornire fără internet, sau token greșit |
| `Verifică permisiunile` | Bluetooth sau rețea locală refuzate |

Setările stau în `app/.env` (copiază `app/.env.template`; fișierul nu ajunge în git). `./run-device.sh ID` îl folosește singur. Pentru Android de pe Windows/Linux: `flutter run --release -d ID --dart-define-from-file=.env`.

## Opțiuni la build

| Opțiune | Implicit | Ce face |
|---|---|---|
| `MAP_REGION=costinesti` | `bucuresti` | harta și centrul ei: Romexpo sau Costinești. Toate telefoanele trebuie să aibă aceeași hartă. |
| `TAP_TO_MOVE=false` | `true` | o atingere pe hartă mută poziția proprie (util în interior, fără GPS). Următoarea citire GPS o înlocuiește. |
| `SHOW_HEATMAP=true` | `false` | harta de aglomerație, desenată din date demo |
| `MESH_TRANSPORT=native` | `ditto` | transportul propriu al lui Francesco: BLE GATT comun pentru Android și iPhone, plus Multipeer/Nearby. `MESH_TRANSPORT=native ./run-device.sh ID`. În bara de sus scrie `Radio propriu · N în jur`. |

Se adaugă cu `--dart-define=NUME=valoare`.

## Poziția și busola

- Poziția pleacă la fiecare mișcare de cel puțin 2 m, cel mult o dată pe secundă, și la circa 10 secunde când stai pe loc.
- Fără o poziție cunoscută (GPS fără semnal și nicio atingere pe hartă) telefonul nu își trimite poziția. La prieten, radarul scrie „Se așteaptă locația prietenului”; pe hartă rămâne desenat la poziția celui care se uită, până sosește poziția reală.
- Radarul folosește busola telefonului pentru direcția spre prieten. Ține telefonul orizontal; fără busolă scrie „Busola nu este disponibilă”.
- Plăcile hărții București se desenează local cu `tool/render_map_tiles.py`, din date OpenStreetMap (© OpenStreetMap contributors, ODbL).

## De verificat pe telefoane

La testul pe telefoane din 12 decembrie au mers prietenia prin QR, mesajele private, grupurile și SOS-ul. De reverificat după schimbările de mai sus, cu mod avion și doar Bluetooth pornit:

1. **Două telefoane:** fiecare își pune numele, apoi își scanează reciproc codul QR de prieten. Un mesaj privat ajunge în ambele sensuri.
2. **Poziția:** pe hartă apare prietenul, la Romexpo. Mergi 20 m; punctul lui se mută în câteva secunde și nu mai dispare de pe hartă.
3. **Grup:** unul creează un grup și arată invitația QR, celălalt o scanează. Mesajele ajung în ambele sensuri, în același grup.
4. **Trei telefoane, A–B–C (testul T5):** A și C sunt prieteni, B e străin. A și C stau prea departe ca să se vadă direct, B e la mijloc. Mesajul de la A ajunge la C, iar pe B nu apare nimic.
5. **SOS:** apăsat pe A, apare pe celelalte telefoane în canalul oficial, cu distanța, direcția, coordonatele și fișa medicală.
6. **Mesaj fără nimeni în jur:** trimis în mod avion fără Bluetooth, pleacă singur când pornești Bluetooth lângă alt telefon.

Dacă pasul 1 nu merge, uită-te în consolă după `mesh store write failed` sau `Ditto startup failed`.
