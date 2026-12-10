import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'deploy_sentinel_event.dart';

/// Base state for [DeploySentinelBloc].
typedef DeploySentinelState = ActionState<DeploySentinelBloc>;

/// Initial state before sentinel deployment starts.
typedef DeploySentinelInitial = ActionInitial<DeploySentinelBloc>;

/// Loading state while sentinel deployment is in progress.
typedef DeploySentinelLoading = ActionLoading<DeploySentinelBloc>;

/// Success state emitted when sentinel deployment finishes.
typedef DeploySentinelDone = ActionDone<DeploySentinelBloc>;

/// Failure state emitted when sentinel deployment fails.
typedef DeploySentinelFailure = ActionFailure<DeploySentinelBloc>;

/// A bloc that registers a new sentinel on-chain.
class DeploySentinelBloc
    extends Bloc<DeploySentinelEvent, DeploySentinelState> {
  /// Creates a new [DeploySentinelBloc].
  DeploySentinelBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const DeploySentinelInitial()) {
    on<DeploySentinelRequested>(_onDeploySentinelRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onDeploySentinelRequested(
    DeploySentinelRequested event,
    Emitter<DeploySentinelState> emit,
  ) => runAction<DeploySentinelBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      final AccountBlockTemplate transactionParams = _zenon.embedded.sentinel
          .register();
      await _accountBlockUtils.createAccountBlock(
        transactionParams,
        'register Sentinel',
        waitForRequiredPlasma: true,
      );
      _zenonAddressUtils.refreshBalance();
    },
  );
}
