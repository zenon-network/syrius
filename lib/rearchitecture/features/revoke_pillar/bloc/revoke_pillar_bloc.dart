import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'revoke_pillar_event.dart';

/// Base state for [RevokePillarBloc].
typedef RevokePillarState = ActionState<RevokePillarBloc>;

/// Initial state before pillar revocation starts.
typedef RevokePillarInitial = ActionInitial<RevokePillarBloc>;

/// Loading state while pillar revocation is in progress.
typedef RevokePillarLoading = ActionLoading<RevokePillarBloc>;

/// Success state emitted when pillar revocation completes.
typedef RevokePillarDone = ActionDone<RevokePillarBloc>;

/// Failure state emitted when pillar revocation fails.
typedef RevokePillarFailure = ActionFailure<RevokePillarBloc>;

/// A bloc that helps with revoking a pillar.
///
/// This operation can be performed only during the Pillar's revoke window.
class RevokePillarBloc extends Bloc<RevokePillarEvent, RevokePillarState> {
  /// Creates a new [RevokePillarBloc].
  RevokePillarBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const RevokePillarInitial()) {
    on<RevokePillarRequested>(_onRevokePillarRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onRevokePillarRequested(
    RevokePillarRequested event,
    Emitter<RevokePillarState> emit,
  ) => runAction<RevokePillarBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      final AccountBlockTemplate transactionParams = _zenon.embedded.pillar
          .revoke(event.pillarName);
      await _accountBlockUtils.createAccountBlock(
        transactionParams,
        'disassemble Pillar',
        waitForRequiredPlasma: true,
      );
      _zenonAddressUtils.refreshBalance();
    },
  );
}
