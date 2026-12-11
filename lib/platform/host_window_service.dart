import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

/// Abstracts desktop host window and system-tray operations so mobile targets
/// never invoke `window_manager` or `tray_manager`.
abstract interface class HostWindowService {
  /// Ensures the host window subsystem is initialized and configured to
  /// intercept window close requests on desktop.
  Future<void> initialize();

  /// Restores/shows and focuses the host window when it is hidden or unfocused.
  Future<void> showAndFocus();

  /// Shows the host window unconditionally.
  Future<void> show();

  /// Minimizes the host window if it is not already minimized.
  Future<void> minimize();

  /// Restores the host window from a minimized state.
  Future<void> restore();

  /// Destroys the host window and terminates the desktop shell.
  Future<void> destroy();

  /// Configures title, minimum size, and saved geometry once the host window is
  /// ready to show.
  Future<void> configureInitialWindow(SharedPrefsService? prefs);

  /// Persists the current desktop window size, position, and maximized state.
  Future<void> persistWindowBounds(SharedPrefsService? prefs);

  /// Initializes the desktop system tray icon and context menu.
  void setupTray();

  /// Registers [listener] for desktop window lifecycle events.
  void addWindowListener(WindowListener listener);

  /// Unregisters [listener] from desktop window lifecycle events.
  void removeWindowListener(WindowListener listener);

  /// Releases any host tray/window resources.
  void dispose();
}

/// Desktop implementation of [HostWindowService] backed by `window_manager` and
/// `tray_manager`.
final class DesktopHostWindowService implements HostWindowService {
  /// Creates a [DesktopHostWindowService].
  DesktopHostWindowService();

  TrayIcon? _trayIcon;

  @override
  Future<void> initialize() async {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
  }

  @override
  Future<void> showAndFocus() async {
    if (!await windowManager.isFocused() || !await windowManager.isVisible()) {
      await windowManager.show();
    }
  }

  @override
  Future<void> show() async {
    await windowManager.show();
  }

  @override
  Future<void> minimize() async {
    if (!await windowManager.isMinimized()) {
      await windowManager.minimize();
    }
  }

  @override
  Future<void> restore() async {
    await windowManager.restore();
  }

  @override
  Future<void> destroy() async {
    await windowManager.destroy();
  }

  @override
  Future<void> configureInitialWindow(SharedPrefsService? prefs) async {
    await windowManager.waitUntilReadyToShow().then((_) async {
      try {
        await windowManager.setTitle('s y r i u s');
        await windowManager.setMinimumSize(const Size(1200, 600));

        if (prefs != null) {
          final double? windowSizeWidth = prefs.get(kWindowSizeWidthKey);
          final double? windowSizeHeight = prefs.get(kWindowSizeHeightKey);
          if (windowSizeWidth != null &&
              windowSizeWidth >= 1200 &&
              windowSizeHeight != null &&
              windowSizeHeight >= 600) {
            await windowManager.setSize(
              Size(windowSizeWidth, windowSizeHeight),
            );
          } else {
            await windowManager.setSize(const Size(1200, 600));
          }

          double? windowPositionX = prefs.get(kWindowPositionXKey);
          double? windowPositionY = prefs.get(kWindowPositionYKey);
          if (windowPositionX != null && windowPositionY != null) {
            windowPositionX = windowPositionX >= 0 ? windowPositionX : 100;
            windowPositionY = windowPositionY >= 0 ? windowPositionY : 100;
            await windowManager.setPosition(
              Offset(windowPositionX, windowPositionY),
            );
          }

          final bool? windowMaximized = prefs.get(kWindowMaximizedKey);
          if (windowMaximized == true) {
            await windowManager.maximize();
          }
        }
      } finally {
        await windowManager.show();
      }
    });
  }

  @override
  Future<void> persistWindowBounds(SharedPrefsService? prefs) async {
    if (prefs == null) {
      return;
    }
    final bool windowMaximized = await windowManager.isMaximized();
    await prefs.put(kWindowMaximizedKey, windowMaximized);

    if (!windowMaximized) {
      final Size windowSize = await windowManager.getSize();
      await prefs.put(kWindowSizeWidthKey, windowSize.width);
      await prefs.put(kWindowSizeHeightKey, windowSize.height);

      final Offset windowPosition = await windowManager.getPosition();
      await prefs.put(kWindowPositionXKey, windowPosition.dx);
      await prefs.put(kWindowPositionYKey, windowPosition.dy);
    }
  }

  @override
  void setupTray() {
    final TrayIcon trayIcon =
        TrayIcon.create() ??
        (throw StateError('Unable to create the tray icon'));
    _trayIcon = trayIcon;

    final String iconPath = Platform.isWindows
        ? 'assets/images/tray_app_icon.ico'
        : 'assets/images/tray_app_icon.png';
    trayIcon.icon =
        ImageAsset.fromAsset(iconPath) ??
        (throw StateError('Unable to load the tray icon'));
    if (Platform.isMacOS) {
      trayIcon.setTooltip('s y r i u s');
    }

    final Menu menu = Menu.create()!;
    final MenuItem showWalletItem = MenuItem.createWithLabelAndType(
      'Show wallet',
      MenuItemType.normal,
    )!;
    final MenuItem hideWalletItem = MenuItem.createWithLabelAndType(
      'Hide wallet',
      MenuItemType.normal,
    )!;
    final MenuItem exitWalletItem = MenuItem.createWithLabelAndType(
      'Exit wallet',
      MenuItemType.normal,
    )!;

    showWalletItem.addListener((MenuEvent event) {
      if (event is MenuItemClickedEvent) {
        unawaited(show());
      }
    });
    hideWalletItem.addListener((MenuEvent event) {
      if (event is MenuItemClickedEvent) {
        unawaited(minimize());
      }
    });
    exitWalletItem.addListener((MenuEvent event) {
      if (event is MenuItemClickedEvent) {
        unawaited(() async {
          await flushSyriusLogWriterForExit();
          await destroy();
        }());
      }
    });

    menu
      ..addItem(showWalletItem)
      ..addItem(hideWalletItem)
      ..addSeparator()
      ..addItem(exitWalletItem);

    trayIcon
      ..addListener((TrayIconEvent event) {
        if (event is TrayIconClickedEvent) {
          trayIcon.openContextMenu();
        }
      })
      ..setContextMenu(menu)
      ..setVisible(true);
  }

  @override
  void addWindowListener(WindowListener listener) {
    windowManager.addListener(listener);
  }

  @override
  void removeWindowListener(WindowListener listener) {
    windowManager.removeListener(listener);
  }

  @override
  void dispose() {
    _trayIcon?.dispose();
    _trayIcon = null;
  }
}

/// Mobile/headless implementation of [HostWindowService] where every window and
/// tray action is a safe no-op.
final class NoOpHostWindowService implements HostWindowService {
  /// Creates a [NoOpHostWindowService].
  const NoOpHostWindowService();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> showAndFocus() async {}

  @override
  Future<void> show() async {}

  @override
  Future<void> minimize() async {}

  @override
  Future<void> restore() async {}

  @override
  Future<void> destroy() async {}

  @override
  Future<void> configureInitialWindow(SharedPrefsService? prefs) async {}

  @override
  Future<void> persistWindowBounds(SharedPrefsService? prefs) async {}

  @override
  void setupTray() {}

  @override
  void addWindowListener(WindowListener listener) {}

  @override
  void removeWindowListener(WindowListener listener) {}

  @override
  void dispose() {}
}

/// Resolves the active [HostWindowService] from [sl], falling back to a
/// platform-appropriate default when [sl] does not have one registered.
HostWindowService resolveHostWindowService({
  PlatformCapabilities? capabilities,
}) {
  if (sl.isRegistered<HostWindowService>()) {
    return sl<HostWindowService>();
  }
  final PlatformCapabilities caps = capabilities ?? platformCapabilities;
  return caps.supportsWindowManagement
      ? DesktopHostWindowService()
      : const NoOpHostWindowService();
}
