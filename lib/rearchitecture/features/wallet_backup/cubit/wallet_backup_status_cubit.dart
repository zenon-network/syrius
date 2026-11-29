import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pending_transactions/pending_transactions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'wallet_backup_status_state.dart';

/// Tracks progressive balance-triggered recovery phrase backup state for the
/// active wallet.
///
/// Combines persisted per-wallet status from [WalletBackupStore] with live
/// balance snapshots across all derived addresses ([MultipleBalanceBloc]) and
/// incoming unreceived transactions ([PendingTransactionsBloc]).
class WalletBackupStatusCubit extends Cubit<WalletBackupStatusState> {
  /// Creates a [WalletBackupStatusCubit].
  WalletBackupStatusCubit({
    WalletBackupStore? store,
    MultipleBalanceBloc? multipleBalanceBloc,
    PendingTransactionsBloc? pendingTransactionsBloc,
    bool Function()? isHardwareWalletProvider,
    DateTime Function()? now,
  }) : _store = store ?? WalletBackupStore(),
       _isHardwareWalletProvider =
           isHardwareWalletProvider ?? _defaultIsHardwareWallet,
       _now = now ?? DateTime.now,
       _hasNonZeroBalance = hasAnyNonZeroWalletBalance(
         multipleBalanceBloc?.state.data,
       ),
       _hasPendingIncoming = hasAnyPendingIncomingTransactions(
         pendingTransactionsBloc?.state.data,
       ),
       super(
         _computeState(
           store: store ?? WalletBackupStore(),
           hasNonZeroBalance: hasAnyNonZeroWalletBalance(
             multipleBalanceBloc?.state.data,
           ),
           hasPendingIncoming: hasAnyPendingIncomingTransactions(
             pendingTransactionsBloc?.state.data,
           ),
           isHardwareWallet:
               (isHardwareWalletProvider ?? _defaultIsHardwareWallet)(),
           now: (now ?? DateTime.now)(),
         ),
       ) {
    if (multipleBalanceBloc != null) {
      _balanceSubscription = multipleBalanceBloc.stream.listen((
        MultipleBalanceState balanceState,
      ) {
        updateBalances(balanceState.data);
      });
    }
    if (pendingTransactionsBloc != null) {
      _pendingSubscription = pendingTransactionsBloc.stream.listen((
        InfiniteListState<AccountBlock> pendingState,
      ) {
        updatePendingTransactions(pendingState.data);
      });
    }
  }

  final WalletBackupStore _store;
  final bool Function() _isHardwareWalletProvider;
  final DateTime Function() _now;

  bool _hasNonZeroBalance;
  bool _hasPendingIncoming;
  StreamSubscription<MultipleBalanceState>? _balanceSubscription;
  StreamSubscription<InfiniteListState<AccountBlock>>? _pendingSubscription;

  static bool _defaultIsHardwareWallet() =>
      kWalletFile?.isHardwareWallet ?? false;

  static WalletBackupStatusState _computeState({
    required WalletBackupStore store,
    required bool hasNonZeroBalance,
    required bool hasPendingIncoming,
    required bool isHardwareWallet,
    required DateTime now,
  }) {
    final WalletBackupRecord? record = store.read();
    // Missing record defaults to backed up so legacy/desktop wallets do not
    // display false unbacked warnings.
    final bool isBackedUp = record?.isBackedUp ?? true;
    final DateTime? snoozedUntil = record?.snoozedUntil;
    final bool hasFundsOrPending = hasNonZeroBalance || hasPendingIncoming;
    final BackupUrgency urgency = computeBackupUrgency(
      isBackedUp: isBackedUp,
      hasNonZeroBalance: hasFundsOrPending,
      isHardwareWallet: isHardwareWallet,
      snoozedUntil: snoozedUntil,
      now: now,
    );
    return WalletBackupStatusState(
      isBackedUp: isBackedUp,
      hasNonZeroBalance: hasNonZeroBalance,
      hasPendingIncoming: hasPendingIncoming,
      isHardwareWallet: isHardwareWallet,
      snoozedUntil: snoozedUntil,
      firstReceivePromptShown: record?.firstReceivePromptShown ?? false,
      urgency: urgency,
    );
  }

  /// Re-reads persisted backup status and recomputes [BackupUrgency] using
  /// [now] (or the configured clock).
  void refresh({DateTime? now}) {
    if (isClosed) {
      return;
    }
    emit(
      _computeState(
        store: _store,
        hasNonZeroBalance: _hasNonZeroBalance,
        hasPendingIncoming: _hasPendingIncoming,
        isHardwareWallet: _isHardwareWalletProvider(),
        now: now ?? _now(),
      ),
    );
  }

  /// Updates the known balances across all derived addresses and recomputes
  /// backup urgency.
  void updateBalances(Map<String, AccountInfo>? balancesByAddress) {
    _hasNonZeroBalance = hasAnyNonZeroWalletBalance(balancesByAddress);
    refresh();
  }

  /// Updates the known pending incoming transactions and recomputes backup
  /// urgency.
  void updatePendingTransactions(List<AccountBlock>? pendingBlocks) {
    _hasPendingIncoming = hasAnyPendingIncomingTransactions(pendingBlocks);
    refresh();
  }

  /// Marks the active wallet as newly created and not yet backed up.
  Future<void> markCreatedUnbacked({DateTime? createdAt}) async {
    await _store.markCreatedUnbacked(createdAt: createdAt ?? _now());
    refresh();
  }

  /// Marks the active wallet as backed up after recovery phrase verification
  /// or encrypted Seed Vault export succeeds.
  Future<void> markBackedUp() async {
    await _store.markBackedUp();
    refresh();
  }

  /// Temporarily snoozes critical backup escalation for [duration] (defaults
  /// to 24 hours). Escalates back to [BackupUrgency.criticalFunded] once the
  /// snooze window expires.
  Future<void> snooze({Duration duration = const Duration(hours: 24)}) async {
    final DateTime currentNow = _now();
    await _store.snooze(duration: duration, now: currentNow);
    refresh(now: currentNow);
  }

  /// Records that the non-blocking first-receive tip has been shown.
  Future<void> markFirstReceivePromptShown() async {
    await _store.markFirstReceivePromptShown();
    refresh();
  }

  /// Clears persisted backup metadata for the active wallet.
  Future<void> clear() async {
    await _store.clear();
    refresh();
  }

  @override
  Future<void> close() async {
    await _balanceSubscription?.cancel();
    await _pendingSubscription?.cancel();
    await super.close();
  }
}
