# Laborator · protocol mesh v1 (independent de Ditto)

Rulează fără Ditto, cont cloud sau internet. Folosește doar date sintetice: cheile din vectori și din probă sunt fixe, publice și **doar pentru teste**. Specificația este în [`../PROTOCOL-V1.md`](../PROTOCOL-V1.md), iar rezultatele în [`../REZULTATE.md`](../REZULTATE.md).

| Director | Conținut |
|---|---|
| `src/` | Referința Node (≥ 22.2, fără dependențe): `codec`, `crypto`, `store` (jurnal fsync + CRC), `summary` (Bloom + amprente), `cluster`, `node` (motor), `sim/` (simulator determinist, mobilitate) |
| `test/` | 30 de teste `node:test` |
| `scenarios/` | `bridge.js` (punte A–B–C ↔ D–E–F), `scale.js` (100/500/1000 noduri), `vectors.js`, `lan-probe.js` (TCP) |
| `vectors/v1.txt` | vectori de compatibilitate |
| `interop/` | verificatoare Java (JCA, calea Android) și Swift (CryptoKit, calea iOS) |
| `dart/mesh_core/` | port Dart byte-compatibil: aceleași teste, simulatorul, transportul TCP, `bin/lan_probe.dart` |
| `flutter_app/` | **o singură aplicație Flutter pentru iOS și Android** (`mesh_probe`), peste `mesh_core` |

## Comenzi

```bash
cd investigatie/lab
npm test                                  # 30 teste Node            → cod 0
node scenarios/bridge.js                  # scenariul de punte (93 verificări) → cod 0
node scenarios/vectors.js                 # regenerează vectors/v1.txt (determinist)
java interop/java/Interop.java vectors/v1.txt interop/java/out.txt && node scenarios/vectors.js --check interop/java/out.txt
swift interop/swift/Interop.swift vectors/v1.txt interop/swift/out.txt && node scenarios/vectors.js --check interop/swift/out.txt
node scenarios/scale.js --n 100 --mode cluster --seed 1          # o rulare la scară
node scenarios/scale.js --batch 100 --seeds 1,2,3 --pos 30 --out results/x.json

cd dart/mesh_core && dart test            # 16 teste Dart, inclusiv vectorii și puntea → cod 0

# probă LAN între două implementări/dispozitive (port TCP 47800)
node scenarios/lan-probe.js --role F --listen 47800
dart run dart/mesh_core/bin/lan_probe.dart --role A --connect <IP>:47800 --count 10

cd flutter_app && flutter test && flutter build apk --debug && flutter build ios --debug --no-codesign
```

## Proba pe două telefoane (aceeași aplicație)

1. Instalează `flutter_app` pe ambele telefoane: iPhone (A) și Samsung (F). Pune-le pe aceeași rețea Wi-Fi, fără internet sau cu internetul oprit, fără izolare între clienți.
2. Pe F: identitatea **F**, apoi **Pornește**, apoi **Ascultă pe 47800**. Notează IP-ul afișat.
3. Pe A: identitatea **A**, apoi **Pornește**. Introdu `IP_F:47800` și apasă **Conectează**, apoi **Trimite 10 mesaje PROBA**.
4. Criteriu: F afișează 10 mesaje cu 0 dubluri, iar A afișează 10/10 confirmări și p50-ul lor. Repetă după repornirea ambelor aplicații: mesajele rămân, fără dubluri.
5. iOS cere permisiunea de rețea locală (`NSLocalNetworkUsageDescription`). Fără ea, conexiunea eșuează.

**Încă neimplementat:** transport BLE și descoperire automată (mDNS/UDP). Ambele se adaugă pe aceeași interfață `linkUp/receive/pull/linkDown`. Cheile sunt deocamdată în fișierul aplicației, nu în Keychain/Keystore. Nu distribui build-urile în afara echipei.
