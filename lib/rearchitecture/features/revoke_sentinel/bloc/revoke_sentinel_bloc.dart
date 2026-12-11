import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'revoke_sentinel_event.dart';

/// Base state for [RevokeSentinelBloc].
typedef RevokeSentinelState = ActionState<RevokeSentinelBloc>;

/// Initial state before sentinel revocation starts.
typedef RevokeSentinelInitial = ActionInitial<RevokeSentinelBloc>;

/// Loading state while sentinel revocation is in progress.
typedef RevokeSentinelLoading = ActionLoading<RevokeSentinelBloc>;

/// Success state emitted when sentinel revocation completes.
typedef RevokeSentinelDone = ActionDone<RevokeSentinelBloc>;

/// Failure state emitted when sentinel revocation fails.
typedef RevokeSentinelFailure = ActionFailure<RevokeSentinelBloc>;

/// A bloc that helps with revoking a sentinel.
class RevokeSentinelBloc
    extends Bloc<RevokeSentinelEvent, RevokeSentinelState> {
  /// Creates a new [RevokeSentinelBloc].
  RevokeSentinelBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const RevokeSentinelInitial()) {
    on<RevokeSentinelRequested>(_onRevokeSentinelRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onRevokeSentinelRequested(
    RevokeSentinelRequested event,
    Emitter<RevokeSentinelState> emit,
  ) => runAction<RevokeSentinelBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      final AccountBlockTemplate transactionParams = _zenon.embedded.sentinel
          .revoke();
      await _accountBlockUtils.createAccountBlock(
        transactionParams,
        'disassemble Sentinel',
        waitForRequiredPlasma: true,
      );
      _zenonAddressUtils.refreshBalance();
    },
  );
}
