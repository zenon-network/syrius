import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/action_state.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'update_phase_event.dart';

/// Base state for [UpdatePhaseBloc].
typedef UpdatePhaseState = AccountBlockActionState<UpdatePhaseBloc>;

/// Initial state before updating an Accelerator phase.
typedef UpdatePhaseInitial = AccountBlockActionInitial<UpdatePhaseBloc>;

/// Loading state while updating an Accelerator phase.
typedef UpdatePhaseLoading = AccountBlockActionLoading<UpdatePhaseBloc>;

/// Success state carrying the published phase update block.
typedef UpdatePhaseDone = AccountBlockActionDone<UpdatePhaseBloc>;

/// Failure state emitted when updating an Accelerator phase fails.
typedef UpdatePhaseFailure = AccountBlockActionFailure<UpdatePhaseBloc>;

/// Updates an Accelerator project's current voting phase on-chain.
class UpdatePhaseBloc extends Bloc<UpdatePhaseEvent, UpdatePhaseState> {
  /// Creates an [UpdatePhaseBloc].
  UpdatePhaseBloc({required this._accountBlockUtils, required this._zenon})
    : super(const UpdatePhaseInitial()) {
    on<UpdatePhaseRequested>(_onUpdatePhaseRequested, transformer: droppable());
  }

  final AccountBlockUtils _accountBlockUtils;
  final Zenon _zenon;

  Future<void> _onUpdatePhaseRequested(
    UpdatePhaseRequested event,
    Emitter<UpdatePhaseState> emit,
  ) => runAccountBlockAction<UpdatePhaseBloc>(
    emit: emit,
    onError: addError,
    catchAllObjects: true,
    action: () {
      final AccountBlockTemplate transactionParams = _zenon.embedded.accelerator
          .updatePhase(
            event.projectId,
            event.name,
            event.description,
            event.url,
            event.znnFundsNeeded,
            event.qsrFundsNeeded,
          );
      return _accountBlockUtils.createAccountBlock(
        transactionParams,
        'update phase',
        address: event.address,
      );
    },
  );
}
