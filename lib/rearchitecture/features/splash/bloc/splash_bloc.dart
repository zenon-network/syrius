import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

part 'splash_event.dart';
part 'splash_state.dart';

/// BLoC orchestrating app startup, cache deletion, and multi-wallet aware
/// wallet reset flows.
class SplashBloc extends Bloc<SplashEvent, SplashState> {
  /// Creates a [SplashBloc].
  SplashBloc({
    void Function()? setWalletInitIncomplete,
    Future<void> Function()? clearLastNotification,
    void Function()? stopWebSocketClient,
    void Function()? clearAutoReceivePool,
    Future<void> Function()? stopHtlcSwapSync,
    Future<void> Function()? closeHtlcSwapStorage,
    Future<void> Function()? closeHive,
    Future<void> Function(String boxName)? deleteCacheBox,
    Future<void> Function()? deleteWeb3Cache,
    Future<void> Function()? deleteHtlcDatabase,
    Future<void> Function()? deleteLegacyHtlcBoxes,
    Future<void> Function()? deleteKeyStoreBox,
    Future<void> Function()? closeAndDeleteWalletFile,
    Future<List<WalletFileMetadata>> Function(String deletingWalletPath)?
    discoverRemainingWallets,
    Future<String?> Function(String walletPath)? peekWalletBaseAddress,
    Future<void> Function(String baseAddress)? deleteSingleWalletHtlcDatabase,
    Future<void> Function(String baseAddress)? deleteSingleWalletAddresses,
    Future<void> Function(String walletPath)? clearSingleWalletFailedAttempts,
    Future<void> Function(String walletPath)? selectRemainingWallet,
    String? Function()? getWalletPath,
    String? Function()? getSelectedNode,
    void Function()? exitApp,
  }) : _setWalletInitIncomplete =
           setWalletInitIncomplete ?? _defaultSetWalletInitIncomplete,
       _clearLastNotification =
           clearLastNotification ?? _defaultClearLastNotification,
       _stopWebSocketClient =
           stopWebSocketClient ?? NodeUtils.stopWebSocketClient,
       _clearAutoReceivePool =
           clearAutoReceivePool ?? _defaultClearAutoReceivePool,
       _stopHtlcSwapSync = stopHtlcSwapSync ?? _defaultStopHtlcSwapSync,
       _closeHtlcSwapStorage =
           closeHtlcSwapStorage ?? _defaultCloseHtlcSwapStorage,
       _closeHive = closeHive ?? Hive.close,
       _deleteCacheBox = deleteCacheBox ?? Hive.deleteBoxFromDisk,
       _deleteWeb3Cache = deleteWeb3Cache ?? _defaultDeleteWeb3Cache,
       _deleteHtlcDatabase = deleteHtlcDatabase ?? _defaultDeleteHtlcDatabase,
       _deleteLegacyHtlcBoxes =
           deleteLegacyHtlcBoxes ?? _defaultDeleteLegacyHtlcBoxes,
       _deleteKeyStoreBox = deleteKeyStoreBox ?? _defaultDeleteKeyStoreBox,
       _closeAndDeleteWalletFile =
           closeAndDeleteWalletFile ?? _defaultCloseAndDeleteWalletFile,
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

  final void Function() _setWalletInitIncomplete;
  final Future<void> Function() _clearLastNotification;
  final void Function() _stopWebSocketClient;
  final void Function() _clearAutoReceivePool;
  final Future<void> Function() _stopHtlcSwapSync;
  final Future<void> Function() _closeHtlcSwapStorage;
  final Future<void> Function() _closeHive;
  final Future<void> Function(String boxName) _deleteCacheBox;
  final Future<void> Function() _deleteWeb3Cache;
  final Future<void> Function() _deleteHtlcDatabase;
  final Future<void> Function() _deleteLegacyHtlcBoxes;
  final Future<void> Function() _deleteKeyStoreBox;
  final Future<void> Function() _closeAndDeleteWalletFile;
  final Future<List<WalletFileMetadata>> Function(String deletingWalletPath)
  _discoverRemainingWallets;
  final Future<String?> Function(String walletPath) _peekWalletBaseAddress;
  final Future<void> Function(String baseAddress)
  _deleteSingleWalletHtlcDatabase;
  final Future<void> Function(String baseAddress) _deleteSingleWalletAddresses;
  final Future<void> Function(String walletPath)
  _clearSingleWalletFailedAttempts;
  final Future<void> Function(String walletPath) _selectRemainingWallet;
  final String? Function() _getWalletPath;
  final String? Function() _getSelectedNode;
  final void Function() _exitApp;
  _PendingSingleWalletReset? _pendingSingleWalletReset;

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
              _getWalletPath() == null
                  ? SplashDestination.accessWallet
                  : SplashDestination.home,
            ),
          );
        case SplashFlow.deleteCache:
          clearingWalletData = true;
          await _deleteCacheOnly();
          clearingWalletData = false;
          emit(const SplashCacheDeleted());
          _exitApp();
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
    if (_getWalletPath() == null) {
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
    _stopWebSocketClient();
    _clearAutoReceivePool();
    onClearingChanged(isClearing: true);

    final _PendingSingleWalletReset? inFlightSingleReset =
        _pendingSingleWalletReset;
    if (inFlightSingleReset != null) {
      await _deleteSingleWalletOnly(inFlightSingleReset);
      _pendingSingleWalletReset = null;
    } else {
      final String? deletingPath = _getWalletPath();
      final List<WalletFileMetadata> remainingWallets = deletingPath != null
          ? await _discoverRemainingWallets(deletingPath)
          : const <WalletFileMetadata>[];

      if (deletingPath != null && remainingWallets.isNotEmpty) {
        final _PendingSingleWalletReset pending = _PendingSingleWalletReset(
          deletingPath: deletingPath,
          remainingWallets: remainingWallets,
        );
        _pendingSingleWalletReset = pending;
        await _deleteSingleWalletOnly(pending);
        _pendingSingleWalletReset = null;
      } else {
        await _deleteCache();
        await _deleteHtlcSwapsData();
        await _deleteWalletFile();
      }
    }

    onClearingChanged(isClearing: false);
    await initApp();
  }

  Future<void> _deleteSingleWalletOnly(
    _PendingSingleWalletReset pending,
  ) async {
    await _stopHtlcSwapSync();
    await _closeHtlcSwapStorage();
    if (!pending.baseAddressPeeked) {
      pending.peekedBaseAddress = await _peekWalletBaseAddress(
        pending.deletingPath,
      );
      pending.baseAddressPeeked = true;
    }
    if (!pending.fileDeleted) {
      await _closeAndDeleteWalletFile();
      pending.fileDeleted = true;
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
      if (!shouldDeferBaseCleanup) {
        if (!pending.htlcDatabaseDeleted) {
          await _deleteSingleWalletHtlcDatabase(baseAddress);
          pending.htlcDatabaseDeleted = true;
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
    await _selectRemainingWallet(pending.remainingWallets.first.walletPath);
  }

  Future<void> _deleteHtlcSwapsData() async {
    await _deleteHtlcDatabase();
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
    await _deleteWeb3Cache();
    await _stopHtlcSwapSync();
    await _closeHtlcSwapStorage();
    await _closeHive();
    for (final String boxName in kCacheBoxesToBeDeleted) {
      await _deleteCacheBox(boxName);
    }
  }

  Future<void> _deleteWalletFile() async {
    await _deleteKeyStoreBox();
    await _closeAndDeleteWalletFile();
  }

  static void _defaultSetWalletInitIncomplete() {
    kWalletInitCompleted = false;
  }

  static Future<void> _defaultClearLastNotification() async {
    await sl.get<NotificationsBloc>().addNotification(null);
  }

  static void _defaultClearAutoReceivePool() {
    final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
    if (worker.pool.isNotEmpty) {
      worker.clearPool();
    }
  }

  static Future<void> _defaultStopHtlcSwapSync() async {
    await sl<HtlcSwapSyncService>().stop();
  }

  static Future<void> _defaultCloseHtlcSwapStorage() async {
    await sl<HtlcSwapLocalStorageApi>().close();
  }

  static Future<void> _defaultDeleteWeb3Cache() async {
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return;
    }
    try {
      final IWeb3WalletService service = sl<IWeb3WalletService>();
      await service.disconnectEverything();
    } on Object catch (e, stackTrace) {
      Logger(
        'SplashScreen',
      ).log(Level.WARNING, '_deleteWeb3Cache', e, stackTrace);
      rethrow;
    }
  }

  static Future<void> _defaultDeleteHtlcDatabase() async {
    await sl<HtlcSwapLocalStorageApi>().deleteDatabase();
  }

  static Future<void> _defaultDeleteLegacyHtlcBoxes() async {
    await sl<LegacyHtlcSwapsMigrator>().deleteLegacyBoxesOnReset();
  }

  static Future<void> _defaultDeleteKeyStoreBox() async {
    await Hive.deleteBoxFromDisk(kKeyStoreBox);
  }

  static Future<void> _defaultCloseAndDeleteWalletFile() async {
    final WalletFile? walletFile = kWalletFile;
    kWalletFile = null;
    if (walletFile != null) {
      await walletFile.close();
    }
    if (kWalletPath != null) {
      await FileUtils.deleteFile(kWalletPath!);
      kWalletPath = null;
    }
  }

  static Future<List<WalletFileMetadata>> _noRemainingWallets(
    String deletingWalletPath,
  ) async => const <WalletFileMetadata>[];

  static Future<List<WalletFileMetadata>> _defaultDiscoverRemainingWallets(
    String deletingWalletPath,
  ) async {
    final String normalizedDeleting = p.normalize(deletingWalletPath);
    final List<WalletFileMetadata> discovered =
        await WalletUtils.discoverWallets(includeActiveWalletPath: false);
    return discovered
        .where(
          (WalletFileMetadata meta) =>
              p.normalize(meta.walletPath) != normalizedDeleting,
        )
        .toList();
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

  static Future<void> _defaultDeleteSingleWalletAddresses(String baseAddress) =>
      ZenonAddressUtils.deletePerWalletAddressData(baseAddress);

  static Future<void> _defaultSelectRemainingWallet(String nextWalletPath) =>
      WalletUtils.selectWalletPath(nextWalletPath);

  static String? _defaultGetWalletPath() => kWalletPath;

  static String? _defaultGetSelectedNode() =>
      sharedPrefsService?.get(kSelectedNodeKey) as String?;

  static void _defaultExitApp() => exit(0);
}

class _PendingSingleWalletReset {
  _PendingSingleWalletReset({
    required this.deletingPath,
    required this.remainingWallets,
  });

  final String deletingPath;
  final List<WalletFileMetadata> remainingWallets;
  String? peekedBaseAddress;
  bool baseAddressPeeked = false;
  bool fileDeleted = false;
  bool htlcDatabaseDeleted = false;
  bool addressesDeleted = false;
  bool failedAttemptsCleared = false;
}
