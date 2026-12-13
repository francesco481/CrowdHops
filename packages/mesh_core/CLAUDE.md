# CLAUDE.md — `packages/mesh_core/`

Rules for the pure-Dart `mesh v1` protocol package (`packages/mesh_core/`).

## Conventions
- **Zero Flutter / UI Dependencies:** `pubspec.yaml` depends only on `cryptography`. Do not import `flutter`, `dart:ui`, or app-level domain models here.
- **Byte-for-Byte Parity with `tools/protocol-lab/`:** Any change to binary framing (`codec.dart`), Bloom summaries (`summary.dart`), custody/tombstone logic (`node.dart`), or store invariants (`store.dart`) must match `tools/protocol-lab/src/*.js` and pass `vectors_test.dart`.
- **Opaque Payloads:** `MeshNode` routes and replicates opaque byte envelopes inside a carrier group without inspecting application payloads (`SquadChat`, `DmCipher`, `Sos`, etc.).

## Verification
```bash
cd packages/mesh_core && dart test
```
