# ARCHITECTURE.md — `app/lib/ui/`

Presentation layer built with `CrowdHopsTheme` (`theme/crowdhops_theme.dart`) and reactive `AnimatedBuilder` subscriptions to `MeshService`.

## Structure
- **`screens/`**
  - `onboarding_screen.dart`: First-run first/last name capture (`OnboardingScreen`).
  - `map_screen.dart`: `flutter_map` offline tile view, Gaussian KDE crowd heatmap layer, friend pins/story strip, Lost/Found phone toggle.
  - `radar_screen.dart`: Compass dial (`_DialPainter`), live distance, search bar, and synchronized screen-flash Find-Me mode.
  - `chat_screen.dart`: Conversations list (`Toate`, `DM`, `Grupuri`, `Oficial BP`), thread view with `reverse: true` scroll-to-latest, quick statuses, group management (leave / admin-only delete), Smart Meeting launcher, and *Bars & Vibe* crowd reporting.
  - `sos_screen.dart`: 3-second hold-to-trigger SOS button + optional description, active SOS cancel/custody state, and offline Medical ID card.
- **`widgets/`**
  - `top_status_bar.dart`: Brand header, BLE connection `SwapIcon` badge, notification bell dot, profile avatar.
  - `friend_qr_sheet.dart` & `group_invite_sheet.dart`: 3D-tilting QR cards, camera scanner (`mobile_scanner`), paste-code fallback, and 8-digit safety code comparison.
  - `smart_meeting_sheet.dart`: Top-3 recommended meetup spots scored by `computeSmartMeetings` for active-location participants only.
  - `profile_sheet.dart`: RO/EN toggle, identity rename (with wipe-and-rekey confirmation dialog), notification toggle, Ghost Mode, and <15% battery saver toggle.
  - `notifications_sheet.dart` & `in_app_notification_banner.dart`: Unread notifications feed, system permission status, and Dynamic-Island style toast banner.
  - `micro_interactions.dart`: Reusable touch 3D tilt (`TouchTilt3D`), `PopNumberText`, `SwapIcon`, `ConfettiSuccessCheck`, `ErrorShake`, `DissolveClearButton`, and `SpringToastEntrance`.
  - `screen_fit.dart`: Responsive sizing utilities.
- **`theme/`**
  - `crowdhops_theme.dart`: Dark palette (`CrowdHopsColors`) and Material theme using bundled `InterTight` font.
