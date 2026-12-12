# mock-protocol · protocol mesh offline v1 (independent de Ditto)

Copie a prototipului dezvoltat separat (2026-12-12), adusă aici pentru evaluare. Nu este integrat în aplicația CrowdHops: folderul e autonom și nu modifică nimic altundeva în repo.

| Ce | Unde |
|---|---|
| Specificația protocolului (format binar, stări, cluster, model de amenințări) | `PROTOCOL-V1.md` |
| Sugestii de transport (BLE, LAN, Wi-Fi Direct, Multipeer, Wi-Fi Aware) | `TRANSPORTURI-SUGESTII.md` |
| Stare, probe fizice și defecte reparate | `STATUS-MESH.md` |
| Analiza demo-ului Ditto (martor) | `DITTO-DEMO.md` |
| Implementarea de referință Node, simulator, teste, vectori | `lab/src`, `lab/test`, `lab/scenarios`, `lab/vectors` |
| Verificatoare de compatibilitate Java / Swift | `lab/interop` |
| Nucleu Dart (byte-compatibil cu Node) | `lab/dart/mesh_core` |
| Aplicația Mesh Chat (Flutter, iOS + Android, BLE nativ) | `lab/flutter_app` |
| Telemetrie: contract BLE de transfer (TRANSFER-V1), colector macOS, import, dashboard offline cu replay | `telemetry/`, `Start-Mesh-Dashboard.command`, `STATUS-TELEMETRIE.md` |
| Instalare pe telefoane prin USB | `Instaleaza-Mesh.command`, `Instaleaza-lab_ios.command`, `Instaleaza-lab_android.command` |

## Verificare rapidă

```bash
cd mock-protocol/lab && npm test && node scenarios/bridge.js
cd dart/mesh_core && dart pub get && dart test
cd ../../flutter_app && flutter pub get && flutter test
```

## Note
- **Semnare iOS:** echipa Apple a fost golită în `ios/Runner.xcodeproj` (`DEVELOPMENT_TEAM = ""`). Setează-ți echipa în Xcode înainte de build pe telefon.
- **Date:** cheile din `lab/vectors`, din probe și din modul de test sunt sintetice și publice, doar pentru teste. Camera „Public” din aplicație are o cheie bine-cunoscută, la fel ca camera publică din demo-ul Ditto.
- Construcția criptografică trebuie revizuită de un criptograf înainte de utilizare reală.
