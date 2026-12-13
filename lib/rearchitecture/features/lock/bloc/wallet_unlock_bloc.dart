import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'wallet_unlock_event.dart';
part 'wallet_unlock_state.dart';

/// Storage key prefix for per-wallet failed unlock attempt counters in
/// [SharedPrefsService].
const String kUnlockFailedAttemptsStorageKeyPrefix =
    'unlock_failed_attempts_v1_';

/// Storage key prefix for per-wallet unfinished unlock attempt markers in
/// [SharedPrefsService].
const String kUnlockUnfinishedAttemptStorageKeyPrefix =
    'unlock_unfinished_attempt_v1_';

/// Fallback storage key used for unfinished unlock attempt markers when no
/// wallet filename is available.
const String kUnlockUnfinishedAttemptFallbackKey =
    'unlock_unfinished_attempt_v1_default';

/// Computes the per-wallet [SharedPrefsService] key for failed unlock attempts,
/// scoped by wallet filename (`path.basename(walletPath)`) so distinct wallets
/// never share auto-erase counters and iOS sandbox container UUID rotations
/// remain transparent.
///
/// Returns `null` when [walletPath] is null or empty.
String? unlockFailedAttemptsStorageKey(String? walletPath) {
  final String? fileName = _walletStorageFileName(walletPath);
  return fileName == null
      ? null
      : '$kUnlockFailedAttemptsStorageKeyPrefix$fileName';
}

/// Computes the per-wallet [SharedPrefsService] key for the unfinished unlock
/// attempt marker, scoped by wallet filename (`path.basename(walletPath)`).
///
/// Returns `null` when [walletPath] is null or empty.
String? unlockUnfinishedAttemptStorageKey(String? walletPath) {
  final String? fileName = _walletStorageFileName(walletPath);
  return fileName == null
      ? null
      : '$kUnlockUnfinishedAttemptStorageKeyPrefix$fileName';
}

String? _walletStorageFileName(String? walletPath) {
  if (walletPath == null) {
    return null;
  }
  final String trimmed = walletPath.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final String fileName = path.basename(trimmed);
  if (fileName.isEmpty ||
      fileName == '.' ||
      fileName == '..' ||
      fileName == path.separator) {
    return null;
  }
  return fileName;
}

/// BLoC handling wallet decryption, first-time initialization, failed-attempt
/// tracking, and auto-erase enforcement on the lock screen.
class WalletUnlockBloc extends Bloc<WalletUnlockEvent, WalletUnlockState> {
  /// Creates a [WalletUnlockBloc].
  WalletUnlockBloc({
    required this._afterUnlockCallback,
    required this._afterInitCallback,
    Future<WalletFile> Function(String walletPath, String password)?
    decryptWallet,
    Future<List<int>> Function(
      String walletPath,
      String currentPassword,
      String previousPassword,
    )?
    recoverHtlcDbKey,
    this._initWalletAfterDecryption,
    String? Function()? getWalletPath,
    Future<void> Function(String walletPath)? selectWalletPath,
    FutureOr<void> Function(WalletFile walletFile)? setWalletFile,
    bool Function()? isWalletInitCompleted,
    int Function()? getNumFailedAttempts,
    Future<void> Function(int numAttempts)? saveNumFailedAttempts,
    bool Function()? getUnfinishedAttempt,
    Future<void> Function({required bool unfinished})? saveUnfinishedAttempt,
    int Function()? getAutoEraseWalletLimit,
    void Function()? onFetchBalances,
    Future<void> Function()? onCatchUpAutoReceive,
    Future<void> Function(List<int> cipherKey, String walletPath)?
    onUnlockWeb3WalletSession,
    Future<void> Function(Object error, String title)? sendErrorNotification,
    Future<void> Function()? clearBiometricCredential,
    this._clearWalletBackupStatus,
    this._capabilities,
    this._getWalletDirectory,
    this._fileExists,
    SharedPrefsService? prefsService,
  }) : _decryptWallet = decryptWallet ?? WalletUtils.decryptWalletFile,
       _recoverHtlcDbKey =
           recoverHtlcDbKey ?? WalletFile.recoverAndRewrapHtlcDbKey,
       _getWalletPath = getWalletPath ?? _defaultGetWalletPath,
       _selectWalletPath = selectWalletPath ?? WalletUtils.selectWalletPath,
       _setWalletFile = setWalletFile ?? _defaultSetWalletFile,
       _isWalletInitCompleted =
           isWalletInitCompleted ?? _defaultIsWalletInitCompleted,
       _getNumFailedAttemptsOverride = getNumFailedAttempts,
       _saveNumFailedAttemptsOverride = saveNumFailedAttempts,
       _getUnfinishedAttemptOverride = getUnfinishedAttempt,
       _saveUnfinishedAttemptOverride = saveUnfinishedAttempt,
       _getAutoEraseWalletLimit =
           getAutoEraseWalletLimit ?? _defaultGetAutoEraseWalletLimit,
       _onFetchBalances = onFetchBalances ?? _defaultFetchBalances,
       _onCatchUpAutoReceive =
           onCatchUpAutoReceive ?? NodeUtils.catchUpAutoReceiveAfterUnlock,
       _onUnlockWeb3WalletSessionOverride = onUnlockWeb3WalletSession,
       _sendErrorNotification =
           sendErrorNotification ?? NotificationUtils.sendNotificationError,
       _clearBiometricCredential =
           clearBiometricCredential ?? _defaultClearBiometricCredential,
       _prefsService = prefsService,
       super(
         WalletUnlockState(
           autoEraseEnabled:
               (getAutoEraseWalletLimit ?? _defaultGetAutoEraseWalletLimit)() >
               0,
           remainingAttempts: _computeRemainingAttempts(
             limit:
                 (getAutoEraseWalletLimit ?? _defaultGetAutoEraseWalletLimit)(),
             failedAttempts:
                 (getNumFailedAttempts ??
                 () => readFailedAttemptsForWallet(
                   (getWalletPath ?? _defaultGetWalletPath)(),
                   prefsService: prefsService,
                   migrateLegacy: true,
                 ))(),
           ),
           lastAttemptUnfinished:
               (getUnfinishedAttempt ??
               () =>
                   getNumFailedAttempts == null &&
                   saveNumFailedAttempts == null &&
                   readUnfinishedAttemptForWallet(
                     (getWalletPath ?? _defaultGetWalletPath)(),
                     prefsService: prefsService,
                   ))(),
           selectedWalletPath: (getWalletPath ?? _defaultGetWalletPath)(),
         ),
       ) {
    on<WalletUnlockEvent>(_onEvent, transformer: droppable());
  }

  final Future<void> Function(String password) _afterUnlockCallback;
  final void Function() _afterInitCallback;
  final Future<WalletFile> Function(String walletPath, String password)
  _decryptWallet;
  final Future<List<int>> Function(
    String walletPath,
    String currentPassword,
    String previousPassword,
  )
  _recoverHtlcDbKey;
  final Future<void> Function(List<int> cipherKey)? _initWalletAfterDecryption;
  final String? Function() _getWalletPath;
  final Future<void> Function(String walletPath) _selectWalletPath;
  final FutureOr<void> Function(WalletFile walletFile) _setWalletFile;
  final bool Function() _isWalletInitCompleted;
  final int Function()? _getNumFailedAttemptsOverride;
  final Future<void> Function(int numAttempts)? _saveNumFailedAttemptsOverride;
  final bool Function()? _getUnfinishedAttemptOverride;
  final Future<void> Function({required bool unfinished})?
  _saveUnfinishedAttemptOverride;
  final int Function() _getAutoEraseWalletLimit;
  final void Function() _onFetchBalances;
  final Future<void> Function() _onCatchUpAutoReceive;
  final Future<void> Function(List<int> cipherKey, String walletPath)?
  _onUnlockWeb3WalletSessionOverride;
  final Future<void> Function(Object error, String title)
  _sendErrorNotification;
  final Future<void> Function() _clearBiometricCredential;
  final Future<void> Function()? _clearWalletBackupStatus;
  final PlatformCapabilities? _capabilities;
  final Directory Function()? _getWalletDirectory;
  final bool Function(String candidatePath)? _fileExists;
  final SharedPrefsService? _prefsService;
  final Map<String, int> _postAuthAuthoritativeAttemptsByKey = <String, int>{};
  final Map<String, int> _pendingConfirmedAttemptsByKey = <String, int>{};
  final Set<String> _postAuthClearedUnfinishedKeys = <String>{};
  bool _overrideUnfinishedAttempt = false;
  String? _pendingRekeyCurrentPassword;
  String? _pendingRekeyWalletPath;

  void _clearPendingRekey() {
    _pendingRekeyCurrentPassword = null;
    _pendingRekeyWalletPath = null;
  }

  void _bindPendingRekey(String? walletPath, String password) {
    _pendingRekeyWalletPath = walletPath;
    _pendingRekeyCurrentPassword = walletPath == null ? null : password;
  }

  /// Whether the currently selected wallet has an unpersisted
  /// post-authentication attempt count, pending confirmed failure count, or
  /// unfinished-marker clear that should be reconciled on lock-screen entry.
  bool get hasPendingPostAuthState {
    final String? currentPath = state.selectedWalletPath ?? _getWalletPath();
    return _getPostAuthAuthoritativeAttempts(currentPath) != null ||
        _getPendingConfirmedAttempts(currentPath) != null ||
        _isPostAuthUnfinishedCleared(currentPath);
  }

  int? _getPendingConfirmedAttempts(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final int? local = _pendingConfirmedAttemptsByKey[memoryKey];
    if (local != null) {
      return local;
    }
    if (_saveNumFailedAttemptsOverride == null) {
      return _globalPendingConfirmedAttemptsByKey[memoryKey];
    }
    return null;
  }

  void _setPendingConfirmedAttempts(String? walletPath, int count) {
    final int sanitized = count < 0 ? 0 : count;
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _pendingConfirmedAttemptsByKey[memoryKey] = sanitized;
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPendingConfirmedAttemptsByKey[memoryKey] = sanitized;
    }
  }

  void _clearPendingConfirmedAttempts(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _pendingConfirmedAttemptsByKey.remove(memoryKey);
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPendingConfirmedAttemptsByKey.remove(memoryKey);
    }
  }

  int? _getPostAuthAuthoritativeAttempts(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final int? local = _postAuthAuthoritativeAttemptsByKey[memoryKey];
    if (local != null) {
      return local;
    }
    if (_saveNumFailedAttemptsOverride == null) {
      return _globalPostAuthAuthoritativeAttemptsByKey[memoryKey];
    }
    return null;
  }

  void _setPostAuthAuthoritativeAttempts(String? walletPath, int count) {
    final int sanitized = count < 0 ? 0 : count;
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _postAuthAuthoritativeAttemptsByKey[memoryKey] = sanitized;
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPostAuthAuthoritativeAttemptsByKey[memoryKey] = sanitized;
      _unpersistedFailedAttemptsByKey.remove(memoryKey);
      if (WalletUtils.isSameWalletPath(walletPath, kWalletPath)) {
        kNumFailedUnlockAttempts = sanitized;
      }
    }
  }

  void _clearPostAuthAuthoritativeAttempts(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _postAuthAuthoritativeAttemptsByKey.remove(memoryKey);
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
    }
  }

  bool _isPostAuthUnfinishedCleared(String? walletPath) {
    final String unfinishedKey = _unfinishedAttemptMemoryKey(walletPath);
    if (_postAuthClearedUnfinishedKeys.contains(unfinishedKey)) {
      return true;
    }
    return _saveUnfinishedAttemptOverride == null &&
        _saveNumFailedAttemptsOverride == null &&
        _globalPostAuthClearedUnfinishedKeys.contains(unfinishedKey);
  }

  void _markPostAuthUnfinishedCleared(String? walletPath) {
    final String unfinishedKey = _unfinishedAttemptMemoryKey(walletPath);
    _postAuthClearedUnfinishedKeys.add(unfinishedKey);
    if (_saveUnfinishedAttemptOverride == null &&
        _saveNumFailedAttemptsOverride == null) {
      _globalPostAuthClearedUnfinishedKeys.add(unfinishedKey);
      _unpersistedUnfinishedAttemptKeys.remove(unfinishedKey);
    }
  }

  void _clearPostAuthUnfinishedCleared(String? walletPath) {
    final String unfinishedKey = _unfinishedAttemptMemoryKey(walletPath);
    _postAuthClearedUnfinishedKeys.remove(unfinishedKey);
    if (_saveUnfinishedAttemptOverride == null &&
        _saveNumFailedAttemptsOverride == null) {
      _globalPostAuthClearedUnfinishedKeys.remove(unfinishedKey);
    }
  }

  Future<Object?> _reconcilePendingPostAuthState(String? walletPath) async {
    Object? pendingConfirmedPersistError;
    final int? authoritativeAttempts = _getPostAuthAuthoritativeAttempts(
      walletPath,
    );
    if (authoritativeAttempts != null) {
      final bool hasPendingConfirmed =
          _getPendingConfirmedAttempts(walletPath) != null;
      try {
        await _writeNumFailedAttempts(walletPath, authoritativeAttempts);
        _clearPostAuthAuthoritativeAttempts(walletPath);
        if (hasPendingConfirmed) {
          _clearPendingConfirmedAttempts(walletPath);
          await _safeClearUnfinishedAttempt(walletPath);
        }
      } on Object catch (resetError, resetStackTrace) {
        addError(resetError, resetStackTrace);
        if (hasPendingConfirmed) {
          pendingConfirmedPersistError = resetError;
        }
      }
    }
    final int? pendingConfirmedAttempts = _getPendingConfirmedAttempts(
      walletPath,
    );
    if (pendingConfirmedAttempts != null &&
        pendingConfirmedPersistError == null) {
      try {
        await _writeNumFailedAttempts(walletPath, pendingConfirmedAttempts);
        _clearPendingConfirmedAttempts(walletPath);
        await _safeClearUnfinishedAttempt(walletPath);
      } on Object catch (persistError, persistStackTrace) {
        addError(persistError, persistStackTrace);
        pendingConfirmedPersistError = persistError;
      }
    }
    if (_isPostAuthUnfinishedCleared(walletPath)) {
      try {
        await _writeUnfinishedAttempt(walletPath, unfinished: false);
        _clearPostAuthUnfinishedCleared(walletPath);
      } on Object catch (resetError, resetStackTrace) {
        addError(resetError, resetStackTrace);
      }
    }
    return pendingConfirmedPersistError;
  }

  int _effectiveFailedAttempts(String? walletPath) {
    final int? authoritative = _getPostAuthAuthoritativeAttempts(walletPath);
    if (authoritative != null) {
      return authoritative;
    }
    final int persisted = _readNumFailedAttempts(walletPath);
    final int? pendingConfirmed = _getPendingConfirmedAttempts(walletPath);
    if (pendingConfirmed != null) {
      return math.max(persisted, pendingConfirmed);
    }
    return persisted;
  }

  bool _effectiveUnfinishedAttempt(String? walletPath) {
    if (_isPostAuthUnfinishedCleared(walletPath)) {
      return false;
    }
    return _readUnfinishedAttempt(walletPath);
  }

  String _resolveWalletPathForDecryption(String rawWalletPath) {
    final PlatformCapabilities caps = _capabilities ?? platformCapabilities;
    if (!caps.isMobile) {
      return rawWalletPath;
    }
    final bool Function(String) exists =
        _fileExists ?? (String candidate) => File(candidate).existsSync();
    if (exists(rawWalletPath)) {
      return rawWalletPath;
    }
    try {
      final Directory walletDir =
          (_getWalletDirectory ?? () => znnDefaultWalletDirectory)();
      final String candidate = resolvePersistedWalletPath(
        rawWalletPath,
        walletDirectory: walletDir,
        capabilities: caps,
        fileExists: exists,
      );
      if (exists(candidate)) {
        kWalletPath = candidate;
        return candidate;
      }
    } on Object {
      // Preserve raw path when SDK paths are not configured (e.g. unit tests).
    }
    return rawWalletPath;
  }

  int _readNumFailedAttempts(String? walletPath) {
    final int Function()? override = _getNumFailedAttemptsOverride;
    if (override != null) {
      return override();
    }
    return readFailedAttemptsForWallet(walletPath, prefsService: _prefsService);
  }

  Future<void> _writeNumFailedAttempts(
    String? walletPath,
    int numAttempts,
  ) async {
    final Future<void> Function(int numAttempts)? override =
        _saveNumFailedAttemptsOverride;
    if (override != null) {
      await override(numAttempts);
      return;
    }
    await saveFailedAttemptsForWallet(
      walletPath,
      numAttempts,
      prefsService: _prefsService,
    );
  }

  bool get _usesIsolatedOverrideUnfinishedState =>
      _getUnfinishedAttemptOverride == null &&
      _saveUnfinishedAttemptOverride == null &&
      (_getNumFailedAttemptsOverride != null ||
          _saveNumFailedAttemptsOverride != null);

  bool _readUnfinishedAttempt(String? walletPath) {
    final bool Function()? override = _getUnfinishedAttemptOverride;
    if (override != null) {
      return override();
    }
    if (_usesIsolatedOverrideUnfinishedState) {
      return _overrideUnfinishedAttempt;
    }
    return readUnfinishedAttemptForWallet(
      walletPath,
      prefsService: _prefsService,
    );
  }

  Future<void> _writeUnfinishedAttempt(
    String? walletPath, {
    required bool unfinished,
  }) async {
    final Future<void> Function({required bool unfinished})? override =
        _saveUnfinishedAttemptOverride;
    if (override != null) {
      await override(unfinished: unfinished);
      return;
    }
    if (_usesIsolatedOverrideUnfinishedState) {
      _overrideUnfinishedAttempt = unfinished;
      return;
    }
    await saveUnfinishedAttemptForWallet(
      walletPath,
      unfinished: unfinished,
      prefsService: _prefsService,
    );
  }

  Future<void> _onEvent(
    WalletUnlockEvent event,
    Emitter<WalletUnlockState> emit,
  ) async {
    switch (event) {
      case WalletUnlockSubmitted():
        await _onUnlockSubmitted(event, emit);
      case WalletUnlockRekeySubmitted():
        await _onRekeySubmitted(event, emit);
      case WalletUnlockRekeyDismissed():
        _clearPendingRekey();
        if (state.status == WalletUnlockStatus.rekeyRequired) {
          emit(
            WalletUnlockState(
              remainingAttempts: state.remainingAttempts,
              autoEraseEnabled: state.autoEraseEnabled,
              nonce: state.nonce + 1,
              lastAttemptUnfinished: state.lastAttemptUnfinished,
              selectedWalletPath: state.selectedWalletPath,
            ),
          );
        }
      case WalletUnlockWalletChanged():
        await _onWalletChanged(event, emit);
      case WalletUnlockWalletSelected():
        await _onWalletSelected(event, emit);
      case WalletUnlockMountChecked():
        await _onMountChecked(event, emit);
    }
  }

  Future<void> _onMountChecked(
    WalletUnlockMountChecked event,
    Emitter<WalletUnlockState> emit,
  ) async {
    if (state.isBusy || state.status == WalletUnlockStatus.autoEraseTriggered) {
      return;
    }
    final String? currentPath = state.selectedWalletPath ?? _getWalletPath();
    await _reconcilePendingPostAuthState(currentPath);
    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int failedAttempts = _effectiveFailedAttempts(currentPath);
    final bool lastAttemptUnfinished = _effectiveUnfinishedAttempt(currentPath);
    final int remainingAttempts = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: failedAttempts,
    );
    if (autoEraseEnabled && failedAttempts >= limit) {
      await _safeClearBiometricCredential();
      await _safeClearWalletBackupStatus();
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: currentPath,
        ),
      );
      return;
    }
    if (remainingAttempts != state.remainingAttempts ||
        autoEraseEnabled != state.autoEraseEnabled ||
        lastAttemptUnfinished != state.lastAttemptUnfinished ||
        currentPath != state.selectedWalletPath) {
      emit(
        WalletUnlockState(
          remainingAttempts: remainingAttempts,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          lastAttemptUnfinished: lastAttemptUnfinished,
          selectedWalletPath: currentPath,
        ),
      );
    }
  }

  Future<void> _onWalletChanged(
    WalletUnlockWalletChanged event,
    Emitter<WalletUnlockState> emit,
  ) async {
    if (state.isBusy || state.status == WalletUnlockStatus.autoEraseTriggered) {
      return;
    }
    _clearPendingRekey();
    final String? currentPath = _getWalletPath();
    await _reconcilePendingPostAuthState(currentPath);
    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int failedAttempts = _effectiveFailedAttempts(currentPath);
    final bool lastAttemptUnfinished = _effectiveUnfinishedAttempt(currentPath);
    final int remainingAttempts = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: failedAttempts,
    );
    if (autoEraseEnabled && failedAttempts >= limit) {
      await _safeClearBiometricCredential();
      await _safeClearWalletBackupStatus();
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: currentPath,
        ),
      );
      return;
    }
    if (state.status != WalletUnlockStatus.initial ||
        remainingAttempts != state.remainingAttempts ||
        autoEraseEnabled != state.autoEraseEnabled ||
        lastAttemptUnfinished != state.lastAttemptUnfinished ||
        currentPath != state.selectedWalletPath) {
      emit(
        WalletUnlockState(
          remainingAttempts: remainingAttempts,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          lastAttemptUnfinished: lastAttemptUnfinished,
          selectedWalletPath: currentPath,
        ),
      );
    }
  }

  Future<void> _onWalletSelected(
    WalletUnlockWalletSelected event,
    Emitter<WalletUnlockState> emit,
  ) async {
    if (state.isBusy || event.walletPath.isEmpty) {
      return;
    }
    _clearPendingRekey();
    emit(
      WalletUnlockState(
        status: WalletUnlockStatus.switching,
        remainingAttempts: state.remainingAttempts,
        autoEraseEnabled: state.autoEraseEnabled,
        nonce: state.nonce + 1,
        lastAttemptUnfinished: state.lastAttemptUnfinished,
        selectedWalletPath: state.selectedWalletPath,
      ),
    );

    String? resolvedWalletPath = state.selectedWalletPath ?? _getWalletPath();
    try {
      await _selectWalletPath(event.walletPath);
      resolvedWalletPath = event.walletPath;
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
    }

    await _reconcilePendingPostAuthState(resolvedWalletPath);
    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int attempts = _effectiveFailedAttempts(resolvedWalletPath);
    final bool lastAttemptUnfinished = _effectiveUnfinishedAttempt(
      resolvedWalletPath,
    );
    if (autoEraseEnabled && attempts >= limit) {
      await _safeClearBiometricCredential();
      await _safeClearWalletBackupStatus();
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: resolvedWalletPath,
        ),
      );
      return;
    }
    emit(
      WalletUnlockState(
        remainingAttempts: _computeRemainingAttempts(
          limit: limit,
          failedAttempts: attempts,
        ),
        autoEraseEnabled: autoEraseEnabled,
        nonce: state.nonce + 1,
        lastAttemptUnfinished: lastAttemptUnfinished,
        selectedWalletPath: resolvedWalletPath,
      ),
    );
  }

  Future<void> _onUnlockSubmitted(
    WalletUnlockSubmitted event,
    Emitter<WalletUnlockState> emit,
  ) async {
    if (event.password.isEmpty) {
      return;
    }
    // A new outer-password submission owns the recovery context. The exact
    // password is re-bound only if this submission proves it needs rekeying.
    _clearPendingRekey();

    final String? activeWalletPath =
        state.selectedWalletPath ?? _getWalletPath();
    if (event.walletPath != null &&
        activeWalletPath != null &&
        !WalletUtils.isSameWalletPath(
          event.walletPath,
          activeWalletPath,
          capabilities: _capabilities,
        )) {
      return;
    }
    final String? targetWalletPath =
        event.walletPath ?? _getWalletPath() ?? state.selectedWalletPath;

    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final Object? pendingConfirmedPersistError =
        await _reconcilePendingPostAuthState(targetWalletPath);
    final int currentAttempts = _effectiveFailedAttempts(targetWalletPath);
    final bool currentUnfinished = _effectiveUnfinishedAttempt(
      targetWalletPath,
    );
    final int currentRemaining = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: currentAttempts,
    );
    final bool hadStalePersistedFailures =
        currentAttempts > 0 ||
        _getPostAuthAuthoritativeAttempts(targetWalletPath) != null;

    if (state.status == WalletUnlockStatus.autoEraseTriggered ||
        (autoEraseEnabled && currentAttempts >= limit)) {
      await _safeClearBiometricCredential();
      await _safeClearWalletBackupStatus();
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: targetWalletPath,
        ),
      );
      return;
    }

    if (!event.fromBiometrics && pendingConfirmedPersistError != null) {
      // Do not accept another manual decryption attempt until a previously
      // confirmed wrong-password count has been durably persisted.
      await _safeSendErrorNotification(
        pendingConfirmedPersistError,
        event.unlockFailedTitle,
      );
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          lastAttemptUnfinished: currentUnfinished,
          selectedWalletPath: targetWalletPath,
        ),
      );
      return;
    }

    emit(
      WalletUnlockState(
        status: WalletUnlockStatus.decrypting,
        remainingAttempts: currentRemaining,
        autoEraseEnabled: autoEraseEnabled,
        nonce: state.nonce + 1,
        lastAttemptUnfinished: currentUnfinished,
        selectedWalletPath: targetWalletPath,
      ),
    );

    bool markedUnfinishedAttempt = false;
    bool attemptsResetPersisted = false;
    Object? postAuthResetError;
    StackTrace? postAuthResetStackTrace;

    try {
      final String? rawWalletPath = targetWalletPath;
      if (rawWalletPath == null) {
        throw StateError('Wallet path is not initialized');
      }
      final String walletPath = _resolveWalletPathForDecryption(rawWalletPath);

      // Persist an "unfinished attempt" marker BEFORE running key derivation
      // and decryption rather than pre-incrementing confirmed failures. If the
      // app is force-quit, background-killed, or crashes (e.g. OOM during
      // Argon2id), the next launch notices the unfinished attempt without
      // falsely counting the interruption toward auto-erase.
      if (!event.fromBiometrics) {
        markedUnfinishedAttempt = true;
        _clearPostAuthUnfinishedCleared(targetWalletPath);
        try {
          await _writeUnfinishedAttempt(targetWalletPath, unfinished: true);
        } on Object catch (persistError, persistStackTrace) {
          addError(persistError, persistStackTrace);
        }
      }

      final WalletFile walletFile = await _decryptWallet(
        walletPath,
        event.password,
      );
      markedUnfinishedAttempt = false;

      // Password authentication succeeded; immediately clear both the
      // confirmed failed-attempt counter and any unfinished-attempt marker
      // before post-decryption initialization so an unrelated initialization or
      // I/O failure never retains stale attempt state.
      final bool distinctTargetKey =
          targetWalletPath != walletPath &&
          unlockFailedAttemptsStorageKey(targetWalletPath) !=
              unlockFailedAttemptsStorageKey(walletPath);
      bool walletZeroPersisted = false;
      bool targetZeroPersisted = false;
      try {
        await _writeNumFailedAttempts(walletPath, 0);
        _clearPostAuthAuthoritativeAttempts(walletPath);
        _clearPendingConfirmedAttempts(walletPath);
        walletZeroPersisted = true;
        await _writeUnfinishedAttempt(walletPath, unfinished: false);
        _clearPostAuthUnfinishedCleared(walletPath);
        if (distinctTargetKey) {
          await _writeNumFailedAttempts(targetWalletPath, 0);
          _clearPostAuthAuthoritativeAttempts(targetWalletPath);
          _clearPendingConfirmedAttempts(targetWalletPath);
          targetZeroPersisted = true;
          await _writeUnfinishedAttempt(targetWalletPath, unfinished: false);
          _clearPostAuthUnfinishedCleared(targetWalletPath);
        }
        attemptsResetPersisted = true;
      } on Object catch (resetError, resetStackTrace) {
        if (!walletZeroPersisted) {
          _setPostAuthAuthoritativeAttempts(walletPath, 0);
        }
        _markPostAuthUnfinishedCleared(walletPath);
        if (distinctTargetKey) {
          if (!targetZeroPersisted) {
            _setPostAuthAuthoritativeAttempts(targetWalletPath, 0);
          }
          _markPostAuthUnfinishedCleared(targetWalletPath);
        }
        postAuthResetError = resetError;
        postAuthResetStackTrace = resetStackTrace;
      }

      if (!attemptsResetPersisted &&
          postAuthResetError != null &&
          hadStalePersistedFailures) {
        // Never allow the session to enter the dashboard while a stale
        // non-zero failed-attempt count remains un-cleared on disk (where
        // enabling auto-erase and restarting could trigger mount-time erasure).
        await _safeCloseWalletFile(walletFile);
        Error.throwWithStackTrace(postAuthResetError, postAuthResetStackTrace!);
      }

      await _setWalletFile(walletFile);
      final int unlockSessionGeneration = InitUtils.walletSessionGeneration;
      bool isUnlockSessionStillValid() =>
          InitUtils.walletSessionGeneration == unlockSessionGeneration &&
          !_isWalletFileClosed(walletFile);

      if (!_isWalletInitCompleted()) {
        emit(
          WalletUnlockState(
            status: WalletUnlockStatus.initializing,
            remainingAttempts: currentRemaining,
            autoEraseEnabled: autoEraseEnabled,
            nonce: state.nonce + 1,
            selectedWalletPath: walletPath,
          ),
        );
        final List<int> legacyPasswordKey = Crypto.digest(
          utf8.encode(event.password),
        );
        final List<int> dbCipherKey = walletFile.htlcDbKey ?? legacyPasswordKey;
        final Future<void> Function(List<int> cipherKey)? customInit =
            _initWalletAfterDecryption;
        if (customInit != null) {
          await customInit(dbCipherKey);
        } else {
          await InitUtils.initWalletAfterDecryption(
            dbCipherKey,
            walletPassword: event.password,
            legacyHiveEncryptionKey: legacyPasswordKey,
          );
        }
        if (!isUnlockSessionStillValid()) {
          throw const WalletSessionCancelledException();
        }
        _onFetchBalances();
        _afterInitCallback();
        if (!attemptsResetPersisted && postAuthResetError != null) {
          Error.throwWithStackTrace(
            postAuthResetError,
            postAuthResetStackTrace!,
          );
        }
      } else {
        if (!attemptsResetPersisted && postAuthResetError != null) {
          Error.throwWithStackTrace(
            postAuthResetError,
            postAuthResetStackTrace!,
          );
        }
        final List<int> dbCipherKey =
            walletFile.htlcDbKey ?? Crypto.digest(utf8.encode(event.password));
        final Future<void> Function(List<int> cipherKey, String walletPath)?
        unlockWeb3Override = _onUnlockWeb3WalletSessionOverride;
        if (unlockWeb3Override != null) {
          await unlockWeb3Override(dbCipherKey, walletPath);
        } else {
          await _defaultUnlockWeb3WalletSession(
            dbCipherKey,
            walletPath,
            isSessionStillValid: isUnlockSessionStillValid,
          );
        }
        if (!isUnlockSessionStillValid()) {
          throw const WalletSessionCancelledException();
        }
        await _afterUnlockCallback(event.password);
        if (!isUnlockSessionStillValid()) {
          throw const WalletSessionCancelledException();
        }
        unawaited(_onCatchUpAutoReceive());
      }

      if (!isUnlockSessionStillValid()) {
        throw const WalletSessionCancelledException();
      }
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.success,
          remainingAttempts: autoEraseEnabled ? limit : 0,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: walletPath,
        ),
      );
    } on WalletSessionCancelledException {
      if (markedUnfinishedAttempt && !attemptsResetPersisted) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      final int cancelRemaining = attemptsResetPersisted
          ? _computeRemainingAttempts(limit: limit, failedAttempts: 0)
          : currentRemaining;
      emit(
        WalletUnlockState(
          remainingAttempts: cancelRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: _getWalletPath() ?? targetWalletPath,
        ),
      );
    } on HtlcDbKeyRekeyRequiredException catch (error, stackTrace) {
      addError(error, stackTrace);
      final String? rekeyWalletPath = error.walletPath ?? targetWalletPath;
      // The outer wallet payload decrypted with event.password, so the wallet
      // password is verified: an older build changed it without re-wrapping
      // metadata['htlcDbKey']. Never charge this toward auto-erase, and never
      // fall through to initWalletAfterDecryption where a null htlcDbKey would
      // overwrite the still-recoverable wrapped key.
      if (markedUnfinishedAttempt) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      if (event.fromBiometrics) {
        await _safeClearBiometricCredential();
      } else {
        // Keep the exact submitted password in private BLoC state, bound to the
        // resolved wallet path. The mutable lock-screen controller may change
        // while decryption is pending and is never a source of recovery
        // secrets.
        _bindPendingRekey(rekeyWalletPath, event.password);
      }
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.rekeyRequired,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          rekeyCurrentPasswordRequired: event.fromBiometrics,
          selectedWalletPath: rekeyWalletPath,
        ),
      );
    } on IncorrectPasswordException catch (error, stackTrace) {
      addError(error, stackTrace);
      if (event.fromBiometrics) {
        // Stale biometric credentials (e.g. after a password change or
        // restore) must be wiped without penalizing the manual auto-erase
        // counter.
        await _safeClearBiometricCredential();
        await _safeSendErrorNotification(error, event.incorrectPasswordTitle);
        emit(
          WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: currentRemaining,
            autoEraseEnabled: autoEraseEnabled,
            nonce: state.nonce + 1,
            lastAttemptUnfinished: currentUnfinished,
            selectedWalletPath: targetWalletPath,
          ),
        );
        return;
      }
      final int updatedAttempts = currentAttempts + 1;
      final bool hadPostAuthAuthoritative =
          _getPostAuthAuthoritativeAttempts(targetWalletPath) != null;
      // Immediately promote the unfinished-attempt marker into a confirmed
      // failure BEFORE showing any notification or emitting UI state so killing
      // the process once the wrong-password result is visible cannot skip the
      // counter.
      bool confirmedPersisted = false;
      Object? confirmedPersistError;
      try {
        await _writeNumFailedAttempts(targetWalletPath, updatedAttempts);
        confirmedPersisted = true;
        _clearPostAuthAuthoritativeAttempts(targetWalletPath);
        _clearPendingConfirmedAttempts(targetWalletPath);
      } on Object catch (persistError, persistStackTrace) {
        confirmedPersistError = persistError;
        addError(persistError, persistStackTrace);
        if (hadPostAuthAuthoritative) {
          _setPostAuthAuthoritativeAttempts(targetWalletPath, updatedAttempts);
        }
        _setPendingConfirmedAttempts(targetWalletPath, updatedAttempts);
      }
      if (confirmedPersisted) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      final int remaining = _computeRemainingAttempts(
        limit: limit,
        failedAttempts: updatedAttempts,
      );
      if (autoEraseEnabled && updatedAttempts >= limit) {
        await _safeSendErrorNotification(error, event.incorrectPasswordTitle);
        await _safeClearBiometricCredential();
        await _safeClearWalletBackupStatus();
        emit(
          WalletUnlockState(
            status: WalletUnlockStatus.autoEraseTriggered,
            remainingAttempts: 0,
            autoEraseEnabled: autoEraseEnabled,
            nonce: state.nonce + 1,
            selectedWalletPath: targetWalletPath,
          ),
        );
      } else if (!confirmedPersisted) {
        // Persistence failed below the erase limit: surface the storage error
        // rather than reporting a durably recorded wrong-password attempt, and
        // retain the pending confirmed attempt for reconciliation before any
        // subsequent manual submission.
        await _safeSendErrorNotification(
          confirmedPersistError ?? error,
          event.unlockFailedTitle,
        );
        emit(
          WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: currentRemaining,
            autoEraseEnabled: autoEraseEnabled,
            nonce: state.nonce + 1,
            lastAttemptUnfinished: currentUnfinished,
            selectedWalletPath: targetWalletPath,
          ),
        );
      } else {
        await _safeSendErrorNotification(error, event.incorrectPasswordTitle);
        emit(
          WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: remaining,
            autoEraseEnabled: autoEraseEnabled,
            nonce: state.nonce + 1,
            isIncorrectPassword: true,
            selectedWalletPath: targetWalletPath,
          ),
        );
      }
    } on WalletFileReadException catch (error, stackTrace) {
      addError(error, stackTrace);
      if (markedUnfinishedAttempt) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      final Object reportedError =
          error.reason ==
              WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile
          ? LocalizedSyriusException(
              SyriusErrorCode.hardwareWalletsNotSupportedOnMobile,
            )
          : error;
      await _safeSendErrorNotification(reportedError, event.unlockFailedTitle);
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: targetWalletPath,
        ),
      );
    } on LedgerError catch (error, stackTrace) {
      addError(error, stackTrace);
      if (markedUnfinishedAttempt) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      await _safeSendErrorNotification(
        error,
        event.ledgerErrorTitleBuilder(error.toFriendlyString()),
      );
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: targetWalletPath,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (postAuthResetError != null && !identical(error, postAuthResetError)) {
        addError(postAuthResetError, postAuthResetStackTrace);
      }
      if (markedUnfinishedAttempt) {
        await _safeClearUnfinishedAttempt(targetWalletPath);
      }
      final int failureRemaining = attemptsResetPersisted
          ? _computeRemainingAttempts(limit: limit, failedAttempts: 0)
          : currentRemaining;
      await _safeSendErrorNotification(error, event.unlockFailedTitle);
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: failureRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: targetWalletPath,
        ),
      );
    }
  }

  Future<void> _onRekeySubmitted(
    WalletUnlockRekeySubmitted event,
    Emitter<WalletUnlockState> emit,
  ) async {
    final String currentPassword = _pendingRekeyCurrentPassword ?? '';
    final String? pendingWalletPath = _pendingRekeyWalletPath;
    if (state.status != WalletUnlockStatus.rekeyRequired ||
        state.isBusy ||
        currentPassword.isEmpty ||
        pendingWalletPath == null ||
        event.previousPassword.isEmpty) {
      return;
    }
    final String? activeWalletPath =
        state.selectedWalletPath ?? _getWalletPath();
    if (activeWalletPath == null ||
        !WalletUtils.isSameWalletPath(
          event.walletPath,
          activeWalletPath,
          capabilities: _capabilities,
        ) ||
        !WalletUtils.isSameWalletPath(
          pendingWalletPath,
          activeWalletPath,
          capabilities: _capabilities,
        )) {
      return;
    }

    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int currentAttempts = _effectiveFailedAttempts(activeWalletPath);
    final int currentRemaining = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: currentAttempts,
    );

    emit(
      WalletUnlockState(
        status: WalletUnlockStatus.decrypting,
        remainingAttempts: currentRemaining,
        autoEraseEnabled: autoEraseEnabled,
        nonce: state.nonce + 1,
        selectedWalletPath: activeWalletPath,
      ),
    );

    try {
      await _recoverHtlcDbKey(
        activeWalletPath,
        currentPassword,
        event.previousPassword,
      );
    } on IncorrectPasswordException catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.rekeyRequired,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          rekeyPreviousPasswordIncorrect: true,
          selectedWalletPath: activeWalletPath,
        ),
      );
      return;
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _safeSendErrorNotification(error, event.unlockFailedTitle);
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.rekeyRequired,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          rekeyRecoveryFailed: true,
          selectedWalletPath: activeWalletPath,
        ),
      );
      return;
    }

    // Re-run the normal unlock path now that metadata['htlcDbKey'] unwraps
    // with the current password, so both swap storage and WalletConnect open
    // with the original key and failed attempts reset to zero.
    await _onUnlockSubmitted(
      WalletUnlockSubmitted(
        password: currentPassword,
        walletPath: activeWalletPath,
        incorrectPasswordTitle: event.incorrectPasswordTitle,
        unlockFailedTitle: event.unlockFailedTitle,
        ledgerErrorTitleBuilder: event.ledgerErrorTitleBuilder,
      ),
      emit,
    );
  }

  Future<void> _safeCloseWalletFile(WalletFile walletFile) async {
    try {
      await walletFile.close();
    } on Object {
      // Best-effort cleanup when refusing to proceed after a failed reset.
    }
  }

  Future<void> _safeClearUnfinishedAttempt(String? walletPath) async {
    try {
      await _writeUnfinishedAttempt(walletPath, unfinished: false);
    } on Object catch (clearError, clearStackTrace) {
      addError(clearError, clearStackTrace);
    }
  }

  Future<void> _safeSendErrorNotification(Object error, String title) async {
    try {
      await _sendErrorNotification(error, title);
    } on Object catch (notificationError, stackTrace) {
      addError(notificationError, stackTrace);
    }
  }

  Future<void> _safeClearBiometricCredential() async {
    try {
      await _clearBiometricCredential();
    } on Object catch (clearError, stackTrace) {
      addError(clearError, stackTrace);
    }
  }

  Future<void> _safeClearWalletBackupStatus() async {
    try {
      final Future<void> Function()? override = _clearWalletBackupStatus;
      if (override != null) {
        await override();
      } else {
        await WalletBackupStore(
          prefsService: _prefsService,
          walletPathProvider: _getWalletPath,
        ).clear();
      }
    } on Object catch (clearError, stackTrace) {
      addError(clearError, stackTrace);
    }
  }

  static final Map<String, int> _unpersistedFailedAttemptsByKey =
      <String, int>{};
  static final Set<String> _unpersistedUnfinishedAttemptKeys = <String>{};
  static final Map<String, int> _globalPostAuthAuthoritativeAttemptsByKey =
      <String, int>{};
  static final Map<String, int> _globalPendingConfirmedAttemptsByKey =
      <String, int>{};
  static final Set<String> _globalPostAuthClearedUnfinishedKeys = <String>{};

  static String _failedAttemptsMemoryKey(String? walletPath) =>
      unlockFailedAttemptsStorageKey(walletPath) ?? kNumUnlockFailedAttemptsKey;

  static String _unfinishedAttemptMemoryKey(String? walletPath) =>
      unlockUnfinishedAttemptStorageKey(walletPath) ??
      kUnlockUnfinishedAttemptFallbackKey;

  /// Clears in-memory unpersisted failed-attempt high-water marks,
  /// authoritative post-authentication attempt overrides, pending confirmed
  /// attempt records, and unfinished-attempt markers for tests.
  @visibleForTesting
  static void resetUnpersistedFailedAttemptsForTesting() {
    _unpersistedFailedAttemptsByKey.clear();
    _unpersistedUnfinishedAttemptKeys.clear();
    _globalPostAuthAuthoritativeAttemptsByKey.clear();
    _globalPendingConfirmedAttemptsByKey.clear();
    _globalPostAuthClearedUnfinishedKeys.clear();
  }

  /// Moves any in-memory per-wallet unlock attempt fallback/override state
  /// from [oldPath] to [newPath] after a keystore rename succeeds.
  static void migrateInMemoryAttemptStateOnRename(
    String oldPath,
    String newPath,
  ) {
    final String? oldFailedKey = unlockFailedAttemptsStorageKey(oldPath);
    final String? newFailedKey = unlockFailedAttemptsStorageKey(newPath);
    if (oldFailedKey != null &&
        newFailedKey != null &&
        oldFailedKey != newFailedKey) {
      final int? oldUnpersisted = _unpersistedFailedAttemptsByKey.remove(
        oldFailedKey,
      );
      if (oldUnpersisted != null) {
        _unpersistedFailedAttemptsByKey[newFailedKey] = oldUnpersisted;
      }
      final int? oldAuth = _globalPostAuthAuthoritativeAttemptsByKey.remove(
        oldFailedKey,
      );
      if (oldAuth != null) {
        _globalPostAuthAuthoritativeAttemptsByKey[newFailedKey] = oldAuth;
      }
      final int? oldPendingConfirmed = _globalPendingConfirmedAttemptsByKey
          .remove(oldFailedKey);
      if (oldPendingConfirmed != null) {
        _globalPendingConfirmedAttemptsByKey[newFailedKey] =
            oldPendingConfirmed;
      }
    }
    final String? oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(oldPath);
    final String? newUnfinishedKey = unlockUnfinishedAttemptStorageKey(newPath);
    if (oldUnfinishedKey != null &&
        newUnfinishedKey != null &&
        oldUnfinishedKey != newUnfinishedKey) {
      if (_unpersistedUnfinishedAttemptKeys.remove(oldUnfinishedKey)) {
        _unpersistedUnfinishedAttemptKeys.add(newUnfinishedKey);
      }
      if (_globalPostAuthClearedUnfinishedKeys.remove(oldUnfinishedKey)) {
        _globalPostAuthClearedUnfinishedKeys.add(newUnfinishedKey);
      }
    }
  }

  /// Reads whether the last manual unlock attempt for [walletPath] was
  /// interrupted before completing.
  static bool readUnfinishedAttemptForWallet(
    String? walletPath, {
    SharedPrefsService? prefsService,
  }) {
    final String memoryKey = _unfinishedAttemptMemoryKey(walletPath);
    if (_unpersistedUnfinishedAttemptKeys.contains(memoryKey)) {
      return true;
    }
    if (_globalPostAuthClearedUnfinishedKeys.contains(memoryKey)) {
      return false;
    }
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      return false;
    }
    return prefs.get(memoryKey) == true;
  }

  /// Persists whether a manual unlock attempt is currently unfinished for
  /// [walletPath].
  static Future<void> saveUnfinishedAttemptForWallet(
    String? walletPath, {
    required bool unfinished,
    SharedPrefsService? prefsService,
  }) async {
    final String memoryKey = _unfinishedAttemptMemoryKey(walletPath);
    if (unfinished) {
      _globalPostAuthClearedUnfinishedKeys.remove(memoryKey);
    }
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      if (unfinished) {
        _unpersistedUnfinishedAttemptKeys.add(memoryKey);
      } else {
        _unpersistedUnfinishedAttemptKeys.remove(memoryKey);
        _globalPostAuthClearedUnfinishedKeys.remove(memoryKey);
      }
      return;
    }
    try {
      await prefs.put(memoryKey, unfinished ? true : null);
    } on Object {
      if (unfinished) {
        _unpersistedUnfinishedAttemptKeys.add(memoryKey);
      } else {
        _unpersistedUnfinishedAttemptKeys.remove(memoryKey);
        _globalPostAuthClearedUnfinishedKeys.add(memoryKey);
      }
      rethrow;
    }
    _unpersistedUnfinishedAttemptKeys.remove(memoryKey);
    _globalPostAuthClearedUnfinishedKeys.remove(memoryKey);
  }

  /// Reads the failed unlock attempt counter scoped to [walletPath] and keeps
  /// [kNumFailedUnlockAttempts] synchronized with the active wallet.
  ///
  /// When [migrateLegacy] is `true` and no per-wallet counter exists yet for
  /// [walletPath], migrates any non-zero legacy global
  /// [kNumUnlockFailedAttemptsKey] into this wallet's scoped key and zeroes the
  /// legacy global key so it cannot bleed into other wallets.
  static int readFailedAttemptsForWallet(
    String? walletPath, {
    SharedPrefsService? prefsService,
    bool migrateLegacy = false,
  }) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final int? authoritative =
        _globalPostAuthAuthoritativeAttemptsByKey[memoryKey];
    if (authoritative != null) {
      kNumFailedUnlockAttempts = authoritative;
      return authoritative;
    }
    final int unpersisted = _unpersistedFailedAttemptsByKey[memoryKey] ?? 0;
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      final int count = math.max(kNumFailedUnlockAttempts ?? 0, unpersisted);
      kNumFailedUnlockAttempts = count;
      return count;
    }
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (scopedKey != null) {
      final Object? scopedRaw = prefs.get(scopedKey);
      if (scopedRaw is int) {
        final int stored = scopedRaw < 0 ? 0 : scopedRaw;
        final int count = math.max(stored, unpersisted);
        kNumFailedUnlockAttempts = count;
        return count;
      }
      if (migrateLegacy) {
        final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
        if (legacyRaw is int && legacyRaw > 0) {
          final int count = math.max(legacyRaw, unpersisted);
          kNumFailedUnlockAttempts = count;
          unawaited(_migrateLegacyFailedAttempts(prefs, scopedKey, count));
          return count;
        }
      }
      kNumFailedUnlockAttempts = unpersisted;
      return unpersisted;
    }
    final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
    final int stored = legacyRaw is int && legacyRaw > 0 ? legacyRaw : 0;
    final int count = math.max(stored, unpersisted);
    kNumFailedUnlockAttempts = count;
    return count;
  }

  /// Loads, migrates (if needed), and synchronizes [kNumFailedUnlockAttempts]
  /// for [walletPath] during startup initialization.
  static Future<int> syncFailedAttemptsForWallet(
    String? walletPath, {
    SharedPrefsService? prefsService,
  }) async {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final int? authoritative =
        _globalPostAuthAuthoritativeAttemptsByKey[memoryKey];
    if (authoritative != null) {
      kNumFailedUnlockAttempts = authoritative;
      return authoritative;
    }
    final int unpersisted = _unpersistedFailedAttemptsByKey[memoryKey] ?? 0;
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      kNumFailedUnlockAttempts = unpersisted;
      return unpersisted;
    }
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (scopedKey != null) {
      final Object? scopedRaw = prefs.get(scopedKey);
      if (scopedRaw is int) {
        final int stored = scopedRaw < 0 ? 0 : scopedRaw;
        final int count = math.max(stored, unpersisted);
        kNumFailedUnlockAttempts = count;
        return count;
      }
      final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
      if (legacyRaw is int && legacyRaw > 0) {
        final int count = math.max(legacyRaw, unpersisted);
        await prefs.put(scopedKey, count);
        _unpersistedFailedAttemptsByKey.remove(memoryKey);
        await prefs.put(kNumUnlockFailedAttemptsKey, 0);
        kNumFailedUnlockAttempts = count;
        return count;
      }
      kNumFailedUnlockAttempts = unpersisted;
      return unpersisted;
    }
    final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
    if (legacyRaw == null) {
      if (unpersisted == 0) {
        await prefs.put(kNumUnlockFailedAttemptsKey, 0);
      }
      kNumFailedUnlockAttempts = unpersisted;
      return unpersisted;
    }
    final int stored = legacyRaw is int && legacyRaw > 0 ? legacyRaw : 0;
    final int count = math.max(stored, unpersisted);
    kNumFailedUnlockAttempts = count;
    return count;
  }

  /// Persists [numAttempts] exclusively for [walletPath] and synchronizes
  /// [kNumFailedUnlockAttempts] with the active wallet.
  ///
  /// If persisting to [SharedPrefsService] fails for a positive attempt count,
  /// retains either the authoritative post-authentication count (when a prior
  /// post-auth reset is still unpersisted) or the high-water mark in
  /// [_unpersistedFailedAttemptsByKey] so subsequent reads can never regress.
  static Future<void> saveFailedAttemptsForWallet(
    String? walletPath,
    int numAttempts, {
    SharedPrefsService? prefsService,
  }) async {
    final int sanitized = numAttempts < 0 ? 0 : numAttempts;
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      if (_globalPostAuthAuthoritativeAttemptsByKey.containsKey(memoryKey)) {
        _globalPostAuthAuthoritativeAttemptsByKey[memoryKey] = sanitized;
        kNumFailedUnlockAttempts = sanitized;
      } else if (sanitized > 0) {
        final int highWater = math.max(
          _unpersistedFailedAttemptsByKey[memoryKey] ?? 0,
          sanitized,
        );
        _unpersistedFailedAttemptsByKey[memoryKey] = highWater;
        kNumFailedUnlockAttempts = highWater;
      } else {
        _unpersistedFailedAttemptsByKey.remove(memoryKey);
        _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
        kNumFailedUnlockAttempts = 0;
      }
      return;
    }
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (scopedKey != null) {
      try {
        await prefs.put(scopedKey, sanitized);
      } on Object {
        if (_globalPostAuthAuthoritativeAttemptsByKey.containsKey(memoryKey)) {
          _globalPostAuthAuthoritativeAttemptsByKey[memoryKey] = sanitized;
          kNumFailedUnlockAttempts = sanitized;
        } else if (sanitized > 0) {
          final int highWater = math.max(
            _unpersistedFailedAttemptsByKey[memoryKey] ?? 0,
            sanitized,
          );
          _unpersistedFailedAttemptsByKey[memoryKey] = highWater;
          kNumFailedUnlockAttempts = highWater;
        }
        rethrow;
      }
      _unpersistedFailedAttemptsByKey.remove(memoryKey);
      _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
      _globalPendingConfirmedAttemptsByKey.remove(memoryKey);
      kNumFailedUnlockAttempts = sanitized;
      final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
      if (legacyRaw is int && legacyRaw != 0) {
        await prefs.put(kNumUnlockFailedAttemptsKey, 0);
      }
    } else {
      try {
        await prefs.put(kNumUnlockFailedAttemptsKey, sanitized);
      } on Object {
        if (_globalPostAuthAuthoritativeAttemptsByKey.containsKey(memoryKey)) {
          _globalPostAuthAuthoritativeAttemptsByKey[memoryKey] = sanitized;
          kNumFailedUnlockAttempts = sanitized;
        } else if (sanitized > 0) {
          final int highWater = math.max(
            _unpersistedFailedAttemptsByKey[memoryKey] ?? 0,
            sanitized,
          );
          _unpersistedFailedAttemptsByKey[memoryKey] = highWater;
          kNumFailedUnlockAttempts = highWater;
        }
        rethrow;
      }
      _unpersistedFailedAttemptsByKey.remove(memoryKey);
      _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
      _globalPendingConfirmedAttemptsByKey.remove(memoryKey);
      kNumFailedUnlockAttempts = sanitized;
    }
  }

  /// Clears any persisted failed unlock attempt counter, unfinished attempt
  /// marker, and in-memory fallback/override state for [walletPath].
  static Future<void> clearFailedAttemptsForWallet(
    String? walletPath, {
    SharedPrefsService? prefsService,
  }) async {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final String unfinishedKey = _unfinishedAttemptMemoryKey(walletPath);
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (prefs == null || scopedKey == null) {
      _unpersistedFailedAttemptsByKey.remove(memoryKey);
      _unpersistedUnfinishedAttemptKeys.remove(unfinishedKey);
      _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
      _globalPendingConfirmedAttemptsByKey.remove(memoryKey);
      _globalPostAuthClearedUnfinishedKeys.remove(unfinishedKey);
      if (WalletUtils.isSameWalletPath(walletPath, kWalletPath)) {
        kNumFailedUnlockAttempts = 0;
      }
      return;
    }
    await prefs.put(scopedKey, null);
    final String? scopedUnfinishedKey = unlockUnfinishedAttemptStorageKey(
      walletPath,
    );
    if (scopedUnfinishedKey != null) {
      await prefs.put(scopedUnfinishedKey, null);
    }
    _unpersistedFailedAttemptsByKey.remove(memoryKey);
    _unpersistedUnfinishedAttemptKeys.remove(unfinishedKey);
    _globalPostAuthAuthoritativeAttemptsByKey.remove(memoryKey);
    _globalPendingConfirmedAttemptsByKey.remove(memoryKey);
    _globalPostAuthClearedUnfinishedKeys.remove(unfinishedKey);
    if (WalletUtils.isSameWalletPath(walletPath, kWalletPath)) {
      kNumFailedUnlockAttempts = 0;
    }
  }

  static Future<void> _migrateLegacyFailedAttempts(
    SharedPrefsService prefs,
    String scopedKey,
    int legacyCount,
  ) async {
    try {
      await prefs.put(scopedKey, legacyCount);
      final int? unpersisted = _unpersistedFailedAttemptsByKey[scopedKey];
      if (unpersisted != null && legacyCount >= unpersisted) {
        _unpersistedFailedAttemptsByKey.remove(scopedKey);
      }
      await prefs.put(kNumUnlockFailedAttemptsKey, 0);
    } on Object {
      // Best-effort legacy counter migration.
    }
  }

  static Future<void> _defaultClearBiometricCredential() async {
    if (sl.isRegistered<MobileAuthService>()) {
      await sl<MobileAuthService>().clearStoredCredential();
    }
  }

  static int _computeRemainingAttempts({
    required int limit,
    required int failedAttempts,
  }) {
    if (limit <= 0) {
      return 0;
    }
    final int remaining = limit - failedAttempts;
    return remaining < 0 ? 0 : remaining;
  }

  static String? _defaultGetWalletPath() => kWalletPath;

  static Future<void> _defaultSetWalletFile(WalletFile walletFile) =>
      WalletUtils.setWalletFile(walletFile);

  static bool _defaultIsWalletInitCompleted() => kWalletInitCompleted;

  static int _defaultGetAutoEraseWalletLimit() {
    if (kAutoEraseWalletEnabled == false) {
      return 0;
    }
    return (kAutoEraseWalletLimit ?? kAutoEraseNumAttemptsDefault).toInt();
  }

  static void _defaultFetchBalances() {
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  static bool _isWalletFileClosed(WalletFile walletFile) {
    try {
      return walletFile.isClosed;
    } on Object {
      return false;
    }
  }

  static Future<void> _defaultUnlockWeb3WalletSession(
    List<int> cipherKey,
    String walletPath, {
    bool Function()? isSessionStillValid,
  }) async {
    try {
      await InitUtils.unlockWeb3WalletForActiveSession(
        cipherKey,
        walletPath: walletPath,
        isSessionStillValid: isSessionStillValid,
      );
    } on WalletSessionCancelledException {
      rethrow;
    } on Object {
      // Best-effort re-unlock when an isolated unit test registers an unstubbed
      // mock IWeb3WalletService.
    }
  }
}
