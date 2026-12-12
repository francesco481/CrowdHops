# STATUS-MESH (rol Claude: telefon, protocol, simulator)

Actualizat: 2026-12-12. Rolul Codex2 (telemetrie) are fișierul propriu: STATUS-TELEMETRIE.md.

## Etapa curentă: §8.1 BLE ONLY + jurnal §9 — implementat, build OK, probă radio neexecutată

| Pas §8.1 | Stare | Verificare |
|---|---|---|
| BLE nativ iOS (CoreBluetooth central+periferic, flux, backoff+jitter, restaurare) | implementat (`ios/Runner/AppDelegate.swift`) | `flutter build ios` cod 0 |
| BLE nativ Android (GATT server+client, advertiser, scanner, MTU 517, o operație în zbor) | implementat (`MeshBle.kt`) | `flutter build apk --release` cod 0 |
| Transport Dart + eliminare legături duble | `lib/ble_transport.dart` | analiză OK; **neexecutat radio** |
| Identitate în Keychain/Keystore, chei de grup cifrate local, mod TEST izolat | `lib/app_state.dart` | test unitar cheie locală (mesh_core) |
| Asociere QR offline + ROSTER semnat (tip 7, Node+Dart) | implementat | `npm test` 31/31, `dart test` 21/21 |
| Jurnal §9 JSONL (segmentat, retenție, crash) + export | `mesh_core/lib/src/telemetry.dart` | 3 teste, cod 0 |
| Instalator | `Instaleaza-Mesh.command [all|ios|android|check]`, `Instaleaza-lab_ios.command`, `Instaleaza-lab_android.command` | Android: instalat ✓. iPhone: **blocat** — eroare 3002, profil Apple gratuit = max 3 aplicații dev per iPhone |


## Revizie UX (cerută): „Mesh Chat”, ca demo-ul Ditto, pe protocolul nostru
- O cameră **Public** comună tuturor (cameră deschisă: cheia publică a expeditorului în textul cifrat, semnătură verificată; Node+Dart, test `cameră deschisă`). Fără asociere, fără moduri TEST.
- Nume la prima pornire; mesh BLE pornește automat; bară de stare (verde/portocaliu/roșu + Reîncearcă); bule cu bife salvat / în rețea / primit de N; ecran Rețea (graf direct vs. prin releu, trafic, confirmare mediană, export jurnal §9).
- Build release Android și iOS: cod 0. Instalat pe iPhone: ✓. Android: deconectat la momentul build-ului — rulează `Instaleaza-lab_android.command`.
- `dart test` 22/22, `npm test` 31/31, `flutter test` 1/1. **Probă radio între telefoane: neexecutată** (necesită ≥2 telefoane cu aplicația nouă).

## Probă fizică P1 (2026-12-12 18:00) — iPhone (iOS 27) ↔ Samsung (Android 16), doar BLE
- Legătură GATT reală: MTU 517 negociat, notificări/scrieri OK în ambele sensuri (jurnal nativ `MeshBle`, fără adrese).
- Chat în camera Public: mesaje în ambele sensuri, stare „primit de 1” (confirmare semnată). Un mesaj rămas „salvat” la 17:57 a fost livrat automat după repornire (stocare + retransmitere).
- Defecte găsite și reparate: (1) conexiune dublă (central+periferic spre același telefon) numărată ca 2 telefoane și lăsând cereri pe legătura abandonată → închidere legături fără HELLO după 8 s, Android nu mai deschide a doua conexiune, numărare pe ID efemer; (2) blocaj de trimitere când stratul nativ nu confirmă golirea cozii → plasă de 300 ms.
- Încă neexecutat: iPhone–iPhone, 3 telefoane cu releu, fundal/ecran blocat, măsurători p50/p95 cu jurnalele exportate.

## Implementat și verificat (înainte de §7–10)
| Componentă | Verificare | Cod ieșire |
|---|---|---|
| Referința Node `lab/src` | `npm test` 30/30 | 0 |
| Scenariul de punte | `node scenarios/bridge.js` 93/93 | 0 |
| Port Dart `lab/dart/mesh_core` | `dart test` 16/16, plic identic cu Node | 0 |
| Interop Java / Swift | `java …Interop.java`, `swift …Interop.swift` + `vectors.js --check` | 0 |
| Probă TCP Node↔Dart (loopback) | 10/10 afișate, 10/10 confirmări, 0 dubluri, ambele sensuri | 0 |
| Flutter `mesh_probe` | `flutter test`, `build apk --debug`, `build ios --debug --no-codesign` | 0 |
| Simulare 100 noduri (poz. 0/5/30 s, 3 semințe, 3 moduri) | `results/scale-n100-*.json` | 0 |
| Simulare 500/1000 | **eșuat**: heap Node epuizat (cod 134); de reluat cu heap mărit | 134 |

## Netestat
Totul radio: nicio probă fizică încă (chat BLE A↔F, iPhone–iPhone, 3 telefoane). Exportator BLE conform telemetry/TRANSFER-V1.md: de implementat.

## Cereri de integrare către Codex2
- Aștept `telemetry/TRANSFER-V1.md` pentru exportatorul BLE. Până atunci, exportul este fișier JSONL (§9).
