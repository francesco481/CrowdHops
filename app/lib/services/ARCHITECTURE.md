# ARCHITECTURE.md — `app/lib/services/`

Boundary layer decoupling the Flutter UI from backend mesh implementation and platform plugins.

## Components
- **`mesh_service.dart`**: Defines abstract `MeshService extends ChangeNotifier`. Exposes `MeshSnapshot get snapshot`, `usesSimulatedLocations`, `hasLocationFix`, and high-level user commands (`sendMessage`, `addFriendFromCode`, `acceptFriendRequest`, `joinGroupFromCode`, `triggerSos`, `toggleGhostMode`, `proposeSmartMeeting`, `updateProfile`, etc.).
- **`offline_tile_provider.dart`**: `OfflineMapPack` configuring zoom bounds (`13.0`–`19.0`, max native `17`), Romexpo București geographic bounds, and `AssetTileProvider` for zero-HTTP offline mapping.
- **`local_push_bridge.dart` (+ `_native.dart`, `_web.dart`, `_stub.dart`)**: Cross-platform facade for requesting notification permissions (`requestPermission`, `refreshPermissionStatus`) and firing system lock-screen / background notifications (`showPush`) when `setAppInForeground(false)` is active.
