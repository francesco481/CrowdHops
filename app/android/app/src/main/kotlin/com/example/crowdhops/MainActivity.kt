package com.example.crowdhops

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var meshPlugin: MeshTransportPlugin? = null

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
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        meshPlugin?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        meshPlugin?.headingStream?.onCancel(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
