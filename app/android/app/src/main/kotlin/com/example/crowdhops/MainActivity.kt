package com.example.crowdhops

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var meshPlugin: MeshTransportPlugin? = null
    private var meshV1Ble: MeshV1Ble? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val plugin = MeshTransportPlugin(this)
        meshPlugin = plugin

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MeshTransportPlugin.METHOD_CHANNEL
        ).setMethodCallHandler(plugin)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MeshTransportPlugin.EVENT_CHANNEL
        ).setStreamHandler(plugin)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "crowdhops/heading"
        ).setStreamHandler(plugin.headingStream)

        // BLE links of the mesh v1 protocol (channels mesh/ble). Idle until
        // the Dart side starts it.
        meshV1Ble = MeshV1Ble(applicationContext).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    override fun onResume() {
        super.onResume()
        meshV1Ble?.keepAlive()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The app is closing. Its process may live on, so everything it opened is
        // closed here: Bluetooth links, GPS, compass and the background service.
        meshV1Ble?.shutdown()
        meshV1Ble = null
        meshPlugin?.shutdown()
        meshPlugin = null
        MeshKeepAliveService.stop(applicationContext)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
