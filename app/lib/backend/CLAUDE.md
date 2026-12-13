# CLAUDE.md — `app/lib/backend/`

Rules for `LocalMeshService`, routing, wire serialization, SQLite persistence, and mesh transport bindings.

## Conventions
- **Never Leak Coordinates in Clear:**
  - `BeaconFrame` and `WireMeshPacket.geoHint` must always use `_hiddenGeo` (`kGhostCoordSentinel`), except inside signed `PacketType.sos`.
  - When `me.ghostMode == true`, never transmit real coordinates; entering Ghost Mode cancels pending position timers, overwrites active transport position slots, and broadcasts an `isGhost: true` wipe packet.
- **Async Snapshot Safety (`service/` mixins):** Never hold a stale local copy of `_snapshot` across an `await`; read/update `_snapshot` atomically after `await` calls, and guard against `_disposed` and `_rekeyEpoch` changes.
- **Wire Codec & Packet Sizing:** Keep packet sizes within BLE transport caps (unsigned `<= 180` B, signed `<= 280` B). Verify round-trips via `app/test/crypto_vectors_test.dart` and `app/test/mini_backend_test.dart`.
- **Platform Separation:** Never import `mesh_v1_transport.dart` (uses `dart:io`) unconditionally; always resolve via `mesh_v1_factory.dart`. Same for SQLite via `local_store_factory.dart`.
