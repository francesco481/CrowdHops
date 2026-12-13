# ARCHITECTURE.md — `app/lib/backend/`

On-device serverless backend implementing `MeshService`.

## Internal Structure
- **`local_mesh_service.dart` & `service/` mixins:** `LocalMeshService` wires lifecycle and composes behavior across single-topic mixins:
  - `state.dart`: Key material, `_qrContacts`, `_groupSquadKeys`, position slots/timestamps, snapshot construction.
  - `identity.dart`: Key initialization, `KeyVault` restore, E2EE setup.
  - `friends.dart`: QR pairing, 1-scan `friendHandshake` broadcast/accept, signed mutual `unfriend`.
  - `groups.dart`: Group creation, QR invite/join, signed `groupLeave` (with auto-delete when 1 member remains), admin-only `groupDelete`.
  - `positions.dart`: Throttled encrypted group/DM position publishing, Ghost Mode location wipe (`publishGhostLocationWipe`), replay protection.
  - `messages.dart`: Sending E2EE DMs/group chat/quick statuses, Smart Meeting proposals, unread tracking, system push dispatch.
  - `sos.dart`: Ed25519-signed `PacketType.sos` (`QoSPriority.criticalP0`) with optional description and medical card.
  - `inbound.dart` & `outbound.dart`: Signature verification, deduplication, AEAD decryption, state mutation, and priority-queued store-carry-forward flushing.
  - `zones.dart` & `profile.dart`: Crowd density estimation from neighbor beacons/pulses, onboarding, battery role switching (`computeRelayRole`), and full wipe-and-rekey on rename.
- **Protocol, Crypto & Routing:**
  - `protocol/wire_codec.dart`: Binary encoding for 18-byte `BeaconFrame` and `WireMeshPacket`.
  - `crypto/mesh_crypto.dart`: Ed25519 signing/verification, AES-256-GCM squad encryption, ephemeral ID derivation.
  - `routing/mesh_router.dart`: 4-level QoS queue (`P0`–`P3`), 4096-ID dedup cache, Trickle suppression, rate limiting, and `Sparse` vs `UltraDense` regime policies.
  - `position_share.dart` & `live_tuning.dart`: Movement/heartbeat position throttle and production router/rate defaults.
- **Storage & Transport:**
  - `storage/`: `LocalMeshStore` with `SqliteMeshStore` (v3 schema tracking `is_ghost` & `position_updated_ms` on `friends`, plus `outbound_queue`, `seen_ids`, `messages`, `conversations`) and `InMemoryMeshStore`.
  - `transport/`: `MeshTransport` interface implemented by `MeshV1Transport` (wrapping `packages/mesh_core` + `MeshV1BleLinks` + `GnssSource`) and `LoopbackSimTransport`.
