import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'sentinel_withdraw_qsr_event.dart';

/// Base state for [SentinelWithdrawQsrBloc].
typedef SentinelWithdrawQsrState = ActionState<SentinelWithdrawQsrBloc>;

/// Initial state before withdrawing deposited Sentinel QSR.
typedef SentinelWithdrawQsrInitial = ActionInitial<SentinelWithdrawQsrBloc>;

/// Loading state while Sentinel QSR withdrawal is in progress.
typedef SentinelWithdrawQsrLoading = ActionLoading<SentinelWithdrawQsrBloc>;

/// Success state emitted once the Sentinel QSR withdrawal is confirmed.
typedef SentinelWithdrawQsrPopulated = ActionDone<SentinelWithdrawQsrBloc>;

/// Failure state emitted when Sentinel QSR withdrawal fails.
typedef SentinelWithdrawQsrFailure = ActionFailure<SentinelWithdrawQsrBloc>;

/// A bloc that withdraws QSR deposited for sentinel creation.
class SentinelWithdrawQsrBloc
    extends Bloc<SentinelWithdrawQsrEvent, SentinelWithdrawQsrState> {
  /// Creates a new [SentinelWithdrawQsrBloc].
  ///
  /// Snapshots the pre-transaction deposit within [_snapshotReadTimeout], then
  /// polls `sentinel.getDepositedQsr` every [_pollInterval] up to
  /// [_confirmationTimeout] after block submission so the withdrawal is
  /// reflected on-chain before emitting [SentinelWithdrawQsrPopulated].
  SentinelWithdrawQsrBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
    this._pollInterval = kDefaultConfirmationPollInterval,
    this._confirmationTimeout = kDefaultConfirmationTimeout,
    this._snapshotReadTimeout = kDefaultSnapshotReadTimeout,
  }) : super(const SentinelWithdrawQsrInitial()) {
    on<SentinelWithdrawQsrRequested>(_onWithdrawQsrRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;
  final Duration _pollInterval;
  final Duration _confirmationTimeout;
  final Duration _snapshotReadTimeout;

  Future<void> _onWithdrawQsrRequested(
    SentinelWithdrawQsrRequested event,
    Emitter<SentinelWithdrawQsrState> emit,
  ) => runNodeWithdrawQsr<SentinelWithdrawQsrBloc>(
    address: event.address,
    accountBlockUtils: _accountBlockUtils,
    zenonAddressUtils: _zenonAddressUtils,
    buildWithdrawBlock: _zenon.embedded.sentinel.withdrawQsr,
    getDepositedQsr: _zenon.embedded.sentinel.getDepositedQsr,
    plasmaReason: 'withdraw ${kQsrCoin.symbol} from Sentinel Slot',
    pollInterval: _pollInterval,
    confirmationTimeout: _confirmationTimeout,
    snapshotReadTimeout: _snapshotReadTimeout,
    isClosed: () => isClosed,
    emit: emit,
    onError: addError,
  );
}
