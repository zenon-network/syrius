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

/// Computes the per-wallet [SharedPrefsService] key for failed unlock attempts,
/// scoped by wallet filename (`path.basename(walletPath)`) so distinct wallets
/// never share auto-erase counters and iOS sandbox container UUID rotations
/// remain transparent.
///
/// Returns `null` when [walletPath] is null or empty.
String? unlockFailedAttemptsStorageKey(String? walletPath) {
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
  return '$kUnlockFailedAttemptsStorageKeyPrefix$fileName';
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
    this._initWalletAfterDecryption,
    String? Function()? getWalletPath,
    Future<void> Function(String walletPath)? selectWalletPath,
    FutureOr<void> Function(WalletFile walletFile)? setWalletFile,
    bool Function()? isWalletInitCompleted,
    int Function()? getNumFailedAttempts,
    Future<void> Function(int numAttempts)? saveNumFailedAttempts,
    int Function()? getAutoEraseWalletLimit,
    void Function()? onFetchBalances,
    Future<void> Function()? onCatchUpAutoReceive,
    Future<void> Function(Object error, String title)? sendErrorNotification,
    Future<void> Function()? clearBiometricCredential,
    this._clearWalletBackupStatus,
    this._capabilities,
    this._getWalletDirectory,
    this._fileExists,
    SharedPrefsService? prefsService,
  }) : _decryptWallet = decryptWallet ?? WalletUtils.decryptWalletFile,
       _getWalletPath = getWalletPath ?? _defaultGetWalletPath,
       _selectWalletPath = selectWalletPath ?? WalletUtils.selectWalletPath,
       _setWalletFile = setWalletFile ?? _defaultSetWalletFile,
       _isWalletInitCompleted =
           isWalletInitCompleted ?? _defaultIsWalletInitCompleted,
       _getNumFailedAttemptsOverride = getNumFailedAttempts,
       _saveNumFailedAttemptsOverride = saveNumFailedAttempts,
       _getAutoEraseWalletLimit =
           getAutoEraseWalletLimit ?? _defaultGetAutoEraseWalletLimit,
       _onFetchBalances = onFetchBalances ?? _defaultFetchBalances,
       _onCatchUpAutoReceive =
           onCatchUpAutoReceive ?? NodeUtils.catchUpAutoReceiveAfterUnlock,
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
           selectedWalletPath: (getWalletPath ?? _defaultGetWalletPath)(),
         ),
       ) {
    on<WalletUnlockEvent>(_onEvent, transformer: droppable());
  }

  final Future<void> Function(String password) _afterUnlockCallback;
  final void Function() _afterInitCallback;
  final Future<WalletFile> Function(String walletPath, String password)
  _decryptWallet;
  final Future<void> Function(List<int> cipherKey)? _initWalletAfterDecryption;
  final String? Function() _getWalletPath;
  final Future<void> Function(String walletPath) _selectWalletPath;
  final FutureOr<void> Function(WalletFile walletFile) _setWalletFile;
  final bool Function() _isWalletInitCompleted;
  final int Function()? _getNumFailedAttemptsOverride;
  final Future<void> Function(int numAttempts)? _saveNumFailedAttemptsOverride;
  final int Function() _getAutoEraseWalletLimit;
  final void Function() _onFetchBalances;
  final Future<void> Function() _onCatchUpAutoReceive;
  final Future<void> Function(Object error, String title)
  _sendErrorNotification;
  final Future<void> Function() _clearBiometricCredential;
  final Future<void> Function()? _clearWalletBackupStatus;
  final PlatformCapabilities? _capabilities;
  final Directory Function()? _getWalletDirectory;
  final bool Function(String candidatePath)? _fileExists;
  final SharedPrefsService? _prefsService;
  final Set<String> _pendingAuthenticatedResetKeys = <String>{};

  bool _hasPendingAuthenticatedReset(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    return _pendingAuthenticatedResetKeys.contains(memoryKey) ||
        (_saveNumFailedAttemptsOverride == null &&
            _globalPendingAuthenticatedResetKeys.contains(memoryKey));
  }

  void _markPendingAuthenticatedReset(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _pendingAuthenticatedResetKeys.add(memoryKey);
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPendingAuthenticatedResetKeys.add(memoryKey);
    }
  }

  void _clearPendingAuthenticatedReset(String? walletPath) {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    _pendingAuthenticatedResetKeys.remove(memoryKey);
    if (_saveNumFailedAttemptsOverride == null) {
      _globalPendingAuthenticatedResetKeys.remove(memoryKey);
    }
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

  Future<void> _onEvent(
    WalletUnlockEvent event,
    Emitter<WalletUnlockState> emit,
  ) async {
    switch (event) {
      case WalletUnlockSubmitted():
        await _onUnlockSubmitted(event, emit);
      case WalletUnlockWalletChanged():
        _onWalletChanged(event, emit);
      case WalletUnlockWalletSelected():
        await _onWalletSelected(event, emit);
    }
  }

  void _onWalletChanged(
    WalletUnlockWalletChanged event,
    Emitter<WalletUnlockState> emit,
  ) {
    if (state.isBusy || state.status == WalletUnlockStatus.autoEraseTriggered) {
      return;
    }
    final String? currentPath = _getWalletPath();
    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int failedAttempts = _hasPendingAuthenticatedReset(currentPath)
        ? 0
        : _readNumFailedAttempts(currentPath);
    final int remainingAttempts = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: failedAttempts,
    );
    if (state.status != WalletUnlockStatus.initial ||
        remainingAttempts != state.remainingAttempts ||
        autoEraseEnabled != state.autoEraseEnabled ||
        currentPath != state.selectedWalletPath) {
      emit(
        WalletUnlockState(
          remainingAttempts: remainingAttempts,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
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
    emit(
      WalletUnlockState(
        status: WalletUnlockStatus.switching,
        remainingAttempts: state.remainingAttempts,
        autoEraseEnabled: state.autoEraseEnabled,
        nonce: state.nonce + 1,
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

    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int attempts = _hasPendingAuthenticatedReset(resolvedWalletPath)
        ? 0
        : _readNumFailedAttempts(resolvedWalletPath);
    emit(
      WalletUnlockState(
        remainingAttempts: _computeRemainingAttempts(
          limit: limit,
          failedAttempts: attempts,
        ),
        autoEraseEnabled: autoEraseEnabled,
        nonce: state.nonce + 1,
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
    if (_hasPendingAuthenticatedReset(targetWalletPath)) {
      try {
        await _writeNumFailedAttempts(targetWalletPath, 0);
        _clearPendingAuthenticatedReset(targetWalletPath);
      } on Object catch (resetError, resetStackTrace) {
        addError(resetError, resetStackTrace);
      }
    }
    final int currentAttempts = _hasPendingAuthenticatedReset(targetWalletPath)
        ? 0
        : _readNumFailedAttempts(targetWalletPath);
    final int currentRemaining = _computeRemainingAttempts(
      limit: limit,
      failedAttempts: currentAttempts,
    );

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

    emit(
      WalletUnlockState(
        status: WalletUnlockStatus.decrypting,
        remainingAttempts: currentRemaining,
        autoEraseEnabled: autoEraseEnabled,
        nonce: state.nonce + 1,
        selectedWalletPath: targetWalletPath,
      ),
    );

    final int tentativeAttempts = currentAttempts + 1;
    bool preIncrementedAttempts = false;
    bool attemptsResetPersisted = false;
    Object? postAuthResetError;
    StackTrace? postAuthResetStackTrace;

    try {
      final String? rawWalletPath = targetWalletPath;
      if (rawWalletPath == null) {
        throw StateError('Wallet path is not initialized');
      }
      final String walletPath = _resolveWalletPathForDecryption(rawWalletPath);

      // Fail closed: persist the incremented failed-attempt counter BEFORE
      // running key derivation/decryption so killing the process mid-attempt or
      // during notification cannot skip the increment.
      if (!event.fromBiometrics) {
        preIncrementedAttempts = true;
        try {
          await _writeNumFailedAttempts(targetWalletPath, tentativeAttempts);
        } on Object catch (persistError, persistStackTrace) {
          addError(persistError, persistStackTrace);
        }
      }

      final WalletFile walletFile = await _decryptWallet(
        walletPath,
        event.password,
      );
      preIncrementedAttempts = false;

      // Password authentication succeeded; immediately clear the persisted
      // failed-attempt counter before post-decryption initialization so an
      // unrelated initialization or I/O failure never retains the pre-decrypt
      // increment or advances auto-erase.
      try {
        await _writeNumFailedAttempts(walletPath, 0);
        _clearPendingAuthenticatedReset(walletPath);
        if (targetWalletPath != walletPath &&
            unlockFailedAttemptsStorageKey(targetWalletPath) !=
                unlockFailedAttemptsStorageKey(walletPath)) {
          await _writeNumFailedAttempts(targetWalletPath, 0);
          _clearPendingAuthenticatedReset(targetWalletPath);
        }
        attemptsResetPersisted = true;
      } on Object catch (resetError, resetStackTrace) {
        _markPendingAuthenticatedReset(walletPath);
        _markPendingAuthenticatedReset(targetWalletPath);
        postAuthResetError = resetError;
        postAuthResetStackTrace = resetStackTrace;
      }

      await _setWalletFile(walletFile);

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
        await _afterUnlockCallback(event.password);
        unawaited(_onCatchUpAutoReceive());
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
            selectedWalletPath: targetWalletPath,
          ),
        );
        return;
      }
      final int updatedAttempts = tentativeAttempts;
      _clearPendingAuthenticatedReset(targetWalletPath);
      if (!preIncrementedAttempts) {
        try {
          await _writeNumFailedAttempts(targetWalletPath, updatedAttempts);
        } on Object catch (persistError, persistStackTrace) {
          addError(persistError, persistStackTrace);
        }
      }
      final int remaining = _computeRemainingAttempts(
        limit: limit,
        failedAttempts: updatedAttempts,
      );
      await _safeSendErrorNotification(error, event.incorrectPasswordTitle);
      if (autoEraseEnabled && updatedAttempts >= limit) {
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
      } else {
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
      if (preIncrementedAttempts) {
        await _safeRollbackFailedAttempts(targetWalletPath, currentAttempts);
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
      if (preIncrementedAttempts) {
        await _safeRollbackFailedAttempts(targetWalletPath, currentAttempts);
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
      if (preIncrementedAttempts) {
        await _safeRollbackFailedAttempts(targetWalletPath, currentAttempts);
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

  Future<void> _safeRollbackFailedAttempts(
    String? walletPath,
    int previousAttempts,
  ) async {
    try {
      await _writeNumFailedAttempts(walletPath, previousAttempts);
    } on Object catch (rollbackError, rollbackStackTrace) {
      addError(rollbackError, rollbackStackTrace);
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
  static final Set<String> _globalPendingAuthenticatedResetKeys = <String>{};

  static String _failedAttemptsMemoryKey(String? walletPath) =>
      unlockFailedAttemptsStorageKey(walletPath) ?? kNumUnlockFailedAttemptsKey;

  /// Clears in-memory unpersisted failed-attempt high-water marks for tests.
  @visibleForTesting
  static void resetUnpersistedFailedAttemptsForTesting() {
    _unpersistedFailedAttemptsByKey.clear();
    _globalPendingAuthenticatedResetKeys.clear();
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
  /// retains the high-water mark in [_unpersistedFailedAttemptsByKey] so
  /// subsequent reads can never lower the active failed-attempt count.
  static Future<void> saveFailedAttemptsForWallet(
    String? walletPath,
    int numAttempts, {
    SharedPrefsService? prefsService,
  }) async {
    final int sanitized = numAttempts < 0 ? 0 : numAttempts;
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    if (prefs == null) {
      if (sanitized > 0) {
        final int highWater = math.max(
          _unpersistedFailedAttemptsByKey[memoryKey] ?? 0,
          sanitized,
        );
        _unpersistedFailedAttemptsByKey[memoryKey] = highWater;
        kNumFailedUnlockAttempts = highWater;
      } else {
        _unpersistedFailedAttemptsByKey.remove(memoryKey);
        kNumFailedUnlockAttempts = 0;
      }
      return;
    }
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (scopedKey != null) {
      try {
        await prefs.put(scopedKey, sanitized);
      } on Object {
        if (sanitized > 0) {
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
      if (sanitized == 0) {
        _globalPendingAuthenticatedResetKeys.remove(memoryKey);
      }
      kNumFailedUnlockAttempts = sanitized;
      final Object? legacyRaw = prefs.get(kNumUnlockFailedAttemptsKey);
      if (legacyRaw is int && legacyRaw != 0) {
        await prefs.put(kNumUnlockFailedAttemptsKey, 0);
      }
    } else {
      try {
        await prefs.put(kNumUnlockFailedAttemptsKey, sanitized);
      } on Object {
        if (sanitized > 0) {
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
      if (sanitized == 0) {
        _globalPendingAuthenticatedResetKeys.remove(memoryKey);
      }
      kNumFailedUnlockAttempts = sanitized;
    }
  }

  /// Clears any persisted failed unlock attempt counter for [walletPath].
  static Future<void> clearFailedAttemptsForWallet(
    String? walletPath, {
    SharedPrefsService? prefsService,
  }) async {
    final String memoryKey = _failedAttemptsMemoryKey(walletPath);
    final SharedPrefsService? prefs = prefsService ?? sharedPrefsService;
    final String? scopedKey = unlockFailedAttemptsStorageKey(walletPath);
    if (prefs == null || scopedKey == null) {
      _unpersistedFailedAttemptsByKey.remove(memoryKey);
      _globalPendingAuthenticatedResetKeys.remove(memoryKey);
      if (WalletUtils.isSameWalletPath(walletPath, kWalletPath)) {
        kNumFailedUnlockAttempts = 0;
      }
      return;
    }
    await prefs.put(scopedKey, null);
    _unpersistedFailedAttemptsByKey.remove(memoryKey);
    _globalPendingAuthenticatedResetKeys.remove(memoryKey);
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
}
