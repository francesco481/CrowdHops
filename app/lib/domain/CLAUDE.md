# CLAUDE.md — `app/lib/domain/`

Rules for domain models, geographic utilities, relay power hysteresis, and localization (`app/lib/domain/`).

## Conventions
- **Immutability:** All domain state objects in `models.dart` (`MeshSnapshot`, `FriendNode`, `LocalUserState`, `Conversation`, `MeshMessage`, `SosState`, etc.) are immutable. State updates must return new instances via `copyWith`.
- **Ghost & Privacy Filtering:** `computeSmartMeetings()` (`geo.dart`) must skip `isGhost` and `isLostPhone` friends (and exclude `me` when `me.ghostMode == true` or `includeMe == false`).
- **Sentinels & Bounds:** Do not alter `kGhostCoordSentinel` (`32767`) or `festivalAnchorLat`/`festivalAnchorLng` without updating wire codecs and offline map tile bounds.
- **Bilingual Support:** Every user-visible string in `l10n.dart` must provide both Romanian (`ro`) and English (`en`).
