import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'deploy_pillar_event.dart';

/// Base state for [DeployPillarBloc].
typedef DeployPillarState = AccountBlockActionState<DeployPillarBloc>;

/// Initial state before pillar deployment starts.
typedef DeployPillarInitial = AccountBlockActionInitial<DeployPillarBloc>;

/// Loading state while pillar deployment is in progress.
typedef DeployPillarLoading = AccountBlockActionLoading<DeployPillarBloc>;

/// Success state carrying the published registration block.
typedef DeployPillarDone = AccountBlockActionDone<DeployPillarBloc>;

/// Failure state emitted when pillar deployment fails.
typedef DeployPillarFailure = AccountBlockActionFailure<DeployPillarBloc>;

/// A bloc that registers a new pillar on-chain.
class DeployPillarBloc extends Bloc<DeployPillarEvent, DeployPillarState> {
  /// Creates a new [DeployPillarBloc].
  DeployPillarBloc({
    required this._accountBlockUtils,
    required this._zenon,
    required this._zenonAddressUtils,
  }) : super(const DeployPillarInitial()) {
    on<DeployPillarRequested>(_onDeployPillarRequested);
  }

  final Zenon _zenon;
  final AccountBlockUtils _accountBlockUtils;
  final ZenonAddressUtils _zenonAddressUtils;

  Future<void> _onDeployPillarRequested(
    DeployPillarRequested event,
    Emitter<DeployPillarState> emit,
  ) => runAccountBlockAction<DeployPillarBloc>(
    emit: emit,
    onError: addError,
    action: () async {
      if (await _pillarNameAlreadyExists(event.pillarName)) {
        throw PillarNameAlreadyExistsException();
      }
      final AccountBlockTemplate transactionParams = _zenon.embedded.pillar
          .register(
            event.pillarName,
            event.blockProducingAddress,
            event.rewardAddress,
            event.giveBlockRewardPercentage,
            event.giveDelegateRewardPercentage,
          );
      final AccountBlockTemplate response = await _accountBlockUtils
          .createAccountBlock(
            transactionParams,
            'register Pillar',
            waitForRequiredPlasma: true,
          );
      _zenonAddressUtils.refreshBalance();
      return response;
    },
  );

  Future<bool> _pillarNameAlreadyExists(String pillarName) async =>
      !(await _zenon.embedded.pillar.checkNameAvailability(pillarName));
}
