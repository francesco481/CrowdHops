import Foundation
import Flutter
import CoreBluetooth
import CoreLocation
import MultipeerConnectivity
import UIKit

/// Native iOS Mesh Bridge combining:
/// 1) Plane 1: CoreBluetooth GATT Server & Client + Advertising/Scanning
///    (interoperates cross-platform with Android BLE via UUIDs 7C4D0001..0004)
/// 2) Plane 2: Apple MultipeerConnectivity ("crowdhops" service, 100% free, zero internet)
/// 3) Offline GNSS via CoreLocation
final class MeshTransportPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  static let methodChannelName = "crowdhops/mesh_transport"
  static let eventChannelName = "crowdhops/mesh_events"
  static let multipeerServiceType = "crowdhops"
  static let maxGattClients = 6

  static let serviceUUID = CBUUID(string: "7C4D0001-5A2E-4B8F-9E10-C40B1D000001")
  static let rxUUID = CBUUID(string: "7C4D0002-5A2E-4B8F-9E10-C40B1D000001")
  static let txUUID = CBUUID(string: "7C4D0003-5A2E-4B8F-9E10-C40B1D000001")
  static let beaconUUID = CBUUID(string: "7C4D0004-5A2E-4B8F-9E10-C40B1D000001")

  private struct GattPeerChars {
    var rx: CBCharacteristic?
    var tx: CBCharacteristic?
    var beacon: CBCharacteristic?
  }

  private var eventSink: FlutterEventSink?
  private var localPeerID: MCPeerID?
  private var mcSession: MCSession?
  private var mcAdvertiser: MCNearbyServiceAdvertiser?
  private var mcBrowser: MCNearbyServiceBrowser?

  private var centralManager: CBCentralManager?
  private var peripheralManager: CBPeripheralManager?
  private var txCharacteristic: CBMutableCharacteristic?
  private var beaconCharacteristic: CBMutableCharacteristic?
  private var subscribedCentrals = Set<UUID>()
  private var peripherals: [UUID: CBPeripheral] = [:]
  private var peripheralChars: [UUID: GattPeerChars] = [:]
  private var readyPeripherals = Set<UUID>()

  private var latestBeaconData = Data(count: 18)
  private var locationManager: CLLocationManager?
  private var headingSink: FlutterEventSink?
  private var started = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = MeshTransportPlugin()
    let method = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: method)

    let events = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: registrar.messenger()
    )
    events.setStreamHandler(instance)

    let heading = FlutterEventChannel(
      name: "crowdhops/heading",
      binaryMessenger: registrar.messenger()
    )
    heading.setStreamHandler(CompassHeadingStream(plugin: instance))
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.eventSink = events
    emitPeerCount()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "requestPermissions":
      locationManager = locationManager ?? CLLocationManager()
      locationManager?.delegate = self
      locationManager?.requestWhenInUseAuthorization()
      if centralManager == nil {
        centralManager = CBCentralManager(delegate: self, queue: nil)
      }
      if peripheralManager == nil {
        peripheralManager = CBPeripheralManager(delegate: self, queue: nil)
      }
      result(true)
    case "start":
      let displayName = (args?["displayName"] as? String) ?? UIDevice.current.name
      startMesh(displayName: displayName)
      result(nil)
    case "stop":
      stopMesh()
      result(nil)
    case "startGnss":
      // GPS alone, for the Ditto transport: no Multipeer, no CoreBluetooth.
      startGnss()
      result(nil)
    case "stopGnss":
      locationManager?.stopUpdatingLocation()
      result(nil)
    case "updateBeacon":
      if let typed = args?["bytes"] as? FlutterStandardTypedData, typed.data.count == 18 {
        latestBeaconData = typed.data
        beaconCharacteristic?.value = latestBeaconData
        pushBeaconToConnectedPeripherals(typed.data)
      }
      result(nil)
    case "broadcastPacket":
      if let typed = args?["bytes"] as? FlutterStandardTypedData {
        sendPacketToAllPeers(typed.data)
      }
      result(nil)
    case "sendPacketToPeer":
      if let typed = args?["bytes"] as? FlutterStandardTypedData {
        sendPacketToAllPeers(typed.data)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startMesh(displayName: String) {
    if !started {
      started = true

      let peerID = MCPeerID(displayName: String(displayName.prefix(32)))
      localPeerID = peerID
      let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
      session.delegate = self
      mcSession = session

      let adv = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: Self.multipeerServiceType)
      adv.delegate = self
      adv.startAdvertisingPeer()
      mcAdvertiser = adv

      let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.multipeerServiceType)
      browser.delegate = self
      browser.startBrowsingForPeers()
      mcBrowser = browser
    }

    centralManager = centralManager ?? CBCentralManager(delegate: self, queue: nil)
    peripheralManager = peripheralManager ?? CBPeripheralManager(delegate: self, queue: nil)
    if centralManager?.state == .poweredOn {
      centralManager?.scanForPeripherals(
        withServices: [Self.serviceUUID],
        options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
      )
    }

    startGnss()
  }

  private func startGnss() {
    let lm = getLocationManager()
    lm.desiredAccuracy = kCLLocationAccuracyBest
    lm.distanceFilter = 1
    lm.requestWhenInUseAuthorization()
    lm.startUpdatingLocation()
  }

  private func getLocationManager() -> CLLocationManager {
    if let locationManager {
      locationManager.delegate = self
      return locationManager
    }
    let manager = CLLocationManager()
    manager.delegate = self
    locationManager = manager
    return manager
  }

  fileprivate func startHeading(events: @escaping FlutterEventSink) -> FlutterError? {
    guard CLLocationManager.headingAvailable() else {
      return FlutterError(code: "heading_unavailable", message: "No compass sensor", details: nil)
    }
    headingSink = events
    let manager = getLocationManager()
    manager.headingOrientation = screenHeadingOrientation
    manager.startUpdatingHeading()
    return nil
  }

  fileprivate func stopHeading() {
    locationManager?.stopUpdatingHeading()
    headingSink = nil
  }

  private var screenHeadingOrientation: CLDeviceOrientation {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    switch scene?.interfaceOrientation {
    case .landscapeLeft: return .landscapeRight
    case .landscapeRight: return .landscapeLeft
    case .portraitUpsideDown: return .portraitUpsideDown
    default: return .portrait
    }
  }

  private func stopMesh() {
    guard started else { return }
    started = false
    mcAdvertiser?.stopAdvertisingPeer()
    mcBrowser?.stopBrowsingForPeers()
    mcSession?.disconnect()
    centralManager?.stopScan()
    for p in peripherals.values {
      centralManager?.cancelPeripheralConnection(p)
    }
    peripherals.removeAll()
    peripheralChars.removeAll()
    readyPeripherals.removeAll()
    subscribedCentrals.removeAll()
    peripheralManager?.stopAdvertising()
    locationManager?.stopUpdatingLocation()
    emitPeerCount()
  }

  private func pushBeaconToConnectedPeripherals(_ data: Data) {
    for id in readyPeripherals {
      guard let p = peripherals[id], let b = peripheralChars[id]?.beacon else { continue }
      let writeType: CBCharacteristicWriteType = b.properties.contains(.write) ? .withResponse : .withoutResponse
      p.writeValue(data, for: b, type: writeType)
    }
  }

  private func sendPacketToAllPeers(_ data: Data) {
    if let session = mcSession, !session.connectedPeers.isEmpty {
      try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }
    if let tx = txCharacteristic, let pm = peripheralManager, !subscribedCentrals.isEmpty {
      pm.updateValue(data, for: tx, onSubscribedCentrals: nil)
    }
    for id in readyPeripherals {
      guard let p = peripherals[id], let rx = peripheralChars[id]?.rx else { continue }
      let writeType: CBCharacteristicWriteType = rx.properties.contains(.write) ? .withResponse : .withoutResponse
      p.writeValue(data, for: rx, type: writeType)
    }
  }

  private func emitPeerCount() {
    let mcCount = mcSession?.connectedPeers.count ?? 0
    let bleCount = readyPeripherals.count + subscribedCentrals.count
    emit(["kind": "peers", "count": mcCount + bleCount])
  }

  private func emit(_ payload: [String: Any]) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(payload)
    }
  }
}

extension MeshTransportPlugin: MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
  func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
    emitPeerCount()
  }

  func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
    if data.count == 18 && ((data[0] >> 5) & 0x07) == 1 {
      emit([
        "kind": "beacon",
        "peerId": peerID.displayName,
        "bytes": FlutterStandardTypedData(bytes: data),
        "rssi": -54
      ])
    } else {
      emit([
        "kind": "packet",
        "peerId": peerID.displayName,
        "bytes": FlutterStandardTypedData(bytes: data)
      ])
    }
  }

  func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
  func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
  func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

  func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
    invitationHandler(true, mcSession)
  }

  func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
    if let session = mcSession {
      browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }
  }

  func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension MeshTransportPlugin: CBCentralManagerDelegate, CBPeripheralManagerDelegate, CBPeripheralDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard started && central.state == .poweredOn else { return }
    central.scanForPeripherals(
      withServices: [Self.serviceUUID],
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
    )
  }

  func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
    if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
       let beaconBytes = serviceData[Self.serviceUUID],
       beaconBytes.count == 18 {
      emit([
        "kind": "beacon",
        "peerId": peripheral.identifier.uuidString,
        "bytes": FlutterStandardTypedData(bytes: beaconBytes),
        "rssi": RSSI.intValue
      ])
    }
    let id = peripheral.identifier
    guard peripherals[id] == nil, peripherals.count < Self.maxGattClients else { return }
    peripherals[id] = peripheral
    peripheral.delegate = self
    central.connect(peripheral, options: nil)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    peripheral.delegate = self
    peripheral.discoverServices([Self.serviceUUID])
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    let id = peripheral.identifier
    peripherals.removeValue(forKey: id)
    peripheralChars.removeValue(forKey: id)
    if readyPeripherals.remove(id) != nil {
      emitPeerCount()
    }
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    let id = peripheral.identifier
    peripherals.removeValue(forKey: id)
    peripheralChars.removeValue(forKey: id)
    if readyPeripherals.remove(id) != nil {
      emitPeerCount()
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard error == nil, let services = peripheral.services else { return }
    for svc in services where svc.uuid == Self.serviceUUID {
      peripheral.discoverCharacteristics([Self.rxUUID, Self.txUUID, Self.beaconUUID], for: svc)
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard error == nil, let chars = service.characteristics else { return }
    let id = peripheral.identifier
    var entry = peripheralChars[id] ?? GattPeerChars()
    for c in chars {
      if c.uuid == Self.rxUUID { entry.rx = c }
      if c.uuid == Self.txUUID { entry.tx = c }
      if c.uuid == Self.beaconUUID { entry.beacon = c }
    }
    peripheralChars[id] = entry

    if let tx = entry.tx {
      peripheral.setNotifyValue(true, for: tx)
    }
    if let beacon = entry.beacon {
      peripheral.readValue(for: beacon)
      let writeType: CBCharacteristicWriteType = beacon.properties.contains(.write) ? .withResponse : .withoutResponse
      peripheral.writeValue(latestBeaconData, for: beacon, type: writeType)
    }
    if entry.rx != nil || entry.tx != nil {
      readyPeripherals.insert(id)
      emitPeerCount()
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard error == nil, let data = characteristic.value else { return }
    let id = peripheral.identifier.uuidString
    if characteristic.uuid == Self.beaconUUID {
      if data.count == 18 && ((data[0] >> 5) & 0x07) == 1 {
        emit([
          "kind": "beacon",
          "peerId": id,
          "bytes": FlutterStandardTypedData(bytes: data),
          "rssi": -58
        ])
      }
    } else if characteristic.uuid == Self.txUUID {
      emit([
        "kind": "packet",
        "peerId": id,
        "bytes": FlutterStandardTypedData(bytes: data)
      ])
    }
  }

  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    guard peripheral.state == .poweredOn else { return }
    let service = CBMutableService(type: Self.serviceUUID, primary: true)
    let rx = CBMutableCharacteristic(
      type: Self.rxUUID,
      properties: [.write, .writeWithoutResponse],
      value: nil,
      permissions: [.writeable]
    )
    let tx = CBMutableCharacteristic(
      type: Self.txUUID,
      properties: [.notify],
      value: nil,
      permissions: [.readable]
    )
    let beacon = CBMutableCharacteristic(
      type: Self.beaconUUID,
      // Peers both read this phone's beacon and write their own here. Core
      // Bluetooth refuses a writable characteristic that has a stored value,
      // so the value is served on request (didReceiveRead below).
      properties: [.read, .write, .writeWithoutResponse],
      value: nil,
      permissions: [.readable, .writeable]
    )
    txCharacteristic = tx
    beaconCharacteristic = beacon
    service.characteristics = [rx, tx, beacon]
    peripheral.removeAllServices()
    peripheral.add(service)
    peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [Self.serviceUUID]])
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
    if characteristic.uuid == Self.txUUID {
      subscribedCentrals.insert(central.identifier)
      emitPeerCount()
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
    if characteristic.uuid == Self.txUUID {
      subscribedCentrals.remove(central.identifier)
      emitPeerCount()
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
    guard request.characteristic.uuid == Self.beaconUUID else {
      peripheral.respond(to: request, withResult: .readNotPermitted)
      return
    }
    guard request.offset <= latestBeaconData.count else {
      peripheral.respond(to: request, withResult: .invalidOffset)
      return
    }
    request.value = latestBeaconData.subdata(in: request.offset..<latestBeaconData.count)
    peripheral.respond(to: request, withResult: .success)
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    for req in requests {
      if let data = req.value {
        if req.characteristic.uuid == Self.rxUUID {
          emit([
            "kind": "packet",
            "peerId": req.central.identifier.uuidString,
            "bytes": FlutterStandardTypedData(bytes: data)
          ])
        } else if req.characteristic.uuid == Self.beaconUUID,
                  data.count == 18 && ((data[0] >> 5) & 0x07) == 1 {
          emit([
            "kind": "beacon",
            "peerId": req.central.identifier.uuidString,
            "bytes": FlutterStandardTypedData(bytes: data),
            "rssi": -58
          ])
        }
      }
      peripheral.respond(to: req, withResult: .success)
    }
  }
}

extension MeshTransportPlugin: CLLocationManagerDelegate {
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let loc = locations.last, loc.horizontalAccuracy >= 0,
          abs(loc.timestamp.timeIntervalSinceNow) <= 30 else { return }
    emit([
      "kind": "gnss",
      "lat": loc.coordinate.latitude,
      "lng": loc.coordinate.longitude
    ])
  }

  func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
    let orientation = screenHeadingOrientation
    if manager.headingOrientation != orientation {
      manager.headingOrientation = orientation
      headingSink?(nil)
      return
    }
    headingSink?(heading.headingAccuracy >= 0 && heading.trueHeading >= 0
      ? heading.trueHeading : nil)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code == .denied {
      emit(["kind": "gnss"])
    }
  }
}

private final class CompassHeadingStream: NSObject, FlutterStreamHandler {
  private weak var plugin: MeshTransportPlugin?

  init(plugin: MeshTransportPlugin) {
    self.plugin = plugin
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    return plugin?.startHeading(events: events)
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    plugin?.stopHeading()
    return nil
  }
}
