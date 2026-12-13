# ARCHITECTURE.md — CrowdHops System Overview

CrowdHops is a **serverless, offline-first festival mesh & safety application**. When cellular networks saturate at large events, phones running CrowdHops form a Bluetooth Low Energy (BLE) delay-tolerant mesh (`mesh v1`) to share encrypted friend locations, messages, and signed emergency SOS alerts hop-by-hop.

## High-Level Component Architecture

```
+-------------------------------------------------------------------+
|  UI Layer (app/lib/ui/, app/lib/main.dart)                        |
|  Map · Radar · Chat & Vibe · SOS · QR Friends/Groups · Profile    |
+---------------------------------+---------------------------------+
                                  | MeshSnapshot + Commands
+---------------------------------v---------------------------------+
|  Service Contract & Domain (app/lib/services/, app/lib/domain/)   |
|  MeshService · L10n · Geo · Models · OfflineMapPack               |
+---------------------------------+---------------------------------+
                                  |
+---------------------------------v---------------------------------+
|  On-Device Backend (app/lib/backend/, app/lib/crypto/)            |
|  LocalMeshService · MeshRouter · WireCodec · DmCipher · Sqlite    |
+---------------------------------+---------------------------------+
                                  | MeshTransport
        +-------------------------+-------------------------+
        v                                                   v
+-----------------------------+               +---------------------+
| MeshV1Transport + mesh_core |               | LoopbackSimTransport|
| (packages/mesh_core)        |               | (Web / Unit Tests)  |
+--------------+--------------+               +---------------------+
               | Platform Channels / GATT
+--------------v----------------------------------------------------+
|  Native Radio & Sensors (app/android/, app/ios/)                  |
|  MeshV1Ble (GATT Links) · GNSS (GPS_PROVIDER / CoreLocation)      |
+-------------------------------------------------------------------+
```

## Supporting Packages & Tools
- **`packages/mesh_core/`**: Transport-independent store-carry-forward engine (`MeshNode`), Bloom summaries, custody tracking, segmentation, and relay election.
- **`tools/protocol-lab/`**: Byte-identical Node.js reference engine (`src/node.js`) + network scale scenarios + Java/Swift crypto interop checks.
- **`landing/`**: Zero-dependency static site presenting the project, offline architecture, and organizer budget calculator.
- **`docs/`**: Full architecture (`docs/architecture.md`), wire specs (`docs/protocol/`), threat model (`docs/security.md`), and developer guide (`docs/development.md`).

## Key Data Flows
1. **Identity & Trust:** Fresh installs generate Ed25519 + X25519 keys stored in Keychain/Keystore (`KeyVault`). Renaming wipes friends/groups and rotates cryptographic keys.
2. **1-Scan QR Pairing:** Scanning a friend's QR saves their public identity and sends a `PacketType.friendHandshake`; the peer confirms via a popup displaying a matching 8-digit safety code.
3. **Encrypted Location Updates:** Station/move throttling (`PositionShareThrottle`) seals coordinates for the group (`MeshCrypto`) and each 1-to-1 friend (`DmCipher`) inside replaceable transport state slots.
4. **Signed SOS (`QoSPriority.criticalP0`):** Only packet with clear `geoHint`; signed with Ed25519 + public key embedded so any nearby CrowdHops device can verify, relay, and display rescue details.
