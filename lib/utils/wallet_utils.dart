// Async dart:io checks are used intentionally so wallet discovery on the lock
// screen never blocks the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/cubit/auto_receive_tx_worker.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/latest_transactions/latest_transactions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pending_transactions/pending_transactions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/plasma_stats/plasma_stats.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Metadata snapshot captured before renaming a keystore so retries can reuse
/// the original pre-rename unlock/ownership metadata even if an earlier
/// preference rollback was only partially persisted.
final class WalletRenameMetadataSnapshot {
  /// Creates a [WalletRenameMetadataSnapshot].
  const WalletRenameMetadataSnapshot({
    required this.oldPath,
    this.oldFailedAttempts,
    this.oldUnfinishedAttempt,
    this.oldBackupStatusRaw,
    this.legacyHtlcOwnerMatched = false,
    this.legacyWcOwnerMatched = false,
  });

  /// Original keystore path prior to rename.
  final String oldPath;

  /// Original persisted failed unlock attempt count under [oldPath], if any.
  final int? oldFailedAttempts;

  /// Original persisted unfinished unlock attempt marker under [oldPath], if
  /// any.
  final bool? oldUnfinishedAttempt;

  /// Original serialized `WalletBackupStore` record under [oldPath], if any.
  final Object? oldBackupStatusRaw;

  /// Whether `InitUtils.legacyHtlcSwapOwnerWalletPathKey` pointed to [oldPath].
  final bool legacyHtlcOwnerMatched;

  /// Whether `InitUtils.legacyWalletConnectOwnerWalletPathKey` pointed to
  /// [oldPath].
  final bool legacyWcOwnerMatched;
}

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
    this.mobileDeferredBackup = false,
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

  /// Whether the keystore file metadata marks this wallet as created with
  /// streamlined mobile deferred backup.
  final bool mobileDeferredBackup;

  @override
  List<Object?> get props => <Object?>[
    path,
    fileName,
    displayName,
    baseAddress,
    isHardwareWallet,
    mobileDeferredBackup,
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
      if (await FileSystemEntity.type(walletPath) !=
          FileSystemEntityType.file) {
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
      final bool mobileDeferredBackup =
          encrypted.metadata?[mobileDeferredBackupKey] == true;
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
        mobileDeferredBackup: mobileDeferredBackup,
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
      if (!await dir.exists()) {
        return const <WalletFileEntry>[];
      }
    } on Object {
      return const <WalletFileEntry>[];
    }

    final List<FileSystemEntity> entities;
    try {
      entities = await dir.list(followLinks: false).toList();
    } on Object {
      return const <WalletFileEntry>[];
    }

    final List<WalletFileEntry?> inspected =
        await _mapWithConcurrencyLimit<FileSystemEntity, WalletFileEntry?>(
          entities,
          (FileSystemEntity entity) =>
              readWalletFileEntry(entity.path, capabilities: caps),
        );
    final List<WalletFileEntry> entries = inspected
        .whereType<WalletFileEntry>()
        .toList();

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

  /// Discovers valid encrypted wallet files in [walletDirectory] (defaulting
  /// to [znnDefaultWalletDirectory]) asynchronously and peeks their
  /// unencrypted metadata with bounded reads.
  static Future<List<WalletFileMetadata>> discoverWallets({
    Directory? walletDirectory,
    String? activeWalletPath,
    bool includeActiveWalletPath = true,
    bool throwOnDirectoryListError = false,
  }) async {
    final Directory dir = walletDirectory ?? znnDefaultWalletDirectory;
    final Set<String> seenPaths = <String>{};
    final List<String> candidatePaths = <String>[];

    void enqueuePath(String filePath) {
      final String normalized = path.normalize(filePath);
      if (seenPaths.add(normalized)) {
        candidatePaths.add(normalized);
      }
    }

    if (throwOnDirectoryListError || await dir.exists()) {
      try {
        await for (final FileSystemEntity entity in dir.list()) {
          if (entity is! File) {
            continue;
          }
          final String name = path.basename(entity.path);
          if (name.startsWith('.') || name.contains('.tmp.')) {
            continue;
          }
          enqueuePath(entity.path);
        }
      } on FileSystemException catch (error) {
        final int? code = error.osError?.errorCode;
        final bool dirAbsent = code == 2 || (Platform.isWindows && code == 3);
        if (throwOnDirectoryListError && !dirAbsent) {
          rethrow;
        }
      } on Object catch (_) {
        if (throwOnDirectoryListError) {
          rethrow;
        }
        // Ignore directory listing errors and fall back to active wallet.
      }
    }

    if (includeActiveWalletPath) {
      final String? active = activeWalletPath ?? kWalletPath;
      if (active != null && active.isNotEmpty) {
        enqueuePath(active);
      }
    }

    final List<WalletFileMetadata?> peeked =
        await _mapWithConcurrencyLimit<String, WalletFileMetadata?>(
          candidatePaths,
          (String filePath) => WalletFile.peekMetadata(
            filePath,
            throwOnIoError: throwOnDirectoryListError,
          ),
        );
    final List<WalletFileMetadata> discovered =
        peeked.whereType<WalletFileMetadata>().toList()..sort(
          (WalletFileMetadata a, WalletFileMetadata b) => a.displayName
              .toLowerCase()
              .compareTo(b.displayName.toLowerCase()),
        );
    return discovered;
  }

  static const int _maxConcurrentWalletInspectReads = 12;

  static Future<List<R>> _mapWithConcurrencyLimit<T, R>(
    List<T> items,
    Future<R> Function(T item) task, {
    int maxConcurrency = _maxConcurrentWalletInspectReads,
  }) async {
    if (items.isEmpty) {
      return <R>[];
    }
    final List<R?> results = List<R?>.filled(items.length, null);
    int nextIndex = 0;
    final int workerCount = items.length < maxConcurrency
        ? items.length
        : maxConcurrency;

    Future<void> worker() async {
      while (true) {
        final int index = nextIndex;
        if (index >= items.length) {
          return;
        }
        nextIndex = index + 1;
        results[index] = await task(items[index]);
      }
    }

    await Future.wait<void>(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return List<R>.generate(items.length, (int i) => results[i] as R);
  }

  /// Switches the active wallet path to [walletPath] and persists it without
  /// wiping cached addresses, labels, biometric credentials, or backup
  /// statuses.
  ///
  /// When switching to a different wallet, flushes the active address
  /// selection, tears down the active session (stopping HTLC swap sync,
  /// closing the previous swap DB with `clearActiveFile: true`, clearing
  /// auto-receive & cached balances, resetting WebSocket state, and closing
  /// [kWalletFile]), and updates [kNumFailedUnlockAttempts] for the target
  /// wallet.
  static Future<void> selectWalletPath(
    String walletPath, {
    PlatformCapabilities? capabilities,
    Directory? walletDirectory,
    @visibleForTesting Future<void> Function()? teardownSession,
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
      walletDirectory: walletDirectory,
    );

    final String? previousWalletPath = kWalletPath;
    final bool switchingWallets =
        previousWalletPath == null ||
        !isSameWalletPath(previousWalletPath, trimmedPath, capabilities: caps);

    if (switchingWallets) {
      InitUtils.invalidateWalletSessionGeneration();
    }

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

    if (switchingWallets) {
      if (teardownSession != null) {
        await teardownSession();
      } else {
        await InitUtils.teardownWalletSession(
          stopHtlcSwapSync: stopHtlcSwapSync,
          closeHtlcSwapStorage: closeHtlcSwapStorage,
        );
        await _safeClearCachedWalletBlocs();
      }
    } else {
      final WalletFile? activeWalletFile = kWalletFile;
      if (activeWalletFile != null &&
          !isSameWalletPath(
            activeWalletFile.walletPath,
            trimmedPath,
            capabilities: caps,
          )) {
        await setWalletFile(null);
      }
    }

    await (storeWalletPath ?? _storeWalletPath)(pathToPersist);
    kWalletPath = trimmedPath;
    kNumFailedUnlockAttempts = getFailedUnlockAttemptsForWallet(trimmedPath);
  }

  /// Replaces the active [kWalletFile] with [nextWalletFile] and closes any
  /// distinct previously active [WalletFile].
  static Future<void> setWalletFile(WalletFile? nextWalletFile) async {
    final WalletFile? previousWalletFile = kWalletFile;
    if (nextWalletFile == null ||
        !identical(previousWalletFile, nextWalletFile)) {
      InitUtils.invalidateWalletSessionGeneration();
    }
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

  static Future<void> _safeClearCachedWalletBlocs() async {
    try {
      if (sl.isRegistered<MultipleBalanceBloc>()) {
        final MultipleBalanceBloc balanceBloc = sl<MultipleBalanceBloc>();
        if (!balanceBloc.isClosed) {
          await balanceBloc.resetForWalletReset();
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
    try {
      if (sl.isRegistered<LatestTransactionsBloc>()) {
        final LatestTransactionsBloc latestBloc = sl<LatestTransactionsBloc>();
        if (!latestBloc.isClosed) {
          await latestBloc.resetForWalletReset();
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear cached latest transactions',
        error,
        stackTrace,
      );
    }
    try {
      if (sl.isRegistered<PendingTransactionsBloc>()) {
        final PendingTransactionsBloc pendingBloc =
            sl<PendingTransactionsBloc>();
        if (!pendingBloc.isClosed) {
          await pendingBloc.resetForWalletReset();
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear cached pending transactions',
        error,
        stackTrace,
      );
    }
    try {
      if (sl.isRegistered<PlasmaStatsBloc>()) {
        final PlasmaStatsBloc plasmaBloc = sl<PlasmaStatsBloc>();
        if (!plasmaBloc.isClosed) {
          await plasmaBloc.resetForWalletReset();
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('WalletUtils').log(
        Level.WARNING,
        'Failed to clear cached plasma stats',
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
        !isSameWalletPath(
          previousWalletPath,
          createdWalletFile.walletPath,
          capabilities: caps,
        );
    InitUtils.invalidateWalletSessionGeneration();
    if (isDifferentWallet &&
        kSelectedAddress != null &&
        kSelectedAddress!.isNotEmpty &&
        kDefaultAddressList.isNotEmpty) {
      try {
        await ZenonAddressUtils.persistDefaultAddress(kSelectedAddress!);
      } on Object {
        // Best-effort flush of previous wallet's selected address.
      }
      await _safeClearCachedWalletBlocs();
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
    await setWalletFile(createdWalletFile);
  }

  /// Creates a new [KeyStoreWalletFile] from [mnemonic], persists its path,
  /// and activates it.
  static Future<void> createKeyStoreWalletFile(
    String mnemonic,
    String password, {
    String? name,
    bool mobileDeferredBackup = false,
    Map<String, dynamic>? extraMetadata,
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
    final KeyStoreWalletFile createdWalletFile = createWalletFile != null
        ? await createWalletFile(mnemonic, password, name: name)
        : await KeyStoreWalletFile.create(
            mnemonic,
            password,
            name: name,
            mobileDeferredBackup: mobileDeferredBackup,
            extraMetadata: extraMetadata,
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
        !isSameWalletPath(
          previousWalletPath,
          createdWalletFile.walletPath,
          capabilities: caps,
        );
    InitUtils.invalidateWalletSessionGeneration();
    if (isDifferentWallet &&
        kSelectedAddress != null &&
        kSelectedAddress!.isNotEmpty &&
        kDefaultAddressList.isNotEmpty) {
      try {
        await ZenonAddressUtils.persistDefaultAddress(kSelectedAddress!);
      } on Object {
        // Best-effort flush of previous wallet's selected address.
      }
      await _safeClearCachedWalletBlocs();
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
    await setWalletFile(createdWalletFile);
  }

  static Future<void> _safeClearFailedUnlockAttempts(String? walletPath) async {
    if (walletPath == null || walletPath.trim().isEmpty) {
      return;
    }
    try {
      await clearFailedUnlockAttemptsForWallet(walletPath);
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
            encodePersistedWalletPath(
              keyStorePath,
              capabilities: caps,
              walletDirectory: walletDirectory,
            ),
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
        final String encodedName = encodePersistedWalletPath(
          resolvedPath,
          capabilities: caps,
          walletDirectory: activeWalletDir,
        );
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
        encodePersistedWalletPath(
          kWalletPath!,
          capabilities: caps,
          walletDirectory: walletDirectory,
        ),
      );
    }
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
      final String? perWalletKey = unlockFailedAttemptsStorageKey(targetPath);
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
    final String? key = unlockFailedAttemptsStorageKey(walletPath);
    if (key == null || sharedPrefsService == null) {
      return 0;
    }
    final Object? stored = sharedPrefsService!.get(key);
    return stored is int && stored > 0 ? stored : 0;
  }

  /// Persists the failed unlock attempt count [numAttempts] exclusively for
  /// [walletPath] (never writing to the retired global counter).
  static Future<void> saveFailedUnlockAttemptsForWallet(
    String? walletPath,
    int numAttempts,
  ) async {
    final int sanitized = numAttempts < 0 ? 0 : numAttempts;
    kNumFailedUnlockAttempts = sanitized;
    if (sharedPrefsService == null) {
      return;
    }
    final String? key = unlockFailedAttemptsStorageKey(walletPath);
    if (key != null) {
      await sharedPrefsService!.put(key, sanitized);
    }
  }

  /// Clears the persisted per-wallet failed unlock attempt counter, any
  /// unfinished unlock attempt marker, and any in-memory unlock attempt
  /// fallbacks/overrides exclusively for [walletPath].
  static Future<void> clearFailedUnlockAttemptsForWallet(
    String? walletPath,
  ) async {
    await WalletUnlockBloc.clearFailedAttemptsForWallet(walletPath);
  }

  /// Clears the persisted per-wallet backup status record exclusively for
  /// [walletPath].
  static Future<void> clearBackupStatusForWallet(String? walletPath) async {
    final String? backupKey = walletBackupStatusStorageKey(walletPath);
    if (backupKey == null || sharedPrefsService == null) {
      return;
    }
    await sharedPrefsService!.put(backupKey, null);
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
      final String normalizedDeleting = path.normalize(walletPath);
      final String normalizedBase = resolvedBaseAddress.trim().toLowerCase();
      bool discoveryIncomplete = false;
      List<WalletFileMetadata> remaining = const <WalletFileMetadata>[];
      try {
        if (discoverRemainingWallets != null) {
          remaining = await discoverRemainingWallets();
        } else {
          final List<WalletFileMetadata> collected = <WalletFileMetadata>[
            ...await discoverWallets(
              walletDirectory: walletDirectory,
              includeActiveWalletPath: false,
              throwOnDirectoryListError: true,
            ),
          ];
          if (walletDirectory == null) {
            final String parentPath = path.normalize(path.dirname(walletPath));
            final String defaultPath = path.normalize(
              znnDefaultWalletDirectory.path,
            );
            if (parentPath != defaultPath) {
              collected.addAll(
                await discoverWallets(
                  walletDirectory: Directory(parentPath),
                  includeActiveWalletPath: false,
                  throwOnDirectoryListError: true,
                ),
              );
            }
          }
          remaining = collected;
        }
      } on Object catch (error, stackTrace) {
        // Fail closed when sibling discovery or metadata reads fail: defer
        // base-scoped shared store cleanup and preserve legacy ownership so
        // an unreadable sibling wallet's data is never deleted.
        discoveryIncomplete = true;
        Logger('WalletUtils').log(
          Level.WARNING,
          'Incomplete sibling wallet discovery during cleanup for $walletPath; '
          'deferring base-scoped cleanup',
          error,
          stackTrace,
        );
      }
      final bool shouldDeferBaseCleanup =
          discoveryIncomplete ||
          remaining.any(
            (WalletFileMetadata meta) =>
                path.normalize(meta.walletPath) != normalizedDeleting &&
                (meta.baseAddress == null ||
                    meta.baseAddress!.trim().isEmpty ||
                    meta.baseAddress!.trim().toLowerCase() == normalizedBase),
          );
      final bool isLegacyWcOwner = InitUtils.isRecordedLegacyWalletConnectOwner(
        walletPath: walletPath,
        baseAddress: resolvedBaseAddress,
      );
      if (shouldDeferBaseCleanup) {
        if (isLegacyWcOwner) {
          await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(
            resolvedBaseAddress,
          );
        }
      } else {
        if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
          await sl<HtlcSwapLocalStorageApi>().deleteDatabaseForWallet(
            resolvedBaseAddress,
          );
        }
        if (sl.isRegistered<IWeb3WalletService>()) {
          if (isLegacyWcOwner) {
            final LegacyWalletConnectCleanupStatus status =
                await sl<IWeb3WalletService>().deleteWalletStore(
                  resolvedBaseAddress,
                  purgeLegacyLoginKeychain: true,
                );
            if (status != LegacyWalletConnectCleanupStatus.inMemoryRetryOnly) {
              await InitUtils.clearRecordedLegacyWalletConnectOwner();
            } else {
              // Keep base-address ownership recorded for retry while clearing
              // the deleted wallet's path so a new wallet with the same
              // filename cannot inherit legacy authority.
              await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(
                resolvedBaseAddress,
              );
            }
          } else {
            await sl<IWeb3WalletService>().deleteWalletStore(
              resolvedBaseAddress,
            );
          }
        } else {
          await EncryptedWalletConnectStore.deleteStoreForWallet(
            resolvedBaseAddress,
            throwOnDeleteFailure: true,
          );
          if (isLegacyWcOwner) {
            bool scrubbed =
                await EncryptedWalletConnectStore
                    .scrubLegacyPlaintextSharedPreferences();
            if (!scrubbed) {
              scrubbed =
                  await EncryptedWalletConnectStore
                      .scrubLegacyPlaintextSharedPreferences(reloadPrefs: true);
            }
            if (!scrubbed) {
              await InitUtils.markLegacyWalletConnectPlaintextScrubPending();
            }
            await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(
              resolvedBaseAddress,
            );
          }
        }
        await ZenonAddressUtils.deletePerWalletAddressData(resolvedBaseAddress);
      }
    }
    await clearFailedUnlockAttemptsForWallet(walletPath);
  }

  /// Captures the persisted unlock/ownership metadata for [oldPath] prior to
  /// renaming the keystore file so retries can recover cleanly if a preference
  /// write or rollback fails partway through.
  static WalletRenameMetadataSnapshot snapshotRenameMetadata(
    String oldPath, {
    PlatformCapabilities? capabilities,
  }) {
    if (sharedPrefsService == null) {
      return WalletRenameMetadataSnapshot(oldPath: oldPath);
    }
    final String? oldKey = unlockFailedAttemptsStorageKey(oldPath);
    final Object? rawFailed = oldKey != null
        ? sharedPrefsService!.get(oldKey)
        : null;
    final String? oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(oldPath);
    final Object? rawUnfinished = oldUnfinishedKey != null
        ? sharedPrefsService!.get(oldUnfinishedKey)
        : null;
    final String? oldBackupKey = walletBackupStatusStorageKey(oldPath);
    final Object? rawBackupStatus = oldBackupKey != null
        ? sharedPrefsService!.get(oldBackupKey)
        : null;
    final Object? rawLegacyOwner = sharedPrefsService!.get(
      InitUtils.legacyHtlcSwapOwnerWalletPathKey,
    );
    final bool legacyOwnerMatched =
        rawLegacyOwner is String &&
        path.normalize(rawLegacyOwner) == path.normalize(oldPath);
    final Object? rawLegacyWcOwner = sharedPrefsService!.get(
      InitUtils.legacyWalletConnectOwnerWalletPathKey,
    );
    final bool legacyWcOwnerMatched =
        rawLegacyWcOwner is String &&
        isSameWalletPath(
          rawLegacyWcOwner,
          oldPath,
          capabilities: capabilities,
        );
    return WalletRenameMetadataSnapshot(
      oldPath: oldPath,
      oldFailedAttempts: rawFailed is int ? rawFailed : null,
      oldUnfinishedAttempt: rawUnfinished is bool ? rawUnfinished : null,
      oldBackupStatusRaw: rawBackupStatus,
      legacyHtlcOwnerMatched: legacyOwnerMatched,
      legacyWcOwnerMatched: legacyWcOwnerMatched,
    );
  }

  /// Moves any persisted per-wallet failed unlock attempt counter, unfinished
  /// attempt marker, in-memory unlock attempt fallbacks, and legacy HTLC
  /// swap-DB owner reference when a wallet file is renamed from [oldPath] to
  /// [newPath].
  ///
  /// Uses a two-phase write order: all destination keys are written first
  /// before any source key is deleted. If any write fails, rollback restores
  /// source keys before reverting destination keys and never deletes a
  /// destination copy when restoring its source key fails (preserving the only
  /// durable copy). [onRollbackCompleted] receives `true` only when every
  /// modified key was cleanly restored.
  static Future<void> migrateFailedUnlockAttemptsOnRename(
    String oldPath,
    String newPath, {
    WalletRenameMetadataSnapshot? snapshot,
    void Function({required bool rollbackComplete})? onRollbackCompleted,
  }) async {
    if (sharedPrefsService == null) {
      WalletUnlockBloc.migrateInMemoryAttemptStateOnRename(oldPath, newPath);
      return;
    }
    final WalletRenameMetadataSnapshot source =
        snapshot ?? snapshotRenameMetadata(oldPath);
    final String? oldKey = unlockFailedAttemptsStorageKey(oldPath);
    final String? newKey = unlockFailedAttemptsStorageKey(newPath);
    final bool hasFailedValue = source.oldFailedAttempts != null;
    final bool distinctFailedKey =
        oldKey != null && newKey != null && oldKey != newKey;
    final bool writeFailedKey =
        newKey != null &&
        hasFailedValue &&
        (distinctFailedKey || snapshot != null);
    final Object? prevNewFailed = writeFailedKey
        ? sharedPrefsService!.get(newKey)
        : null;

    final String? oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(oldPath);
    final String? newUnfinishedKey = unlockUnfinishedAttemptStorageKey(newPath);
    final bool hasUnfinishedValue = source.oldUnfinishedAttempt != null;
    final bool distinctUnfinishedKey =
        oldUnfinishedKey != null &&
        newUnfinishedKey != null &&
        oldUnfinishedKey != newUnfinishedKey;
    final bool writeUnfinishedKey =
        newUnfinishedKey != null &&
        hasUnfinishedValue &&
        (distinctUnfinishedKey || snapshot != null);
    final Object? prevNewUnfinished = writeUnfinishedKey
        ? sharedPrefsService!.get(newUnfinishedKey)
        : null;

    final String? oldBackupKey = walletBackupStatusStorageKey(oldPath);
    final String? newBackupKey = walletBackupStatusStorageKey(newPath);
    final bool hasBackupValue = source.oldBackupStatusRaw != null;
    final bool distinctBackupKey =
        oldBackupKey != null &&
        newBackupKey != null &&
        oldBackupKey != newBackupKey;
    final bool writeBackupKey =
        newBackupKey != null &&
        hasBackupValue &&
        (distinctBackupKey || snapshot != null);
    final Object? prevNewBackup = writeBackupKey
        ? sharedPrefsService!.get(newBackupKey)
        : null;

    bool copiedFailed = false;
    bool copiedUnfinished = false;
    bool copiedBackup = false;
    bool updatedLegacyOwner = false;
    bool updatedLegacyWcOwner = false;
    bool deletedOldFailed = false;
    bool deletedOldUnfinished = false;
    bool deletedOldBackup = false;

    try {
      // Phase 1: durably write all destination keys before deleting any source
      // keys so a failure here leaves every source copy intact.
      if (writeFailedKey) {
        await sharedPrefsService!.put(newKey, source.oldFailedAttempts);
        copiedFailed = true;
      }
      if (writeUnfinishedKey) {
        await sharedPrefsService!.put(
          newUnfinishedKey,
          source.oldUnfinishedAttempt,
        );
        copiedUnfinished = true;
      }
      if (writeBackupKey) {
        await sharedPrefsService!.put(newBackupKey, source.oldBackupStatusRaw);
        copiedBackup = true;
      }
      if (source.legacyHtlcOwnerMatched) {
        await sharedPrefsService!.put(
          InitUtils.legacyHtlcSwapOwnerWalletPathKey,
          path.normalize(newPath),
        );
        updatedLegacyOwner = true;
      }
      if (source.legacyWcOwnerMatched) {
        await sharedPrefsService!.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          path.normalize(newPath),
        );
        updatedLegacyWcOwner = true;
      }

      // Phase 2: remove source keys only after all destination copies
      // succeeded.
      if (distinctFailedKey && hasFailedValue) {
        await sharedPrefsService!.put(oldKey, null);
        deletedOldFailed = true;
      }
      if (distinctUnfinishedKey && hasUnfinishedValue) {
        await sharedPrefsService!.put(oldUnfinishedKey, null);
        deletedOldUnfinished = true;
      }
      if (distinctBackupKey && hasBackupValue) {
        await sharedPrefsService!.put(oldBackupKey, null);
        deletedOldBackup = true;
      }
    } on Object {
      bool rollbackComplete = true;

      Future<bool> safePut(String key, Object? value) async {
        try {
          await sharedPrefsService!.put(key, value);
          return true;
        } on Object {
          return false;
        }
      }

      if (updatedLegacyWcOwner) {
        if (!await safePut(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          path.normalize(oldPath),
        )) {
          rollbackComplete = false;
        }
      }

      if (updatedLegacyOwner) {
        if (!await safePut(
          InitUtils.legacyHtlcSwapOwnerWalletPathKey,
          path.normalize(oldPath),
        )) {
          rollbackComplete = false;
        }
      }

      if (writeBackupKey) {
        bool oldBackupIntact = !deletedOldBackup;
        if (deletedOldBackup && oldBackupKey != null) {
          oldBackupIntact = await safePut(
            oldBackupKey,
            source.oldBackupStatusRaw,
          );
          if (!oldBackupIntact) {
            rollbackComplete = false;
          }
        }
        // Only remove/revert the destination copy if the source copy is
        // durably intact; never delete the only remaining copy.
        if (copiedBackup && distinctBackupKey && oldBackupIntact) {
          if (!await safePut(newBackupKey, prevNewBackup)) {
            rollbackComplete = false;
          }
        }
      }

      if (writeUnfinishedKey) {
        bool oldUnfinishedIntact = !deletedOldUnfinished;
        if (deletedOldUnfinished && oldUnfinishedKey != null) {
          oldUnfinishedIntact = await safePut(
            oldUnfinishedKey,
            source.oldUnfinishedAttempt,
          );
          if (!oldUnfinishedIntact) {
            rollbackComplete = false;
          }
        }
        // Only remove/revert the destination copy if the source copy is
        // durably intact; never delete the only remaining copy.
        if (copiedUnfinished && distinctUnfinishedKey && oldUnfinishedIntact) {
          if (!await safePut(newUnfinishedKey, prevNewUnfinished)) {
            rollbackComplete = false;
          }
        }
      }

      if (writeFailedKey) {
        bool oldFailedIntact = !deletedOldFailed;
        if (deletedOldFailed && oldKey != null) {
          oldFailedIntact = await safePut(oldKey, source.oldFailedAttempts);
          if (!oldFailedIntact) {
            rollbackComplete = false;
          }
        }
        // Only remove/revert the destination copy if the source copy is
        // durably intact; never delete the only remaining copy.
        if (copiedFailed && distinctFailedKey && oldFailedIntact) {
          if (!await safePut(newKey, prevNewFailed)) {
            rollbackComplete = false;
          }
        }
      }

      onRollbackCompleted?.call(rollbackComplete: rollbackComplete);
      rethrow;
    }

    WalletUnlockBloc.migrateInMemoryAttemptStateOnRename(oldPath, newPath);
  }
}
