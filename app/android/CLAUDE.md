# CLAUDE.md — `app/android/`

Rules for Android native BLE, foreground keep-alive, and sensor plugins in `app/android/`.

## Conventions
- **BLE UUID Parity:** Never change `MeshV1Ble` GATT service (`4d534810-759b-4b6c-a475-6a6f66666c31`), `RX` (`4d534811-...`), `TX` (`4d534812-...`), or `CCCD` (`00002902-...`) without updating `app/ios/Runner/AppDelegate.swift` (`MeshV1Ble`).
- **One In-Flight GATT Operation:** Android's BLE stack drops overlapping `writeCharacteristic` / `notifyCharacteristicChanged` calls. Keep strict per-connection queueing advancing on `onCharacteristicWrite` / `onNotificationSent`.
- **No MAC Leakage:** Assign ephemeral link IDs internally; never expose hardware BLE MAC addresses across platform channels.
- **Permissions & Offline GPS:** `MeshTransportPlugin.kt` uses `LocationManager.GPS_PROVIDER` (no network provider) alongside `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT`, `BLUETOOTH_ADVERTISE`, `ACCESS_FINE_LOCATION`, and `POST_NOTIFICATIONS`.
- **Engine Lifecycle Cleanup:** Keep `MeshV1Ble.active` and `MeshTransportPlugin.active` guards so re-launched Flutter engines cleanly replace stale listeners if the OS keeps the process alive.
