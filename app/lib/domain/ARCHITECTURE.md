# ARCHITECTURE.md — `app/lib/domain/`

Pure-Dart domain models, spatial math, battery-relay rules, and localization shared across UI and backend.

## Files
- **`models.dart`**:
  - Core enums: `PacketType`, `QoSPriority`, `ConversationKind`, `RelayRole` (`relay`, `leaf`, `lastBreath`), `ZoneKind`, `AppLanguage`.
  - Immutable snapshot tree: `MeshSnapshot` holding `LocalUserState`, `List<FriendNode>`, `List<FestivalZone>`, `List<Conversation>`, `List<MeshMessage>`, `List<AppNotification>`, `List<PendingFriendRequest>`, `ActiveMeeting?`, `SosState`, and `MeshTelemetry`.
  - `FriendNode` tracks `delta` (`GeoDelta4` meter offsets from `festivalAnchorLat`/`Lng`), `positionUpdatedAt`, `isGhost`, `hops`, `batteryPct`, `isLostPhone`, and `flashSyncActive`.
- **`geo.dart`**:
  - Conversions between `LatLng` and `GeoDelta4` meter coordinates (`latLngToDelta`, `deltaToLatLng`, `clampGeoDelta4`), `distanceMeters`, `bearingDeg`, `relativeAngleDeg`.
  - `computeRelayRole`: hysteresis battery state machine (ON `>= 45%` or charging -> `relay`; `<= 30%` -> `leaf`; `<= 15%` -> `lastBreath`).
  - `computeSmartMeetings`: minimax fairness + crowd-density + low-battery scoring for active-location festival participants.
- **`l10n.dart`**: `L10n` localization catalog for Romanian and English UI strings.
