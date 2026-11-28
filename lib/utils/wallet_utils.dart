import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Utilities for creating, decrypting, and managing the active [WalletFile].
class WalletUtils {
  /// Returns the primary (index 0) wallet address.
  static Address get baseAddress {
    return Address.parse(kDefaultAddressList.first!);
  }

  /// Replaces the active [kWalletFile] with [nextWalletFile] and closes any
  /// distinct previously active [WalletFile].
  static Future<void> setWalletFile(WalletFile? nextWalletFile) async {
    final WalletFile? previousWalletFile = kWalletFile;
    kWalletFile = nextWalletFile;
    if (previousWalletFile != null &&
        !identical(previousWalletFile, nextWalletFile)) {
      await _safeCloseWalletFile(previousWalletFile);
    }
  }

  static Future<void> _safeCloseWalletFile(WalletFile walletFile) async {
    try {
      await walletFile.close();
    } on Object catch (error, stackTrace) {
      Logger(
        'WalletUtils',
      ).log(Level.WARNING, 'Failed to close WalletFile', error, stackTrace);
    }
  }

  /// Decrypts the wallet file at [walletPath] with [password].
  static Future<WalletFile> decryptWalletFile(
    String walletPath,
    String password,
  ) => WalletFile.decrypt(walletPath, password);

  /// Creates a new [LedgerWalletFile], persists its path, and activates it.
  static Future<void> createLedgerWalletFile(
    String walletId,
    String password, {
    String? walletName,
    @visibleForTesting
    Future<LedgerWalletFile> Function(
      String walletId,
      String password, {
      String? walletName,
    })?
    createWalletFile,
    @visibleForTesting
    Future<void> Function(String? walletPath)? storeWalletPath,
  }) async {
    final LedgerWalletFile createdWalletFile =
        await (createWalletFile ?? LedgerWalletFile.create)(
          walletId,
          password,
          walletName: walletName,
        );
    try {
      await (storeWalletPath ?? _storeWalletPath)(createdWalletFile.walletPath);
    } on Object {
      await _safeCloseWalletFile(createdWalletFile);
      rethrow;
    }
    kWalletPath = createdWalletFile.walletPath;
    await setWalletFile(createdWalletFile);
  }

  /// Creates a new [KeyStoreWalletFile] from [mnemonic], persists its path,
  /// and activates it.
  static Future<void> createKeyStoreWalletFile(
    String mnemonic,
    String password, {
    String? name,
    @visibleForTesting
    Future<KeyStoreWalletFile> Function(
      String mnemonic,
      String password, {
      String? name,
    })?
    createWalletFile,
    @visibleForTesting
    Future<void> Function(String? walletPath)? storeWalletPath,
  }) async {
    final KeyStoreWalletFile createdWalletFile =
        await (createWalletFile ?? KeyStoreWalletFile.create)(
          mnemonic,
          password,
          name: name,
        );
    try {
      await (storeWalletPath ?? _storeWalletPath)(createdWalletFile.walletPath);
    } on Object {
      await _safeCloseWalletFile(createdWalletFile);
      rethrow;
    }
    kWalletPath = createdWalletFile.walletPath;
    await setWalletFile(createdWalletFile);
  }

  static Future<void> _storeWalletPath(String? walletPath) async {
    final Box<dynamic> keyStoreBox = await Hive.openBox<dynamic>(kKeyStoreBox);
    await keyStoreBox.put(0, walletPath);
  }

  /// Restores [kWalletPath] from Hive storage (migrating from legacy shared
  /// preferences if needed) or persists the current [kWalletPath].
  static Future<void> setWalletPath() async {
    if (kWalletPath == null) {
      final Box<dynamic> keyStoreBox = await Hive.openBox<dynamic>(
        kKeyStoreBox,
      );
      if (keyStoreBox.isEmpty) {
        // Here we check if the key store path is saved in another place
        // and we copy that value, if it exists
        final String? keyStorePath = sharedPrefsService!.get(
          kEntropyFilePathKey,
        );
        if (keyStorePath != null) {
          await keyStoreBox.add(keyStorePath);
          kWalletPath = keyStoreBox.values.first;
        }
      } else {
        kWalletPath = keyStoreBox.values.first;
      }
    } else {
      await _storeWalletPath(kWalletPath);
    }
  }

  /// Discovers valid encrypted wallet files in [walletDirectory] (defaulting
  /// to [znnDefaultWalletDirectory]) and peeks their unencrypted metadata.
  static Future<List<WalletFileMetadata>> discoverWallets({
    Directory? walletDirectory,
    String? activeWalletPath,
  }) async {
    final Directory dir = walletDirectory ?? znnDefaultWalletDirectory;
    final List<WalletFileMetadata> discovered = <WalletFileMetadata>[];
    final Set<String> seenPaths = <String>{};

    Future<void> inspectPath(String filePath) async {
      final String normalized = p.normalize(filePath);
      if (!seenPaths.add(normalized)) {
        return;
      }
      final WalletFileMetadata? meta = await WalletFile.peekMetadata(
        normalized,
      );
      if (meta != null) {
        discovered.add(meta);
      }
    }

    if (dir.existsSync()) {
      List<FileSystemEntity> entities;
      try {
        entities = dir.listSync();
      } on Object catch (_) {
        entities = const <FileSystemEntity>[];
      }
      for (final FileSystemEntity entity in entities) {
        if (entity is! File) {
          continue;
        }
        final String name = p.basename(entity.path);
        if (name.startsWith('.') || name.contains('.tmp.')) {
          continue;
        }
        await inspectPath(entity.path);
      }
    }

    final String? active = activeWalletPath ?? kWalletPath;
    if (active != null && active.isNotEmpty) {
      await inspectPath(active);
    }

    discovered.sort((WalletFileMetadata a, WalletFileMetadata b) {
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return discovered;
  }

  /// Switches the active wallet path to [walletPath] and persists it.
  static Future<void> selectWalletPath(
    String walletPath, {
    @visibleForTesting Future<void> Function(String? path)? storeWalletPath,
  }) async {
    final bool changed = kWalletPath != walletPath;
    if (changed) {
      await setWalletFile(null);
      kWalletInitCompleted = false;
      await clearCachedWalletAddresses();
    }
    kWalletPath = walletPath;
    await (storeWalletPath ?? _storeWalletPath)(walletPath);
  }

  /// Clears cached derived addresses and default-address preference so the
  /// newly created or selected wallet derives its own addresses on init.
  static Future<void> clearCachedWalletAddresses() async {
    kSelectedAddress = null;
    kDefaultAddressList = <String?>[];
    try {
      if (await Hive.boxExists(kAddressesBox)) {
        final Box<dynamic> addressesBox = await Hive.openBox<dynamic>(
          kAddressesBox,
        );
        await addressesBox.clear();
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'clearCachedWalletAddresses (Hive)',
        error,
        stackTrace,
      );
    }
    try {
      await sharedPrefsService?.put(kDefaultAddressKey, null);
    } on Object catch (_) {}
  }

  /// Returns the failed unlock attempt count recorded for [walletPath],
  /// falling back to the legacy global counter for the primary wallet.
  static int getFailedUnlockAttemptsForWallet(String? walletPath) {
    final String? key = _perWalletFailedAttemptsKey(walletPath);
    if (key != null && sharedPrefsService != null) {
      final Object? stored = sharedPrefsService!.get(key);
      if (stored is int) {
        return stored;
      }
    }
    return kNumFailedUnlockAttempts ?? 0;
  }

  /// Persists the failed unlock attempt count [numAttempts] for [walletPath].
  static Future<void> saveFailedUnlockAttemptsForWallet(
    String? walletPath,
    int numAttempts,
  ) async {
    kNumFailedUnlockAttempts = numAttempts;
    if (sharedPrefsService == null) {
      return;
    }
    await sharedPrefsService!.put(kNumUnlockFailedAttemptsKey, numAttempts);
    final String? key = _perWalletFailedAttemptsKey(walletPath);
    if (key != null) {
      await sharedPrefsService!.put(key, numAttempts);
    }
  }

  static String? _perWalletFailedAttemptsKey(String? walletPath) {
    if (walletPath == null || walletPath.isEmpty) {
      return null;
    }
    return '${kNumUnlockFailedAttemptsKey}_${p.normalize(walletPath)}';
  }
}
