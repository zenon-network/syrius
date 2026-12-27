import Flutter
import UIKit
import UniformTypeIdentifiers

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

private final class SyriusSecureCaptureTextField: UITextField {
  override init(frame: CGRect) {
    super.init(frame: frame)
    isSecureTextEntry = true
    isUserInteractionEnabled = false
    backgroundColor = .clear
    borderStyle = .none
    clipsToBounds = false
    layer.masksToBounds = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var canBecomeFirstResponder: Bool { false }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    return nil
  }

  override func textRect(forBounds bounds: CGRect) -> CGRect {
    return bounds
  }

  override func editingRect(forBounds bounds: CGRect) -> CGRect {
    return bounds
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if let containerView = secureContainerView {
      containerView.frame = bounds
      containerView.clipsToBounds = false
      containerView.layer.masksToBounds = false
    }
  }

  var secureContainerView: UIView? {
    if let canvasView = subviews.first(where: {
      let name = String(describing: type(of: $0))
      return name.contains("TextLayoutCanvasView") || name.contains("CanvasView")
    }) {
      return canvasView
    }
    return subviews.first
  }

  var secureContainerLayer: CALayer? {
    if let containerView = secureContainerView {
      containerView.frame = bounds
      containerView.clipsToBounds = false
      containerView.layer.masksToBounds = false
      return containerView.layer
    }
    if let sublayer = layer.sublayers?.last ?? layer.sublayers?.first {
      sublayer.frame = bounds
      sublayer.masksToBounds = false
      return sublayer
    }
    return nil
  }
}

final class SyriusSecureCaptureManager {
  static let shared = SyriusSecureCaptureManager()

  private struct ProtectedWindowEntry {
    weak var window: UIWindow?
    let textField: SyriusSecureCaptureTextField
    weak var originalSuperlayer: CALayer?
  }

  private struct CoveredWindowEntry {
    weak var window: UIWindow?
  }

  private let captureCoverTag = 948272
  private(set) var isEnabled = false
  private var protectedWindows: [ObjectIdentifier: ProtectedWindowEntry] = [:]
  private var coveredWindows: [ObjectIdentifier: CoveredWindowEntry] = [:]
  private var screenCaptureObserver: NSObjectProtocol?

  private init() {}

  deinit {
    stopObservingScreenCapture()
  }

  func setEnabled(_ enabled: Bool, windows: [UIWindow]) {
    isEnabled = enabled
    cleanupReleasedWindows()

    if enabled {
      startObservingScreenCapture()
      for window in windows {
        protect(window: window)
      }
      updateCaptureCoverOverlays(windows: windows)
    } else {
      stopObservingScreenCapture()
      let entries = Array(protectedWindows.values)
      protectedWindows.removeAll()
      for entry in entries {
        restore(entry: entry)
      }
      hideCaptureCovers(windows: windows)
    }
  }

  func reapplyIfNeeded(to window: UIWindow?) {
    guard isEnabled, let window = window else { return }
    cleanupReleasedWindows()
    protect(window: window)
    updateCaptureCoverOverlays(windows: connectedApplicationWindows(including: window))
  }

  private func startObservingScreenCapture() {
    guard screenCaptureObserver == nil else { return }
    screenCaptureObserver = NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      guard let self = self else { return }
      self.cleanupReleasedWindows()
      let windows = self.connectedApplicationWindows(including: nil)
      if self.isEnabled {
        self.updateCaptureCoverOverlays(windows: windows)
      } else {
        self.hideCaptureCovers(windows: windows)
      }
    }
  }

  private func stopObservingScreenCapture() {
    if let observer = screenCaptureObserver {
      NotificationCenter.default.removeObserver(observer)
      screenCaptureObserver = nil
    }
  }

  private func connectedApplicationWindows(including extraWindow: UIWindow?) -> [UIWindow] {
    var seen = Set<ObjectIdentifier>()
    var windows: [UIWindow] = []
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        for window in windowScene.windows {
          let id = ObjectIdentifier(window)
          if seen.insert(id).inserted {
            windows.append(window)
          }
        }
      }
    }
    if let extraWindow = extraWindow {
      let id = ObjectIdentifier(extraWindow)
      if seen.insert(id).inserted {
        windows.append(extraWindow)
      }
    }
    for entry in coveredWindows.values {
      if let window = entry.window {
        let id = ObjectIdentifier(window)
        if seen.insert(id).inserted {
          windows.append(window)
        }
      }
    }
    return windows
  }

  private func isAnyScreenCaptured(in windows: [UIWindow]) -> Bool {
    if windows.contains(where: { $0.screen.isCaptured }) {
      return true
    }
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene, windowScene.screen.isCaptured {
        return true
      }
    }
    return false
  }

  private func updateCaptureCoverOverlays(windows: [UIWindow]) {
    guard isEnabled, isAnyScreenCaptured(in: windows) else {
      hideCaptureCovers(windows: windows)
      return
    }
    for window in windows where isEligibleWindow(window) {
      showCaptureCover(in: window)
    }
  }

  private func showCaptureCover(in window: UIWindow) {
    let id = ObjectIdentifier(window)
    coveredWindows[id] = CoveredWindowEntry(window: window)
    if let existing = window.viewWithTag(captureCoverTag) {
      existing.frame = window.bounds
      window.bringSubviewToFront(existing)
      return
    }

    let coverView = UIView(frame: window.bounds)
    coverView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    coverView.backgroundColor = UIColor.black
    coverView.tag = captureCoverTag

    let blurEffect = UIBlurEffect(style: .systemChromeMaterialDark)
    let blurView = UIVisualEffectView(effect: blurEffect)
    blurView.frame = coverView.bounds
    blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    coverView.addSubview(blurView)

    window.addSubview(coverView)
    window.bringSubviewToFront(coverView)
  }

  private func hideCaptureCovers(windows: [UIWindow]) {
    var seen = Set<ObjectIdentifier>()
    for window in windows {
      if seen.insert(ObjectIdentifier(window)).inserted {
        window.viewWithTag(captureCoverTag)?.removeFromSuperview()
      }
    }
    for entry in coveredWindows.values {
      if let window = entry.window, seen.insert(ObjectIdentifier(window)).inserted {
        window.viewWithTag(captureCoverTag)?.removeFromSuperview()
      }
    }
    coveredWindows.removeAll()
  }

  private func isEligibleWindow(_ window: UIWindow) -> Bool {
    guard
      window.windowLevel == .normal,
      !window.isHidden,
      window.rootViewController != nil
    else {
      return false
    }
    let className = String(describing: type(of: window))
    if className.contains("UITextEffects") || className.contains("UIRemoteKeyboard") {
      return false
    }
    return true
  }

  private func isDescendant(_ layer: CALayer, of ancestor: CALayer) -> Bool {
    var current: CALayer? = layer
    while let node = current {
      if node === ancestor {
        return true
      }
      current = node.superlayer
    }
    return false
  }

  private func protect(window: UIWindow) {
    guard isEligibleWindow(window) else { return }

    let id = ObjectIdentifier(window)
    if let existing = protectedWindows[id] {
      if existing.textField.superview === window,
        let secureLayer = existing.textField.secureContainerLayer,
        window.layer.superlayer === secureLayer,
        existing.textField.layer.superlayer != nil
      {
        existing.textField.isSecureTextEntry = true
        existing.textField.frame = window.bounds
        return
      }
      protectedWindows.removeValue(forKey: id)
      restore(entry: existing)
    }

    guard let superlayer = window.layer.superlayer else { return }

    let field = SyriusSecureCaptureTextField(frame: window.bounds)
    field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.insertSubview(field, at: 0)
    field.layoutIfNeeded()

    guard
      let secureLayer = field.secureContainerLayer,
      secureLayer !== window.layer,
      superlayer !== field.layer,
      !isDescendant(superlayer, of: field.layer)
    else {
      field.removeFromSuperview()
      return
    }

    let originalIndex = superlayer.sublayers?.firstIndex(of: window.layer)
    if let originalIndex = originalIndex {
      superlayer.insertSublayer(field.layer, at: UInt32(originalIndex))
    } else {
      superlayer.addSublayer(field.layer)
    }
    secureLayer.addSublayer(window.layer)

    protectedWindows[id] = ProtectedWindowEntry(
      window: window,
      textField: field,
      originalSuperlayer: superlayer
    )
  }

  private func restore(entry: ProtectedWindowEntry) {
    entry.textField.isSecureTextEntry = false
    if let window = entry.window {
      let candidateSuperlayer = entry.textField.layer.superlayer ?? entry.originalSuperlayer
      if let targetSuperlayer = candidateSuperlayer,
        targetSuperlayer !== window.layer,
        !isDescendant(targetSuperlayer, of: window.layer)
      {
        if let fieldIndex = targetSuperlayer.sublayers?.firstIndex(of: entry.textField.layer) {
          targetSuperlayer.insertSublayer(window.layer, at: UInt32(fieldIndex))
        } else if window.layer.superlayer !== targetSuperlayer {
          targetSuperlayer.addSublayer(window.layer)
        }
      }
    }
    entry.textField.layer.removeFromSuperlayer()
    entry.textField.removeFromSuperview()
  }

  private func cleanupReleasedWindows() {
    let staleProtectedIds = protectedWindows.compactMap { key, value in
      value.window == nil ? key : nil
    }
    for id in staleProtectedIds {
      if let entry = protectedWindows.removeValue(forKey: id) {
        entry.textField.layer.removeFromSuperlayer()
        entry.textField.removeFromSuperview()
      }
    }
    let staleCoveredIds = coveredWindows.compactMap { key, value in
      value.window == nil ? key : nil
    }
    for id in staleCoveredIds {
      coveredWindows.removeValue(forKey: id)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: FlutterMethodChannel?
  private var screenshotObserver: NSObjectProtocol?

  deinit {
    stopObservingScreenshots()
  }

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
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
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
          DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            for window in self.allApplicationWindows() {
              SyriusPrivacyOverlayManager.shared.hide(in: window)
            }
          }
        }
        result(nil)
      case "setSecureCaptureProtection":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        DispatchQueue.main.async { [weak self] in
          guard let self = self else {
            result(nil)
            return
          }
          SyriusSecureCaptureManager.shared.setEnabled(
            enabled,
            windows: self.allApplicationWindows()
          )
          if enabled {
            self.startObservingScreenshots()
          } else {
            self.stopObservingScreenshots()
          }
          result(nil)
        }
      case "copySensitiveToClipboard":
        guard
          let args = call.arguments as? [String: Any],
          let text = args["text"] as? String
        else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "Missing text argument",
              details: nil
            )
          )
          return
        }
        let rawTtl = args["ttlSeconds"] as? Int ?? 120
        let ttlSeconds = rawTtl > 0 ? rawTtl : 120
        DispatchQueue.main.async {
          UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [
              .localOnly: true,
              .expirationDate: Date().addingTimeInterval(TimeInterval(ttlSeconds)),
            ]
          )
          result(nil)
        }
      case "isDeviceCompromised":
        result(self.isDeviceJailbroken())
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
    SyriusSecureCaptureManager.shared.reapplyIfNeeded(to: window)
  }

  private func allApplicationWindows() -> [UIWindow] {
    var seen = Set<ObjectIdentifier>()
    var windows: [UIWindow] = []
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        for window in windowScene.windows {
          let id = ObjectIdentifier(window)
          if seen.insert(id).inserted {
            windows.append(window)
          }
        }
      }
    }
    if let appWindow = window {
      let id = ObjectIdentifier(appWindow)
      if seen.insert(id).inserted {
        windows.append(appWindow)
      }
    }
    return windows
  }

  private func startObservingScreenshots() {
    guard screenshotObserver == nil else { return }
    screenshotObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.userDidTakeScreenshotNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      guard let self = self, SyriusSecureCaptureManager.shared.isEnabled else { return }
      self.platformChannel?.invokeMethod("onScreenshotDetected", arguments: nil)
    }
  }

  private func stopObservingScreenshots() {
    if let observer = screenshotObserver {
      NotificationCenter.default.removeObserver(observer)
      screenshotObserver = nil
    }
  }

  private func isDeviceJailbroken() -> Bool {
    #if targetEnvironment(simulator)
      return false
    #else
      let suspiciousPaths = [
        "/Applications/Cydia.app",
        "/Applications/Sileo.app",
        "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib",
        "/bin/bash",
        "/usr/sbin/sshd",
        "/etc/apt",
        "/private/var/lib/apt",
        "/var/jb",
      ]
      let fm = FileManager.default
      for path in suspiciousPaths {
        if fm.fileExists(atPath: path) {
          return true
        }
      }
      let probePath = "/private/syrius_jb_probe_\(UUID().uuidString)"
      do {
        try "probe".write(toFile: probePath, atomically: true, encoding: .utf8)
        try? fm.removeItem(atPath: probePath)
        return true
      } catch {
        return false
      }
    #endif
  }
}
