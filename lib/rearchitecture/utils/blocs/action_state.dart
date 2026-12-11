import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/functions/poll_until_confirmed.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Generic four-state lifecycle (`Initial`, `Loading`, `Done`, `Failure`)
/// tagged by phantom type parameter [T] so each BLoC preserves distinct state
/// types without repeating four boilerplate subclasses.
sealed class ActionState<T> extends Equatable {
  /// Creates an [ActionState].
  const ActionState();

  @override
  List<Object> get props => <Object>[];
}

/// Initial idle state for an action BLoC tagged with [T].
final class ActionInitial<T> extends ActionState<T> {
  /// Creates an [ActionInitial] state.
  const ActionInitial();
}

/// In-flight loading state for an action BLoC tagged with [T].
final class ActionLoading<T> extends ActionState<T> {
  /// Creates an [ActionLoading] state.
  const ActionLoading();
}

/// Terminal success state for an action BLoC tagged with [T].
final class ActionDone<T> extends ActionState<T> {
  /// Creates an [ActionDone] state.
  const ActionDone();
}

/// Terminal failure state carrying [exception] for an action BLoC tagged with
/// [T].
final class ActionFailure<T> extends ActionState<T> {
  /// Creates an [ActionFailure] state.
  const ActionFailure({required this.exception});

  /// The domain error describing why the action failed.
  final SyriusException exception;

  @override
  List<Object> get props => <Object>[exception];
}

/// Generic four-state lifecycle whose completion state carries the published
/// [AccountBlockTemplate], tagged by phantom type parameter [T].
sealed class AccountBlockActionState<T> extends Equatable {
  /// Creates an [AccountBlockActionState].
  const AccountBlockActionState();

  @override
  List<Object> get props => <Object>[];
}

/// Initial idle state for an account-block action BLoC tagged with [T].
final class AccountBlockActionInitial<T> extends AccountBlockActionState<T> {
  /// Creates an [AccountBlockActionInitial] state.
  const AccountBlockActionInitial();
}

/// In-flight loading state for an account-block action BLoC tagged with [T].
final class AccountBlockActionLoading<T> extends AccountBlockActionState<T> {
  /// Creates an [AccountBlockActionLoading] state.
  const AccountBlockActionLoading();
}

/// Terminal success state carrying the published [accountBlock] for an
/// account-block action BLoC tagged with [T].
final class AccountBlockActionDone<T> extends AccountBlockActionState<T> {
  /// Creates an [AccountBlockActionDone] state.
  const AccountBlockActionDone({required this.accountBlock});

  /// The published account block returned by the node.
  final AccountBlockTemplate accountBlock;

  @override
  List<Object> get props => <Object>[accountBlock];
}

/// Terminal failure state carrying [exception] for an account-block action
/// BLoC tagged with [T].
final class AccountBlockActionFailure<T> extends AccountBlockActionState<T> {
  /// Creates an [AccountBlockActionFailure] state.
  const AccountBlockActionFailure({required this.exception});

  /// The domain error describing why the action failed.
  final SyriusException exception;

  @override
  List<Object> get props => <Object>[exception];
}

/// Runs a standard void action inside a BLoC handler, emitting
/// `ActionLoading<T>`, then `ActionDone<T>` on success or `ActionFailure<T>`
/// on failure while reporting errors via [onError].
Future<void> runAction<T>({
  required Emitter<ActionState<T>> emit,
  required void Function(Object error, StackTrace stackTrace) onError,
  required Future<void> Function() action,
  Object Function(Object error)? sanitizeUnexpectedError,
  bool catchAllObjects = false,
}) async {
  try {
    emit(ActionLoading<T>());
    await action();
    emit(ActionDone<T>());
  } on SyriusException catch (e, stackTrace) {
    onError(e, stackTrace);
    emit(ActionFailure<T>(exception: e));
  } on Exception catch (e, stackTrace) {
    onError(
      sanitizeUnexpectedError != null ? sanitizeUnexpectedError(e) : e,
      stackTrace,
    );
    emit(ActionFailure<T>(exception: FailureException()));
  } on Object catch (e, stackTrace) {
    if (!catchAllObjects) {
      rethrow;
    }
    onError(
      sanitizeUnexpectedError != null ? sanitizeUnexpectedError(e) : e,
      stackTrace,
    );
    emit(ActionFailure<T>(exception: FailureException()));
  }
}

/// Runs an action that publishes an [AccountBlockTemplate], emitting
/// `AccountBlockActionLoading<T>`, then `AccountBlockActionDone<T>` on success
/// or `AccountBlockActionFailure<T>` on failure.
Future<void> runAccountBlockAction<T>({
  required Emitter<AccountBlockActionState<T>> emit,
  required void Function(Object error, StackTrace stackTrace) onError,
  required Future<AccountBlockTemplate> Function() action,
  bool catchAllObjects = false,
}) async {
  try {
    emit(AccountBlockActionLoading<T>());
    final AccountBlockTemplate block = await action();
    emit(AccountBlockActionDone<T>(accountBlock: block));
  } on SyriusException catch (e, stackTrace) {
    onError(e, stackTrace);
    emit(AccountBlockActionFailure<T>(exception: e));
  } on Exception catch (e, stackTrace) {
    onError(e, stackTrace);
    emit(AccountBlockActionFailure<T>(exception: FailureException()));
  } on Object catch (e, stackTrace) {
    if (!catchAllObjects) {
      rethrow;
    }
    onError(e, stackTrace);
    emit(AccountBlockActionFailure<T>(exception: FailureException()));
  }
}

/// Shared withdrawal-with-confirmation-polling handler used by Pillar and
/// Sentinel QSR withdrawal BLoCs.
Future<void> runNodeWithdrawQsr<T>({
  required Address address,
  required AccountBlockUtils accountBlockUtils,
  required ZenonAddressUtils zenonAddressUtils,
  required AccountBlockTemplate Function() buildWithdrawBlock,
  required Future<BigInt> Function(Address address) getDepositedQsr,
  required String plasmaReason,
  required Duration pollInterval,
  required Duration confirmationTimeout,
  required Duration snapshotReadTimeout,
  required bool Function() isClosed,
  required Emitter<ActionState<T>> emit,
  required void Function(Object error, StackTrace stackTrace) onError,
}) async {
  try {
    emit(ActionLoading<T>());
    final AccountBlockTemplate transactionParams = buildWithdrawBlock();
    BigInt? initialDepositedQsr;
    try {
      initialDepositedQsr = await getDepositedQsr(
        address,
      ).timeout(snapshotReadTimeout);
    } on Object {
      initialDepositedQsr = null;
    }
    if (isClosed()) {
      return;
    }

    await accountBlockUtils.createAccountBlock(
      transactionParams,
      plasmaReason,
      address: address,
      waitForRequiredPlasma: true,
    );
    if (isClosed()) {
      return;
    }

    if (initialDepositedQsr == null || initialDepositedQsr > BigInt.zero) {
      await pollUntilConfirmed<BigInt>(
        fetch: () => getDepositedQsr(address),
        isConfirmed: (BigInt deposited) => initialDepositedQsr != null
            ? deposited < initialDepositedQsr
            : deposited == BigInt.zero,
        pollInterval: pollInterval,
        timeout: confirmationTimeout,
        isCancelled: isClosed,
      );
    }

    if (isClosed()) {
      return;
    }

    emit(ActionDone<T>());
    zenonAddressUtils.refreshBalance();
  } on SyriusException catch (e, stackTrace) {
    onError(e, stackTrace);
    if (!isClosed()) {
      emit(ActionFailure<T>(exception: e));
    }
  } on Exception catch (e, stackTrace) {
    onError(e, stackTrace);
    if (!isClosed()) {
      emit(ActionFailure<T>(exception: FailureException()));
    }
  }
}
