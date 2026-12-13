# ARCHITECTURE.md — `app/test/`

Comprehensive automated test suite (`176` passing tests) covering crypto, wire codecs, multi-hop mesh routing, offline SQLite persistence, privacy invariants, and Flutter UI.

## Test Groups
- **Crypto & Vectors:** `crypto_test.dart`, `crypto_vectors_test.dart` (`vectors/crypto.json`), `key_vault_test.dart`, `contact_exchange_test.dart`, `group_invite_test.dart`, `group_conversation_id_test.dart`, `security_fixes_test.dart`.
- **Protocol & End-to-End Mesh (`support/fake_mesh.dart`, `support/fake_mesh_v1.dart`):**
  - `end_to_end_test.dart`: Multi-hop DM/group delivery through strangers, DTN store-carry-forward, SOS P0 delivery, restart reconnects, Ghost Mode location wipe, router budget tuning.
  - `location_privacy_test.dart`: Clear-beacon privacy checks, `PositionShareThrottle`, Ghost Mode SQLite wipe across restarts, Smart Meeting active-participant filtering.
  - `mini_backend_test.dart`, `local_mesh_qr_test.dart`, `mesh_v1_start_test.dart`, `local_push_bridge_native_test.dart`.
- **UI & Widget Tests:**
  - `mesh_test.dart`, `radar_screen_test.dart`, `sos_description_test.dart`, `heatmap_and_profile_test.dart`, `screen_fit_test.dart` (iPhone SE 1st gen), `micro_interactions_test.dart`, `ui_chat_keyboard_test.dart`, `map_pack_test.dart`.
