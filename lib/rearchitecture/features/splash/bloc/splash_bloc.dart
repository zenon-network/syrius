import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'splash_event.dart';
part 'splash_state.dart';

/// BLoC orchestrating app startup, cache deletion, and multi-wallet aware
/// wallet reset flows.
class SplashBloc extends Bloc<SplashEvent, SplashState> {
  /// Creates a [SplashBloc].
  SplashBloc({
    Future<void> Function()? teardownWalletSession,
    void Function()? setWalletInitIncomplete,
    Future<void> Function()? clearLastNotification,
    FutureOr<void> Function()? stopWebSocketClient,
    void Function()? clearAutoReceivePool,
    Future<void> Function()? clearSharedWalletState,
    Future<void> Function()? stopHtlcSwapSync,
    Future<void> Function()? closeHtlcSwapStorage,
    Future<void> Function()? closeHive,
    Future<void> Function()? reopenSharedPrefs,
    Future<void> Function(String boxName)? deleteCacheBox,
    Future<void> Function()? deleteWeb3Cache,
    Future<void> Function()? deleteHtlcDatabase,
    this._deleteHtlcDatabaseForWallet,
    Future<void> Function()? deleteLegacyHtlcBoxes,
    Future<void> Function()? deleteKeyStoreBox,
    Future<void> Function()? closeAndDeleteWalletFile,
    Future<void> Function()? clearBiometricCredential,
    this._clearBiometricCredentialForWallet,
    this._readWalletFileEntry,
    this._clearWalletBackupStatus,
    Future<List<WalletFileMetadata>> Function(String deletingWalletPath)?
    discoverRemainingWallets,
    Future<String?> Function(String walletPath)? peekWalletBaseAddress,
    Future<void> Function(String baseAddress)? deleteSingleWalletHtlcDatabase,
    Future<void> Function(String baseAddress)? deleteSingleWalletWeb3Store,
    Future<void> Function(String baseAddress)? deleteSingleWalletAddresses,
    Future<void> Function(String walletPath)? clearSingleWalletFailedAttempts,
    Future<void> Function(String walletPath)? selectRemainingWallet,
    String? Function()? getWalletPath,
    String? Function()? getSelectedNode,
    void Function()? exitApp,
    this._capabilities,
    this._walletFileExists,
  }) : _teardownWalletSession =
           teardownWalletSession ?? _defaultTeardownWalletSession,
       _setWalletInitIncomplete =
           setWalletInitIncomplete ?? _defaultSetWalletInitIncomplete,
       _clearLastNotification =
           clearLastNotification ?? _defaultClearLastNotification,
       _stopWebSocketClient =
           stopWebSocketClient ?? NodeUtils.resetWebSocketSession,
       _clearAutoReceivePool =
           clearAutoReceivePool ?? _defaultClearAutoReceivePool,
       _clearSharedWalletState =
           clearSharedWalletState ?? _defaultClearSharedWalletState,
       _stopHtlcSwapSync = stopHtlcSwapSync ?? _defaultStopHtlcSwapSync,
       _closeHtlcSwapStorage =
           closeHtlcSwapStorage ?? _defaultCloseHtlcSwapStorage,
       _closeHive = closeHive ?? Hive.close,
       _reopenSharedPrefs = reopenSharedPrefs ?? _defaultReopenSharedPrefs,
       _deleteCacheBox = deleteCacheBox ?? Hive.deleteBoxFromDisk,
       _deleteWeb3CacheOverride = deleteWeb3Cache,
       _deleteHtlcDatabaseOverride = deleteHtlcDatabase,
       _deleteLegacyHtlcBoxes =
           deleteLegacyHtlcBoxes ?? _defaultDeleteLegacyHtlcBoxes,
       _deleteKeyStoreBox = deleteKeyStoreBox ?? _defaultDeleteKeyStoreBox,
       _closeAndDeleteWalletFile =
           closeAndDeleteWalletFile ?? _defaultCloseAndDeleteWalletFile,
       _clearBiometricCredentialOverride = clearBiometricCredential,
       _discoverRemainingWallets =
           discoverRemainingWallets ??
           (closeAndDeleteWalletFile == null && deleteCacheBox == null
               ? _defaultDiscoverRemainingWallets
               : _noRemainingWallets),
       _peekWalletBaseAddress =
           peekWalletBaseAddress ?? _defaultPeekWalletBaseAddress,
       _deleteSingleWalletHtlcDatabase =
           deleteSingleWalletHtlcDatabase ??
           _defaultDeleteSingleWalletHtlcDatabase,
       _deleteSingleWalletWeb3StoreOverride = deleteSingleWalletWeb3Store,
       _deleteSingleWalletAddresses =
           deleteSingleWalletAddresses ?? _defaultDeleteSingleWalletAddresses,
       _clearSingleWalletFailedAttempts =
           clearSingleWalletFailedAttempts ??
           WalletUtils.clearFailedUnlockAttemptsForWallet,
       _selectRemainingWallet =
           selectRemainingWallet ?? _defaultSelectRemainingWallet,
       _getWalletPath = getWalletPath ?? _defaultGetWalletPath,
       _getSelectedNode = getSelectedNode ?? _defaultGetSelectedNode,
       _exitApp = exitApp ?? _defaultExitApp,
       super(const SplashInitial()) {
    on<SplashStarted>(_onSplashStarted, transformer: droppable());
  }

  final Future<void> Function() _teardownWalletSession;
  final void Function() _setWalletInitIncomplete;
  final Future<void> Function() _clearLastNotification;
  final FutureOr<void> Function() _stopWebSocketClient;
  final void Function() _clearAutoReceivePool;
  final Future<void> Function() _clearSharedWalletState;
  final Future<void> Function() _stopHtlcSwapSync;
  final Future<void> Function() _closeHtlcSwapStorage;
  final Future<void> Function() _closeHive;
  final Future<void> Function() _reopenSharedPrefs;
  final Future<void> Function(String boxName) _deleteCacheBox;
  final Future<void> Function()? _deleteWeb3CacheOverride;
  final Future<void> Function()? _deleteHtlcDatabaseOverride;
  final Future<void> Function(String? walletBaseAddress)?
  _deleteHtlcDatabaseForWallet;
  final Future<void> Function() _deleteLegacyHtlcBoxes;
  final Future<void> Function() _deleteKeyStoreBox;
  final Future<void> Function() _closeAndDeleteWalletFile;
  final Future<void> Function()? _clearBiometricCredentialOverride;
  final Future<void> Function(String? walletPath)?
  _clearBiometricCredentialForWallet;
  final Future<WalletFileEntry?> Function(String walletPath)?
  _readWalletFileEntry;
  final Future<void> Function()? _clearWalletBackupStatus;
  final Future<List<WalletFileMetadata>> Function(String deletingWalletPath)
  _discoverRemainingWallets;
  final Future<String?> Function(String walletPath) _peekWalletBaseAddress;
  final Future<void> Function(String baseAddress)
  _deleteSingleWalletHtlcDatabase;
  final Future<void> Function(String baseAddress)?
  _deleteSingleWalletWeb3StoreOverride;
  final Future<void> Function(String baseAddress) _deleteSingleWalletAddresses;
  final Future<void> Function(String walletPath)
  _clearSingleWalletFailedAttempts;
  final Future<void> Function(String walletPath) _selectRemainingWallet;
  final String? Function() _getWalletPath;
  final String? Function() _getSelectedNode;
  final void Function() _exitApp;
  final PlatformCapabilities? _capabilities;
  final bool Function(String walletPath)? _walletFileExists;
  _PendingDiscoveryWalletReset? _pendingDiscoveryWalletReset;
  _PendingSingleWalletReset? _pendingSingleWalletReset;
  _PendingFullWalletReset? _pendingFullWalletReset;

  bool _hasUsableWallet() {
    final String? walletPath = _getWalletPath();
    if (walletPath == null || walletPath.trim().isEmpty) {
      return false;
    }
    final PlatformCapabilities caps = _capabilities ?? platformCapabilities;
    if (caps.isMobile || _walletFileExists != null) {
      final bool Function(String) exists =
          _walletFileExists ?? (String path) => File(path).existsSync();
      return exists(walletPath);
    }
    return true;
  }

  Future<void> _onSplashStarted(
    SplashStarted event,
    Emitter<SplashState> emit,
  ) async {
    emit(const SplashInProgress());
    bool clearingWalletData = false;
    try {
      switch (event.flow) {
        case SplashFlow.normal:
          await event.initApp();
          emit(SplashNavigateTo(_resolveDestination()));
        case SplashFlow.development:
          await event.initApp();
          emit(
            SplashNavigateTo(
              !_hasUsableWallet()
                  ? SplashDestination.accessWallet
                  : SplashDestination.home,
            ),
          );
        case SplashFlow.deleteCache:
          final PlatformCapabilities caps =
              _capabilities ?? platformCapabilities;
          if (caps.isMobile) {
            await _teardownWalletSession();
            _setWalletInitIncomplete();
            await _clearLastNotification();
            await _stopWebSocketClient();
            _clearAutoReceivePool();
            await _clearSharedWalletState();
            clearingWalletData = true;
            await _deleteCacheOnly();
            await _reopenSharedPrefs();
            clearingWalletData = false;
            await event.initApp();
            emit(SplashNavigateTo(_resolveDestination()));
          } else {
            clearingWalletData = true;
            await _deleteCacheOnly();
            clearingWalletData = false;
            emit(const SplashCacheDeleted());
            _exitApp();
          }
        case SplashFlow.resetWallet:
          await _resetWallet(
            event.initApp,
            onClearingChanged: ({required bool isClearing}) {
              clearingWalletData = isClearing;
            },
          );
          emit(SplashNavigateTo(_resolveDestination()));
      }
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(SplashFailure(error, failedWhileClearing: clearingWalletData));
    }
  }

  SplashDestination _resolveDestination() {
    if (!_hasUsableWallet()) {
      return SplashDestination.accessWallet;
    }
    return _getSelectedNode() != null
        ? SplashDestination.home
        : SplashDestination.nodeManagement;
  }

  Future<void> _resetWallet(
    Future<void> Function() initApp, {
    required void Function({required bool isClearing}) onClearingChanged,
  }) async {
    // In case the notification was not dismissed, write a null sentinel so it
    // is ignored after the user creates or imports a new wallet.
    _setWalletInitIncomplete();
    await _clearLastNotification();
    await _stopWebSocketClient();
    _clearAutoReceivePool();
    await _clearSharedWalletState();
    onClearingChanged(isClearing: true);

    final _PendingDiscoveryWalletReset? inFlightDiscoveryReset =
        _pendingDiscoveryWalletReset;
    final _PendingSingleWalletReset? inFlightSingleReset =
        _pendingSingleWalletReset;
    final _PendingFullWalletReset? inFlightFullReset = _pendingFullWalletReset;
    if (inFlightDiscoveryReset != null) {
      await _resumeDiscoveryWalletReset(inFlightDiscoveryReset);
    } else if (inFlightSingleReset != null) {
      await _deleteSingleWalletOnly(inFlightSingleReset);
      _pendingSingleWalletReset = null;
    } else if (inFlightFullReset != null) {
      await _runFullWalletReset(inFlightFullReset);
      _pendingFullWalletReset = null;
    } else {
      final String? deletingPath = _getWalletPath();
      if (deletingPath == null) {
        final String? targetBaseAddress = await _resolveResetTargetBaseAddress(
          deletingPath,
        );
        final bool purgeLegacyLoginKeychain =
            InitUtils.isRecordedLegacyWalletConnectOwner(
              walletPath: deletingPath,
              baseAddress: targetBaseAddress,
            );
        final _SurvivingWalletResetSnapshot survivingSnapshot =
            await _safeSnapshotSurvivingWalletData(
              deletingWalletPath: deletingPath,
              deletedBaseAddress: targetBaseAddress,
            );
        final _PendingFullWalletReset pending = _PendingFullWalletReset(
          deletingPath: deletingPath,
          targetBaseAddress: targetBaseAddress,
          survivingSnapshot: survivingSnapshot,
          verifiedNoRemainingWallets: false,
          purgeLegacyLoginKeychain: purgeLegacyLoginKeychain,
        );
        _pendingFullWalletReset = pending;
        await _runFullWalletReset(pending);
        _pendingFullWalletReset = null;
      } else {
        List<WalletFileMetadata>? remainingWallets;
        Object? discoveryError;
        StackTrace? discoveryStackTrace;
        try {
          remainingWallets = await _discoverRemainingWallets(deletingPath);
        } on Object catch (error, stackTrace) {
          discoveryError = error;
          discoveryStackTrace = stackTrace;
        }
        if (discoveryError != null) {
          // Preserve the fail-closed auto-erase guarantee even when survivor
          // discovery fails: capture metadata while the keystore still exists,
          // erase the selected keystore immediately, and retain the pending
          // discovery stage without authorizing global cache/store purges.
          final String? targetBaseAddress =
              await _captureTargetBaseAddressBeforeDelete(deletingPath);
          final bool purgeLegacyLoginKeychain =
              InitUtils.isRecordedLegacyWalletConnectOwner(
                walletPath: deletingPath,
                baseAddress: targetBaseAddress,
              );
          final _PendingDiscoveryWalletReset pendingDiscovery =
              _PendingDiscoveryWalletReset(
                deletingPath: deletingPath,
                targetBaseAddress: targetBaseAddress,
                purgeLegacyLoginKeychain: purgeLegacyLoginKeychain,
              );
          _pendingDiscoveryWalletReset = pendingDiscovery;
          await _closeAndDeleteWalletFile();
          pendingDiscovery.fileDeleted = true;
          Error.throwWithStackTrace(discoveryError, discoveryStackTrace!);
        }

        if (remainingWallets!.isNotEmpty) {
          final _PendingSingleWalletReset pending = _PendingSingleWalletReset(
            deletingPath: deletingPath,
            remainingWallets: remainingWallets,
          );
          _pendingSingleWalletReset = pending;
          await _deleteSingleWalletOnly(pending);
          _pendingSingleWalletReset = null;
        } else {
          final String? targetBaseAddress =
              await _resolveResetTargetBaseAddress(deletingPath);
          final bool purgeLegacyLoginKeychain =
              InitUtils.isRecordedLegacyWalletConnectOwner(
                walletPath: deletingPath,
                baseAddress: targetBaseAddress,
              );
          // Snapshot surviving wallets' per-wallet metadata and address labels
          // BEFORE deleting the keystore file and wiping kSharedPrefsBox.
          final _SurvivingWalletResetSnapshot survivingSnapshot =
              await _safeSnapshotSurvivingWalletData(
                deletingWalletPath: deletingPath,
                deletedBaseAddress: targetBaseAddress,
              );
          final _PendingFullWalletReset pending = _PendingFullWalletReset(
            deletingPath: deletingPath,
            targetBaseAddress: targetBaseAddress,
            survivingSnapshot: survivingSnapshot,
            verifiedNoRemainingWallets: true,
            purgeLegacyLoginKeychain: purgeLegacyLoginKeychain,
          );
          _pendingFullWalletReset = pending;
          await _runFullWalletReset(pending);
          _pendingFullWalletReset = null;
        }
      }
    }

    onClearingChanged(isClearing: false);
    await initApp();
  }

  Future<String?> _captureTargetBaseAddressBeforeDelete(
    String deletingPath,
  ) async {
    String? baseAddress = await _resolveResetTargetBaseAddress(deletingPath);
    if (baseAddress == null || baseAddress.trim().isEmpty) {
      try {
        baseAddress = await _peekWalletBaseAddress(deletingPath);
      } on Object catch (error, stackTrace) {
        Logger('SplashScreen').log(
          Level.WARNING,
          'Failed to peek wallet base address before discovery-error erasure',
          error,
          stackTrace,
        );
      }
    }
    return baseAddress;
  }

  Future<void> _resumeDiscoveryWalletReset(
    _PendingDiscoveryWalletReset pending,
  ) async {
    if (!pending.fileDeleted) {
      await _closeAndDeleteWalletFile();
      pending.fileDeleted = true;
    }
    final List<WalletFileMetadata> remainingWallets =
        await _discoverRemainingWallets(pending.deletingPath);
    _pendingDiscoveryWalletReset = null;

    if (remainingWallets.isNotEmpty) {
      final _PendingSingleWalletReset single =
          _PendingSingleWalletReset(
              deletingPath: pending.deletingPath,
              remainingWallets: remainingWallets,
            )
            ..peekedBaseAddress = pending.targetBaseAddress
            ..purgeLegacyLoginKeychain = pending.purgeLegacyLoginKeychain
            ..baseAddressPeeked = true
            ..fileDeleted = pending.fileDeleted;
      _pendingSingleWalletReset = single;
      await _deleteSingleWalletOnly(single);
      _pendingSingleWalletReset = null;
    } else {
      final _SurvivingWalletResetSnapshot survivingSnapshot =
          await _safeSnapshotSurvivingWalletData(
            deletingWalletPath: pending.deletingPath,
            deletedBaseAddress: pending.targetBaseAddress,
          );
      final _PendingFullWalletReset full = _PendingFullWalletReset(
        deletingPath: pending.deletingPath,
        targetBaseAddress: pending.targetBaseAddress,
        survivingSnapshot: survivingSnapshot,
        verifiedNoRemainingWallets: true,
        purgeLegacyLoginKeychain: pending.purgeLegacyLoginKeychain,
      )..fileDeleted = pending.fileDeleted;
      _pendingFullWalletReset = full;
      await _runFullWalletReset(full);
      _pendingFullWalletReset = null;
    }
  }

  Future<void> _runFullWalletReset(_PendingFullWalletReset pending) async {
    // Fail closed: destroy the wallet keystore FIRST so any failure in
    // Web3 disconnect, biometric cleanup, or cache deletion can never
    // leave the keystore intact on disk after auto-erase or wallet reset.
    if (!pending.fileDeleted) {
      await _closeAndDeleteWalletFile();
      pending.fileDeleted = true;
    }
    if (!pending.keyStoreBoxDeleted) {
      await _deleteKeyStoreBox();
      pending.keyStoreBoxDeleted = true;
    }
    if (!pending.backupStatusCleared) {
      await _safeClearWalletBackupStatus(walletPath: pending.deletingPath);
      pending.backupStatusCleared = true;
    }
    if (!pending.cacheDeleted) {
      final Map<String, dynamic> pendingBiometricHints =
          !pending.biometricCleared
              ? await _safeSnapshotPendingBiometricHints(pending.deletingPath)
              : const <String, dynamic>{};
      pending.carriedBiometricHintKeys.addAll(pendingBiometricHints.keys);
      try {
        await _deleteCache();
      } finally {
        await _restoreSurvivingWalletData(
          pending.survivingSnapshot,
          extraSharedPrefs: pendingBiometricHints,
        );
      }
      pending.cacheDeleted = true;
    }
    if (!pending.htlcDataDeleted) {
      final bool allowPurgeOrphaned =
          await _shouldAllowPurgeOrphanedHtlcDatabases(pending);
      await _deleteHtlcSwapsData(
        walletBaseAddress: pending.targetBaseAddress,
        allowPurgeOrphanedPerWalletDatabases: allowPurgeOrphaned,
      );
      pending.htlcDataDeleted = true;
    }
    if (!pending.web3CacheDeleted) {
      final bool allowPurgeOrphaned =
          await _shouldAllowPurgeOrphanedHtlcDatabases(pending);
      final LegacyWalletConnectCleanupStatus status = await _deleteWeb3Data(
        walletBaseAddress: pending.targetBaseAddress,
        allowPurgeOrphanedPerWalletStores: allowPurgeOrphaned,
        purgeLegacyLoginKeychain: pending.purgeLegacyLoginKeychain,
        skipLocalStoreDeletion: pending.localWeb3StoreDeleted,
      );
      pending.localWeb3StoreDeleted = true;
      if (status == LegacyWalletConnectCleanupStatus.inMemoryRetryOnly) {
        throw StateError(
          'Legacy WalletConnect cleanup retry target could not be persisted '
          'durably; retry wallet reset to finish cleanup',
        );
      }
      pending.web3CacheDeleted = true;
    }
    if (!pending.biometricCleared) {
      // Run biometric cleanup LAST so a cold-Android OS BiometricPrompt never
      // blocks deleting contacts, labels, cache, swap DB, or Web3 data if the
      // app is closed mid-prompt. The enrollment hint was carried across
      // _deleteCache() so cold Android cleanup still observes it here and on
      // any retry.
      await _clearBiometricCredentialForWalletPath(pending.deletingPath);
      pending.biometricCleared = true;
      await _safeClearCarriedBiometricHints(pending.carriedBiometricHintKeys);
    }
  }

  Future<bool> _shouldAllowPurgeOrphanedHtlcDatabases(
    _PendingFullWalletReset pending,
  ) async {
    if (pending.targetBaseAddress != null &&
        pending.targetBaseAddress!.trim().isNotEmpty) {
      return false;
    }
    if (!pending.survivingSnapshot.isEmpty) {
      return false;
    }
    if (pending.verifiedNoRemainingWallets) {
      return true;
    }
    try {
      final List<WalletFileMetadata> remaining =
          await _discoverRemainingWallets(pending.deletingPath ?? '');
      return remaining.isEmpty;
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to verify whether any wallets remain before purging orphaned '
        'HTLC swap databases',
        error,
        stackTrace,
      );
      return false;
    }
  }

  Future<void> _deleteSingleWalletOnly(
    _PendingSingleWalletReset pending,
  ) async {
    if (!pending.baseAddressPeeked) {
      try {
        pending.peekedBaseAddress = await _peekWalletBaseAddress(
          pending.deletingPath,
        );
      } on Object catch (error, stackTrace) {
        Logger('SplashScreen').log(
          Level.WARNING,
          'Failed to peek wallet base address before single-wallet reset',
          error,
          stackTrace,
        );
      }
      pending.purgeLegacyLoginKeychain =
          InitUtils.isRecordedLegacyWalletConnectOwner(
            walletPath: pending.deletingPath,
            baseAddress: pending.peekedBaseAddress,
          );
      pending.baseAddressPeeked = true;
    }
    // Fail closed: delete the target keystore file FIRST before secondary
    // teardown steps so an error during HTLC or biometric cleanup never leaves
    // the erased wallet intact on disk.
    if (!pending.fileDeleted) {
      await _closeAndDeleteWalletFile();
      pending.fileDeleted = true;
    }
    await _stopHtlcSwapSync();
    await _closeHtlcSwapStorage();
    if (!pending.backupStatusCleared) {
      await _safeClearWalletBackupStatus(walletPath: pending.deletingPath);
      pending.backupStatusCleared = true;
    }
    final String? baseAddress = pending.peekedBaseAddress;
    if (baseAddress != null && baseAddress.isNotEmpty) {
      final String normalizedBase = baseAddress.trim().toLowerCase();
      final bool shouldDeferBaseCleanup = pending.remainingWallets.any(
        (WalletFileMetadata meta) =>
            meta.baseAddress == null ||
            meta.baseAddress!.trim().isEmpty ||
            meta.baseAddress!.trim().toLowerCase() == normalizedBase,
      );
      if (shouldDeferBaseCleanup) {
        if (pending.purgeLegacyLoginKeychain && !pending.legacyOwnerRetained) {
          await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(
            baseAddress,
          );
          pending.legacyOwnerRetained = true;
        }
      } else {
        if (!pending.htlcDatabaseDeleted) {
          await _deleteSingleWalletHtlcDatabase(baseAddress);
          pending.htlcDatabaseDeleted = true;
        }
        if (!pending.web3StoreDeleted) {
          final Future<void> Function(String baseAddress)? override =
              _deleteSingleWalletWeb3StoreOverride;
          if (override != null) {
            await override(baseAddress);
            pending.localWeb3StoreDeleted = true;
            if (pending.purgeLegacyLoginKeychain) {
              await InitUtils.clearRecordedLegacyWalletConnectOwner();
            }
            pending.web3StoreDeleted = true;
          } else {
            final LegacyWalletConnectCleanupStatus status =
                await _defaultDeleteSingleWalletWeb3Store(
                  baseAddress,
                  purgeLegacyLoginKeychain: pending.purgeLegacyLoginKeychain,
                  skipLocalStoreDeletion: pending.localWeb3StoreDeleted,
                );
            pending.localWeb3StoreDeleted = true;
            if (status == LegacyWalletConnectCleanupStatus.inMemoryRetryOnly) {
              if (pending.purgeLegacyLoginKeychain &&
                  !pending.legacyOwnerRetained) {
                await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(
                  baseAddress,
                );
                pending.legacyOwnerRetained = true;
              }
              throw StateError(
                'Legacy WalletConnect cleanup retry target could not be '
                'persisted durably; retry wallet reset to finish cleanup',
              );
            }
            if (pending.purgeLegacyLoginKeychain) {
              await InitUtils.clearRecordedLegacyWalletConnectOwner();
            }
            pending.web3StoreDeleted = true;
          }
        }
        if (!pending.addressesDeleted) {
          await _deleteSingleWalletAddresses(baseAddress);
          pending.addressesDeleted = true;
        }
      }
    }
    if (!pending.failedAttemptsCleared) {
      await _clearSingleWalletFailedAttempts(pending.deletingPath);
      pending.failedAttemptsCleared = true;
    }
    if (!pending.remainingWalletSelected) {
      await _selectRemainingWallet(pending.remainingWallets.first.walletPath);
      pending.remainingWalletSelected = true;
    }
    if (!pending.biometricCleared) {
      // Run biometric cleanup LAST (using the captured deletingPath) so a
      // cancelled Android BiometricPrompt never blocks local cleanup or
      // selecting the surviving wallet on disk.
      await _clearBiometricCredentialForWalletPath(pending.deletingPath);
      pending.biometricCleared = true;
    }
  }

  Future<String?> _resolveResetTargetBaseAddress(String? walletPath) async {
    if (walletPath == null || walletPath.trim().isEmpty) {
      return null;
    }
    try {
      final Future<WalletFileEntry?> Function(String walletPath)? reader =
          _readWalletFileEntry;
      final WalletFileEntry? entry = reader != null
          ? await reader(walletPath)
          : await WalletUtils.readWalletFileEntry(
              walletPath,
              capabilities: _capabilities,
            );
      final String? entryBaseAddress = entry?.baseAddress?.trim();
      if (entryBaseAddress != null && entryBaseAddress.isNotEmpty) {
        return entryBaseAddress;
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to read wallet metadata before reset',
        error,
        stackTrace,
      );
    }
    // Fallback for unlocked legacy wallet files lacking plaintext baseAddress
    // metadata: only trust kDefaultAddressList when the currently unlocked
    // wallet handle matches the reset target.
    final WalletFile? activeFile = kWalletFile;
    if (kWalletInitCompleted &&
        activeFile != null &&
        WalletUtils.isSameWalletPath(
          activeFile.walletPath,
          walletPath,
          capabilities: _capabilities,
        )) {
      final String? activeBase = kDefaultAddressList
          .whereType<String>()
          .where((String a) => a.isNotEmpty)
          .firstOrNull;
      if (activeBase != null && activeBase.isNotEmpty) {
        return activeBase;
      }
    }
    return null;
  }

  static bool _isPerWalletSharedPrefsKey(String key) {
    return key.startsWith(kWalletBackupStatusStorageKeyPrefix) ||
        key.startsWith(kUnlockFailedAttemptsStorageKeyPrefix) ||
        key.startsWith(kUnlockUnfinishedAttemptStorageKeyPrefix) ||
        key.startsWith(ZenonAddressUtils.walletAddressesKeyPrefix) ||
        key.startsWith(ZenonAddressUtils.walletDefaultAddressKeyPrefix) ||
        key.startsWith(ZenonAddressUtils.walletAddressLabelsKeyPrefix) ||
        DefaultMobileAuthService.isPerWalletBiometricEnrollmentHintKey(key);
  }

  static Iterable<String> _decodeStoredAddressList(dynamic raw) {
    if (raw is List<dynamic>) {
      return raw.whereType<String>().where((String a) => a.isNotEmpty);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is List<dynamic>) {
          return decoded.whereType<String>().where((String a) => a.isNotEmpty);
        }
      } on Object {
        // Ignore malformed legacy entries.
      }
    }
    return const <String>[];
  }

  static Iterable<String> _decodeStoredAddressLabelKeys(dynamic raw) {
    if (raw is Map<dynamic, dynamic>) {
      return raw.keys.whereType<String>().where((String a) => a.isNotEmpty);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map<dynamic, dynamic>) {
          return decoded.keys.whereType<String>().where(
            (String a) => a.isNotEmpty,
          );
        }
      } on Object {
        // Ignore malformed legacy entries.
      }
    }
    return const <String>[];
  }

  Future<_SurvivingWalletResetSnapshot> _safeSnapshotSurvivingWalletData({
    required String? deletingWalletPath,
    required String? deletedBaseAddress,
  }) async {
    final Map<String, dynamic> survivingPrefs = <String, dynamic>{};
    final Set<String> survivingAddresses = <String>{};
    final Set<String> deletedAddresses = <String>{};
    final String? normalizedDeletedBase = deletedBaseAddress?.trim();
    if (normalizedDeletedBase != null && normalizedDeletedBase.isNotEmpty) {
      deletedAddresses.add(normalizedDeletedBase);
    }

    final String? deletingBackupKey = walletBackupStatusStorageKey(
      deletingWalletPath,
    );
    bool hasOtherSurvivingWalletKeys = false;

    try {
      Box<dynamic>? prefsBox;
      if (Hive.isBoxOpen(kSharedPrefsBox)) {
        prefsBox = Hive.box<dynamic>(kSharedPrefsBox);
      } else if (await Hive.boxExists(kSharedPrefsBox)) {
        prefsBox = await Hive.openBox<dynamic>(kSharedPrefsBox);
      }
      if (prefsBox != null) {
        final Set<String> excludedKeys = <String>{
          // Exclude the deleted target wallet's backup status, failed
          // attempts counter, and biometric enrollment hint: _deleteCache()
          // only runs AFTER the target keystore file has already been deleted.
          ?deletingBackupKey,
          ?unlockFailedAttemptsStorageKey(deletingWalletPath),
          ?unlockUnfinishedAttemptStorageKey(deletingWalletPath),
          DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
            deletingWalletPath,
          ),
          if (normalizedDeletedBase != null &&
              normalizedDeletedBase.isNotEmpty) ...<String>[
            ZenonAddressUtils.walletAddressesStorageKey(normalizedDeletedBase),
            ZenonAddressUtils.walletDefaultAddressStorageKey(
              normalizedDeletedBase,
            ),
            ZenonAddressUtils.walletAddressLabelsStorageKey(
              normalizedDeletedBase,
            ),
          ],
        };

        if (normalizedDeletedBase != null && normalizedDeletedBase.isNotEmpty) {
          deletedAddresses
            ..addAll(
              _decodeStoredAddressList(
                prefsBox.get(
                  ZenonAddressUtils.walletAddressesStorageKey(
                    normalizedDeletedBase,
                  ),
                ),
              ),
            )
            ..addAll(
              _decodeStoredAddressLabelKeys(
                prefsBox.get(
                  ZenonAddressUtils.walletAddressLabelsStorageKey(
                    normalizedDeletedBase,
                  ),
                ),
              ),
            );
        }

        for (final dynamic rawKey in prefsBox.keys) {
          if (rawKey is! String ||
              !_isPerWalletSharedPrefsKey(rawKey) ||
              excludedKeys.contains(rawKey)) {
            continue;
          }
          final dynamic value = prefsBox.get(rawKey);
          if (value != null) {
            if (DefaultMobileAuthService.isPerWalletBiometricEnrollmentHintKey(
                  rawKey,
                ) &&
                value != true) {
              continue;
            }
            survivingPrefs[rawKey] = value;
            if (rawKey != deletingBackupKey) {
              hasOtherSurvivingWalletKeys = true;
            }
            if (rawKey.startsWith(ZenonAddressUtils.walletAddressesKeyPrefix)) {
              survivingAddresses.addAll(_decodeStoredAddressList(value));
            } else if (rawKey.startsWith(
              ZenonAddressUtils.walletAddressLabelsKeyPrefix,
            )) {
              survivingAddresses.addAll(_decodeStoredAddressLabelKeys(value));
            } else if (rawKey.startsWith(
                  ZenonAddressUtils.walletDefaultAddressKeyPrefix,
                ) &&
                value is String &&
                value.isNotEmpty) {
              survivingAddresses.add(value);
            }
          }
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to snapshot surviving wallet preferences before reset',
        error,
        stackTrace,
      );
    }

    final Map<String, String> survivingLabels = <String, String>{};
    if (hasOtherSurvivingWalletKeys || survivingAddresses.isNotEmpty) {
      deletedAddresses.removeAll(survivingAddresses);
      try {
        Box<dynamic>? labelsBox;
        if (Hive.isBoxOpen(kAddressLabelsBox)) {
          labelsBox = Hive.box<dynamic>(kAddressLabelsBox);
        } else if (await Hive.boxExists(kAddressLabelsBox)) {
          labelsBox = await Hive.openBox<dynamic>(kAddressLabelsBox);
        }
        if (labelsBox != null) {
          for (final dynamic rawKey in labelsBox.keys) {
            if (rawKey is! String || rawKey.isEmpty) {
              continue;
            }
            final dynamic rawValue = labelsBox.get(rawKey);
            if (rawValue is! String || rawValue.isEmpty) {
              continue;
            }
            if (survivingAddresses.contains(rawKey) ||
                (hasOtherSurvivingWalletKeys &&
                    !deletedAddresses.contains(rawKey))) {
              survivingLabels[rawKey] = rawValue;
            }
          }
        }
      } on Object catch (error, stackTrace) {
        Logger('SplashScreen').log(
          Level.WARNING,
          'Failed to snapshot surviving wallet address labels before reset',
          error,
          stackTrace,
        );
      }
    }

    return _SurvivingWalletResetSnapshot(
      sharedPrefs: survivingPrefs,
      addressLabels: survivingLabels,
    );
  }

  Future<Map<String, dynamic>> _safeSnapshotPendingBiometricHints(
    String? deletingWalletPath,
  ) async {
    final Map<String, dynamic> hints = <String, dynamic>{};
    final Set<String> candidateKeys = <String>{
      DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
        deletingWalletPath,
      ),
      DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(''),
    };
    final SharedPrefsService? prefs = sharedPrefsService;
    if (prefs != null) {
      for (final String key in candidateKeys) {
        try {
          if (prefs.get(key) == true) {
            hints[key] = true;
          }
        } on Object {
          // Fall back to Hive inspection below if prefs box is not ready.
        }
      }
    }
    if (hints.length == candidateKeys.length) {
      return hints;
    }
    try {
      Box<dynamic>? prefsBox;
      if (Hive.isBoxOpen(kSharedPrefsBox)) {
        prefsBox = Hive.box<dynamic>(kSharedPrefsBox);
      } else if (await Hive.boxExists(kSharedPrefsBox)) {
        prefsBox = await Hive.openBox<dynamic>(kSharedPrefsBox);
      }
      if (prefsBox != null) {
        for (final String key in candidateKeys) {
          if (prefsBox.get(key) == true) {
            hints[key] = true;
          }
        }
      }
    } on Object {
      // Ignore if Hive is not initialized (e.g., unit tests with mocks).
    }
    return hints;
  }

  Future<void> _safeClearCarriedBiometricHints(Set<String> hintKeys) async {
    if (hintKeys.isEmpty) {
      return;
    }
    try {
      final SharedPrefsService? prefs = sharedPrefsService;
      if (prefs != null) {
        try {
          await prefs.checkIfBoxIsOpen();
        } on Object {
          // Allow in-memory test fakes that do not initialize Hive.
        }
        for (final String key in hintKeys) {
          await prefs.put(key, null);
        }
      }
      if (Hive.isBoxOpen(kSharedPrefsBox)) {
        final Box<dynamic> prefsBox = Hive.box<dynamic>(kSharedPrefsBox);
        for (final String key in hintKeys) {
          await prefsBox.delete(key);
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to clear carried biometric enrollment hints after reset',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _restoreSurvivingWalletData(
    _SurvivingWalletResetSnapshot snapshot, {
    Map<String, dynamic> extraSharedPrefs = const <String, dynamic>{},
  }) async {
    if (snapshot.isEmpty && extraSharedPrefs.isEmpty) {
      return;
    }
    final Map<String, dynamic> prefsToRestore = <String, dynamic>{
      ...snapshot.sharedPrefs,
      ...extraSharedPrefs,
    };
    try {
      if (prefsToRestore.isNotEmpty) {
        final SharedPrefsService? prefs = sharedPrefsService;
        if (prefs != null) {
          await prefs.checkIfBoxIsOpen();
          for (final MapEntry<String, dynamic> entry
              in prefsToRestore.entries) {
            await prefs.put(entry.key, entry.value);
          }
        } else {
          final Box<dynamic> prefsBox = Hive.isBoxOpen(kSharedPrefsBox)
              ? Hive.box<dynamic>(kSharedPrefsBox)
              : await Hive.openBox<dynamic>(kSharedPrefsBox);
          for (final MapEntry<String, dynamic> entry
              in prefsToRestore.entries) {
            await prefsBox.put(entry.key, entry.value);
          }
        }
      }
      if (snapshot.addressLabels.isNotEmpty) {
        final Box<dynamic> labelsBox = Hive.isBoxOpen(kAddressLabelsBox)
            ? Hive.box<dynamic>(kAddressLabelsBox)
            : await Hive.openBox<dynamic>(kAddressLabelsBox);
        for (final MapEntry<String, String> entry
            in snapshot.addressLabels.entries) {
          await labelsBox.put(entry.key, entry.value);
        }
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to restore surviving wallet preferences after reset',
        error,
        stackTrace,
      );
      rethrow;
    }
  }

  Future<void> _safeClearWalletBackupStatus({String? walletPath}) async {
    try {
      final Future<void> Function()? override = _clearWalletBackupStatus;
      if (override != null) {
        await override();
      } else {
        final SharedPrefsService? prefs = sharedPrefsService;
        if (prefs != null) {
          try {
            await prefs.checkIfBoxIsOpen();
          } on Object {
            // Allow in-memory test fakes that do not initialize Hive.
          }
        }
        await WalletBackupStore(
          walletPathProvider: () => walletPath ?? _getWalletPath(),
        ).clear();
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to clear wallet backup status during reset',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _clearBiometricCredentialForWalletPath(
    String? walletPath,
  ) async {
    final Future<void> Function(String? walletPath)? forWallet =
        _clearBiometricCredentialForWallet;
    if (forWallet != null) {
      await forWallet(walletPath);
    } else if (_clearBiometricCredentialOverride != null) {
      await _clearBiometricCredentialOverride();
    } else {
      await _defaultClearBiometricCredential(walletPath: walletPath);
    }
  }

  Future<LegacyWalletConnectCleanupStatus> _deleteWeb3Data({
    required bool allowPurgeOrphanedPerWalletStores,
    String? walletBaseAddress,
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
  }) async {
    if (_deleteWeb3CacheOverride != null) {
      await _deleteWeb3CacheOverride();
      return LegacyWalletConnectCleanupStatus.completed;
    }
    return await _defaultDeleteWeb3Cache(
      walletBaseAddress: walletBaseAddress,
      purgeOrphanedPerWalletStores: allowPurgeOrphanedPerWalletStores,
      purgeLegacyLoginKeychain: purgeLegacyLoginKeychain,
      skipLocalStoreDeletion: skipLocalStoreDeletion,
    );
  }

  Future<void> _deleteHtlcSwapsData({
    required bool allowPurgeOrphanedPerWalletDatabases,
    String? walletBaseAddress,
  }) async {
    final Future<void> Function(String? walletBaseAddress)? forWallet =
        _deleteHtlcDatabaseForWallet;
    if (forWallet != null) {
      await forWallet(walletBaseAddress);
    } else if (_deleteHtlcDatabaseOverride != null) {
      await _deleteHtlcDatabaseOverride();
    } else {
      await _defaultDeleteHtlcDatabase(
        walletBaseAddress: walletBaseAddress,
        purgeOrphanedPerWalletDatabases: allowPurgeOrphanedPerWalletDatabases,
      );
    }
    await _deleteLegacyHtlcBoxes();
  }

  Future<void> _deleteCacheOnly() async {
    await _stopHtlcSwapSync();
    await _closeHtlcSwapStorage();
    await _closeHive();
    for (final String boxName in kCacheOnlyBoxesToBeDeleted) {
      await _deleteCacheBox(boxName);
    }
  }

  Future<void> _deleteCache() async {
    await _stopHtlcSwapSync();
    await _closeHtlcSwapStorage();
    await _closeHive();
    for (final String boxName in kCacheBoxesToBeDeleted) {
      await _deleteCacheBox(boxName);
    }
  }

  static Future<void> _defaultTeardownWalletSession() =>
      InitUtils.teardownWalletSession();

  static void _defaultSetWalletInitIncomplete() {
    InitUtils.invalidateWalletSessionGeneration();
    kWalletInitCompleted = false;
  }

  static Future<void> _defaultClearLastNotification() async {
    if (sl.isRegistered<NotificationsBloc>()) {
      await sl.get<NotificationsBloc>().addNotification(null);
    }
  }

  static void _defaultClearAutoReceivePool() {
    if (!sl.isRegistered<AutoReceiveTxWorker>()) {
      return;
    }
    sl<AutoReceiveTxWorker>().clearPool();
  }

  static Future<void> _defaultClearSharedWalletState() async {
    final List<Future<void>> resets = <Future<void>>[];
    if (sl.isRegistered<LatestTransactionsBloc>()) {
      resets.add(sl<LatestTransactionsBloc>().resetForWalletReset());
    }
    if (sl.isRegistered<PendingTransactionsBloc>()) {
      resets.add(sl<PendingTransactionsBloc>().resetForWalletReset());
    }
    if (sl.isRegistered<MultipleBalanceBloc>()) {
      resets.add(sl<MultipleBalanceBloc>().resetForWalletReset());
    }
    if (sl.isRegistered<PlasmaStatsBloc>()) {
      resets.add(sl<PlasmaStatsBloc>().resetForWalletReset());
    }
    await Future.wait(resets);
  }

  static Future<void> _defaultStopHtlcSwapSync() async {
    if (sl.isRegistered<HtlcSwapSyncService>()) {
      await sl<HtlcSwapSyncService>().stop();
    }
  }

  static Future<void> _defaultCloseHtlcSwapStorage() async {
    if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
      await sl<HtlcSwapLocalStorageApi>().close(clearActiveFile: true);
    }
  }

  static Future<LegacyWalletConnectCleanupStatus> _defaultDeleteWeb3Cache({
    String? walletBaseAddress,
    bool purgeOrphanedPerWalletStores = false,
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
  }) async {
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return LegacyWalletConnectCleanupStatus.completed;
    }
    try {
      final IWeb3WalletService service = sl<IWeb3WalletService>();
      final String? trimmedBase = walletBaseAddress?.trim();
      if (!purgeOrphanedPerWalletStores &&
          trimmedBase != null &&
          trimmedBase.isNotEmpty) {
        if (purgeLegacyLoginKeychain && skipLocalStoreDeletion) {
          return await service.deleteWalletStore(
            trimmedBase,
            purgeLegacyLoginKeychain: true,
            skipLocalStoreDeletion: true,
          );
        }
        if (purgeLegacyLoginKeychain) {
          return await service.deleteWalletStore(
            trimmedBase,
            purgeLegacyLoginKeychain: true,
          );
        }
        if (skipLocalStoreDeletion) {
          return await service.deleteWalletStore(
            trimmedBase,
            skipLocalStoreDeletion: true,
          );
        }
        return await service.deleteWalletStore(trimmedBase);
      }
      if (purgeOrphanedPerWalletStores) {
        return await service.purgeAllWalletStores();
      }
      // Target wallet address could not be resolved and global purge is NOT
      // authorized (another wallet may still survive on disk): preserve
      // per-wallet encrypted stores and only lock any currently open session.
      await service.lockWalletSession();
      return LegacyWalletConnectCleanupStatus.completed;
    } on Object catch (e, stackTrace) {
      Logger(
        'SplashScreen',
      ).log(Level.WARNING, '_deleteWeb3Cache', e, stackTrace);
      rethrow;
    }
  }

  static Future<void> _defaultDeleteHtlcDatabase({
    String? walletBaseAddress,
    bool purgeOrphanedPerWalletDatabases = false,
  }) async {
    if (!sl.isRegistered<HtlcSwapLocalStorageApi>()) {
      return;
    }
    await sl<HtlcSwapLocalStorageApi>().deleteDatabase(
      walletBaseAddress: walletBaseAddress,
      purgeOrphanedPerWalletDatabases: purgeOrphanedPerWalletDatabases,
    );
  }

  static Future<void> _defaultDeleteLegacyHtlcBoxes() async {
    if (!sl.isRegistered<LegacyHtlcSwapsMigrator>()) {
      return;
    }
    await sl<LegacyHtlcSwapsMigrator>().deleteLegacyBoxesOnReset();
  }

  static Future<void> _defaultDeleteKeyStoreBox() async {
    await Hive.deleteBoxFromDisk(kKeyStoreBox);
  }

  static Future<void> _defaultCloseAndDeleteWalletFile() async {
    final WalletFile? walletFile = kWalletFile;
    final String? pathToDelete = kWalletPath;
    kWalletFile = null;
    if (walletFile != null) {
      await walletFile.close();
    }
    if (pathToDelete != null) {
      await FileUtils.deleteFile(pathToDelete);
      if (kWalletPath == pathToDelete) {
        kWalletPath = null;
      }
    }
  }

  static Future<void> _defaultClearBiometricCredential({
    String? walletPath,
  }) async {
    if (sl.isRegistered<MobileAuthService>()) {
      await sl<MobileAuthService>().clearStoredCredential(
        walletPath: walletPath,
      );
    }
  }

  static Future<List<WalletFileMetadata>> _noRemainingWallets(
    String deletingWalletPath,
  ) async => const <WalletFileMetadata>[];

  static Future<List<WalletFileMetadata>> _defaultDiscoverRemainingWallets(
    String deletingWalletPath,
  ) async {
    final String normalizedDeleting = deletingWalletPath.trim().isEmpty
        ? ''
        : p.normalize(deletingWalletPath);
    final List<WalletFileMetadata> discovered = <WalletFileMetadata>[
      ...await WalletUtils.discoverWallets(
        includeActiveWalletPath: false,
        throwOnDirectoryListError: true,
      ),
    ];
    if (normalizedDeleting.isNotEmpty) {
      final String parentPath = p.normalize(p.dirname(normalizedDeleting));
      final String defaultPath = p.normalize(znnDefaultWalletDirectory.path);
      if (parentPath != defaultPath) {
        discovered.addAll(
          await WalletUtils.discoverWallets(
            walletDirectory: Directory(parentPath),
            includeActiveWalletPath: false,
            throwOnDirectoryListError: true,
          ),
        );
      }
    }
    final Set<String> seen = <String>{};
    return discovered.where((WalletFileMetadata meta) {
      final String normalized = p.normalize(meta.walletPath);
      if (normalizedDeleting.isNotEmpty && normalized == normalizedDeleting) {
        return false;
      }
      return seen.add(normalized);
    }).toList();
  }

  static Future<String?> _defaultPeekWalletBaseAddress(
    String walletPath,
  ) async {
    final WalletFileMetadata? meta = await WalletFile.peekMetadata(walletPath);
    return meta?.baseAddress;
  }

  static Future<void> _defaultDeleteSingleWalletHtlcDatabase(
    String baseAddress,
  ) async {
    if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
      await sl<HtlcSwapLocalStorageApi>().deleteDatabaseForWallet(baseAddress);
    }
  }

  static Future<LegacyWalletConnectCleanupStatus>
  _defaultDeleteSingleWalletWeb3Store(
    String baseAddress, {
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
  }) async {
    if (sl.isRegistered<IWeb3WalletService>()) {
      if (purgeLegacyLoginKeychain && skipLocalStoreDeletion) {
        return await sl<IWeb3WalletService>().deleteWalletStore(
          baseAddress,
          purgeLegacyLoginKeychain: true,
          skipLocalStoreDeletion: true,
        );
      }
      if (purgeLegacyLoginKeychain) {
        return await sl<IWeb3WalletService>().deleteWalletStore(
          baseAddress,
          purgeLegacyLoginKeychain: true,
        );
      }
      if (skipLocalStoreDeletion) {
        return await sl<IWeb3WalletService>().deleteWalletStore(
          baseAddress,
          skipLocalStoreDeletion: true,
        );
      }
      return await sl<IWeb3WalletService>().deleteWalletStore(baseAddress);
    }
    return LegacyWalletConnectCleanupStatus.completed;
  }

  static Future<void> _defaultDeleteSingleWalletAddresses(String baseAddress) =>
      ZenonAddressUtils.deletePerWalletAddressData(baseAddress);

  static Future<void> _defaultSelectRemainingWallet(String nextWalletPath) =>
      WalletUtils.selectWalletPath(nextWalletPath);

  static String? _defaultGetWalletPath() => kWalletPath;

  static String? _defaultGetSelectedNode() =>
      sharedPrefsService?.get(kSelectedNodeKey) as String?;

  static Future<void> _defaultReopenSharedPrefs() async {
    await sharedPrefsService?.checkIfBoxIsOpen();
  }

  static void _defaultExitApp() {
    unawaited(() async {
      await flushSyriusLogWriterForExit();
      exit(0);
    }());
  }
}

class _SurvivingWalletResetSnapshot {
  const _SurvivingWalletResetSnapshot({
    required this.sharedPrefs,
    required this.addressLabels,
  });

  final Map<String, dynamic> sharedPrefs;
  final Map<String, String> addressLabels;

  bool get isEmpty => sharedPrefs.isEmpty && addressLabels.isEmpty;
}

class _PendingDiscoveryWalletReset {
  _PendingDiscoveryWalletReset({
    required this.deletingPath,
    required this.targetBaseAddress,
    required this.purgeLegacyLoginKeychain,
  });

  final String deletingPath;
  final String? targetBaseAddress;
  final bool purgeLegacyLoginKeychain;
  bool fileDeleted = false;
}

class _PendingFullWalletReset {
  _PendingFullWalletReset({
    required this.deletingPath,
    required this.targetBaseAddress,
    required this.survivingSnapshot,
    required this.verifiedNoRemainingWallets,
    required this.purgeLegacyLoginKeychain,
  });

  final String? deletingPath;
  final String? targetBaseAddress;
  final _SurvivingWalletResetSnapshot survivingSnapshot;
  final bool verifiedNoRemainingWallets;
  final bool purgeLegacyLoginKeychain;
  bool fileDeleted = false;
  bool keyStoreBoxDeleted = false;
  bool backupStatusCleared = false;
  bool cacheDeleted = false;
  bool htlcDataDeleted = false;
  bool biometricCleared = false;
  bool localWeb3StoreDeleted = false;
  bool web3CacheDeleted = false;
  final Set<String> carriedBiometricHintKeys = <String>{};
}

class _PendingSingleWalletReset {
  _PendingSingleWalletReset({
    required this.deletingPath,
    required this.remainingWallets,
  });

  final String deletingPath;
  final List<WalletFileMetadata> remainingWallets;
  String? peekedBaseAddress;
  bool purgeLegacyLoginKeychain = false;
  bool legacyOwnerRetained = false;
  bool baseAddressPeeked = false;
  bool backupStatusCleared = false;
  bool biometricCleared = false;
  bool fileDeleted = false;
  bool htlcDatabaseDeleted = false;
  bool localWeb3StoreDeleted = false;
  bool web3StoreDeleted = false;
  bool addressesDeleted = false;
  bool failedAttemptsCleared = false;
  bool remainingWalletSelected = false;
}
