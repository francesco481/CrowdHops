package test.meshlab.mesh_probe

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
  private var ble: MeshBle? = null
  override fun configureFlutterEngine(engine: FlutterEngine) {
    super.configureFlutterEngine(engine)
    ble = MeshBle(applicationContext).also { it.register(engine.dartExecutor.binaryMessenger) }
  }
}
