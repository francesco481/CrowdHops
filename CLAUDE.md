# CLAUDE.md — CrowdHops (Repository Root)

Rules and context for contributors and AI coding agents working anywhere in **CrowdHops**.

## Core Invariants (Never Break)
1. **100% Offline at Runtime:** CrowdHops must work in Airplane Mode with zero internet. Never add HTTP/CDN calls, external map tile servers, analytics SDKs, or cloud auth to `app/`.
2. **End-to-End Privacy by Default:**
   - Coordinates never leave the phone in clear inside BLE beacons or packet headers (`kGhostCoordSentinel`), **except** inside an explicitly triggered, Ed25519-signed `PacketType.sos`.
   - Ghost Mode (`ghostMode`) sends no position updates, wipes the user's last known location on friends (`isGhost`), and excludes Ghost participants from Smart Meeting calculations.
3. **Top-Down Layering:** `app/lib/ui/` depends only on `app/lib/services/mesh_service.dart` and `app/lib/domain/`. `app/lib/backend/` depends only on `MeshTransport`, never directly on UI widgets. `packages/mesh_core/` knows nothing about Flutter or CrowdHops app semantics.
4. **Protocol Parity (`mesh_core` ↔ `protocol-lab`):** Any wire format, crypto, summary, or state-machine change in `packages/mesh_core/` must remain byte-for-byte compatible with `tools/protocol-lab/` and pass shared test vectors (`app/test/crypto_vectors_test.dart`, `tools/protocol-lab/vectors/v1.txt`).

## Repository Map
- `app/` — Cross-platform Flutter app (Android, iOS, Web simulator).
- `packages/mesh_core/` — Pure-Dart offline DTN `mesh v1` protocol core.
- `tools/protocol-lab/` — Node.js reference implementation, simulator, and interop vectors.
- `landing/` — Static presentation / landing website (`index.html`, `qrcode.js`).
- `docs/` — Project documentation in Romanian (`architecture.md`, `protocol/`, `security.md`, `development.md`, `user-guide.md`).

## Verification Commands
```bash
# Flutter app tests + static analysis
cd app && flutter test && flutter analyze --no-fatal-infos

# Pure-Dart protocol core tests
cd packages/mesh_core && dart test

# Node.js protocol reference tests
cd tools/protocol-lab && npm test
```

## Subfolder Guides
Most important subdirectories contain their own `CLAUDE.md` (local rules & commands) and `ARCHITECTURE.md` (module internals & data flow). Read the local files before editing in that directory.
