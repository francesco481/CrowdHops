package com.example.crowdhops

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.*
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Native Android Mesh Bridge combining:
 * 1) Plane 1: BLE Advertising + Scanning + GATT server (spec/PROTOCOL.md UUIDs 7C4D0001..0004)
 * 2) Plane 2: Google Nearby Connections P2P_CLUSTER (100% free, zero API keys/servers)
 * 3) Offline GNSS via Android LocationManager (GPS_PROVIDER, zero internet needed)
 */
class MeshTransportPlugin(
    private val activity: Activity
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "crowdhops/mesh_transport"
        const val EVENT_CHANNEL = "crowdhops/mesh_events"
        const val NEARBY_SERVICE_ID = "com.crowdhops.mesh"
        const val REQUEST_PERMISSIONS_CODE = 4201

        val SERVICE_UUID: UUID = UUID.fromString("7C4D0001-5A2E-4B8F-9E10-C40B1D000001")
        val CHAR_RX_UUID: UUID = UUID.fromString("7C4D0002-5A2E-4B8F-9E10-C40B1D000001")
        val CHAR_TX_UUID: UUID = UUID.fromString("7C4D0003-5A2E-4B8F-9E10-C40B1D000001")
        val CHAR_BEACON_UUID: UUID = UUID.fromString("7C4D0004-5A2E-4B8F-9E10-C40B1D000001")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermResult: MethodChannel.Result? = null

    private val connectionsClient: ConnectionsClient by lazy {
        Nearby.getConnectionsClient(activity)
    }
    private val connectedEndpoints = ConcurrentHashMap.newKeySet<String>()
    private val bleSubscribers = ConcurrentHashMap.newKeySet<BluetoothDevice>()

    private var bleManager: BluetoothManager? = null
    private var bleAdapter: BluetoothAdapter? = null
    private var bleAdvertiser: BluetoothLeAdvertiser? = null
    private var bleScanner: BluetoothLeScanner? = null
    private var gattServer: BluetoothGattServer? = null
    private var txCharacteristic: BluetoothGattCharacteristic? = null
    private var beaconCharacteristic: BluetoothGattCharacteristic? = null

    private var locationManager: LocationManager? = null
    private var magneticDeclination: Float? = null
    val headingStream: EventChannel.StreamHandler = CompassHeadingStream(activity) {
        magneticDeclination
    }
    private var latestBeacon18: ByteArray = ByteArray(18)
    private var localDisplayName: String = "CrowdHops"
    private var started = false

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermissions" -> {
                val missing = requiredPermissions().filter {
                    ContextCompat.checkSelfPermission(activity, it) != PackageManager.PERMISSION_GRANTED
                }
                if (missing.isEmpty()) {
                    result.success(true)
                } else {
                    pendingPermResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        missing.toTypedArray(),
                        REQUEST_PERMISSIONS_CODE
                    )
                }
            }
            "start" -> {
                val name = call.argument<String>("displayName") ?: "CrowdHops"
                localDisplayName = name
                startMesh()
                result.success(null)
            }
            "stop" -> {
                stopMesh()
                result.success(null)
            }
            "startGnss" -> {
                // GPS alone, for the Ditto transport: no Nearby, no BLE.
                startGnss()
                result.success(null)
            }
            "stopGnss" -> {
                try {
                    locationManager?.removeUpdates(locationListener)
                } catch (_: Throwable) {}
                result.success(null)
            }
            "updateBeacon" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes != null && bytes.size == 18) {
                    latestBeacon18 = bytes
                    restartBleAdvertising()
                }
                result.success(null)
            }
            "broadcastPacket" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes != null) {
                    sendToAllPeers(bytes)
                }
                result.success(null)
            }
            "sendPacketToPeer" -> {
                val peerId = call.argument<String>("peerId")
                val bytes = call.argument<ByteArray>("bytes")
                if (peerId != null && bytes != null) {
                    if (connectedEndpoints.contains(peerId)) {
                        connectionsClient.sendPayload(peerId, Payload.fromBytes(bytes))
                    } else {
                        sendToAllPeers(bytes)
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_PERMISSIONS_CODE) return
        val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pendingPermResult?.success(granted)
        pendingPermResult = null
    }

    private fun requiredPermissions(): List<String> {
        val perms = mutableListOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            perms.add(Manifest.permission.BLUETOOTH_SCAN)
            perms.add(Manifest.permission.BLUETOOTH_ADVERTISE)
            perms.add(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            perms.add(Manifest.permission.BLUETOOTH)
            perms.add(Manifest.permission.BLUETOOTH_ADMIN)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            perms.add(Manifest.permission.NEARBY_WIFI_DEVICES)
        }
        return perms
    }

    @SuppressLint("MissingPermission")
    private fun startMesh() {
        if (started) return
        started = true
        startGnss()
        startNearbyConnections()
        startBlePlane()
    }

    @SuppressLint("MissingPermission")
    private fun stopMesh() {
        if (!started) return
        started = false
        try {
            connectionsClient.stopAdvertising()
            connectionsClient.stopDiscovery()
            connectionsClient.stopAllEndpoints()
        } catch (_: Throwable) {}
        connectedEndpoints.clear()

        try {
            bleAdvertiser?.stopAdvertising(advertiseCallback)
            bleScanner?.stopScan(scanCallback)
            gattServer?.close()
        } catch (_: Throwable) {}
        gattServer = null

        try {
            locationManager?.removeUpdates(locationListener)
        } catch (_: Throwable) {}
    }

    private fun startNearbyConnections() {
        val advOptions = AdvertisingOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build()
        connectionsClient.startAdvertising(
            localDisplayName,
            NEARBY_SERVICE_ID,
            connectionLifecycleCallback,
            advOptions
        )

        val discOptions = DiscoveryOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build()
        connectionsClient.startDiscovery(
            NEARBY_SERVICE_ID,
            endpointDiscoveryCallback,
            discOptions
        )
    }

    private val endpointDiscoveryCallback = object : EndpointDiscoveryCallback() {
        override fun onEndpointFound(endpointId: String, info: DiscoveredEndpointInfo) {
            connectionsClient.requestConnection(
                localDisplayName,
                endpointId,
                connectionLifecycleCallback
            )
        }

        override fun onEndpointLost(endpointId: String) {}
    }

    private val connectionLifecycleCallback = object : ConnectionLifecycleCallback() {
        override fun onConnectionInitiated(endpointId: String, info: ConnectionInfo) {
            connectionsClient.acceptConnection(endpointId, payloadCallback)
        }

        override fun onConnectionResult(endpointId: String, resolution: ConnectionResolution) {
            if (resolution.status.isSuccess) {
                connectedEndpoints.add(endpointId)
                emitPeerCount()
            }
        }

        override fun onDisconnected(endpointId: String) {
            connectedEndpoints.remove(endpointId)
            emitPeerCount()
        }
    }

    private val payloadCallback = object : PayloadCallback() {
        override fun onPayloadReceived(endpointId: String, payload: Payload) {
            val bytes = payload.asBytes() ?: return
            if (bytes.size == 18 && ((bytes[0].toInt() ushr 5) and 0x07) == 1) {
                emitEvent(mapOf("kind" to "beacon", "peerId" to endpointId, "bytes" to bytes, "rssi" to -55))
            } else {
                emitEvent(mapOf("kind" to "packet", "peerId" to endpointId, "bytes" to bytes))
            }
        }

        override fun onPayloadTransferUpdate(endpointId: String, update: PayloadTransferUpdate) {}
    }

    @SuppressLint("MissingPermission")
    private fun startBlePlane() {
        bleManager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        bleAdapter = bleManager?.adapter
        if (bleAdapter?.isEnabled != true) return

        bleAdvertiser = bleAdapter?.bluetoothLeAdvertiser
        bleScanner = bleAdapter?.bluetoothLeScanner
        setupGattServer()
        restartBleAdvertising()

        val filter = ScanFilter.Builder()
            .setServiceUuid(ParcelUuid(SERVICE_UUID))
            .build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_POWER)
            .build()
        try {
            bleScanner?.startScan(listOf(filter), settings, scanCallback)
        } catch (_: Throwable) {}
    }

    @SuppressLint("MissingPermission")
    private fun setupGattServer() {
        val mgr = bleManager ?: return
        gattServer = mgr.openGattServer(activity, gattServerCallback)
        val service = BluetoothGattService(SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)

        val rx = BluetoothGattCharacteristic(
            CHAR_RX_UUID,
            BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE,
            BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        val tx = BluetoothGattCharacteristic(
            CHAR_TX_UUID,
            BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        )
        val beaconChar = BluetoothGattCharacteristic(
            CHAR_BEACON_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_WRITE,
            BluetoothGattCharacteristic.PERMISSION_READ or BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        txCharacteristic = tx
        beaconCharacteristic = beaconChar
        service.addCharacteristic(rx)
        service.addCharacteristic(tx)
        service.addCharacteristic(beaconChar)
        gattServer?.addService(service)
    }

    @SuppressLint("MissingPermission")
    private fun restartBleAdvertising() {
        val adv = bleAdvertiser ?: return
        try {
            adv.stopAdvertising(advertiseCallback)
            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_POWER)
                .setConnectable(true)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                .build()
            val data = AdvertiseData.Builder()
                .addServiceUuid(ParcelUuid(SERVICE_UUID))
                .addServiceData(ParcelUuid(SERVICE_UUID), latestBeacon18)
                .setIncludeDeviceName(false)
                .build()
            adv.startAdvertising(settings, data, advertiseCallback)
        } catch (_: Throwable) {}
    }

    private val advertiseCallback = object : AdvertiseCallback() {}

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val serviceData = result.scanRecord?.getServiceData(ParcelUuid(SERVICE_UUID)) ?: return
            if (serviceData.size == 18) {
                emitEvent(
                    mapOf(
                        "kind" to "beacon",
                        "peerId" to (result.device?.address ?: "ble"),
                        "bytes" to serviceData,
                        "rssi" to result.rssi
                    )
                )
            }
        }
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                bleSubscribers.add(device)
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                bleSubscribers.remove(device)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            val value = if (characteristic.uuid == CHAR_BEACON_UUID) latestBeacon18 else ByteArray(0)
            gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?
        ) {
            if (value != null && characteristic.uuid == CHAR_RX_UUID) {
                emitEvent(mapOf("kind" to "packet", "peerId" to device.address, "bytes" to value))
            }
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun sendToAllPeers(packetBytes: ByteArray) {
        if (connectedEndpoints.isNotEmpty()) {
            connectionsClient.sendPayload(connectedEndpoints.toList(), Payload.fromBytes(packetBytes))
        }
        val tx = txCharacteristic ?: return
        val server = gattServer ?: return
        for (dev in bleSubscribers) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    server.notifyCharacteristicChanged(dev, tx, false, packetBytes)
                } else {
                    @Suppress("DEPRECATION")
                    tx.value = packetBytes
                    @Suppress("DEPRECATION")
                    server.notifyCharacteristicChanged(dev, tx, false)
                }
            } catch (_: Throwable) {}
        }
    }

    @SuppressLint("MissingPermission")
    private fun startGnss() {
        locationManager = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        val lm = locationManager ?: return
        try {
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 4000L, 2f, locationListener)
            val last = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER) &&
                last != null && System.currentTimeMillis() - last.time in 0L..30_000L
            ) {
                locationListener.onLocationChanged(last)
            }
        } catch (_: Throwable) {}
    }

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            magneticDeclination = GeomagneticField(
                location.latitude.toFloat(),
                location.longitude.toFloat(),
                location.altitude.toFloat(),
                location.time
            ).declination
            emitEvent(mapOf("kind" to "gnss", "lat" to location.latitude, "lng" to location.longitude))
        }

        override fun onProviderDisabled(provider: String) {
            magneticDeclination = null
            emitEvent(mapOf("kind" to "gnss"))
        }

        @Deprecated("Deprecated in Android API 29")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    private fun emitPeerCount() {
        emitEvent(mapOf("kind" to "peers", "count" to connectedEndpoints.size + bleSubscribers.size))
    }

    private fun emitEvent(payload: Map<String, Any>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}

private class CompassHeadingStream(
    private val activity: Activity,
    private val declination: () -> Float?
) : EventChannel.StreamHandler, SensorEventListener {
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotation = FloatArray(9)
    private val screenRotation = FloatArray(9)
    private val orientation = FloatArray(3)
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: sensors.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
        if (sensor == null || !sensors.registerListener(this, sensor, 60_000)) {
            events?.error("heading_unavailable", "No compass sensor", null)
            return
        }
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sensors.unregisterListener(this)
        sink = null
    }

    @Suppress("DEPRECATION")
    override fun onSensorChanged(event: SensorEvent) {
        val correction = declination()
        if (correction == null || event.accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
            sink?.success(null)
            return
        }

        SensorManager.getRotationMatrixFromVector(rotation, event.values)
        val (x, y) = when (activity.windowManager.defaultDisplay.rotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        SensorManager.remapCoordinateSystem(rotation, x, y, screenRotation)
        SensorManager.getOrientation(screenRotation, orientation)
        val heading = Math.toDegrees(orientation[0].toDouble()) + correction
        sink?.success((heading + 360.0) % 360.0)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
