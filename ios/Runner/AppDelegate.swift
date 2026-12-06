import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "fitnep/launcher_icon",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "setMode" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let iconName: String?
      switch call.arguments as? String {
      case "light": iconName = "AppIcon-Light"
      case "dark": iconName = "AppIcon-Dark"
      case "system": iconName = nil
      default:
        result(FlutterError(code: "invalid-mode", message: "Unknown launcher appearance.", details: nil))
        return
      }

      let application = UIApplication.shared
      guard application.supportsAlternateIcons, application.alternateIconName != iconName else {
        result(nil)
        return
      }
      guard application.applicationState == .active else {
        result(FlutterError(code: "inactive", message: "The app is not active.", details: nil))
        return
      }
      application.setAlternateIconName(iconName) { error in
        if let error {
          result(FlutterError(code: "launcher-unavailable", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    }
  }
}
