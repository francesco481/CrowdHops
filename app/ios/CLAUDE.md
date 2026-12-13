# CLAUDE.md — `app/ios/`

Rules for iOS CoreBluetooth mesh, CoreLocation sensors, and notification bridging in `app/ios/`.

## Conventions
- **BLE UUID Parity:** `MeshV1Ble` (`Runner/AppDelegate.swift`) must match `app/android/.../MeshV1Ble.kt` UUIDs (`4D534810-...` service, `4D534811-...` RX, `4D534812-...` TX).
- **Flow Control & Ephemeral IDs:** Respect `canSendWriteWithoutResponse` / `peripheralIsReady` (Central) and `updateValue == false` / `peripheralManagerIsReady(toUpdateSubscribers:)` (Peripheral). Keep `c*` / `p*` link IDs ephemeral; never expose CoreBluetooth identifiers above `MeshV1Ble`.
- **Notifications Delegate:** Keep `UNUserNotificationCenter.current().delegate = self` in `AppDelegate.application(_:didFinishLaunchingWithOptions:)` so local notifications render cleanly.
- **Usage Descriptions (`Info.plist`):** Maintain clear Bluetooth, Camera (for QR scan), and Location usage descriptions; avoid adding background modes or permissions that are unused.
