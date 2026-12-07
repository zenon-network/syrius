import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'send_transaction_event.dart';

part 'send_transaction_state.dart';

/// A non-hydrated bloc that handles sending payments without persisting
/// transaction blocks or cross-contaminating concurrent send instances.
class SendTransactionBloc
    extends Bloc<SendTransactionEvent, SendTransactionState> {
  /// Creates a new instance of [SendTransactionBloc].
  ///
  /// Initializes the Bloc with the initial state and sets up event handlers for
  /// [SendTransactionInitiate] and [SendTransactionInitiateFromBlock] events.
  SendTransactionBloc({
    AccountBlockUtils? accountBlockUtilsHelper,
    ZenonAddressUtils? zenonAddressUtils,
    this.inFlightTxTracker,
  }) : accountBlockUtilsHelper = accountBlockUtilsHelper ?? AccountBlockUtils(),
       zenonAddressUtilsHelper = zenonAddressUtils ?? ZenonAddressUtils(),
       super(const SendTransactionState()) {
    on<SendTransactionInitiate>(_onSendTransfer);
    on<SendTransactionInitiateFromBlock>(_onSendTransferWithBlock);
  }

  /// Helper class with the purpose of facilitating dependency injections.
  final AccountBlockUtils accountBlockUtilsHelper;

  /// Helper class with the purpose of facilitating dependency injections.
  final ZenonAddressUtils zenonAddressUtilsHelper;

  /// Optional [InFlightTxTracker] override for deterministic testing.
  final InFlightTxTracker? inFlightTxTracker;

  InFlightTxTracker? _resolveTracker() =>
      inFlightTxTracker ??
      (sl.isRegistered<InFlightTxTracker>() ? sl<InFlightTxTracker>() : null);

  Future<void> _onSendTransfer(
    SendTransactionInitiate event,
    Emitter<SendTransactionState> emit,
  ) async {
    final String? requestId = event.effectiveRequestId;
    try {
      emit(
        state.copyWith(
          status: SendTransactionStatus.loading,
          requestId: requestId,
        ),
      );

      final AccountBlockTemplate accountBlock = AccountBlockTemplate.send(
        Address.parse(event.toAddress),
        event.token.tokenStandard,
        event.amount,
        event.data,
      );

      final AccountBlockTemplate response = await accountBlockUtilsHelper
          .createAccountBlock(
            accountBlock,
            'send transaction',
            address: Address.parse(event.fromAddress),
            waitForRequiredPlasma: true,
          );

      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markBroadcast(
          event.inFlightTrackerId!,
          hash: response.hash,
        );
      }

      zenonAddressUtilsHelper.refreshBalance();
      emit(
        state.copyWith(
          status: SendTransactionStatus.success,
          data: response,
          requestId: requestId,
        ),
      );
    } on SyriusException catch (error, stackTrace) {
      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markFailed(event.inFlightTrackerId!, error: error);
      }
      addError(error, stackTrace);
      emit(
        state.copyWith(
          status: SendTransactionStatus.failure,
          error: error,
          requestId: requestId,
        ),
      );
    } on Exception catch (error, stackTrace) {
      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markFailed(event.inFlightTrackerId!, error: error);
      }
      addError(error, stackTrace);
      emit(
        state.copyWith(
          status: SendTransactionStatus.failure,
          error: FailureException(),
          requestId: requestId,
        ),
      );
    }
  }

  Future<void> _onSendTransferWithBlock(
    SendTransactionInitiateFromBlock event,
    Emitter<SendTransactionState> emit,
  ) async {
    final String? requestId = event.effectiveRequestId;
    try {
      emit(
        state.copyWith(
          status: SendTransactionStatus.loading,
          requestId: requestId,
        ),
      );
      final AccountBlockTemplate response = await accountBlockUtilsHelper
          .createAccountBlock(
            event.block,
            event.reasonForGeneratingPlasma,
            address: Address.parse(event.fromAddress),
            waitForRequiredPlasma: true,
          );

      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markBroadcast(
          event.inFlightTrackerId!,
          hash: response.hash,
        );
      }

      zenonAddressUtilsHelper.refreshBalance();
      emit(
        state.copyWith(
          status: SendTransactionStatus.success,
          data: response,
          requestId: requestId,
        ),
      );
    } on SyriusException catch (error, stackTrace) {
      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markFailed(event.inFlightTrackerId!, error: error);
      }
      emit(
        state.copyWith(
          status: SendTransactionStatus.failure,
          error: error,
          requestId: requestId,
        ),
      );
      addError(error, stackTrace);
    } on Exception catch (error, stackTrace) {
      if (event.inFlightTrackerId != null) {
        _resolveTracker()?.markFailed(event.inFlightTrackerId!, error: error);
      }
      emit(
        state.copyWith(
          status: SendTransactionStatus.failure,
          error: FailureException(),
          requestId: requestId,
        ),
      );
      addError(error, stackTrace);
    }
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    Logger(
      'SendTransactionBloc',
    ).warning('onError triggered', error, stackTrace);
    super.onError(error, stackTrace);
  }
}
