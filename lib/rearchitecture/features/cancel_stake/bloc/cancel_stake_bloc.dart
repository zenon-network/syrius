import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'cancel_stake_event.dart';

/// Base state for [CancelStakeBloc].
typedef CancelStakeState = ActionState<CancelStakeBloc>;

/// Initial state before cancelling a stake.
typedef CancelStakeInitial = ActionInitial<CancelStakeBloc>;

/// Loading state while cancelling a stake.
typedef CancelStakeLoading = ActionLoading<CancelStakeBloc>;

/// Success state emitted when a stake is cancelled.
typedef CancelStakeDone = ActionDone<CancelStakeBloc>;

/// Failure state emitted when cancelling a stake fails.
typedef CancelStakeFailure = ActionFailure<CancelStakeBloc>;

/// A bloc that helps with cancelling expired stakes.
class CancelStakeBloc extends Bloc<CancelStakeEvent, CancelStakeState> {
  /// Creates a new [CancelStakeBloc].
  CancelStakeBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const CancelStakeInitial()) {
    on<CancelStakeRequested>(_onCancelStakeRequested);
  }

  final AccountBlockUtils _accountBlockUtils;
  final Zenon _zenon;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onCancelStakeRequested(
    CancelStakeRequested event,
    Emitter<CancelStakeState> emit,
  ) => runAction<CancelStakeBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      final AccountBlockTemplate transactionParams = _zenon.embedded.stake
          .cancel(event.stakeHash);
      await _accountBlockUtils.createAccountBlock(
        transactionParams,
        'cancel stake',
        waitForRequiredPlasma: true,
      );
      _zenonAddressUtils.refreshBalance();
    },
  );
}
