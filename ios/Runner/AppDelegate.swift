import Flutter
import UIKit

final class SyriusPrivacyOverlayManager {
  static let shared = SyriusPrivacyOverlayManager()
  private let overlayTag = 948271
  var isEnabled = true

  private init() {}

  func show(in window: UIWindow?) {
    guard isEnabled, let window = window else { return }
    if window.viewWithTag(overlayTag) != nil { return }

    let blurEffect = UIBlurEffect(style: .systemChromeMaterialDark)
    let blurView = UIVisualEffectView(effect: blurEffect)
    blurView.frame = window.bounds
    blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    blurView.tag = overlayTag
    window.addSubview(blurView)
  }

  func hide(in window: UIWindow?) {
    window?.viewWithTag(overlayTag)?.removeFromSuperview()
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "network.zenon.syrius.mobile/platform",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "excludeFromBackup":
        guard
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String
        else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "Missing path argument",
              details: nil
            )
          )
          return
        }
        var url = URL(fileURLWithPath: path)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        do {
          try url.setResourceValues(resourceValues)
          result(nil)
        } catch {
          result(
            FlutterError(
              code: "EXCLUDE_BACKUP_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      case "setPrivacyScreenEnabled":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? true
        SyriusPrivacyOverlayManager.shared.isEnabled = enabled
        if !enabled {
          DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
              if let windowScene = scene as? UIWindowScene {
                for window in windowScene.windows {
                  SyriusPrivacyOverlayManager.shared.hide(in: window)
                }
              }
            }
          }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    platformChannel = channel
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    super.applicationWillResignActive(application)
    SyriusPrivacyOverlayManager.shared.show(in: window)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    SyriusPrivacyOverlayManager.shared.hide(in: window)
  }
}
