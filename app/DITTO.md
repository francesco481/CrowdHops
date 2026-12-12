# Test local Ditto pe două telefoane

Din acest director, cu Flutter stable și un SDK Dart compatibil cu pubspec.lock, rulează `flutter doctor -v`, `flutter pub get`, `flutter analyze` și `flutter test`.

- iOS — activează Developer Mode, conectează prin USB și acceptă Trust. Deschide `ios/Runner.xcworkspace` și selectează Runner → Signing & Capabilities → echipa ta. Dacă identificatorul ro.crowdhops.app este ocupat, alege unul unic.
- Android — activează USB debugging și autorizează Mac-ul. Pentru un APK local, build-ul release folosește semnătura de debug a proiectului.

Rulează `flutter devices`, apoi `./run-device.sh ID` pentru fiecare telefon fizic. Scriptul folosește implicit `../../demoapp-chat/.env`. Pentru altă cale, setează DITTO_ENV_FILE. Folosește doar un fișier dedicat cu DITTO_DATABASE_ID, DITTO_DEVELOPMENT_TOKEN și DITTO_SERVER_URL. Tokenul de dezvoltare este inclus în aplicația compilată. Folosește build-ul doar pentru test intern.

La prima lansare lasă internetul activ și acordă permisiunile. Închide DittoChat pe dispozitivele din test ca să nu numeri și alte instanțe Ditto. Verifică bara de sus pe ambele telefoane. Cu două instanțe în aceeași rețea mesh, fiecare ar trebui să vadă un peer. Repetă cu mod avion și doar Bluetooth activ, apoi dezactivează Bluetooth pe unul și așteaptă actualizarea grafului.

Indicatorul numără peer-ii la distanță din graful Presence, inclusiv conexiunile indirecte. Nu confirmă transportul BLE sau livrarea mesajelor. Chatul, SOS și restul datelor din MockMeshService rămân simulate.
