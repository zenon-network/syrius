part of 'pillar_deposit_qsr_bloc.dart';

// Keep state fields private while exposing public constructor parameters.
// ignore_for_file: prefer_initializing_formals

/// Base class for all pillar deposit QSR states.
sealed class PillarDepositQsrState extends Equatable {
  /// Creates a new [PillarDepositQsrState].
  const PillarDepositQsrState();

  @override
  List<Object?> get props => <Object?>[];
}

/// Initial state before deposit starts.
final class PillarDepositQsrInitial extends PillarDepositQsrState {
  /// Creates a new [PillarDepositQsrInitial] state.
  const PillarDepositQsrInitial();
}

/// Failure state emitted when deposit fails.
final class PillarDepositQsrFailure extends PillarDepositQsrState {
  /// Creates a new [PillarDepositQsrFailure] state.
  const PillarDepositQsrFailure({required this._exception});

  final SyriusException _exception;

  /// The error that caused the deposit operation to fail.
  SyriusException get exception => _exception;

  @override
  List<Object?> get props => <Object?>[_exception];
}

/// Success state emitted when deposit completes.
final class PillarDepositQsrDone extends PillarDepositQsrState {
  /// Creates a new [PillarDepositQsrDone] state.
  const PillarDepositQsrDone({
    required AccountBlockTemplate accountBlock,
    BigInt? expectedDepositedQsr,
  }) : _accountBlock = accountBlock,
       _expectedDepositedQsr = expectedDepositedQsr;

  final AccountBlockTemplate _accountBlock;
  final BigInt? _expectedDepositedQsr;

  /// The published account block returned by the node.
  AccountBlockTemplate get accountBlock => _accountBlock;

  /// The expected deposited QSR total after this deposit confirms, when the
  /// pre-transaction deposit snapshot was available.
  BigInt? get expectedDepositedQsr => _expectedDepositedQsr;

  @override
  List<Object?> get props => <Object?>[_accountBlock, _expectedDepositedQsr];
}

/// Loading state emitted while deposit is in progress.
final class PillarDepositQsrLoading extends PillarDepositQsrState {
  /// Creates a new [PillarDepositQsrLoading] state.
  const PillarDepositQsrLoading();
}
