import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

const MethodChannel _mobilePlatformChannel = MethodChannel(
  'network.zenon.syrius.mobile/platform',
);

/// Resolves and configures [znnDefaultPaths] before any SDK, Hive, or Drift
/// directory access occurs.
///
/// On Android and iOS, this resolves [getApplicationSupportDirectory] and calls
/// [configureZnnPaths] without ever touching desktop `HOME` defaults.
Future<ZnnPaths> configureAppZnnDataDirectories({
  required PlatformCapabilities capabilities,
  required String customDirectoryName,
  Future<Directory> Function()? getAppSupportDirectory,
  Directory Function()? getDesktopDefaultDirectory,
  Future<void> Function(String directoryPath)? excludeFromIosBackup,
}) async {
  if (capabilities.isMobile) {
    final Directory supportDir =
        await (getAppSupportDirectory ?? getApplicationSupportDirectory)();
    final String rootName = customDirectoryName.isNotEmpty
        ? customDirectoryName
        : znnRootDirectory;
    final Directory root = Directory(path.join(supportDir.path, rootName));
    final ZnnPaths paths = ZnnPaths(
      main: root,
      wallet: Directory(path.join(root.path, 'wallet')),
      cache: Directory(path.join(root.path, 'syrius')),
    );
    configureZnnPaths(paths);
    ensureDirectoriesExist();
    if (capabilities.isIOS) {
      await _excludeWalletDirectoryFromBackup(
        paths.wallet.path,
        excludeFromIosBackup: excludeFromIosBackup,
      );
    }
    return paths;
  }

  if (customDirectoryName.isNotEmpty) {
    final Directory desktopDefault =
        (getDesktopDefaultDirectory ?? () => znnDefaultDirectory)();
    final Directory root = Directory(
      path.join(desktopDefault.parent.path, customDirectoryName),
    );
    final ZnnPaths paths = ZnnPaths(
      main: root,
      wallet: Directory(path.join(root.path, 'wallet')),
      cache: Directory(path.join(root.path, 'syrius')),
    );
    configureZnnPaths(paths);
  }

  ensureDirectoriesExist();
  return znnDefaultPaths;
}

/// Resolves the storage directory for `HydratedBloc`.
///
/// On mobile (and whenever a custom data directory is configured), this uses
/// `<cache>/hydrated_bloc` inside application support storage instead of the
/// OS temporary directory (which iOS can purge under storage pressure).
Future<Directory> resolveHydratedStorageDirectory({
  required PlatformCapabilities capabilities,
  required ZnnPaths paths,
  required String customDirectoryName,
  Future<Directory> Function()? getTempDirectory,
}) async {
  final Directory directory =
      capabilities.isMobile || customDirectoryName.isNotEmpty
      ? Directory(path.join(paths.cache.path, 'hydrated_bloc'))
      : await (getTempDirectory ?? getTemporaryDirectory)();
  if (!directory.existsSync()) {
    directory.createSync(recursive: true);
  }
  return directory;
}

Future<void> _excludeWalletDirectoryFromBackup(
  String walletDirectoryPath, {
  Future<void> Function(String directoryPath)? excludeFromIosBackup,
}) async {
  try {
    if (excludeFromIosBackup != null) {
      await excludeFromIosBackup(walletDirectoryPath);
      return;
    }
    await _mobilePlatformChannel.invokeMethod<void>(
      'excludeFromBackup',
      <String, Object>{'path': walletDirectoryPath},
    );
  } on MissingPluginException {
    // Expected in unit/widget tests without a native iOS channel handler.
  } on Object catch (error, stackTrace) {
    Logger('MobileBootstrap').log(
      Level.WARNING,
      'Failed to exclude wallet directory from iOS backup',
      error,
      stackTrace,
    );
  }
}
