import Foundation
import Flutter
import CoreLocation
import UIKit

/// The phone's sensors for the Dart side, with no radio of its own:
/// 1) GPS through CoreLocation, as `gnss` events;
/// 2) the compass heading, as a separate stream (`crowdhops/heading`).
/// The Bluetooth links of the mesh are in `MeshV1Ble` (AppDelegate.swift).
final class MeshTransportPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  static let methodChannelName = "crowdhops/mesh_transport"
  static let eventChannelName = "crowdhops/mesh_events"

  private var eventSink: FlutterEventSink?
  private var locationManager: CLLocationManager?
  private var headingSink: FlutterEventSink?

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
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startGnss":
      startGnss()
      result(nil)
    case "stopGnss":
      locationManager?.stopUpdatingLocation()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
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

  private func emit(_ payload: [String: Any]) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(payload)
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
