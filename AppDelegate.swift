import Flutter
import ReplayKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let appGroup = "group.__APP_ID__"
  private let extensionId = "__APP_ID__.Broadcast"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "screenlive/streamer",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let shared = UserDefaults(suiteName: appGroup),
      let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    else {
      result(FlutterError(code: "app_group", message: "App Group is not set up in Xcode", details: nil))
      return
    }

    switch call.method {
    case "start":
      guard let config = call.arguments as? [String: Any] else { return result(nil) }
      for (key, value) in config { shared.set(value, forKey: key) }
      showBroadcastPicker()
      result(nil)
    case "stop":
      result(nil)  // iOS only lets the user stop a broadcast from the system panel.
    case "status":
      // The extension updates a heartbeat every second while it runs.
      let age = Date().timeIntervalSince1970 - shared.double(forKey: "heartbeat")
      let status = shared.string(forKey: "status") ?? "idle"
      result(age < 5 || status.hasPrefix("error") ? status : "idle")
    case "setOverlay":
      if let data = (call.arguments as? FlutterStandardTypedData)?.data {
        try? data.write(to: folder.appendingPathComponent("overlay.png"), options: .atomic)
      }
      result(nil)
    case "setMuted":
      shared.set(call.arguments as? Bool ?? false, forKey: "muted")
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Opens the system screen-broadcast panel for our extension.
  private func showBroadcastPicker() {
    let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
    picker.preferredExtension = extensionId
    picker.showsMicrophoneButton = true
    for case let button as UIButton in picker.subviews {
      button.sendActions(for: .touchUpInside)
    }
  }
}
