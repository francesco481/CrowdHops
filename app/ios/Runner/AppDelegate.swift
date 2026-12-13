import CoreBluetooth
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// BLE links of the mesh v1 protocol (channels mesh/ble). Idle until the
  /// Dart side starts it.
  let meshV1Ble = MeshV1Ble()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets the system show the app's local notifications (flutter_local_notifications).
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MeshTransportPlugin") {
      MeshTransportPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MeshV1Ble") {
      meshV1Ble.register(registrar.messenger())
    }
  }
}

// Legăturile BLE ale protocolului mesh v1 (docs/protocol/mesh-v1.md §8).
// Transport BLE nativ iOS (CoreBluetooth, API-uri publice). Fiecare telefon este simultan:
//  • periferic: advertising cu UUID-ul de serviciu mesh, caracteristici RX (write / write-without-response) și TX (notify);
//  • central: scanare după același UUID, conectare, abonare la TX, scriere în RX.
// Legăturile primesc ID-uri temporare ("c1", "p2"); identificatorii CoreBluetooth și adresele radio nu ies din acest fișier.
// Control de flux: central → canSendWriteWithoutResponse / peripheralIsReady; periferic → updateValue==false / isReady.

final class MeshV1Ble: NSObject, FlutterStreamHandler, CBCentralManagerDelegate, CBPeripheralDelegate, CBPeripheralManagerDelegate {
  static let svc = CBUUID(string: "4D534810-759B-4B6C-A475-6A6F66666C31")
  static let rxC = CBUUID(string: "4D534811-759B-4B6C-A475-6A6F66666C31")   // scris de central
  static let txC = CBUUID(string: "4D534812-759B-4B6C-A475-6A6F66666C31")   // notify către central

  private var sink: FlutterEventSink?
  private var cm: CBCentralManager?
  private var pm: CBPeripheralManager?
  private var txChar: CBMutableCharacteristic?
  private var running = false
  private var maxLinks = 6
  private var seq = 0

  // central
  private final class Out { var p: CBPeripheral; var link: String; var rx: CBCharacteristic?; var q: [Data] = []; var up = false
    init(_ p: CBPeripheral, _ l: String) { self.p = p; link = l } }
  private var outs: [UUID: Out] = [:]
  private var backoff: [UUID: (until: Date, n: Int)] = [:]
  private var holdUntil: [UUID: Date] = [:]          // după închiderea unei conexiuni duble
  private var lastDiscoverEmit: [UUID: Date] = [:]
  // periferic
  private final class In { var c: CBCentral; var link: String; var q: [Data] = []
    init(_ c: CBCentral, _ l: String) { self.c = c; link = l } }
  private var ins: [UUID: In] = [:]

  func register(_ messenger: FlutterBinaryMessenger) {
    FlutterEventChannel(name: "mesh/ble/events", binaryMessenger: messenger).setStreamHandler(self)
    FlutterMethodChannel(name: "mesh/ble", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let a = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "start": self.start(maxLinks: a["maxLinks"] as? Int ?? 6); result(true)
      case "stop": self.stop(); result(true)
      case "send":
        let link = a["link"] as? String ?? ""
        let frames = (a["frames"] as? [FlutterStandardTypedData] ?? []).map { $0.data }
        result(self.send(link, frames))
      case "disconnect": self.disconnect(a["link"] as? String ?? "", hold: a["holdSec"] as? Double ?? 0); result(true)
      case "state": result(self.stateName())
      case "unhold": self.holdUntil.removeAll(); result(true)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  func onListen(withArguments _: Any?, eventSink e: @escaping FlutterEventSink) -> FlutterError? { sink = e; return nil }
  func onCancel(withArguments _: Any?) -> FlutterError? { sink = nil; return nil }
  private func emit(_ m: [String: Any]) { DispatchQueue.main.async { self.sink?(m) } }
  private func newLink(_ p: String) -> String { seq += 1; return "\(p)\(seq)" }

  // ---------- ciclu de viață ----------
  private func start(maxLinks: Int) {
    self.maxLinks = maxLinks; running = true
    // Fără restaurare de stare: conexiunile restaurate dintr-o sesiune veche blocau reconectarea (probă fizică P2).
    if cm == nil { cm = CBCentralManager(delegate: self, queue: .main) }
    if pm == nil { pm = CBPeripheralManager(delegate: self, queue: .main) }
    kick()
  }
  private func stop() {
    running = false
    cm?.stopScan(); pm?.stopAdvertising()
    for o in outs.values { cm?.cancelPeripheralConnection(o.p) }
    pm?.removeAllServices(); txChar = nil
    for i in ins.values { emit(["e": "down", "link": i.link, "reason": "stop"]) }
    ins.removeAll()
  }
  private func kick() {
    guard running else { return }
    // AllowDuplicates=true: perifericul e raportat repetat, deci îl putem conecta după expirarea backoff-ului
    if cm?.state == .poweredOn { cm?.scanForPeripherals(withServices: [MeshV1Ble.svc], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]) }
    if pm?.state == .poweredOn, txChar == nil {
      let rx = CBMutableCharacteristic(type: MeshV1Ble.rxC, properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable])
      let tx = CBMutableCharacteristic(type: MeshV1Ble.txC, properties: [.notify], value: nil, permissions: [.readable])
      let s = CBMutableService(type: MeshV1Ble.svc, primary: true); s.characteristics = [rx, tx]
      txChar = tx; pm?.add(s)
    }
  }
  private func stateName() -> String {
    switch cm?.state { case .poweredOn: return "on"; case .poweredOff: return "off"; case .unauthorized: return "unauthorized"; case .unsupported: return "unsupported"; default: return "unknown" }
  }
  private func linkCount() -> Int { outs.values.filter { $0.up }.count + ins.count }

  // ---------- trimitere ----------
  private func send(_ link: String, _ frames: [Data]) -> Bool {
    if let o = outs.values.first(where: { $0.link == link && $0.up }) { o.q += frames; pumpOut(o); return true }
    if let i = ins.values.first(where: { $0.link == link }) { i.q += frames; pumpIn(); return true }
    return false
  }
  private func pumpOut(_ o: Out) {
    guard let rx = o.rx else { return }
    while !o.q.isEmpty && o.p.canSendWriteWithoutResponse {
      o.p.writeValue(o.q.removeFirst(), for: rx, type: .withoutResponse)
    }
    if o.q.isEmpty { emit(["e": "drained", "link": o.link]) }
  }
  private func pumpIn() {
    guard let tx = txChar, let pm else { return }
    for i in ins.values {
      while let f = i.q.first {
        if !pm.updateValue(f, for: tx, onSubscribedCentrals: [i.c]) { return }   // coadă plină: așteptăm isReady
        i.q.removeFirst()
      }
      emit(["e": "drained", "link": i.link])
    }
  }
  private func disconnect(_ link: String, hold: Double = 0) {
    if let o = outs.values.first(where: { $0.link == link }) {
      if hold > 0 { holdUntil[o.p.identifier] = Date().addingTimeInterval(hold) }
      cm?.cancelPeripheralConnection(o.p)
    }
    // un central conectat la noi nu poate fi deconectat explicit; încetăm să-l servim
    if let (k, i) = ins.first(where: { $0.value.link == link }) { ins.removeValue(forKey: k); emit(["e": "down", "link": i.link, "reason": "local"]) }
  }

  // ---------- central ----------
  func centralManagerDidUpdateState(_ c: CBCentralManager) { emit(["e": "state", "v": stateName()]); kick() }
  func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData _: [String: Any], rssi: NSNumber) {
    if (lastDiscoverEmit[p.identifier]?.timeIntervalSinceNow ?? -10) < -5 { lastDiscoverEmit[p.identifier] = Date(); emit(["e": "discover", "rssi": rssi.intValue]) }
    guard running, outs[p.identifier] == nil, linkCount() < maxLinks else { return }
    if let b = backoff[p.identifier], b.until > Date() { return }
    if let h = holdUntil[p.identifier], h > Date() { return }
    let o = Out(p, newLink("c")); outs[p.identifier] = o; p.delegate = self
    c.connect(p, options: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in if let x = self?.outs[p.identifier], x === o, !x.up { self?.cm?.cancelPeripheralConnection(p); self?.dropOut(p, "timeout") } }
  }
  func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([MeshV1Ble.svc]) }
  func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error _: Error?) { dropOut(p, "fail") }
  func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error _: Error?) { dropOut(p, "disconnect") }
  private func dropOut(_ p: CBPeripheral, _ why: String) {
    guard let o = outs.removeValue(forKey: p.identifier) else { return }
    if o.up { emit(["e": "down", "link": o.link, "reason": why]) }
    // reîncercare cu backoff exponențial + jitter (1, 2, 4 … 30 s, ±1 s)
    let n = min((backoff[p.identifier]?.n ?? 0) + 1, 5)
    let delay = min(30.0, pow(2.0, Double(n - 1))) + Double.random(in: 0...1)
    backoff[p.identifier] = (Date().addingTimeInterval(delay), n)
    emit(["e": "retry", "delay_ms": Int(delay * 1000)])
  }
  func peripheral(_ p: CBPeripheral, didDiscoverServices _: Error?) {
    guard let s = p.services?.first(where: { $0.uuid == MeshV1Ble.svc }) else { cm?.cancelPeripheralConnection(p); return }
    p.discoverCharacteristics([MeshV1Ble.rxC, MeshV1Ble.txC], for: s)
  }
  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error _: Error?) {
    guard let o = outs[p.identifier] else { return }
    o.rx = s.characteristics?.first { $0.uuid == MeshV1Ble.rxC }
    if let tx = s.characteristics?.first(where: { $0.uuid == MeshV1Ble.txC }) { p.setNotifyValue(true, for: tx) } else { cm?.cancelPeripheralConnection(p) }
  }
  func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
    guard let o = outs[p.identifier], error == nil, ch.isNotifying, !o.up else { return }
    o.up = true; backoff[p.identifier] = nil
    emit(["e": "up", "link": o.link, "role": "central", "mtu": p.maximumWriteValueLength(for: .withoutResponse)])
    p.readRSSI()
  }
  func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error _: Error?) {
    guard let o = outs[p.identifier], let d = ch.value else { return }
    emit(["e": "rx", "link": o.link, "data": FlutterStandardTypedData(bytes: d)])
  }
  func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { if let o = outs[p.identifier] { pumpOut(o) } }
  func peripheral(_ p: CBPeripheral, didReadRSSI r: NSNumber, error _: Error?) {
    if let o = outs[p.identifier] { emit(["e": "rssi", "link": o.link, "rssi": r.intValue]) }
  }

  // ---------- periferic ----------
  func peripheralManagerDidUpdateState(_ m: CBPeripheralManager) { if m.state != .poweredOn { txChar = nil }; kick() }
  func peripheralManager(_ m: CBPeripheralManager, didAdd _: CBService, error: Error?) {
    if let error { emit(["e": "err", "msg": "service: \(error.localizedDescription)"]); return }
    m.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [MeshV1Ble.svc]])
  }
  func peripheralManager(_ m: CBPeripheralManager, central c: CBCentral, didSubscribeTo _: CBCharacteristic) {
    guard ins[c.identifier] == nil else { return }
    let i = In(c, newLink("p")); ins[c.identifier] = i
    emit(["e": "up", "link": i.link, "role": "peripheral", "mtu": c.maximumUpdateValueLength])
  }
  func peripheralManager(_ m: CBPeripheralManager, central c: CBCentral, didUnsubscribeFrom _: CBCharacteristic) {
    if let i = ins.removeValue(forKey: c.identifier) { emit(["e": "down", "link": i.link, "reason": "unsubscribe"]) }
  }
  func peripheralManager(_ m: CBPeripheralManager, didReceiveWrite reqs: [CBATTRequest]) {
    for r in reqs {
      if let i = ins[r.central.identifier], let d = r.value { emit(["e": "rx", "link": i.link, "data": FlutterStandardTypedData(bytes: d)]) }
    }
    if let first = reqs.first { m.respond(to: first, withResult: .success) }
  }
  func peripheralManagerIsReady(toUpdateSubscribers _: CBPeripheralManager) { pumpIn() }
}
