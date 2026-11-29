import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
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
    PlatformCapabilities? capabilities,
    @visibleForTesting
    Future<LedgerWalletFile> Function(
      String walletId,
      String password, {
      String? walletName,
    })?
    createWalletFile,
    @visibleForTesting
    Future<void> Function(String? walletPath)? storeWalletPath,
    @visibleForTesting Future<void> Function()? clearBiometricCredential,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final LedgerWalletFile createdWalletFile =
        await (createWalletFile ?? LedgerWalletFile.create)(
          walletId,
          password,
          walletName: walletName,
        );
    final String pathToPersist = encodePersistedWalletPath(
      createdWalletFile.walletPath,
      capabilities: caps,
    );
    try {
      await (storeWalletPath ?? _storeWalletPath)(
        storeWalletPath != null ? createdWalletFile.walletPath : pathToPersist,
      );
    } on Object {
      await _safeCloseWalletFile(createdWalletFile);
      rethrow;
    }
    await _safeClearBiometricCredential(clearBiometricCredential);
    kWalletPath = createdWalletFile.walletPath;
    await _safeClearBiometricCredential(clearBiometricCredential);
    await setWalletFile(createdWalletFile);
  }

  /// Creates a new [KeyStoreWalletFile] from [mnemonic], persists its path,
  /// and activates it.
  static Future<void> createKeyStoreWalletFile(
    String mnemonic,
    String password, {
    String? name,
    PlatformCapabilities? capabilities,
    @visibleForTesting
    Future<KeyStoreWalletFile> Function(
      String mnemonic,
      String password, {
      String? name,
    })?
    createWalletFile,
    @visibleForTesting
    Future<void> Function(String? walletPath)? storeWalletPath,
    @visibleForTesting Future<void> Function()? clearBiometricCredential,
    @visibleForTesting
    Future<void> Function(String? walletPath)? clearWalletBackupStatus,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final KeyStoreWalletFile createdWalletFile =
        await (createWalletFile ?? KeyStoreWalletFile.create)(
          mnemonic,
          password,
          name: name,
        );
    final String pathToPersist = encodePersistedWalletPath(
      createdWalletFile.walletPath,
      capabilities: caps,
    );
    try {
      await (storeWalletPath ?? _storeWalletPath)(
        storeWalletPath != null ? createdWalletFile.walletPath : pathToPersist,
      );
    } on Object {
      await _safeCloseWalletFile(createdWalletFile);
      rethrow;
    }
    await _safeClearBiometricCredential(clearBiometricCredential);
    await _safeClearWalletBackupStatus(kWalletPath, clearWalletBackupStatus);
    kWalletPath = createdWalletFile.walletPath;
    await _safeClearBiometricCredential(clearBiometricCredential);
    await _safeClearWalletBackupStatus(
      createdWalletFile.walletPath,
      clearWalletBackupStatus,
    );
    await setWalletFile(createdWalletFile);
  }

  static Future<void> _safeClearWalletBackupStatus(
    String? walletPath,
    Future<void> Function(String? walletPath)? override,
  ) async {
    if (walletPath == null || walletPath.trim().isEmpty) {
      return;
    }
    try {
      if (override != null) {
        await override(walletPath);
      } else {
        await WalletBackupStore().clear(walletPath: walletPath);
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear stored wallet backup status',
        error,
        stackTrace,
      );
    }
  }

  static Future<void> _safeClearBiometricCredential(
    Future<void> Function()? override,
  ) async {
    try {
      if (override != null) {
        await override();
      } else if (sl.isRegistered<MobileAuthService>()) {
        await sl<MobileAuthService>().clearStoredCredential();
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear stored biometric credential',
        error,
        stackTrace,
      );
    }
  }

  static Future<void> _storeWalletPath(String? walletPath) async {
    final Box<dynamic> keyStoreBox = await Hive.openBox<dynamic>(kKeyStoreBox);
    await keyStoreBox.put(0, walletPath);
  }

  /// Restores [kWalletPath] from Hive storage (migrating from legacy shared
  /// preferences and mobile sandbox container UUIDs if needed) or persists the
  /// current [kWalletPath].
  static Future<void> setWalletPath({
    PlatformCapabilities? capabilities,
    Directory? walletDirectory,
    bool Function(String candidatePath)? fileExists,
    Future<void> Function()? clearBiometricCredential,
    Future<void> Function(String? walletPath)? clearWalletBackupStatus,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (kWalletPath == null) {
      final Box<dynamic> keyStoreBox = await Hive.openBox<dynamic>(
        kKeyStoreBox,
      );
      String? storedPath;
      if (keyStoreBox.isEmpty) {
        // Here we check if the key store path is saved in another place
        // and we copy that value, if it exists
        final String? keyStorePath = sharedPrefsService?.get(
          kEntropyFilePathKey,
        );
        if (keyStorePath != null) {
          storedPath = keyStorePath;
          await keyStoreBox.put(
            0,
            encodePersistedWalletPath(keyStorePath, capabilities: caps),
          );
        }
      } else {
        final Object? rawValue = keyStoreBox.values.first;
        storedPath = rawValue is String ? rawValue : null;
      }

      if (storedPath == null || storedPath.trim().isEmpty) {
        return;
      }

      if (!caps.isMobile) {
        kWalletPath = storedPath;
        return;
      }

      final Directory activeWalletDir =
          walletDirectory ?? znnDefaultWalletDirectory;
      final bool Function(String) exists =
          fileExists ?? (String p) => File(p).existsSync();
      final String resolvedPath = resolvePersistedWalletPath(
        storedPath,
        walletDirectory: activeWalletDir,
        capabilities: caps,
        fileExists: exists,
      );
      if (exists(resolvedPath)) {
        kWalletPath = resolvedPath;
        final String encodedName = path.basename(resolvedPath);
        if (storedPath != encodedName) {
          await keyStoreBox.put(0, encodedName);
        }
      } else {
        Logger('WalletUtils').log(
          Level.WARNING,
          'Persisted mobile wallet file not found at resolved path; '
          'clearing stale reference to allow onboarding/recovery',
        );
        await _safeClearWalletBackupStatus(
          resolvedPath,
          clearWalletBackupStatus,
        );
        if (path.basename(storedPath) != path.basename(resolvedPath)) {
          await _safeClearWalletBackupStatus(
            storedPath,
            clearWalletBackupStatus,
          );
        }
        await keyStoreBox.clear();
        kWalletPath = null;
        await _safeClearBiometricCredential(clearBiometricCredential);
      }
    } else {
      await _storeWalletPath(
        encodePersistedWalletPath(kWalletPath!, capabilities: caps),
      );
    }
  }
}
