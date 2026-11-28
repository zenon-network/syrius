import 'dart:async';
import 'dart:convert';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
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

/// BLoC handling wallet decryption, first-time initialization, failed-attempt
/// tracking, and auto-erase enforcement on the lock screen.
class WalletUnlockBloc extends Bloc<WalletUnlockEvent, WalletUnlockState> {
  /// Creates a [WalletUnlockBloc].
  WalletUnlockBloc({
    required this._afterUnlockCallback,
    required this._afterInitCallback,
    Future<WalletFile> Function(String walletPath, String password)?
    decryptWallet,
    Future<void> Function(List<int> cipherKey)? initWalletAfterDecryption,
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
  }) : _decryptWallet = decryptWallet ?? WalletUtils.decryptWalletFile,
       _initWalletAfterDecryption =
           initWalletAfterDecryption ?? InitUtils.initWalletAfterDecryption,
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
                 (() => WalletUtils.getFailedUnlockAttemptsForWallet(
                   (getWalletPath ?? _defaultGetWalletPath)(),
                 )))(),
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
  final Future<void> Function(List<int> cipherKey) _initWalletAfterDecryption;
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

  int _readNumFailedAttempts(String? walletPath) {
    final int Function()? override = _getNumFailedAttemptsOverride;
    if (override != null) {
      return override();
    }
    return WalletUtils.getFailedUnlockAttemptsForWallet(walletPath);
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
    await WalletUtils.saveFailedUnlockAttemptsForWallet(
      walletPath,
      numAttempts,
    );
  }

  Future<void> _onEvent(
    WalletUnlockEvent event,
    Emitter<WalletUnlockState> emit,
  ) async {
    switch (event) {
      case WalletUnlockSubmitted():
        await _onUnlockSubmitted(event, emit);
      case WalletUnlockWalletSelected():
        await _onWalletSelected(event, emit);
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
    final int attempts = _readNumFailedAttempts(resolvedWalletPath);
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
        p.normalize(event.walletPath!) != p.normalize(activeWalletPath)) {
      return;
    }
    final String? targetWalletPath =
        event.walletPath ?? _getWalletPath() ?? state.selectedWalletPath;

    final int limit = _getAutoEraseWalletLimit();
    final bool autoEraseEnabled = limit > 0;
    final int currentAttempts = _readNumFailedAttempts(targetWalletPath);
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
        selectedWalletPath: targetWalletPath,
      ),
    );

    try {
      final String? walletPath = targetWalletPath;
      if (walletPath == null) {
        throw StateError('Wallet path is not initialized');
      }

      final WalletFile walletFile = await _decryptWallet(
        walletPath,
        event.password,
      );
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
        await _initWalletAfterDecryption(
          Crypto.digest(utf8.encode(event.password)),
        );
        _onFetchBalances();
        _afterInitCallback();
        await _writeNumFailedAttempts(walletPath, 0);
      } else {
        await _writeNumFailedAttempts(walletPath, 0);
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
      await _safeSendErrorNotification(error, event.incorrectPasswordTitle);
      final int updatedAttempts = currentAttempts + 1;
      try {
        await _writeNumFailedAttempts(targetWalletPath, updatedAttempts);
      } on Object catch (persistError, persistStackTrace) {
        addError(persistError, persistStackTrace);
      }
      final int remaining = _computeRemainingAttempts(
        limit: limit,
        failedAttempts: updatedAttempts,
      );
      if (autoEraseEnabled && updatedAttempts >= limit) {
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
    } on LedgerError catch (error, stackTrace) {
      addError(error, stackTrace);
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
      await _safeSendErrorNotification(error, event.unlockFailedTitle);
      emit(
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: currentRemaining,
          autoEraseEnabled: autoEraseEnabled,
          nonce: state.nonce + 1,
          selectedWalletPath: targetWalletPath,
        ),
      );
    }
  }

  Future<void> _safeSendErrorNotification(Object error, String title) async {
    try {
      await _sendErrorNotification(error, title);
    } on Object catch (notificationError, stackTrace) {
      addError(notificationError, stackTrace);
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
