// Legăturile BLE ale protocolului mesh v1 (docs/protocol/mesh-v1.md §8).
// Transport BLE nativ Android (android.bluetooth, API-uri publice). Simultan:
//  • periferic: BluetoothLeAdvertiser + BluetoothGattServer (RX write/write-no-response, TX notify cu CCCD);
//  • central: BluetoothLeScanner (filtru pe UUID) + connectGatt(TRANSPORT_LE), MTU 517, abonare la TX, scriere în RX.
// O singură operație GATT în zbor per conexiune (cerință a stivei Android): scrieri și notificări puse în coadă,
// continuate pe onCharacteristicWrite / onNotificationSent. ID-uri de legătură temporare; adresele MAC nu ies de aici.
package com.example.crowdhops

import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random

@SuppressLint("MissingPermission")
class MeshV1Ble(private val ctx: Context) : EventChannel.StreamHandler {
  companion object {
    val SVC: UUID = UUID.fromString("4d534810-759b-4b6c-a475-6a6f66666c31")
    val RX: UUID = UUID.fromString("4d534811-759b-4b6c-a475-6a6f66666c31")
    val TX: UUID = UUID.fromString("4d534812-759b-4b6c-a475-6a6f66666c31")
    val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    // The instance whose links are open. Closing the app ends its Flutter
    // engine but not always its process, so the next engine must not start
    // next to links that nobody listens to any more.
    private var active: MeshV1Ble? = null
  }
  private val main = Handler(Looper.getMainLooper())
  private var sink: EventChannel.EventSink? = null
  private val mgr = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
  private var server: BluetoothGattServer? = null
  private var txChar: BluetoothGattCharacteristic? = null
  private var running = false
  private var maxLinks = 6
  private var seq = 0

  private inner class Out(val dev: BluetoothDevice, val link: String) {
    var gatt: BluetoothGatt? = null; var rx: BluetoothGattCharacteristic? = null
    val q = ArrayDeque<ByteArray>(); var busy = false; var up = false; var mtu = 20
  }
  private inner class In(val dev: BluetoothDevice, val link: String) {
    val q = ArrayDeque<ByteArray>(); var busy = false; var subscribed = false; var mtu = 20
  }
  private val outs = HashMap<String, Out>()             // cheie: adresă (doar intern)
  private val ins = HashMap<String, In>()
  private val backoff = HashMap<String, Pair<Long, Int>>()
  private val lastDisc = HashMap<String, Long>()

  fun register(m: BinaryMessenger) {
    EventChannel(m, "mesh/ble/events").setStreamHandler(this)
    MethodChannel(m, "mesh/ble").setMethodCallHandler { call, res ->
      when (call.method) {
        "start" -> { start(call.argument<Int>("maxLinks") ?: 6); res.success(true) }
        "stop" -> { stop(); res.success(true) }
        "send" -> res.success(send(call.argument<String>("link") ?: "", call.argument<List<ByteArray>>("frames") ?: emptyList()))
        "disconnect" -> { disconnect(call.argument<String>("link") ?: "", call.argument<Double>("holdSec") ?: 0.0); res.success(true) }
        "unhold" -> { holdUntil.clear(); res.success(true) }
        "state" -> res.success(if (mgr.adapter?.isEnabled == true) "on" else "off")
        else -> res.notImplemented()
      }
    }
  }
  override fun onListen(a: Any?, e: EventChannel.EventSink?) { sink = e }
  override fun onCancel(a: Any?) { sink = null }
  private fun emit(m: Map<String, Any?>) = main.post { sink?.success(m) }
  private fun dlog(msg: String) = Log.d("MeshBle", msg)
  private fun newLink(p: String): String { seq += 1; return "$p$seq" }
  private fun linkCount() = outs.values.count { it.up } + ins.values.count { it.subscribed }

  // ---------- ciclu de viață ----------
  private fun start(max: Int) {
    active?.takeIf { it !== this }?.shutdown()
    active = this
    maxLinks = max; running = true
    val ad = mgr.adapter ?: run { emit(mapOf("e" to "state", "v" to "unsupported")); return }
    if (!ad.isEnabled) { emit(mapOf("e" to "state", "v" to "off")); return }
    emit(mapOf("e" to "state", "v" to "on"))
    // Keeps the process, and so the links, alive when the app leaves the screen.
    // Android refuses the service while it still counts the app as in the
    // background, which can be the case in the first moments after launch:
    // asked again shortly after, and each time the app comes to the screen.
    MeshKeepAliveService.start(ctx)
    main.postDelayed({ keepAlive() }, 1500)
    if (server == null) {
      server = mgr.openGattServer(ctx, serverCb)
      val s = BluetoothGattService(SVC, BluetoothGattService.SERVICE_TYPE_PRIMARY)
      val rx = BluetoothGattCharacteristic(RX, BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE, BluetoothGattCharacteristic.PERMISSION_WRITE)
      val tx = BluetoothGattCharacteristic(TX, BluetoothGattCharacteristic.PROPERTY_NOTIFY, BluetoothGattCharacteristic.PERMISSION_READ)
      tx.addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
      s.addCharacteristic(rx); s.addCharacteristic(tx); txChar = tx
      server?.addService(s)
    }
    ad.bluetoothLeAdvertiser?.startAdvertising(
      AdvertiseSettings.Builder().setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).setConnectable(true).setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM).build(),
      AdvertiseData.Builder().setIncludeDeviceName(false).addServiceUuid(ParcelUuid(SVC)).build(), advCb)
    ad.bluetoothLeScanner?.startScan(listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(SVC)).build()),
      ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), scanCb)
  }
  private fun stop() {
    running = false
    MeshKeepAliveService.stop(ctx)
    mgr.adapter?.bluetoothLeScanner?.stopScan(scanCb)
    mgr.adapter?.bluetoothLeAdvertiser?.stopAdvertising(advCb)
    for (o in outs.values) { o.gatt?.disconnect(); o.gatt?.close(); if (o.up) emit(mapOf("e" to "down", "link" to o.link, "reason" to "stop")) }
    outs.clear()
    for (i in ins.values) if (i.subscribed) emit(mapOf("e" to "down", "link" to i.link, "reason" to "stop"))
    ins.clear(); server?.close(); server = null; txChar = null
  }
  /** Starts the background service if the links are running. Safe to repeat. */
  fun keepAlive() { if (running) MeshKeepAliveService.start(ctx) }

  /** Closes every link, the scan, the advertising and the GATT server. Called when
   *  the Flutter engine goes away: the other phones then see the links end at once
   *  and connect again when the app is opened, with the usual HELLO and SUMMARY. */
  fun shutdown() {
    try { stop() } catch (_: Throwable) {}
    main.removeCallbacksAndMessages(null)
    sink = null
    if (active === this) active = null
  }
  private val advCb = object : AdvertiseCallback() {
    override fun onStartFailure(code: Int) { emit(mapOf("e" to "err", "msg" to "advertise $code")) }
  }

  // ---------- trimitere ----------
  private fun send(link: String, frames: List<ByteArray>): Boolean {
    outs.values.firstOrNull { it.link == link && it.up }?.let { it.q.addAll(frames); pumpOut(it); return true }
    ins.values.firstOrNull { it.link == link && it.subscribed }?.let { it.q.addAll(frames); pumpIn(it); return true }
    return false
  }
  private fun pumpOut(o: Out) {
    val g = o.gatt ?: return; val rx = o.rx ?: return
    if (o.busy) return
    val f = o.q.removeFirstOrNull() ?: run { emit(mapOf("e" to "drained", "link" to o.link)); return }
    o.busy = true
    val ok = if (Build.VERSION.SDK_INT >= 33) g.writeCharacteristic(rx, f, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE) == BluetoothStatusCodes.SUCCESS
    else @Suppress("DEPRECATION") run { rx.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE; rx.value = f; g.writeCharacteristic(rx) }
    dlog("write ${o.link} len=${f.size} ok=$ok q=${o.q.size}")
    if (!ok) { o.busy = false; o.q.addFirst(f); main.postDelayed({ pumpOut(o) }, 20) }
  }
  private fun pumpIn(i: In) {
    val s = server ?: return; val tx = txChar ?: return
    if (i.busy) return
    val f = i.q.removeFirstOrNull() ?: run { emit(mapOf("e" to "drained", "link" to i.link)); return }
    i.busy = true
    val ok = if (Build.VERSION.SDK_INT >= 33) s.notifyCharacteristicChanged(i.dev, tx, false, f) == BluetoothStatusCodes.SUCCESS
    else @Suppress("DEPRECATION") run { tx.value = f; s.notifyCharacteristicChanged(i.dev, tx, false) }
    dlog("notify ${i.link} len=${f.size} ok=$ok q=${i.q.size}")
    if (!ok) { i.busy = false; i.q.addFirst(f); main.postDelayed({ pumpIn(i) }, 20) }
  }
  private val holdUntil = HashMap<String, Long>()
  private fun disconnect(link: String, holdSec: Double = 0.0) {
    outs.entries.firstOrNull { it.value.link == link }?.let { if (holdSec > 0) holdUntil[it.key] = System.currentTimeMillis() + (holdSec * 1000).toLong(); it.value.gatt?.disconnect() }
    // Forgotten at once, not when the radio reports the disconnection: a stale entry
    // would stop this phone from connecting to that one again.
    ins.entries.firstOrNull { it.value.link == link }?.let { server?.cancelConnection(it.value.dev); ins.remove(it.key) }
  }

  // ---------- central ----------
  private val scanCb = object : ScanCallback() {
    override fun onScanResult(type: Int, r: ScanResult) = main.post { onFound(r) }.let { }
    override fun onScanFailed(code: Int) { emit(mapOf("e" to "err", "msg" to "scan $code")) }
  }
  private fun onFound(r: ScanResult) {
    val now = System.currentTimeMillis(); if (now - (lastDisc[r.device.address] ?: 0L) > 5000) { lastDisc[r.device.address] = now; emit(mapOf("e" to "discover", "rssi" to r.rssi)) }
    val addr = r.device.address
    // deja conectat la noi ca periferic ⇒ nu deschidem a doua conexiune spre același telefon
    if (!running || outs.containsKey(addr) || ins[addr]?.subscribed == true || linkCount() >= maxLinks) return
    backoff[addr]?.let { if (it.first > System.currentTimeMillis()) return }
    holdUntil[addr]?.let { if (it > System.currentTimeMillis()) return }
    val o = Out(r.device, newLink("c")); outs[addr] = o
    o.gatt = r.device.connectGatt(ctx, false, clientCb(addr), BluetoothDevice.TRANSPORT_LE)
  }
  private fun clientCb(addr: String) = object : BluetoothGattCallback() {
    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) = main.post {
      if (state == BluetoothProfile.STATE_CONNECTED) { g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH); g.requestMtu(517) }
      else dropOut(addr, g, "status $status")
    }.let { }
    override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) = main.post { outs[addr]?.mtu = mtu - 3; g.discoverServices() }.let { }
    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = main.post {
      val o = outs[addr] ?: return@post
      val s = g.getService(SVC) ?: run { g.disconnect(); return@post }
      o.rx = s.getCharacteristic(RX); val tx = s.getCharacteristic(TX) ?: run { g.disconnect(); return@post }
      g.setCharacteristicNotification(tx, true)
      val d = tx.getDescriptor(CCCD)
      if (Build.VERSION.SDK_INT >= 33) g.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
      else @Suppress("DEPRECATION") run { d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE; g.writeDescriptor(d) }
    }.let { }
    override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) = main.post {
      val o = outs[addr] ?: return@post
      if (status != BluetoothGatt.GATT_SUCCESS) { g.disconnect(); return@post }
      o.up = true; backoff.remove(addr); dlog("up central ${o.link} mtu=${o.mtu}")
      emit(mapOf("e" to "up", "link" to o.link, "role" to "central", "mtu" to o.mtu)); g.readRemoteRssi()
    }.let { }
    override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) = main.post {
      dlog("onWrite status=$status")
      outs[addr]?.let { it.busy = false; pumpOut(it) }
    }.let { }
    @Deprecated("API < 33") override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
      @Suppress("DEPRECATION") val v = c.value ?: return; rxOut(addr, v.copyOf())
    }
    override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) = rxOut(addr, value.copyOf())
    override fun onReadRemoteRssi(g: BluetoothGatt, rssi: Int, status: Int) = main.post { outs[addr]?.let { emit(mapOf("e" to "rssi", "link" to it.link, "rssi" to rssi)) } }.let { }
  }
  private fun rxOut(addr: String, v: ByteArray) {
    dlog("rx(central) len=${v.size}"); main.post { outs[addr]?.let { emit(mapOf("e" to "rx", "link" to it.link, "data" to v)) } } }
  private fun dropOut(addr: String, g: BluetoothGatt, why: String) {
    g.close()
    val o = outs.remove(addr) ?: return
    if (o.up) emit(mapOf("e" to "down", "link" to o.link, "reason" to why))
    val n = min((backoff[addr]?.second ?: 0) + 1, 5)
    val delay = (min(30.0, 2.0.pow(n - 1)) * 1000 + Random.nextInt(0, 1000)).toLong()
    backoff[addr] = Pair(System.currentTimeMillis() + delay, n)
    emit(mapOf("e" to "retry", "delay_ms" to delay))
  }

  // ---------- periferic ----------
  private val serverCb = object : BluetoothGattServerCallback() {
    override fun onConnectionStateChange(d: BluetoothDevice, status: Int, state: Int) = main.post {
      if (state == BluetoothProfile.STATE_CONNECTED) { if (!ins.containsKey(d.address)) ins[d.address] = In(d, newLink("p")) }
      else ins.remove(d.address)?.let { if (it.subscribed) emit(mapOf("e" to "down", "link" to it.link, "reason" to "status $status")) }
    }.let { }
    override fun onMtuChanged(d: BluetoothDevice, mtu: Int) = main.post { ins[d.address]?.mtu = mtu - 3 }.let { }
    override fun onDescriptorWriteRequest(d: BluetoothDevice, id: Int, desc: BluetoothGattDescriptor, prep: Boolean, resp: Boolean, off: Int, v: ByteArray?) {
      if (resp) server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, 0, null)
      main.post {
        val i = ins[d.address] ?: In(d, newLink("p")).also { ins[d.address] = it }
        val enable = v != null && v.isNotEmpty() && v[0].toInt() != 0
        dlog("cccd enable=$enable mtu=${i.mtu}")
        if (enable && !i.subscribed) { i.subscribed = true; emit(mapOf("e" to "up", "link" to i.link, "role" to "peripheral", "mtu" to i.mtu)) }
        else if (!enable && i.subscribed) { i.subscribed = false; emit(mapOf("e" to "down", "link" to i.link, "reason" to "unsubscribe")) }
      }
    }
    override fun onCharacteristicWriteRequest(d: BluetoothDevice, id: Int, c: BluetoothGattCharacteristic, prep: Boolean, resp: Boolean, off: Int, v: ByteArray?) {
      if (resp) server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, 0, null)
      val data = v?.copyOf() ?: return
      dlog("rx(peripheral) len=${data.size} resp=$resp")
      main.post { ins[d.address]?.let { emit(mapOf("e" to "rx", "link" to it.link, "data" to data)) } }
    }
    override fun onNotificationSent(dev: BluetoothDevice, status: Int) {
      main.post { dlog("onNotificationSent status=$status"); ins[dev.address]?.let { it.busy = false; pumpIn(it) } }
    }
  }
}
