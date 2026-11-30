import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:zenon_syrius_wallet_flutter/main.dart';

/// Describes host operating-system capabilities so shared application code
/// never invokes desktop-only or mobile-only plugins directly.
abstract interface class PlatformCapabilities {
  /// Whether the host runs on macOS, Windows, or Linux.
  bool get isDesktop;

  /// Whether the host runs on Android or iOS.
  bool get isMobile;

  /// Whether the host OS is Android.
  bool get isAndroid;

  /// Whether the host OS is iOS.
  bool get isIOS;

  /// Whether the host OS is macOS.
  bool get isMacOS;

  /// Whether the host OS is Windows.
  bool get isWindows;

  /// Whether the host OS is Linux.
  bool get isLinux;

  /// Whether desktop window sizing/focus/close management is available.
  bool get supportsWindowManagement;

  /// Whether a desktop system tray icon and menu are available.
  bool get supportsSystemTray;

  /// Whether OS login launch-at-startup registration is available.
  bool get supportsLaunchAtStartup;

  /// Whether on-screen desktop screenshot QR capture is available.
  bool get supportsScreenCapture;

  /// Whether the bundled native embedded Zenon node (`libznn`) is supported.
  bool get supportsEmbeddedNode;

  /// Whether desktop USB-HID hardware wallets (Ledger) are supported.
  bool get supportsUsbHardwareWallet;

  /// Whether mobile OS biometric authentication (Face ID / Touch ID / Biometrics)
  /// is supported.
  bool get supportsBiometricUnlock;

  /// Whether camera-based QR scanning via `ai_barcode_scanner` is supported.
  bool get supportsCameraQrScanner;

  /// Whether desktop drag-and-drop file import is supported.
  bool get supportsSystemFileDrop;

  /// Whether background clipboard polling (`clipboard_watcher`) is supported.
  bool get supportsClipboardWatcher;

  /// Whether desktop save-location file dialogs (`getSaveLocation`) should be
  /// used instead of mobile share sheets (`share_plus`).
  bool get supportsDesktopSaveDialog;
}

/// Default [PlatformCapabilities] implementation backed by runtime OS flags.
final class RuntimePlatformCapabilities implements PlatformCapabilities {
  /// Creates a [RuntimePlatformCapabilities] with explicit OS flags.
  const RuntimePlatformCapabilities({
    this.isAndroid = false,
    this.isIOS = false,
    this.isMacOS = false,
    this.isWindows = false,
    this.isLinux = false,
  });

  /// Creates a [RuntimePlatformCapabilities] detected from `dart:io`
  /// [Platform].
  factory RuntimePlatformCapabilities.current() {
    if (kIsWeb) {
      return const RuntimePlatformCapabilities();
    }
    return RuntimePlatformCapabilities(
      isAndroid: Platform.isAndroid,
      isIOS: Platform.isIOS,
      isMacOS: Platform.isMacOS,
      isWindows: Platform.isWindows,
      isLinux: Platform.isLinux,
    );
  }

  /// Creates capabilities matching an Android mobile host.
  const RuntimePlatformCapabilities.android()
    : isAndroid = true,
      isIOS = false,
      isMacOS = false,
      isWindows = false,
      isLinux = false;

  /// Creates capabilities matching an iOS mobile host.
  const RuntimePlatformCapabilities.ios()
    : isAndroid = false,
      isIOS = true,
      isMacOS = false,
      isWindows = false,
      isLinux = false;

  /// Creates capabilities matching a macOS desktop host.
  const RuntimePlatformCapabilities.macOS()
    : isAndroid = false,
      isIOS = false,
      isMacOS = true,
      isWindows = false,
      isLinux = false;

  /// Creates capabilities matching a Linux desktop host.
  const RuntimePlatformCapabilities.linux()
    : isAndroid = false,
      isIOS = false,
      isMacOS = false,
      isWindows = false,
      isLinux = true;

  /// Creates capabilities matching a Windows desktop host.
  const RuntimePlatformCapabilities.windows()
    : isAndroid = false,
      isIOS = false,
      isMacOS = false,
      isWindows = true,
      isLinux = false;

  @override
  final bool isAndroid;

  @override
  final bool isIOS;

  @override
  final bool isMacOS;

  @override
  final bool isWindows;

  @override
  final bool isLinux;

  @override
  bool get isDesktop => isMacOS || isWindows || isLinux;

  @override
  bool get isMobile => isAndroid || isIOS;

  @override
  bool get supportsWindowManagement => isDesktop;

  @override
  bool get supportsSystemTray => isDesktop;

  @override
  bool get supportsLaunchAtStartup => isDesktop;

  @override
  bool get supportsScreenCapture => isDesktop;

  @override
  bool get supportsEmbeddedNode => isDesktop;

  @override
  bool get supportsUsbHardwareWallet => isDesktop;

  @override
  bool get supportsBiometricUnlock => isMobile;

  @override
  bool get supportsCameraQrScanner => isMobile || isMacOS;

  @override
  bool get supportsSystemFileDrop => isDesktop;

  @override
  bool get supportsClipboardWatcher => isDesktop;

  @override
  bool get supportsDesktopSaveDialog => isDesktop;
}

/// Returns the registered [PlatformCapabilities] from [sl], or detects runtime
/// capabilities when [sl] has not been initialized (e.g. isolated unit tests).
PlatformCapabilities get platformCapabilities =>
    sl.isRegistered<PlatformCapabilities>()
    ? sl<PlatformCapabilities>()
    : RuntimePlatformCapabilities.current();
