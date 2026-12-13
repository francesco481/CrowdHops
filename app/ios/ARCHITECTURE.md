# ARCHITECTURE.md — `app/ios/`

Native iOS host and CoreBluetooth / CoreLocation plugins (`Runner/`).

## Swift Components
- **`AppDelegate.swift`**:
  - Configures `UNUserNotificationCenter` delegate for `flutter_local_notifications`.
  - Registers `MeshTransportPlugin` and `MeshV1Ble` on Flutter engine initialization.
  - Implements `MeshV1Ble` (`CBCentralManagerDelegate`, `CBPeripheralDelegate`, `CBPeripheralManagerDelegate`): simultaneous BLE Peripheral + Central GATT relay using temporary connection IDs (`c1`, `p2`).
- **`MeshTransportPlugin.swift`**:
  - Streams offline `CoreLocation` GNSS coordinates (`crowdhops/mesh_events`) and true/magnetic compass headings (`crowdhops/heading`).
- **`SceneDelegate.swift` & `Info.plist`**: Scene lifecycle and iOS permission declarations (Bluetooth, Location, Camera).
