# ARCHITECTURE.md — `app/android/`

Native Android bridge providing simultaneous BLE Central/Peripheral links, foreground keep-alive, GNSS location, and magnetometer heading to Flutter.

## Kotlin Components (`app/src/main/kotlin/com/example/crowdhops/`)
- **`MainActivity.kt`**: Registers `MeshTransportPlugin` (`crowdhops/mesh_transport`, `crowdhops/mesh_events`, `crowdhops/heading`) and `MeshV1Ble`.
- **`MeshV1Ble.kt`**: Native `mesh v1` BLE transport using `BluetoothLeAdvertiser` + `BluetoothGattServer` (Peripheral) and `BluetoothLeScanner` + `connectGatt` with MTU `517` (Central). Exposes `mesh/ble` channels to Dart.
- **`MeshKeepAliveService.kt`**: Foreground service keeping BLE discovery/advertising and mesh relay active while the screen is off.
- **`MeshTransportPlugin.kt`**: Offline `GPS_PROVIDER` location listener + tilt-compensated compass heading (`CompassHeadingStream` using `SensorManager` + `GeomagneticField`).
- **`AndroidManifest.xml`**: Declares BLE, fine location, foreground service, and notification permissions without network dependencies for mesh operation.
