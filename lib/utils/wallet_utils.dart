import 'dart:convert';
import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/cubit/auto_receive_tx_worker.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Metadata describing an encrypted wallet file discovered on disk without
/// decrypting its secret material.
final class WalletFileEntry extends Equatable {
  /// Creates a [WalletFileEntry].
  const WalletFileEntry({
    required this.path,
    required this.fileName,
    required this.displayName,
    required this.isHardwareWallet,
    this.baseAddress,
  });

  /// Full filesystem path to the encrypted wallet file.
  final String path;

  /// Base filename (including any extension) of the wallet file.
  final String fileName;

  /// Human-readable display name derived from the filename.
  final String displayName;

  /// Primary address stored in the encrypted file metadata, if present.
  final String? baseAddress;

  /// Whether the file represents a hardware (e.g. Ledger) wallet.
  final bool isHardwareWallet;

  @override
  List<Object?> get props => <Object?>[
    path,
    fileName,
    displayName,
    baseAddress,
    isHardwareWallet,
  ];
}

/// Utilities for creating, decrypting, discovering, and switching the active
/// [WalletFile].
class WalletUtils {
  /// Returns the primary (index 0) wallet address.
  static Address get baseAddress {
    return Address.parse(kDefaultAddressList.first!);
  }

  /// Shortens a Zenon address (or long identifier) to `prefix…suffix` using
  /// [prefixLength] leading characters and [suffixLength] trailing characters,
  /// returning the trimmed input unchanged when it is already short enough.
  static String shortenAddress(
    String address, {
    int prefixLength = 7,
    int suffixLength = 5,
  }) {
    final String trimmed = address.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final int safePrefix = prefixLength < 0 ? 0 : prefixLength;
    final int safeSuffix = suffixLength < 0 ? 0 : suffixLength;
    if (trimmed.length <= safePrefix + safeSuffix + 2) {
      return trimmed;
    }
    final String prefix = trimmed.substring(0, safePrefix);
    final String suffix = trimmed.substring(trimmed.length - safeSuffix);
    return '$prefix…$suffix';
  }

  /// Returns a compact, human-readable label for [walletPath], falling back to
  /// [fallbackLabel] when [walletPath] is null, blank, or has no usable
  /// filename.
  ///
  /// Strips any file extension (such as `.json`) and shortens raw Zenon
  /// address filenames (`z1...`) or filenames matching [baseAddress] via
  /// [shortenAddress].
  static String walletDisplayName(
    String? walletPath, {
    required String fallbackLabel,
    String? baseAddress,
  }) {
    if (walletPath == null) {
      return fallbackLabel;
    }
    final String trimmed = walletPath.trim();
    if (trimmed.isEmpty) {
      return fallbackLabel;
    }
    final String fileName = path.basename(trimmed);
    if (fileName.isEmpty ||
        fileName == '.' ||
        fileName == '..' ||
        fileName == path.separator) {
      return fallbackLabel;
    }
    final String baseName = path.basenameWithoutExtension(trimmed);
    final String candidate = baseName.isNotEmpty ? baseName : fileName;
    if ((baseAddress != null &&
            candidate == baseAddress &&
            candidate.length >= 14) ||
        (candidate.startsWith('z1') && candidate.length >= 30)) {
      return shortenAddress(candidate);
    }
    return candidate;
  }

  /// Returns whether [firstPath] and [secondPath] refer to the same wallet
  /// file under [capabilities] (comparing basenames on mobile to remain
  /// resilient to iOS sandbox container UUID changes).
  static bool isSameWalletPath(
    String? firstPath,
    String? secondPath, {
    PlatformCapabilities? capabilities,
  }) {
    if (firstPath == null || secondPath == null) {
      return false;
    }
    final String trimmedFirst = firstPath.trim();
    final String trimmedSecond = secondPath.trim();
    if (trimmedFirst.isEmpty || trimmedSecond.isEmpty) {
      return false;
    }
    if (trimmedFirst == trimmedSecond) {
      return true;
    }
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (caps.isMobile) {
      return path.basename(trimmedFirst) == path.basename(trimmedSecond);
    }
    return path.equals(trimmedFirst, trimmedSecond);
  }

  /// Reads metadata from a single encrypted wallet file at [walletPath]
  /// without decrypting it, returning `null` if the file is invalid,
  /// unreadable, oversized, or unsupported on the active platform.
  static Future<WalletFileEntry?> readWalletFileEntry(
    String walletPath, {
    PlatformCapabilities? capabilities,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String fileName = path.basename(walletPath);
    if (fileName.isEmpty ||
        fileName.startsWith('.') ||
        fileName.endsWith('.tmp') ||
        fileName.contains('.tmp.')) {
      return null;
    }

    try {
      if (FileSystemEntity.typeSync(walletPath) != FileSystemEntityType.file) {
        return null;
      }
      final EncryptedFile encrypted = await WalletFile.read(walletPath);
      final Object? walletType = encrypted.metadata?[walletTypeKey];
      final bool isHardwareWallet;
      if (walletType == null || walletType == keyStoreWalletType) {
        isHardwareWallet = false;
      } else if (walletType == ledgerWalletType) {
        if (!caps.supportsUsbHardwareWallet) {
          return null;
        }
        isHardwareWallet = true;
      } else {
        return null;
      }

      final Object? rawBaseAddress = encrypted.metadata?[baseAddressKey];
      final String? baseAddress =
          rawBaseAddress is String && rawBaseAddress.trim().isNotEmpty
          ? rawBaseAddress.trim()
          : null;
      final String baseNameWithoutExt = path.basenameWithoutExtension(
        walletPath,
      );
      final String displayName = baseNameWithoutExt.isNotEmpty
          ? baseNameWithoutExt
          : fileName;

      return WalletFileEntry(
        path: walletPath,
        fileName: fileName,
        displayName: displayName,
        baseAddress: baseAddress,
        isHardwareWallet: isHardwareWallet,
      );
    } on Object {
      return null;
    }
  }

  /// Scans [walletDirectory] (defaulting to [znnDefaultWalletDirectory]) for
  /// valid encrypted wallet files without decrypting them.
  ///
  /// Skips subdirectories, dotfiles, `.tmp` atomic-write artifacts, and
  /// unreadable/oversized/invalid JSON files. Excludes hardware wallets when
  /// `!capabilities.supportsUsbHardwareWallet`.
  ///
  /// Results are sorted deterministically with the active wallet first,
  /// followed by alphabetical ordering by `displayName`.
  static Future<List<WalletFileEntry>> listWalletFiles({
    Directory? walletDirectory,
    PlatformCapabilities? capabilities,
    String? activeWalletPath,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final Directory dir;
    try {
      dir = walletDirectory ?? znnDefaultWalletDirectory;
      if (!dir.existsSync()) {
        return const <WalletFileEntry>[];
      }
    } on Object {
      return const <WalletFileEntry>[];
    }

    final List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on Object {
      return const <WalletFileEntry>[];
    }

    final List<WalletFileEntry> entries = <WalletFileEntry>[];
    for (final FileSystemEntity entity in entities) {
      final WalletFileEntry? entry = await readWalletFileEntry(
        entity.path,
        capabilities: caps,
      );
      if (entry != null) {
        entries.add(entry);
      }
    }

    final String? effectiveActivePath = activeWalletPath ?? kWalletPath;
    entries.sort((WalletFileEntry a, WalletFileEntry b) {
      final bool aActive = isSameWalletPath(
        a.path,
        effectiveActivePath,
        capabilities: caps,
      );
      final bool bActive = isSameWalletPath(
        b.path,
        effectiveActivePath,
        capabilities: caps,
      );
      if (aActive != bActive) {
        return aActive ? -1 : 1;
      }
      final int byLowerDisplay = a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      );
      if (byLowerDisplay != 0) {
        return byLowerDisplay;
      }
      final int byDisplay = a.displayName.compareTo(b.displayName);
      if (byDisplay != 0) {
        return byDisplay;
      }
      final int byFileName = a.fileName.compareTo(b.fileName);
      if (byFileName != 0) {
        return byFileName;
      }
      return a.path.compareTo(b.path);
    });

    return entries;
  }

  /// Selects [walletPath] as the active wallet and persists it to
  /// [kKeyStoreBox] without wiping any wallet's biometric credentials or
  /// backup statuses.
  ///
  /// When switching to a different wallet, closes any open [kWalletFile],
  /// stops HTLC swap sync, closes the previous swap DB, clears cached
  /// balances, and marks [kWalletInitCompleted] `false` so unlocking the
  /// selected wallet initializes its isolated addresses and storage cleanly.
  static Future<void> selectWalletPath(
    String walletPath, {
    PlatformCapabilities? capabilities,
    @visibleForTesting
    Future<void> Function(String? walletPath)? storeWalletPath,
    @visibleForTesting Future<void> Function()? stopHtlcSwapSync,
    @visibleForTesting Future<void> Function()? closeHtlcSwapStorage,
  }) async {
    final String trimmedPath = walletPath.trim();
    if (trimmedPath.isEmpty) {
      throw ArgumentError.value(
        walletPath,
        'walletPath',
        'Wallet path must not be empty',
      );
    }

    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String pathToPersist = encodePersistedWalletPath(
      trimmedPath,
      capabilities: caps,
    );

    final String? previousWalletPath = kWalletPath;
    final bool switchingWallets =
        previousWalletPath == null ||
        !isSameWalletPath(previousWalletPath, trimmedPath, capabilities: caps);

    if (switchingWallets &&
        kSelectedAddress != null &&
        kSelectedAddress!.isNotEmpty &&
        kDefaultAddressList.isNotEmpty) {
      try {
        await ZenonAddressUtils.persistDefaultAddress(kSelectedAddress!);
      } on Object catch (error, stackTrace) {
        Logger('WalletUtils').log(
          Level.WARNING,
          'Failed to flush selected address before switching wallets',
          error,
          stackTrace,
        );
      }
    }

    await (storeWalletPath ?? _storeWalletPath)(pathToPersist);

    final WalletFile? activeWalletFile = kWalletFile;
    if (activeWalletFile != null &&
        (switchingWallets ||
            !isSameWalletPath(
              activeWalletFile.walletPath,
              trimmedPath,
              capabilities: caps,
            ))) {
      await setWalletFile(null);
    }

    if (switchingWallets) {
      await _safeStopHtlcSwapSync(stopHtlcSwapSync);
      await _safeCloseHtlcSwapStorage(closeHtlcSwapStorage);
      _safeClearAutoReceivePool();
      _safeClearCachedBalances();
      kWalletInitCompleted = false;
    }

    kWalletPath = trimmedPath;
    if (switchingWallets) {
      WalletUnlockBloc.readFailedAttemptsForWallet(trimmedPath);
    }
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

  static Future<void> _safeStopHtlcSwapSync(
    Future<void> Function()? override,
  ) async {
    try {
      if (override != null) {
        await override();
      } else if (sl.isRegistered<HtlcSwapSyncService>()) {
        await sl<HtlcSwapSyncService>().stop();
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to stop HTLC swap sync service',
        error,
        stackTrace,
      );
    }
  }

  static Future<void> _safeCloseHtlcSwapStorage(
    Future<void> Function()? override,
  ) async {
    try {
      if (override != null) {
        await override();
      } else if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
        await sl<HtlcSwapLocalStorageApi>().close(clearActiveFile: true);
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to close HTLC swap storage',
        error,
        stackTrace,
      );
    }
  }

  static void _safeClearAutoReceivePool() {
    try {
      if (sl.isRegistered<AutoReceiveTxWorker>()) {
        final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
        if (!worker.isClosed) {
          worker.clearPool();
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear auto-receive transaction pool',
        error,
        stackTrace,
      );
    }
  }

  static void _safeClearCachedBalances() {
    try {
      if (sl.isRegistered<MultipleBalanceBloc>()) {
        final MultipleBalanceBloc balanceBloc = sl<MultipleBalanceBloc>();
        if (!balanceBloc.isClosed) {
          balanceBloc.add(const MultipleBalanceFetch(addresses: <String>[]));
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear cached wallet balances',
        error,
        stackTrace,
      );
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
    final String? previousWalletPath = kWalletPath;
    final bool isDifferentWallet =
        previousWalletPath != null &&
        path.basename(previousWalletPath) !=
            path.basename(createdWalletFile.walletPath);
    if (isDifferentWallet &&
        kSelectedAddress != null &&
        kSelectedAddress!.isNotEmpty &&
        kDefaultAddressList.isNotEmpty) {
      try {
        await ZenonAddressUtils.persistDefaultAddress(kSelectedAddress!);
      } on Object {
        // Best-effort flush of previous wallet's selected address.
      }
      _safeClearCachedBalances();
    }
    if (isDifferentWallet) {
      await _safeStopHtlcSwapSync(null);
      await _safeCloseHtlcSwapStorage(null);
    }
    _safeClearAutoReceivePool();
    kWalletPath = createdWalletFile.walletPath;
    // Clear any stale biometric credential and failed-attempt counter scoped
    // to the newly created wallet file only, preserving metadata belonging to
    // other wallets on disk.
    await _safeClearBiometricCredential(clearBiometricCredential);
    await _safeClearFailedUnlockAttempts(createdWalletFile.walletPath);
    final WalletFileEntry? createdLedgerEntry = await readWalletFileEntry(
      createdWalletFile.walletPath,
      capabilities: caps,
    );
    if (createdLedgerEntry?.baseAddress != null) {
      await _safeStopHtlcSwapSync(null);
      await _safeClearStaleHtlcDatabase(
        baseAddress: createdLedgerEntry!.baseAddress!,
        encryptionKey: Crypto.digest(utf8.encode(password)),
      );
    }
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
    @visibleForTesting
    Future<void> Function(String baseAddress, List<int> encryptionKey)?
    clearStaleHtlcDatabase,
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
    final String? previousWalletPath = kWalletPath;
    final bool isDifferentWallet =
        previousWalletPath != null &&
        path.basename(previousWalletPath) !=
            path.basename(createdWalletFile.walletPath);
    if (isDifferentWallet &&
        kSelectedAddress != null &&
        kSelectedAddress!.isNotEmpty &&
        kDefaultAddressList.isNotEmpty) {
      try {
        await ZenonAddressUtils.persistDefaultAddress(kSelectedAddress!);
      } on Object {
        // Best-effort flush of previous wallet's selected address.
      }
      _safeClearCachedBalances();
    }
    if (isDifferentWallet) {
      await _safeStopHtlcSwapSync(null);
      await _safeCloseHtlcSwapStorage(null);
    }
    _safeClearAutoReceivePool();
    // Update kWalletPath BEFORE clearing credentials/backup status so only
    // stale metadata for the created wallet file is cleared and any other
    // existing wallets on disk retain their biometric credentials and backup
    // statuses intact.
    kWalletPath = createdWalletFile.walletPath;
    await _safeClearBiometricCredential(clearBiometricCredential);
    await _safeClearWalletBackupStatus(
      createdWalletFile.walletPath,
      clearWalletBackupStatus,
    );
    await _safeClearFailedUnlockAttempts(createdWalletFile.walletPath);
    final WalletFileEntry? createdEntry = await readWalletFileEntry(
      createdWalletFile.walletPath,
      capabilities: caps,
    );
    if (createdEntry?.baseAddress != null) {
      await _safeStopHtlcSwapSync(null);
      await _safeClearStaleHtlcDatabase(
        baseAddress: createdEntry!.baseAddress!,
        encryptionKey: Crypto.digest(utf8.encode(password)),
        override: clearStaleHtlcDatabase,
      );
    }
    await setWalletFile(createdWalletFile);
  }

  static Future<void> _safeClearStaleHtlcDatabase({
    required String baseAddress,
    required List<int> encryptionKey,
    Future<void> Function(String baseAddress, List<int> encryptionKey)?
    override,
  }) async {
    if (baseAddress.trim().isEmpty) {
      return;
    }
    try {
      if (override != null) {
        await override(baseAddress, encryptionKey);
      } else if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
        await sl<HtlcSwapLocalStorageApi>().clearStaleUnreadableDatabase(
          walletBaseAddress: baseAddress,
          encryptionKey: encryptionKey,
        );
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear stale unreadable HTLC swap database',
        error,
        stackTrace,
      );
    }
  }

  static Future<void> _safeClearFailedUnlockAttempts(String? walletPath) async {
    if (walletPath == null || walletPath.trim().isEmpty) {
      return;
    }
    try {
      await WalletUnlockBloc.clearFailedAttemptsForWallet(walletPath);
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear stored failed unlock attempt counter',
        error,
        stackTrace,
      );
    }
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
        await _safeClearFailedUnlockAttempts(resolvedPath);
        if (path.basename(storedPath) != path.basename(resolvedPath)) {
          await _safeClearWalletBackupStatus(
            storedPath,
            clearWalletBackupStatus,
          );
          await _safeClearFailedUnlockAttempts(storedPath);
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
