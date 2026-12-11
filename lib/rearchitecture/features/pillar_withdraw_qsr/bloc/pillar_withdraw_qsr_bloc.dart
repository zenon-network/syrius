import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'pillar_withdraw_qsr_event.dart';

/// Base state for [PillarWithdrawQsrBloc].
typedef PillarWithdrawQsrState = ActionState<PillarWithdrawQsrBloc>;

/// Initial state before withdrawing deposited Pillar QSR.
typedef PillarWithdrawQsrInitial = ActionInitial<PillarWithdrawQsrBloc>;

/// Loading state while Pillar QSR withdrawal is in progress.
typedef PillarWithdrawQsrLoading = ActionLoading<PillarWithdrawQsrBloc>;

/// Success state emitted once the Pillar QSR withdrawal is confirmed.
typedef PillarWithdrawQsrPopulated = ActionDone<PillarWithdrawQsrBloc>;

/// Failure state emitted when Pillar QSR withdrawal fails.
typedef PillarWithdrawQsrFailure = ActionFailure<PillarWithdrawQsrBloc>;

/// A bloc that withdraws deposited QSR for pillar creation.
class PillarWithdrawQsrBloc
    extends Bloc<PillarWithdrawQsrEvent, PillarWithdrawQsrState> {
  /// Creates a new [PillarWithdrawQsrBloc].
  ///
  /// Snapshots the pre-transaction deposit within [_snapshotReadTimeout], then
  /// polls `pillar.getDepositedQsr` every [_pollInterval] up to
  /// [_confirmationTimeout] after block submission so the withdrawal is
  /// reflected on-chain before emitting [PillarWithdrawQsrPopulated].
  PillarWithdrawQsrBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
    this._pollInterval = kDefaultConfirmationPollInterval,
    this._confirmationTimeout = kDefaultConfirmationTimeout,
    this._snapshotReadTimeout = kDefaultSnapshotReadTimeout,
  }) : super(const PillarWithdrawQsrInitial()) {
    on<PillarWithdrawQsrRequested>(_onWithdrawQsrRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;
  final Duration _pollInterval;
  final Duration _confirmationTimeout;
  final Duration _snapshotReadTimeout;

  Future<void> _onWithdrawQsrRequested(
    PillarWithdrawQsrRequested event,
    Emitter<PillarWithdrawQsrState> emit,
  ) => runNodeWithdrawQsr<PillarWithdrawQsrBloc>(
    address: event.address,
    accountBlockUtils: _accountBlockUtils,
    zenonAddressUtils: _zenonAddressUtils,
    buildWithdrawBlock: _zenon.embedded.pillar.withdrawQsr,
    getDepositedQsr: _zenon.embedded.pillar.getDepositedQsr,
    plasmaReason: 'withdraw ${kQsrCoin.symbol} from Pillar Slot',
    pollInterval: _pollInterval,
    confirmationTimeout: _confirmationTimeout,
    snapshotReadTimeout: _snapshotReadTimeout,
    isClosed: () => isClosed,
    emit: emit,
    onError: addError,
  );
}
