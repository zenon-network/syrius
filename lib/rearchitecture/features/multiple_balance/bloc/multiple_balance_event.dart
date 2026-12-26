part of 'multiple_balance_bloc.dart';

/// The base class for events in [MultipleBalanceBloc].
///
/// Events extending this class are used to trigger state changes in the Bloc.
sealed class MultipleBalanceEvent extends Equatable {
  /// Constructs a new `TransferBalanceEvent`.
  const MultipleBalanceEvent() : _walletResetGeneration = null;

  const MultipleBalanceEvent._withWalletResetGeneration(
    int walletResetGeneration,
  ) : _walletResetGeneration = walletResetGeneration;

  final int? _walletResetGeneration;
}

/// Event to initiate fetching balances for all addresses.
class MultipleBalanceFetch extends MultipleBalanceEvent {
  /// Creates a new instance.
  const MultipleBalanceFetch({required this.addresses});

  const MultipleBalanceFetch._withWalletResetGeneration({
    required this.addresses,
    required int walletResetGeneration,
  }) : super._withWalletResetGeneration(walletResetGeneration);

  /// The list of addresses whose balances are being managed.
  final List<String> addresses;
  @override
  List<Object?> get props => <Object?>[];
}

class _MultipleBalanceWalletResetRequested extends MultipleBalanceEvent {
  const _MultipleBalanceWalletResetRequested(this.completion);

  final Completer<void> completion;

  @override
  List<Object?> get props => <Object?>[];
}
