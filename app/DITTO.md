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

## De verificat pe telefoane

Partea de mai sus e testată doar cu telefoane simulate (`flutter test`). Nimeni nu a rulat-o încă pe un telefon. Înainte de `main`, cu mod avion și doar Bluetooth pornit:

1. **Două telefoane:** fiecare își pune numele, apoi își scanează reciproc codul QR de prieten. Un mesaj privat ajunge în ambele sensuri.
2. **Poziția:** pe hartă apare prietenul. Mergi 20 m; punctul lui se mută în cel mult un minut.
3. **Grup:** unul creează un grup și arată invitația QR, celălalt o scanează. Mesajele ajung în ambele sensuri, în același grup.
4. **Trei telefoane, A–B–C (testul T5):** A și C sunt prieteni, B e străin. A și C stau prea departe ca să se vadă direct, B e la mijloc. Mesajul de la A ajunge la C, iar pe B nu apare nimic.
5. **SOS:** apăsat pe A, apare pe telefonul prietenului.
6. **GPS:** poziția proprie se mișcă pe hartă. Dacă nu, vezi permisiunea de localizare.

Dacă pasul 1 nu merge, uită-te în consolă după `mesh store write failed` sau `Ditto startup failed`.
