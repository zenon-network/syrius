import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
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
  void Function(String directoryPath)? onIosBackupExclusionDegraded,
  @visibleForTesting MethodChannel? platformChannel,
  @visibleForTesting bool? isTestBinding,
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
      final bool excluded = await _excludeRootDirectoryFromBackup(
        paths.main.path,
        excludeFromIosBackup: excludeFromIosBackup,
        platformChannel: platformChannel,
        isTestBinding: isTestBinding,
      );
      if (!excluded) {
        final bool inTest = isTestBinding ?? _isFlutterTestBinding();
        Logger('MobileBootstrap').log(
          inTest ? Level.FINE : Level.WARNING,
          'Continuing iOS startup with degraded backup exclusion for '
          'znn root directory (excluded=false)',
        );
        onIosBackupExclusionDegraded?.call(paths.main.path);
      }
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
/// app updates and reinstalls), wallets located directly inside
/// [walletDirectory] (defaulting to [znnDefaultWalletDirectory]) are collapsed
/// to their filename so startup resolves them dynamically against the active
/// wallet directory. Wallets outside [walletDirectory] (and all desktop paths)
/// preserve their full path.
String encodePersistedWalletPath(
  String walletPath, {
  required PlatformCapabilities capabilities,
  Directory? walletDirectory,
}) {
  if (!capabilities.isMobile) {
    return walletPath;
  }
  final String trimmed = walletPath.trim();
  if (trimmed.isEmpty) {
    return trimmed;
  }
  if (!path.isAbsolute(trimmed)) {
    return path.dirname(trimmed) == '.' ? path.basename(trimmed) : trimmed;
  }
  final String normalizedWalletDir = path.normalize(
    (walletDirectory ?? znnDefaultWalletDirectory).path,
  );
  final String normalizedParent = path.normalize(path.dirname(trimmed));
  if (normalizedParent == normalizedWalletDir) {
    return path.basename(trimmed);
  }
  return trimmed;
}

/// Resolves a previously persisted [storedPath] against the active
/// [walletDirectory].
///
/// On mobile, relative filenames are joined onto [walletDirectory]. Absolute
/// paths that still exist on disk are preserved (supporting external wallets
/// outside [walletDirectory]); legacy absolute paths whose container UUID
/// changed fall back to the matching filename inside [walletDirectory].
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
  if (exists(trimmed)) {
    return trimmed;
  }
  if (exists(inCurrentWalletDir)) {
    return inCurrentWalletDir;
  }
  return inCurrentWalletDir;
}

bool _isFlutterTestBinding() {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return true;
  }
  try {
    return ServicesBinding.instance.runtimeType.toString().contains('Test');
  } on Object {
    return false;
  }
}

/// Excludes [rootDirectoryPath] from iOS iCloud/iTunes backups via the native
/// platform channel. Exposed for unit tests.
@visibleForTesting
Future<bool> excludeRootDirectoryFromBackupForTesting(
  String rootDirectoryPath, {
  Future<void> Function(String directoryPath)? excludeFromIosBackup,
  MethodChannel? platformChannel,
  bool? isTestBinding,
}) => _excludeRootDirectoryFromBackup(
  rootDirectoryPath,
  excludeFromIosBackup: excludeFromIosBackup,
  platformChannel: platformChannel,
  isTestBinding: isTestBinding,
);

Future<bool> _excludeRootDirectoryFromBackup(
  String rootDirectoryPath, {
  Future<void> Function(String directoryPath)? excludeFromIosBackup,
  MethodChannel? platformChannel,
  bool? isTestBinding,
}) async {
  try {
    if (excludeFromIosBackup != null) {
      await excludeFromIosBackup(rootDirectoryPath);
      return true;
    }
    await (platformChannel ?? _mobilePlatformChannel).invokeMethod<void>(
      'excludeFromBackup',
      <String, Object>{'path': rootDirectoryPath},
    );
    return true;
  } on MissingPluginException catch (error, stackTrace) {
    final bool inTest = isTestBinding ?? _isFlutterTestBinding();
    Logger('MobileBootstrap').log(
      inTest ? Level.FINE : Level.WARNING,
      'Native iOS backup exclusion channel unavailable for znn root directory',
      error,
      stackTrace,
    );
    return false;
  } on Object catch (error, stackTrace) {
    Logger('MobileBootstrap').log(
      Level.WARNING,
      'Failed to exclude znn root directory from iOS backup',
      error,
      stackTrace,
    );
    return false;
  }
}
