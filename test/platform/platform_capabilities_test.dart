import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';

void main() {
  group('RuntimePlatformCapabilities', () {
    test('reports expected flags on Android', () {
      const PlatformCapabilities caps = RuntimePlatformCapabilities.android();

      expect(caps.isAndroid, isTrue);
      expect(caps.isIOS, isFalse);
      expect(caps.isMobile, isTrue);
      expect(caps.isDesktop, isFalse);
      expect(caps.supportsWindowManagement, isFalse);
      expect(caps.supportsSystemTray, isFalse);
      expect(caps.supportsLaunchAtStartup, isFalse);
      expect(caps.supportsScreenCapture, isFalse);
      expect(caps.supportsEmbeddedNode, isFalse);
      expect(caps.supportsUsbHardwareWallet, isFalse);
      expect(caps.supportsSystemFileDrop, isFalse);
      expect(caps.supportsClipboardWatcher, isFalse);
      expect(caps.supportsDesktopSaveDialog, isFalse);
      expect(caps.supportsBiometricUnlock, isTrue);
      expect(caps.supportsCameraQrScanner, isTrue);
    });

    test('reports expected flags on iOS', () {
      const PlatformCapabilities caps = RuntimePlatformCapabilities.ios();

      expect(caps.isIOS, isTrue);
      expect(caps.isAndroid, isFalse);
      expect(caps.isMobile, isTrue);
      expect(caps.isDesktop, isFalse);
      expect(caps.supportsWindowManagement, isFalse);
      expect(caps.supportsSystemTray, isFalse);
      expect(caps.supportsLaunchAtStartup, isFalse);
      expect(caps.supportsScreenCapture, isFalse);
      expect(caps.supportsEmbeddedNode, isFalse);
      expect(caps.supportsUsbHardwareWallet, isFalse);
      expect(caps.supportsBiometricUnlock, isTrue);
      expect(caps.supportsCameraQrScanner, isTrue);
    });

    test('reports expected flags on desktop platforms', () {
      const PlatformCapabilities mac = RuntimePlatformCapabilities.macOS();
      const PlatformCapabilities linux = RuntimePlatformCapabilities.linux();
      const PlatformCapabilities windows =
          RuntimePlatformCapabilities.windows();

      for (final PlatformCapabilities caps in <PlatformCapabilities>[
        mac,
        linux,
        windows,
      ]) {
        expect(caps.isDesktop, isTrue);
        expect(caps.isMobile, isFalse);
        expect(caps.supportsWindowManagement, isTrue);
        expect(caps.supportsSystemTray, isTrue);
        expect(caps.supportsLaunchAtStartup, isTrue);
        expect(caps.supportsScreenCapture, isTrue);
        expect(caps.supportsEmbeddedNode, isTrue);
        expect(caps.supportsUsbHardwareWallet, isTrue);
        expect(caps.supportsSystemFileDrop, isTrue);
        expect(caps.supportsClipboardWatcher, isTrue);
        expect(caps.supportsDesktopSaveDialog, isTrue);
        expect(caps.supportsBiometricUnlock, isFalse);
      }

      expect(mac.supportsCameraQrScanner, isTrue);
      expect(linux.supportsCameraQrScanner, isFalse);
      expect(windows.supportsCameraQrScanner, isFalse);
    });
  });

  group('NoOpHostWindowService', () {
    test('executes all operations as safe no-ops', () async {
      const NoOpHostWindowService service = NoOpHostWindowService();
      await service.initialize();
      await service.showAndFocus();
      await service.show();
      await service.minimize();
      await service.restore();
      await service.destroy();
      await service.configureInitialWindow(null);
      await service.persistWindowBounds(null);
      service
        ..setupTray()
        ..dispose();
    });
  });
}
