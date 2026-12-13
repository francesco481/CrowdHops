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

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        meshPlugin?.headingStream?.onCancel(null)
        // The app is closing: nothing is left for the background service to keep alive.
        MeshKeepAliveService.stop(applicationContext)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
