# Ghid de dezvoltare

Cum pornești proiectul, cum este organizat codul, cum rulezi testele și ce verifică fiecare.

## 1. Cerințe

| Pentru | Ai nevoie de |
|---|---|
| Aplicație, teste, versiunea web | Flutter (canalul stable, Dart 3.5 sau mai nou). Dezvoltat cu Flutter 3.50. |
| Android | Android SDK, Java 17. Android 8.0 (API 26) sau mai nou pe telefon. |
| iOS | macOS cu Xcode și CocoaPods, cont Apple Developer pentru instalarea pe telefon. |
| Laboratorul de protocol | Node.js 22.2 sau mai nou. Fără dependențe externe. |
| Regenerarea hărții | Python 3, cu `pycairo` și `Pillow`. |

Nu există chei, fișiere `.env` sau conturi de configurat.

## 2. Pornire rapidă

### În browser, fără telefon

```bash
cd app
flutter pub get
flutter run -d chrome
```

Aplicația pornește peste simulator: prieteni și mesaje demonstrative, pachete reale, criptate și semnate. Nu comunică cu telefoane.

### Pe un telefon

```bash
cd app
./run-device.sh            # listează telefoanele conectate
./run-device.sh <ID>       # compilează în mod release și pornește aplicația
```

Pe iPhone, deschide o dată `app/ios/Runner.xcworkspace` în Xcode și alege echipa de semnare. Pentru mai multe iPhone-uri la rând: `TEAM_ID=<echipa Apple> ./install-iphones.sh`.

### APK gata compilat

Fiecare `push` pe `main` publică `CrowdHops.apk` în secțiunea Releases a repository-ului, sub eticheta `latest`.

## 3. Opțiuni de compilare

Toate se dau cu `--dart-define=NUME=valoare`. Toate telefoanele dintr-un test trebuie compilate cu aceleași valori.

| Opțiune | Valori | Implicit | Efect |
|---|---|---|---|
| `MAP_REGION` | `bucuresti`, `costinesti` | `bucuresti` | Harta inclusă și punctul de referință al coordonatelor. |
| `TAP_TO_MOVE` | `true`, `false` | `true` | Atingerea hărții mută poziția proprie. Util la teste în interior; pune `false` pentru poziții doar din GPS. |
| `SHOW_HEATMAP` | `true`, `false` | `false` | Afișează harta de aglomerație. |

Exemplu:

```bash
flutter run --release -d <ID> --dart-define=MAP_REGION=costinesti --dart-define=TAP_TO_MOVE=false
```

## 4. Structura repository-ului

```
CrowdHops/
├── app/                    Aplicația Flutter (Android, iOS; web și desktop pe simulator)
│   ├── lib/                Codul Dart
│   ├── android/, ios/      Codul nativ: Bluetooth LE, GPS, busolă
│   ├── assets/             Plăcile de hartă, fonturile, imaginile
│   ├── test/               Testele aplicației și vectorii de test
│   └── tool/               Generatorul de hartă și generatorul cheii de organizator
├── packages/
│   └── mesh_core/          Nucleul protocolului mesh v1 (Dart), independent de aplicație
├── tools/
│   └── protocol-lab/       Implementarea de referință (Node), simulator, vectori, interop Java și Swift
├── landing/                Pagina de prezentare
├── presentation/           Sursa prezentării pentru juriu (PDF-ul este în rădăcină)
├── docs/                   Documentația
└── .github/workflows/      Compilare și teste automate
```

### Codul aplicației

```
app/lib/
├── main.dart               Rădăcina aplicației: construirea serviciului, navigarea între file
├── domain/                 Modele imuabile, geometrie, texte în română și engleză
│   ├── models.dart
│   ├── geo.dart
│   └── l10n.dart
├── services/
│   ├── mesh_service.dart   Contractul dintre interfață și backend
│   ├── offline_tile_provider.dart
│   └── local_push_bridge*.dart
├── backend/
│   ├── local_mesh_service.dart   Punctul central: pornire, oprire
│   ├── service/                  Comportamentul, câte un fișier pe subiect
│   ├── seed_snapshot.dart        Starea de dinaintea încărcării datelor proprii
│   ├── live_tuning.dart          Reglajele pentru pozițiile în timp real
│   ├── position_share.dart       Când merită trimisă o poziție
│   ├── protocol/wire_codec.dart  Octeții beaconului și ai pachetului
│   ├── routing/mesh_router.dart  Priorități, dubluri, limită de rată
│   ├── crypto/mesh_crypto.dart   Semnături și criptarea de grup la nivel de pachet
│   ├── storage/                  SQLite pe telefon, memorie în teste și pe web
│   └── transport/                Interfața de transport și implementările ei
├── crypto/                 Identitate, coduri QR, mesaje directe, cheia de grup, stocare securizată
└── ui/
    ├── screens/            Hartă, Radar, Chat, SOS, prima pornire
    ├── widgets/            Bara de sus, codul QR, profil, notificări, întâlnire
    └── theme/
```

Regulile de dependență: `ui` depinde doar de `services/mesh_service.dart` și de `domain`. `backend` nu importă nimic din `ui`. `packages/mesh_core` nu importă nimic din aplicație.

## 5. Teste

### Comenzi

```bash
cd app && flutter analyze && flutter test          # aplicația
cd packages/mesh_core && dart test                 # nucleul protocolului
cd tools/protocol-lab && npm test                  # implementarea de referință
cd tools/protocol-lab && node scenarios/bridge.js  # scenariul A–F
```

### Ce acoperă

| Suită | Ce verifică | Teste |
|---|---|---|
| `app/test/end_to_end_test.dart` | Aplicația întreagă pe trei telefoane legate în memorie prin protocolul mesh v1: mesaj direct printr-un străin, grup, livrare întârziată, poziții, SOS, mod invizibil, limita de rată. | 15 |
| `app/test/mini_backend_test.dart` | Codec, criptare, router, stocare și serviciul pe simulator. | 15 |
| `app/test/location_privacy_test.dart` | Poziția nu apare în beacon sau în antete; un prieten care retransmite nu este mutat; cheile greșite, străinii și pozițiile vechi nu schimbă nimic. | 12 |
| `app/test/security_fixes_test.dart` | Chei de grup diferite la fiecare instalare; alerte oficiale semnate cu altă cheie respinse; SOS verificat și dus de străini, SOS modificat sau falsificat respins. | 9 |
| `app/test/crypto_test.dart`, `crypto_vectors_test.dart` | Primitivele și vectorii de test comuni. | 21 |
| `app/test/contact_exchange_test.dart`, `group_invite_test.dart`, `key_vault_test.dart`, `local_mesh_qr_test.dart`, `group_conversation_id_test.dart` | Codurile QR, prietenia, grupurile, stocarea securizată. | 33 |
| `app/test/mesh_v1_start_test.dart` | Pornirea transportului: permisiuni refuzate, Bluetooth oprit, reîncercare. | 4 |
| `app/test/mesh_test.dart`, `radar_screen_test.dart`, `screen_fit_test.dart`, `sos_description_test.dart`, `heatmap_and_profile_test.dart`, `map_pack_test.dart` | Interfața: navigare, Radar, adaptarea la lățimea ecranului, SOS, harta inclusă. | 24 |
| `packages/mesh_core/test/` | Codec, criptare, stocare, motorul nodului, scenariul A–F, vectorii de compatibilitate cu Node. | 23 |
| `tools/protocol-lab/test/` | Implementarea de referință. | 31 |

La ultima rulare: 133 de teste trecute în aplicație, 23 în nucleu, 31 în laborator, 93 din 93 de verificări în scenariul A–F.

### Ce se verifică și unde

| Verificare | Local | CI | Pe telefoane |
|---|---|---|---|
| Analiză statică și teste Dart | Da | Da | — |
| Compilare web | Da | Da | — |
| Compilare Android (APK) | Doar cu Android SDK | Da | — |
| Compilare iOS | Doar pe macOS | Nu | — |
| Bluetooth LE între telefoane reale | Nu | Nu | Manual |

Codul nativ (Kotlin, Swift) nu are teste automate. Orice modificare a lui se confirmă pe telefoane.

### Ajutoare de test

| Fișier | Rol |
|---|---|
| `app/test/support/fake_mesh_v1.dart` | Leagă nuclee de protocol în memorie, legătură cu legătură, în locul Bluetooth. |
| `app/test/support/fake_mesh.dart` | Un transport care înregistrează tot ce trimite un telefon și îi poate livra pachete. |
| `app/test/support/demo_service.dart` | Serviciul real pe simulator, cu datele demonstrative, pentru testele de interfață. |

## 6. Integrare continuă

`.github/workflows/build-apk.yml` rulează la fiecare `push` pe `main` și la fiecare pull request către `main`:

1. `flutter analyze` și `flutter test`
2. testele nucleului de protocol
3. compilarea APK-ului Android în mod release
4. compilarea versiunii web
5. publicarea APK-ului în Releases (doar pe `main`)

## 7. Unelte

| Unealtă | Comandă | Rol |
|---|---|---|
| Generatorul de hartă | `python3 app/tool/render_map_tiles.py DIR SUD VEST NORD EST DATE.json` | Desenează plăcile de hartă (zoom 13–17) din extrase OpenStreetMap, fără server de plăci. Are nevoie de `pycairo` și `Pillow`. |
| Cheia organizatorului | `cd app && dart run tool/organizer_keygen.dart` | Generează perechea de chei pentru alertele oficiale. Cheia publică se pune în `kOrganizerPublicKeyHex`; cea privată rămâne în afara repository-ului. |
| Simulare la scară | `cd tools/protocol-lab && node scenarios/scale.js --n 100 --mode cluster --seed 1` | Rulează protocolul pe 100 de noduri în mișcare. |
| Vectorii protocolului | `cd tools/protocol-lab && node scenarios/vectors.js` | Regenerează `vectors/v1.txt`. |
| Prezentarea | `./presentation/build.sh` | Recompilează `CrowdHops-Prezentare.pdf` cu XeLaTeX. Capturile puse în `presentation/imagini/`, cu numele scrise în chenare, le înlocuiesc. |

## 8. Convenții

- **Limbi.** Codul și comentariile sunt în engleză. Documentația și textele din interfață sunt în română; interfața are și engleză.
- **Secrete.** Nicio cheie privată și niciun fișier `.env` nu intră în git. Cheia privată a organizatorului stă doar la organizator.
- **Formate.** Orice schimbare a octeților unui pachet se face împreună cu specificația din `docs/protocol/` și cu vectorii de test.
- **Transport.** Backendul nu apelează niciodată direct Bluetooth; trece prin `MeshTransport`.
- **Interfață.** Ecranele nu criptează, nu stochează și nu construiesc pachete; apelează `MeshService`.

### Cum adaugi un tip de pachet

1. Adaugă tipul în `PacketType` (`app/lib/domain/models.dart`), la sfârșit, ca să nu schimbi codurile existente.
2. Adaugă codarea și decodarea corpului în `WireCodec`.
3. Dacă este semnat, adaugă-l în `WireMeshPacket.requiresSignature` și alege cu ce cheie se verifică, în `backend/service/inbound.dart`.
4. Tratează-l în `_applyDecodedPacketToState`.
5. Descrie-l în `docs/protocol/app-packets.md` și adaugă un test.

### Cum adaugi un transport

1. Implementează `MeshTransport` (`app/lib/backend/transport/mesh_transport.dart`).
2. Alege-l în `main.dart`, unde este construit serviciul.
3. Rulează `end_to_end_test.dart` peste el, cu un înlocuitor în memorie al radioului.

## 9. Declarații

### Biblioteci

| Bibliotecă | Rol |
|---|---|
| Flutter | Interfața și baza comună pentru Android și iOS |
| `cryptography` | Ed25519, X25519, AES-256-GCM, HKDF, HMAC |
| `flutter_map`, `latlong2` | Afișarea hărții |
| `sqflite`, `sqflite_common_ffi`, `path` | Stocarea locală |
| `flutter_secure_storage` | Keychain și Keystore |
| `mobile_scanner`, `qr_flutter` | Scanarea și afișarea codurilor QR |
| `permission_handler`, `path_provider` | Permisiuni și foldere ale aplicației |

### Date

- Harta este desenată din date © contribuitorii OpenStreetMap, sub licența ODbL.
- Fontul Inter Tight este distribuit sub SIL Open Font License.
- Testele și simulările folosesc doar date sintetice.

### Unelte AI

Asistenți de programare bazați pe AI au fost folosiți la scrierea codului, a testelor și a documentației: Claude Code (Anthropic) și Codex (OpenAI). Aplicația nu trimite niciun fel de date către un serviciu AI și nu are nevoie de internet.
