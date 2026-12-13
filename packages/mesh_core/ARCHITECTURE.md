# ARCHITECTURE.md — `packages/mesh_core/`

Transport-agnostic, pure-Dart implementation of the CrowdHops **mesh v1** delay-tolerant protocol (`docs/protocol/mesh-v1.md`).

## Modules (`lib/src/`)
- **`node.dart`**: Core `MeshNode` state machine handling incoming/outgoing envelopes, `SUMMARY`/`WANT`/`HAVE`/`ACK` exchange, custody tracking, SOS-cancel tombstone TTL expiry, relay election hysteresis, and urgent Bloom probing.
- **`codec.dart` & `crypto.dart`**: Wire serialization/deserialization for protocol envelopes and link frames + SHA-256 / HKDF / AEAD primitives matching `tools/protocol-lab`.
- **`store.dart`**: In-memory/journal envelope store with epoch & `lastChangeS` tracking for memoized Bloom summaries and priority-ordered drains.
- **`summary.dart`**: Compact Bloom-filter inventory exchange and segmented frame handling across constrained BLE MTUs.
- **`cluster.dart`**: Neighbor discovery, `HELLO` liveness, and opt-in mobile relay election logic.
- **`sim.dart`, `transport_tcp.dart`, `telemetry.dart`, `bin/lan_probe.dart`**: Simulation harness, TCP LAN transport for multi-device desktop/LAN probes, and protocol metrics.
