import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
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
  /// to [znnDefaultWalletDirectory]) asynchronously and peeks their
  /// unencrypted metadata with bounded reads.
  static Future<List<WalletFileMetadata>> discoverWallets({
    Directory? walletDirectory,
    String? activeWalletPath,
    bool includeActiveWalletPath = true,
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
      try {
        await for (final FileSystemEntity entity in dir.list()) {
          if (entity is! File) {
            continue;
          }
          final String name = p.basename(entity.path);
          if (name.startsWith('.') || name.contains('.tmp.')) {
            continue;
          }
          await inspectPath(entity.path);
        }
      } on Object catch (_) {
        // Ignore directory listing errors and fall back to active wallet.
      }
    }

    if (includeActiveWalletPath) {
      final String? active = activeWalletPath ?? kWalletPath;
      if (active != null && active.isNotEmpty) {
        await inspectPath(active);
      }
    }

    discovered.sort((WalletFileMetadata a, WalletFileMetadata b) {
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return discovered;
  }

  /// Switches the active wallet path to [walletPath] and persists it without
  /// wiping cached addresses or labels (those swap only after decrypting the
  /// newly chosen wallet).
  static Future<void> selectWalletPath(
    String walletPath, {
    @visibleForTesting Future<void> Function()? teardownSession,
    @visibleForTesting Future<void> Function(String? path)? storeWalletPath,
  }) async {
    final String normalizedNext = p.normalize(walletPath);
    final String? normalizedCurrent = kWalletPath != null
        ? p.normalize(kWalletPath!)
        : null;
    final bool changed = normalizedCurrent != normalizedNext;
    if (changed) {
      await (teardownSession ?? InitUtils.teardownWalletSession)();
    }
    await (storeWalletPath ?? _storeWalletPath)(walletPath);
    kWalletPath = walletPath;
    kNumFailedUnlockAttempts = getFailedUnlockAttemptsForWallet(walletPath);
  }

  /// Snapshots the currently loaded wallet's addresses/labels and then clears
  /// cached derived addresses and default-address preference so a freshly
  /// created wallet derives its own addresses on init without losing the
  /// previous wallet's derived addresses.
  static Future<void> clearCachedWalletAddresses() async {
    try {
      await ZenonAddressUtils.snapshotActiveWalletAddresses();
    } on Object catch (_) {}
    kSelectedAddress = null;
    kDefaultAddressList = <String?>[];
    kAddressLabelMap = <String, String>{};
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

  /// One-time migration moving the legacy global [kNumUnlockFailedAttemptsKey]
  /// counter into the per-wallet key for [activeWalletPath] and clearing the
  /// global key so other wallets never inherit another wallet's failed counts.
  static Future<void> migrateLegacyFailedUnlockAttempts({
    String? activeWalletPath,
  }) async {
    if (sharedPrefsService == null) {
      return;
    }
    final String? targetPath = activeWalletPath ?? kWalletPath;
    final Object? legacyValue = sharedPrefsService!.get(
      kNumUnlockFailedAttemptsKey,
    );
    if (legacyValue is int) {
      final String? perWalletKey = _perWalletFailedAttemptsKey(targetPath);
      if (perWalletKey != null &&
          sharedPrefsService!.get(perWalletKey) == null &&
          legacyValue > 0) {
        await sharedPrefsService!.put(perWalletKey, legacyValue);
      }
      await sharedPrefsService!.put(kNumUnlockFailedAttemptsKey, null);
    }
    kNumFailedUnlockAttempts = getFailedUnlockAttemptsForWallet(targetPath);
  }

  /// Returns the failed unlock attempt count recorded exclusively for
  /// [walletPath], returning `0` when no per-wallet entry exists.
  static int getFailedUnlockAttemptsForWallet(String? walletPath) {
    final String? key = _perWalletFailedAttemptsKey(walletPath);
    if (key == null || sharedPrefsService == null) {
      return 0;
    }
    final Object? stored = sharedPrefsService!.get(key);
    return stored is int ? stored : 0;
  }

  /// Persists the failed unlock attempt count [numAttempts] exclusively for
  /// [walletPath] (never writing to the retired global counter).
  static Future<void> saveFailedUnlockAttemptsForWallet(
    String? walletPath,
    int numAttempts,
  ) async {
    kNumFailedUnlockAttempts = numAttempts;
    if (sharedPrefsService == null) {
      return;
    }
    final String? key = _perWalletFailedAttemptsKey(walletPath);
    if (key != null) {
      await sharedPrefsService!.put(key, numAttempts);
    }
  }

  /// Clears the persisted per-wallet failed unlock attempt counter for
  /// [walletPath].
  static Future<void> clearFailedUnlockAttemptsForWallet(
    String? walletPath,
  ) async {
    final String? key = _perWalletFailedAttemptsKey(walletPath);
    if (key != null && sharedPrefsService != null) {
      await sharedPrefsService!.put(key, null);
    }
    if (walletPath != null &&
        kWalletPath != null &&
        p.normalize(walletPath) == p.normalize(kWalletPath!)) {
      kNumFailedUnlockAttempts = 0;
    }
  }

  /// Removes local per-wallet state associated with a deleted wallet at
  /// [walletPath] (and optional [baseAddress]): its per-wallet failed unlock
  /// attempt counter, and — only when no other remaining wallet file shares
  /// the same base address — its per-wallet SQLCipher swap database and
  /// derived addresses/labels snapshot.
  ///
  /// Pass [baseAddress] peeked before deleting the keystore file so cleanup
  /// still completes after the file is removed from disk.
  static Future<void> cleanupRemovedWalletData(
    String walletPath, {
    String? baseAddress,
    Directory? walletDirectory,
    @visibleForTesting
    Future<List<WalletFileMetadata>> Function()? discoverRemainingWallets,
  }) async {
    String? resolvedBaseAddress = baseAddress;
    if (resolvedBaseAddress == null || resolvedBaseAddress.isEmpty) {
      resolvedBaseAddress = (await WalletFile.peekMetadata(
        walletPath,
      ))?.baseAddress;
    }
    if (resolvedBaseAddress != null && resolvedBaseAddress.isNotEmpty) {
      final String normalizedDeleting = p.normalize(walletPath);
      final String normalizedBase = resolvedBaseAddress.trim().toLowerCase();
      final List<WalletFileMetadata> remaining;
      if (discoverRemainingWallets != null) {
        remaining = await discoverRemainingWallets();
      } else {
        remaining = <WalletFileMetadata>[
          ...await discoverWallets(
            walletDirectory: walletDirectory,
            includeActiveWalletPath: false,
          ),
        ];
        if (walletDirectory == null) {
          final String parentPath = p.normalize(p.dirname(walletPath));
          final String defaultPath = p.normalize(
            znnDefaultWalletDirectory.path,
          );
          if (parentPath != defaultPath) {
            remaining.addAll(
              await discoverWallets(
                walletDirectory: Directory(parentPath),
                includeActiveWalletPath: false,
              ),
            );
          }
        }
      }
      final bool shouldDeferBaseCleanup = remaining.any(
        (WalletFileMetadata meta) =>
            p.normalize(meta.walletPath) != normalizedDeleting &&
            (meta.baseAddress == null ||
                meta.baseAddress!.trim().isEmpty ||
                meta.baseAddress!.trim().toLowerCase() == normalizedBase),
      );
      if (!shouldDeferBaseCleanup) {
        if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
          await sl<HtlcSwapLocalStorageApi>().deleteDatabaseForWallet(
            resolvedBaseAddress,
          );
        }
        await ZenonAddressUtils.deletePerWalletAddressData(resolvedBaseAddress);
      }
    }
    await clearFailedUnlockAttemptsForWallet(walletPath);
  }

  /// Moves any persisted per-wallet failed unlock attempt counter (and legacy
  /// HTLC swap-DB owner reference, if applicable) when a wallet file is
  /// renamed from [oldPath] to [newPath].
  static Future<void> migrateFailedUnlockAttemptsOnRename(
    String oldPath,
    String newPath,
  ) async {
    if (sharedPrefsService == null) {
      return;
    }
    final String? oldKey = _perWalletFailedAttemptsKey(oldPath);
    final String? newKey = _perWalletFailedAttemptsKey(newPath);
    if (oldKey != null && newKey != null && oldKey != newKey) {
      final Object? existing = sharedPrefsService!.get(oldKey);
      if (existing is int) {
        await sharedPrefsService!.put(newKey, existing);
        await sharedPrefsService!.put(oldKey, null);
      }
    }
    final Object? legacyOwner = sharedPrefsService!.get(
      InitUtils.legacyHtlcSwapOwnerWalletPathKey,
    );
    if (legacyOwner is String &&
        p.normalize(legacyOwner) == p.normalize(oldPath)) {
      await sharedPrefsService!.put(
        InitUtils.legacyHtlcSwapOwnerWalletPathKey,
        p.normalize(newPath),
      );
    }
  }

  static String? _perWalletFailedAttemptsKey(String? walletPath) {
    if (walletPath == null || walletPath.isEmpty) {
      return null;
    }
    return '${kNumUnlockFailedAttemptsKey}_${p.normalize(walletPath)}';
  }
}
