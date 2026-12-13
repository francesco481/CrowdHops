# ARCHITECTURE.md — `app/`

The `app/` directory is the main Flutter client targeting Android, iOS, and Web (simulator mode).

## Directory Layout
- **`lib/main.dart`**: Root `CrowdHopsRoot` widget, lifecycle observer (`didChangeAppLifecycleState`), 4-tab shell (`MapScreen`, `RadarScreen`, `ChatScreen`, `SosScreen`), QR modal wiring, and 1-scan friend request popup.
- **`lib/ui/`**: Presentation layer (screens, bottom sheets, theme, reusable animated widgets).
- **`lib/services/`**: Abstract `MeshService` contract, `OfflineMapPack` asset tile provider, and conditional local push bridge.
- **`lib/domain/`**: Immutable `MeshSnapshot` models (`FriendNode`, `Conversation`, `MeshMessage`, `SosState`, etc.), geo math / Smart Meeting scoring (`geo.dart`), and RO/EN localization (`l10n.dart`).
- **`lib/crypto/`**: High-level E2EE primitives (`DmCipher`, `SquadKey`, `ContactCode`, `GroupInviteCode`, `KeyVault`).
- **`lib/backend/`**: Concrete `LocalMeshService`, `MeshRouter`, `WireCodec`, SQLite persistence, and `MeshV1Transport` / `LoopbackSimTransport`.
- **`android/` & `ios/`**: Native BLE GATT mesh transport (`MeshV1Ble`), Android foreground keep-alive service (`MeshKeepAliveService`), GNSS, and magnetometer compass streams.
- **`assets/`**: Bundled InterTight fonts, logo, and Romexpo offline OpenStreetMap tiles (`13`–`17` zoom levels).
- **`test/` & `tool/`**: Unit, E2E mesh, crypto vector, and widget tests (`test/`), plus organizer keygen & offline map tile renderer (`tool/`).

## Runtime Initialization Flow
1. Web / test environments select `InMemoryMeshStore` + `LoopbackSimTransport` (with seeded/simulated positions when enabled).
2. Mobile (`dart:io`) selects `SqliteMeshStore` + `KeyVault` (iOS Keychain / Android Keystore) + `MeshV1Transport` backed by native BLE links and GNSS.
3. On first launch (`needsOnboarding == true`), `OnboardingScreen` collects first & last name before starting BLE discovery/advertising.
