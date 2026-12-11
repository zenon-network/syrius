import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pending_transactions/pending_transactions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'wallet_backup_status_state.dart';

/// Tracks progressive balance-triggered recovery phrase backup state for the
/// active wallet.
///
/// Combines persisted per-wallet status from [WalletBackupStore] (with a
/// fail-closed fallback to keystore `mobileDeferredBackup` metadata when no
/// SharedPrefs record exists) with live balance snapshots across all derived
/// addresses ([MultipleBalanceBloc]) and incoming unreceived transactions
/// across all derived addresses.
class WalletBackupStatusCubit extends Cubit<WalletBackupStatusState> {
  /// Creates a [WalletBackupStatusCubit].
  WalletBackupStatusCubit({
    WalletBackupStore? store,
    MultipleBalanceBloc? multipleBalanceBloc,
    PendingTransactionsBloc? pendingTransactionsBloc,
    bool Function()? isHardwareWalletProvider,
    DateTime Function()? now,
    this._readWalletFileEntry,
    Iterable<String?> Function()? derivedAddressesProvider,
    Future<bool> Function(List<String> addresses)?
    checkPendingIncomingForAddresses,
  }) : _store = store ?? WalletBackupStore(),
       _isHardwareWalletProvider =
           isHardwareWalletProvider ?? _defaultIsHardwareWallet,
       _now = now ?? DateTime.now,
       _derivedAddressesProvider =
           derivedAddressesProvider ?? _defaultDerivedAddresses,
       _checkPendingIncomingForAddresses =
           checkPendingIncomingForAddresses ??
           _defaultCheckPendingIncomingForAddresses,
       _hasNonZeroBalance = hasAnyNonZeroWalletBalance(
         multipleBalanceBloc?.state.data,
       ),
       _hasPendingIncomingSelected = hasAnyPendingIncomingTransactions(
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
    _scheduleSnoozeExpiryTimer(state, _now());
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
    if (_store.read() == null) {
      unawaited(_hydrateDeferredBackupMetadata());
    }
    if (!state.isBackedUp && !state.isHardwareWallet) {
      unawaited(checkPendingIncomingAcrossDerivedAddresses());
    }
  }

  final WalletBackupStore _store;
  final bool Function() _isHardwareWalletProvider;
  final DateTime Function() _now;
  final Future<WalletFileEntry?> Function(String walletPath)?
  _readWalletFileEntry;
  final Iterable<String?> Function() _derivedAddressesProvider;
  final Future<bool> Function(List<String> addresses)
  _checkPendingIncomingForAddresses;

  bool _hasNonZeroBalance;
  bool _hasPendingIncomingSelected;
  bool _hasPendingIncomingDerived = false;
  String? _metadataCheckedPath;
  bool? _metadataMobileDeferredBackup;
  int _metadataProbeGeneration = 0;
  int _pendingProbeGeneration = 0;
  Timer? _snoozeExpiryTimer;
  StreamSubscription<MultipleBalanceState>? _balanceSubscription;
  StreamSubscription<InfiniteListState<AccountBlock>>? _pendingSubscription;

  bool get _hasPendingIncoming =>
      _hasPendingIncomingSelected || _hasPendingIncomingDerived;

  static bool _defaultIsHardwareWallet() =>
      kWalletFile?.isHardwareWallet ?? false;

  static Iterable<String?> _defaultDerivedAddresses() => kDefaultAddressList;

  static Future<bool> _defaultCheckPendingIncomingForAddresses(
    List<String> addresses,
  ) async {
    final Zenon? client = zenon;
    if (client == null || addresses.isEmpty) {
      return false;
    }
    try {
      if (client.wsClient.status() != WebsocketStatus.running) {
        return false;
      }
      const int maxConcurrency = 6;
      final List<String> trimmedAddresses = addresses
          .map((String rawAddress) => rawAddress.trim())
          .where((String trimmed) => trimmed.isNotEmpty)
          .toList(growable: false);
      for (
        int start = 0;
        start < trimmedAddresses.length;
        start += maxConcurrency
      ) {
        final int end = start + maxConcurrency < trimmedAddresses.length
            ? start + maxConcurrency
            : trimmedAddresses.length;
        final List<bool> results = await Future.wait<bool>(<Future<bool>>[
          for (int i = start; i < end; i += 1)
            client.ledger
                .getUnreceivedBlocksByAddress(
                  Address.parse(trimmedAddresses[i]),
                  pageSize: 1,
                )
                .then(
                  (AccountBlockList unreceived) =>
                      (unreceived.count ?? 0) > 0 ||
                      (unreceived.list?.isNotEmpty ?? false),
                ),
        ]);
        if (results.any((bool hasPending) => hasPending)) {
          return true;
        }
      }
    } on Object {
      // Best-effort RPC probe; never disrupt backup cubit state when offline.
    }
    return false;
  }

  static WalletBackupStatusState _computeState({
    required WalletBackupStore store,
    required bool hasNonZeroBalance,
    required bool hasPendingIncoming,
    required bool isHardwareWallet,
    required DateTime now,
    bool? resolvedMobileDeferredBackup,
  }) {
    final WalletBackupRecord? record = store.read();
    final bool isBackedUp;
    if (record != null) {
      isBackedUp = record.isBackedUp;
    } else if (resolvedMobileDeferredBackup != null) {
      isBackedUp = !resolvedMobileDeferredBackup;
    } else {
      isBackedUp = store.isBackedUpSync();
    }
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

  void _emitComputedState(DateTime currentNow) {
    if (isClosed) {
      return;
    }
    final String? activePath = _store.resolveWalletPath();
    final bool? metadataDeferred = activePath == _metadataCheckedPath
        ? _metadataMobileDeferredBackup
        : null;
    final WalletBackupStatusState nextState = _computeState(
      store: _store,
      hasNonZeroBalance: _hasNonZeroBalance,
      hasPendingIncoming: _hasPendingIncoming,
      isHardwareWallet: _isHardwareWalletProvider(),
      now: currentNow,
      resolvedMobileDeferredBackup: metadataDeferred,
    );
    emit(nextState);
    _scheduleSnoozeExpiryTimer(nextState, currentNow);
  }

  void _scheduleSnoozeExpiryTimer(
    WalletBackupStatusState nextState,
    DateTime currentNow,
  ) {
    _snoozeExpiryTimer?.cancel();
    _snoozeExpiryTimer = null;
    if (isClosed ||
        nextState.isBackedUp ||
        nextState.isHardwareWallet ||
        nextState.snoozedUntil == null) {
      return;
    }
    final Duration remaining = nextState.snoozedUntil!.difference(currentNow);
    if (remaining <= Duration.zero) {
      return;
    }
    _snoozeExpiryTimer = Timer(remaining, () {
      _snoozeExpiryTimer = null;
      if (!isClosed) {
        refresh();
      }
    });
  }

  Future<void> _hydrateDeferredBackupMetadata() async {
    final String? activePath = _store.resolveWalletPath();
    if (isClosed || activePath == null || _store.read() != null) {
      return;
    }
    final int generation = ++_metadataProbeGeneration;
    bool deferred = false;
    try {
      final Future<WalletFileEntry?> Function(String walletPath)? customReader =
          _readWalletFileEntry;
      if (customReader != null) {
        final WalletFileEntry? entry = await customReader(activePath);
        deferred = entry?.mobileDeferredBackup ?? false;
      } else {
        deferred = await _store.readMobileDeferredBackupMetadata(
          walletPath: activePath,
        );
      }
    } on Object {
      deferred = false;
    }
    if (isClosed ||
        generation != _metadataProbeGeneration ||
        _store.resolveWalletPath() != activePath) {
      return;
    }
    _metadataCheckedPath = activePath;
    _metadataMobileDeferredBackup = deferred;
    _emitComputedState(_now());
    if (!state.isBackedUp && !state.isHardwareWallet) {
      unawaited(checkPendingIncomingAcrossDerivedAddresses());
    }
  }

  /// Checks all derived wallet addresses (from `kDefaultAddressList` or the
  /// injected provider) for pending incoming unreceived transactions and
  /// updates [BackupUrgency] when any derived address has incoming funds.
  Future<void> checkPendingIncomingAcrossDerivedAddresses() async {
    if (isClosed) {
      return;
    }
    final List<String> addresses = _derivedAddressesProvider()
        .whereType<String>()
        .map((String addr) => addr.trim())
        .where((String addr) => addr.isNotEmpty)
        .toList(growable: false);
    if (addresses.isEmpty) {
      if (_hasPendingIncomingDerived) {
        _hasPendingIncomingDerived = false;
        _emitComputedState(_now());
      }
      return;
    }
    final int generation = ++_pendingProbeGeneration;
    bool hasPending = false;
    try {
      hasPending = await _checkPendingIncomingForAddresses(addresses);
    } on Object {
      return;
    }
    if (isClosed || generation != _pendingProbeGeneration) {
      return;
    }
    if (_hasPendingIncomingDerived != hasPending) {
      _hasPendingIncomingDerived = hasPending;
      _emitComputedState(_now());
    }
  }

  /// Re-reads persisted backup status and recomputes [BackupUrgency] using
  /// [now] (or the configured clock).
  void refresh({DateTime? now}) {
    if (isClosed) {
      return;
    }
    final DateTime currentNow = now ?? _now();
    _emitComputedState(currentNow);
    if (_store.read() == null) {
      unawaited(_hydrateDeferredBackupMetadata());
    }
    if (!state.isBackedUp && !state.isHardwareWallet) {
      unawaited(checkPendingIncomingAcrossDerivedAddresses());
    }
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
    _hasPendingIncomingSelected = hasAnyPendingIncomingTransactions(
      pendingBlocks,
    );
    _emitComputedState(_now());
    if (!_hasPendingIncomingSelected &&
        !state.isBackedUp &&
        !state.isHardwareWallet) {
      unawaited(checkPendingIncomingAcrossDerivedAddresses());
    }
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
    _snoozeExpiryTimer?.cancel();
    _snoozeExpiryTimer = null;
    await _balanceSubscription?.cancel();
    await _pendingSubscription?.cancel();
    await super.close();
  }
}
