# CLAUDE.md — `app/lib/services/`

Rules for service contracts, offline tile loading, and local system notifications in `app/lib/services/`.

## Conventions
- **`MeshService` (`mesh_service.dart`):** Keep this interface pure and UI-facing. Do not expose transport internals, raw cryptographic keys, or SQLite handles.
- **`OfflineMapPack` (`offline_tile_provider.dart`):** Never switch `createTileProvider()` to a network tile provider (`NetworkTileProvider`); all tiles must come from `AssetTileProvider` under `assets/map_tiles/`.
- **`LocalPushBridge` (`local_push_bridge*.dart`):** Always go through `local_push_bridge.dart` conditional exports (`native` / `web` / `stub`) and handle missing permissions or platform plugin exceptions gracefully without losing in-app notifications.
