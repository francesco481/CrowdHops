# CLAUDE.md — `app/lib/ui/`

Rules for Flutter screens, sheets, theme, and animations in `app/lib/ui/`.

## Conventions
- **Contract-Only Access:** Screens and widgets receive `MeshSnapshot` and call methods on abstract `MeshService`. Never import `LocalMeshService`, `LocalMeshStore`, or transport classes here.
- **Testability:**
  - Avoid `AnimatedSwitcher` for rapid text/icon swaps where duplicate `Text`/`Icon` widgets in the tree break `find.text(...)` / `find.byIcon(...)` assertions. Prefer single-child animated wrappers from `widgets/micro_interactions.dart` (`PopNumberText`, `SwapIcon`).
  - Keep animations bounded (no infinite repeaters on screens rendered during `pumpAndSettle()`).
- **Small Screen Fit:** Always keep modals/forms scrollable (`SingleChildScrollView`) and prevent button label wrapping (`FittedBox` / `maxLines: 1`) — verified by `test/screen_fit_test.dart` (iPhone SE 1st gen).
- **Privacy UI Invariants:**
  - When a friend has `isGhost == true` (or lacks an active fix on real hardware), never render their coordinates, map pin, distance, or compass arrow.
  - When Ghost Mode is active, display clear feedback in Profile (`batterySaverSubFor(ghostMode: true)`) and Smart Meeting (`smartMeetingActiveOnlyNote`).
