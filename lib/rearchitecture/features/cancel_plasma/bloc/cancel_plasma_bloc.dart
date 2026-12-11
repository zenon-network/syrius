import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'cancel_plasma_event.dart';

/// Base state for [CancelPlasmaBloc].
typedef CancelPlasmaState = ActionState<CancelPlasmaBloc>;

/// Initial state before cancelling a Plasma fusion.
typedef CancelPlasmaInitial = ActionInitial<CancelPlasmaBloc>;

/// Loading state while cancelling a Plasma fusion.
typedef CancelPlasmaLoading = ActionLoading<CancelPlasmaBloc>;

/// Success state emitted when a Plasma fusion is cancelled.
typedef CancelPlasmaDone = ActionDone<CancelPlasmaBloc>;

/// Failure state emitted when cancelling a Plasma fusion fails.
typedef CancelPlasmaFailure = ActionFailure<CancelPlasmaBloc>;

/// A bloc that helps with cancelling revocable Plasma fusions.
class CancelPlasmaBloc extends Bloc<CancelPlasmaEvent, CancelPlasmaState> {
  /// Creates a new [CancelPlasmaBloc].
  CancelPlasmaBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const CancelPlasmaInitial()) {
    on<CancelPlasmaRequested>(_onCancelPlasmaRequested);
  }

  final AccountBlockUtils _accountBlockUtils;
  final Zenon _zenon;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onCancelPlasmaRequested(
    CancelPlasmaRequested event,
    Emitter<CancelPlasmaState> emit,
  ) => runAction<CancelPlasmaBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      final AccountBlockTemplate transactionParams = _zenon.embedded.plasma
          .cancel(event.plasmaHash);
      await _accountBlockUtils.createAccountBlock(
        transactionParams,
        'cancel Plasma',
        waitForRequiredPlasma: true,
      );
      _zenonAddressUtils.refreshBalance();
    },
  );
}
