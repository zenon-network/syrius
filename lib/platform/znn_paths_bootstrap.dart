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
      await _excludeRootDirectoryFromBackup(
        paths.main.path,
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

/// Encodes [walletPath] for persistent storage.
///
/// On mobile (especially iOS, where the sandbox container UUID changes across
/// app updates and reinstalls), only the wallet filename is persisted so
/// startup resolves it dynamically against the active
/// [znnDefaultWalletDirectory]. On desktop, the full path is preserved.
String encodePersistedWalletPath(
  String walletPath, {
  required PlatformCapabilities capabilities,
}) {
  if (!capabilities.isMobile) {
    return walletPath;
  }
  final String trimmed = walletPath.trim();
  if (trimmed.isEmpty) {
    return trimmed;
  }
  return path.basename(trimmed);
}

/// Resolves a previously persisted [storedPath] against the active
/// [walletDirectory].
///
/// On mobile, relative filenames are joined onto [walletDirectory]. Legacy
/// absolute paths (for example from a prior iOS container UUID) prefer the
/// matching filename inside [walletDirectory] if it exists, falling back to
/// [storedPath] if it still exists on disk, or otherwise returning the
/// current container's expected path.
String resolvePersistedWalletPath(
  String storedPath, {
  required Directory walletDirectory,
  required PlatformCapabilities capabilities,
  bool Function(String candidatePath)? fileExists,
}) {
  if (!capabilities.isMobile) {
    return storedPath;
  }
  final String trimmed = storedPath.trim();
  if (trimmed.isEmpty) {
    return trimmed;
  }
  final String fileName = path.basename(trimmed);
  if (fileName.isEmpty) {
    return trimmed;
  }
  final String inCurrentWalletDir = path.join(walletDirectory.path, fileName);
  if (!path.isAbsolute(trimmed)) {
    return inCurrentWalletDir;
  }
  final bool Function(String) exists =
      fileExists ?? (String candidate) => File(candidate).existsSync();
  if (exists(inCurrentWalletDir)) {
    return inCurrentWalletDir;
  }
  if (exists(trimmed)) {
    return trimmed;
  }
  return inCurrentWalletDir;
}

Future<void> _excludeRootDirectoryFromBackup(
  String rootDirectoryPath, {
  Future<void> Function(String directoryPath)? excludeFromIosBackup,
}) async {
  try {
    if (excludeFromIosBackup != null) {
      await excludeFromIosBackup(rootDirectoryPath);
      return;
    }
    await _mobilePlatformChannel.invokeMethod<void>(
      'excludeFromBackup',
      <String, Object>{'path': rootDirectoryPath},
    );
  } on MissingPluginException {
    // Expected in unit/widget tests without a native iOS channel handler.
  } on Object catch (error, stackTrace) {
    Logger('MobileBootstrap').log(
      Level.WARNING,
      'Failed to exclude znn root directory from iOS backup',
      error,
      stackTrace,
    );
  }
}
