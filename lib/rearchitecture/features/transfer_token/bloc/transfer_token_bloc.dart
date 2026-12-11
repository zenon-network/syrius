import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'transfer_token_event.dart';

/// Base state for [TransferTokenBloc].
typedef TransferTokenState = AccountBlockActionState<TransferTokenBloc>;

/// Initial state before a token transfer or flag update starts.
typedef TransferTokenInitial = AccountBlockActionInitial<TransferTokenBloc>;

/// Loading state while a token transfer or flag update is in progress.
typedef TransferTokenLoading = AccountBlockActionLoading<TransferTokenBloc>;

/// Success state carrying the published token update block.
typedef TransferTokenDone = AccountBlockActionDone<TransferTokenBloc>;

/// Failure state emitted when a token transfer or flag update fails.
typedef TransferTokenFailure = AccountBlockActionFailure<TransferTokenBloc>;

/// A bloc that transfers ownership of a ZTS token on-chain.
class TransferTokenBloc extends Bloc<TransferTokenEvent, TransferTokenState> {
  /// Creates a [TransferTokenBloc].
  TransferTokenBloc({
    required this._accountBlockUtils,
    required this._zenon,
  }) : super(const TransferTokenInitial()) {
    on<TransferTokenRequested>(_onTransferTokenRequested);
    on<UpdateTokenFlagsRequested>(_onUpdateTokenFlagsRequested);
  }

  final AccountBlockUtils _accountBlockUtils;
  final Zenon _zenon;

  Future<void> _onTransferTokenRequested(
    TransferTokenRequested event,
    Emitter<TransferTokenState> emit,
  ) => runAccountBlockAction<TransferTokenBloc>(
    emit: emit,
    onError: addError,
    action: () {
      final AccountBlockTemplate transactionParams = _zenon.embedded.token
          .updateToken(
            event.token.tokenStandard,
            event.newOwnerAddress,
            event.token.isMintable,
            event.token.isBurnable,
          );
      return _accountBlockUtils.createAccountBlock(
        transactionParams,
        'transfer token',
        waitForRequiredPlasma: true,
      );
    },
  );

  Future<void> _onUpdateTokenFlagsRequested(
    UpdateTokenFlagsRequested event,
    Emitter<TransferTokenState> emit,
  ) async {
    if (!event.token.isMintable && event.isMintable) {
      emit(const TransferTokenLoading());
      emit(
        TransferTokenFailure(
          exception: SyriusException(
            'Mintable cannot be re-enabled once disabled.',
          ),
        ),
      );
      return;
    }

    await runAccountBlockAction<TransferTokenBloc>(
      emit: emit,
      onError: addError,
      action: () {
        final AccountBlockTemplate transactionParams = _zenon.embedded.token
            .updateToken(
              event.token.tokenStandard,
              event.token.owner,
              event.isMintable,
              event.isBurnable,
            );
        return _accountBlockUtils.createAccountBlock(
          transactionParams,
          'update token flags',
          waitForRequiredPlasma: true,
        );
      },
    );
  }
}
