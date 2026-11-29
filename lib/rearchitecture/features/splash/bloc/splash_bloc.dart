import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

part 'splash_event.dart';
part 'splash_state.dart';

/// BLoC orchestrating app startup, cache deletion, and full wallet reset flows.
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
    Future<void> Function()? clearBiometricCredential,
    this._clearWalletBackupStatus,
    String? Function()? getWalletPath,
    String? Function()? getSelectedNode,
    void Function()? exitApp,
    this._capabilities,
    this._walletFileExists,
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
       _clearBiometricCredential =
           clearBiometricCredential ?? _defaultClearBiometricCredential,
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
  final Future<void> Function() _clearBiometricCredential;
  final Future<void> Function()? _clearWalletBackupStatus;
  final String? Function() _getWalletPath;
  final String? Function() _getSelectedNode;
  final void Function() _exitApp;
  final PlatformCapabilities? _capabilities;
  final bool Function(String walletPath)? _walletFileExists;

  bool _hasUsableWallet() {
    final String? walletPath = _getWalletPath();
    if (walletPath == null || walletPath.trim().isEmpty) {
      return false;
    }
    final PlatformCapabilities caps = _capabilities ?? platformCapabilities;
    if (caps.isMobile || _walletFileExists != null) {
      final bool Function(String) exists =
          _walletFileExists ?? (String p) => File(p).existsSync();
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
          clearingWalletData = true;
          await _deleteCache();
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
    _stopWebSocketClient();
    _clearAutoReceivePool();
    onClearingChanged(isClearing: true);
    // Clear per-wallet backup status before _deleteCache() closes Hive and
    // deletes kSharedPrefsBox from disk.
    await _safeClearWalletBackupStatus();
    await _deleteCache();
    await _deleteHtlcSwapsData();
    await _deleteWalletFile();
    onClearingChanged(isClearing: false);
    await initApp();
  }

  Future<void> _safeClearWalletBackupStatus() async {
    try {
      final Future<void> Function()? override = _clearWalletBackupStatus;
      if (override != null) {
        await override();
      } else {
        await WalletBackupStore(walletPathProvider: _getWalletPath).clear();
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

  Future<void> _deleteHtlcSwapsData() async {
    await _deleteHtlcDatabase();
    await _deleteLegacyHtlcBoxes();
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
    await _clearBiometricCredential();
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

  static Future<void> _defaultClearBiometricCredential() async {
    if (sl.isRegistered<MobileAuthService>()) {
      await sl<MobileAuthService>().clearStoredCredential();
    }
  }

  static String? _defaultGetWalletPath() => kWalletPath;

  static String? _defaultGetSelectedNode() =>
      sharedPrefsService?.get(kSelectedNodeKey) as String?;

  static void _defaultExitApp() => exit(0);
}
