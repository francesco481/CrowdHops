# CLAUDE.md — `app/`

Rules for working in the Flutter application directory (`app/`).

## Build & Test Rules
- Always run `flutter test` and `flutter analyze --no-fatal-infos` from `app/` before finishing changes.
- Keep `app/assets/map_tiles/` offline-only; `OfflineMapPack` uses `AssetTileProvider` exclusively.
- UI code must support bilingual strings (`AppLanguage.ro` / `AppLanguage.en`) via `L10n` (`lib/domain/l10n.dart`).
- Respect `MediaQuery.disableAnimations` and keep micro-interaction animations finite so `tester.pumpAndSettle()` never hangs in widget tests.
- Avoid introducing desktop-only or web-only imports directly into shared libraries; use conditional imports (`*_io.dart`, `*_web.dart`, `*_stub.dart`) as done in `local_store_factory.dart`, `mesh_v1_factory.dart`, and `local_push_bridge.dart`.

## Common Commands
```bash
flutter pub get
flutter test
flutter analyze --no-fatal-infos
flutter run -d chrome         # Runs with simulated loopback transport
./run-device.sh               # Lists connected iOS/Android devices and runs on device
```
