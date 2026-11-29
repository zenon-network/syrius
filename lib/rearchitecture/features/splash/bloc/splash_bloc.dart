import 'dart:async';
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
    this._deleteHtlcDatabaseForWallet,
    Future<void> Function()? deleteLegacyHtlcBoxes,
    Future<void> Function()? deleteKeyStoreBox,
    Future<void> Function()? closeAndDeleteWalletFile,
    Future<void> Function()? clearBiometricCredential,
    this._readWalletFileEntry,
    this._clearWalletBackupStatus,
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
       _deleteHtlcDatabaseOverride = deleteHtlcDatabase,
       _deleteLegacyHtlcBoxes =
           deleteLegacyHtlcBoxes ?? _defaultDeleteLegacyHtlcBoxes,
       _deleteKeyStoreBox = deleteKeyStoreBox ?? _defaultDeleteKeyStoreBox,
       _closeAndDeleteWalletFile =
           closeAndDeleteWalletFile ?? _defaultCloseAndDeleteWalletFile,
       _clearBiometricCredential =
           clearBiometricCredential ?? _defaultClearBiometricCredential,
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
  final Future<void> Function()? _deleteHtlcDatabaseOverride;
  final Future<void> Function(String? walletBaseAddress)?
  _deleteHtlcDatabaseForWallet;
  final Future<void> Function() _deleteLegacyHtlcBoxes;
  final Future<void> Function() _deleteKeyStoreBox;
  final Future<void> Function() _closeAndDeleteWalletFile;
  final Future<void> Function() _clearBiometricCredential;
  final Future<WalletFileEntry?> Function(String walletPath)?
  _readWalletFileEntry;
  final Future<void> Function()? _clearWalletBackupStatus;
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
  final PlatformCapabilities? _capabilities;
  final bool Function(String walletPath)? _walletFileExists;
  _PendingSingleWalletReset? _pendingSingleWalletReset;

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
        final String? targetBaseAddress = await _resolveResetTargetBaseAddress(
          deletingPath,
        );
        // Clear the target wallet's backup status and snapshot surviving
        // wallets' per-wallet metadata before _deleteCache() closes Hive and
        // deletes kSharedPrefsBox from disk.
        await _safeClearWalletBackupStatus(walletPath: deletingPath);
        final Map<String, dynamic> survivingWalletPrefs =
            await _safeSnapshotSurvivingWalletPrefs(
              deletedWalletPath: deletingPath,
              deletedBaseAddress: targetBaseAddress,
            );
        try {
          await _deleteCache();
        } finally {
          await _safeRestoreSurvivingWalletPrefs(survivingWalletPrefs);
        }
        await _deleteHtlcSwapsData(walletBaseAddress: targetBaseAddress);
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
    if (!pending.backupStatusCleared) {
      await _safeClearWalletBackupStatus(walletPath: pending.deletingPath);
      pending.backupStatusCleared = true;
    }
    if (!pending.biometricCleared) {
      await _clearBiometricCredential();
      pending.biometricCleared = true;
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
        key.startsWith(ZenonAddressUtils.walletAddressesKeyPrefix) ||
        key.startsWith(ZenonAddressUtils.walletDefaultAddressKeyPrefix) ||
        key.startsWith(ZenonAddressUtils.walletAddressLabelsKeyPrefix);
  }

  Future<Map<String, dynamic>> _safeSnapshotSurvivingWalletPrefs({
    required String? deletedWalletPath,
    required String? deletedBaseAddress,
  }) async {
    try {
      Box<dynamic>? prefsBox;
      if (Hive.isBoxOpen(kSharedPrefsBox)) {
        prefsBox = Hive.box<dynamic>(kSharedPrefsBox);
      } else if (await Hive.boxExists(kSharedPrefsBox)) {
        prefsBox = await Hive.openBox<dynamic>(kSharedPrefsBox);
      }
      if (prefsBox == null) {
        return const <String, dynamic>{};
      }

      final Set<String> excludedKeys = <String>{
        ?walletBackupStatusStorageKey(deletedWalletPath),
        ?unlockFailedAttemptsStorageKey(deletedWalletPath),
        if (deletedBaseAddress != null &&
            deletedBaseAddress.trim().isNotEmpty) ...<String>[
          ZenonAddressUtils.walletAddressesStorageKey(
            deletedBaseAddress.trim(),
          ),
          ZenonAddressUtils.walletDefaultAddressStorageKey(
            deletedBaseAddress.trim(),
          ),
          ZenonAddressUtils.walletAddressLabelsStorageKey(
            deletedBaseAddress.trim(),
          ),
        ],
      };

      final Map<String, dynamic> surviving = <String, dynamic>{};
      for (final dynamic rawKey in prefsBox.keys) {
        if (rawKey is! String ||
            !_isPerWalletSharedPrefsKey(rawKey) ||
            excludedKeys.contains(rawKey)) {
          continue;
        }
        final dynamic value = prefsBox.get(rawKey);
        if (value != null) {
          surviving[rawKey] = value;
        }
      }
      return surviving;
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to snapshot surviving wallet preferences before reset',
        error,
        stackTrace,
      );
      return const <String, dynamic>{};
    }
  }

  Future<void> _safeRestoreSurvivingWalletPrefs(
    Map<String, dynamic> survivingWalletPrefs,
  ) async {
    if (survivingWalletPrefs.isEmpty) {
      return;
    }
    try {
      final SharedPrefsService? prefs = sharedPrefsService;
      if (prefs != null) {
        await prefs.checkIfBoxIsOpen();
        for (final MapEntry<String, dynamic> entry
            in survivingWalletPrefs.entries) {
          await prefs.put(entry.key, entry.value);
        }
        return;
      }
      final Box<dynamic> prefsBox = Hive.isBoxOpen(kSharedPrefsBox)
          ? Hive.box<dynamic>(kSharedPrefsBox)
          : await Hive.openBox<dynamic>(kSharedPrefsBox);
      for (final MapEntry<String, dynamic> entry
          in survivingWalletPrefs.entries) {
        await prefsBox.put(entry.key, entry.value);
      }
    } on Object catch (error, stackTrace) {
      Logger('SplashScreen').log(
        Level.WARNING,
        'Failed to restore surviving wallet preferences after reset',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _safeClearWalletBackupStatus({String? walletPath}) async {
    try {
      final Future<void> Function()? override = _clearWalletBackupStatus;
      if (override != null) {
        await override();
      } else {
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

  Future<void> _deleteHtlcSwapsData({String? walletBaseAddress}) async {
    final Future<void> Function(String? walletBaseAddress)? forWallet =
        _deleteHtlcDatabaseForWallet;
    if (forWallet != null) {
      await forWallet(walletBaseAddress);
    } else if (_deleteHtlcDatabaseOverride != null) {
      await _deleteHtlcDatabaseOverride();
    } else {
      await _defaultDeleteHtlcDatabase(walletBaseAddress: walletBaseAddress);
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
    await sl<HtlcSwapLocalStorageApi>().close(clearActiveFile: true);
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

  static Future<void> _defaultDeleteHtlcDatabase({
    String? walletBaseAddress,
  }) async {
    await sl<HtlcSwapLocalStorageApi>().deleteDatabase(
      walletBaseAddress: walletBaseAddress,
      purgeOrphanedPerWalletDatabases: walletBaseAddress == null,
    );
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
  bool backupStatusCleared = false;
  bool biometricCleared = false;
  bool fileDeleted = false;
  bool htlcDatabaseDeleted = false;
  bool addressesDeleted = false;
  bool failedAttemptsCleared = false;
}
