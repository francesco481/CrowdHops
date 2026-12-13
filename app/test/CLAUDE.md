# CLAUDE.md — `app/test/`

Rules for unit, E2E mesh, crypto vector, and widget tests in `app/test/`.

## Conventions
- **Fast & Deterministic:** Use `InMemoryMeshStore` or temp-dir SQLite (`sqflite_common_ffi` in `support/fake_mesh.dart`) and `RecordingTransport` / `FakeMeshV1` — never rely on real clocks, network, or hardware BLE.
- **No Unbounded Pumps:** When testing widgets with `micro_interactions.dart`, ensure animations settle within finite durations (`<= 850ms`) so `tester.pumpAndSettle()` always finishes.
- **Preserve Shared Vector Tests:** Never alter test expectations in `crypto_vectors_test.dart` (`vectors/crypto.json`) to make code pass; fix the implementation instead.
- **Dispose Services:** Always register `addTearDown(service.dispose)` or call `dispose()` explicitly to avoid leaked timers/SQLite handles across tests.
