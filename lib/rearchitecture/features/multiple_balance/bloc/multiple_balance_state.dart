part of 'multiple_balance_bloc.dart';

/// Represents the status of the balance fetching process.
enum MultipleBalanceStatus {
  /// Indicates that an error occurred during balance fetching.
  failure,

  /// The initial state before any balance fetching has occurred.
  initial,

  /// Indicates that balance fetching is currently in progress.
  loading,

  /// Indicates that balance fetching was successful.
  success,
}

/// Holds the state of [MultipleBalanceBloc], including status, data,
/// and error information.
class MultipleBalanceState extends Equatable {
  /// Creates a new instance of [MultipleBalanceState].
  ///
  /// The [status] defaults to [MultipleBalanceStatus.initial] if not specified.
  const MultipleBalanceState({
    this.status = MultipleBalanceStatus.initial,
    this.data,
    this.error,
  });

  /// The current status of the balance fetching operation.
  final MultipleBalanceStatus status;

  /// A map of addresses to their corresponding [AccountInfo].
  ///
  /// Contains the balance information for each address.
  final Map<String, AccountInfo>? data;

  /// An object representing any error that occurred during balance fetching.
  final SyriusException? error;

  /// {@macro state_copy_with}
  MultipleBalanceState copyWith({
    MultipleBalanceStatus? status,
    Map<String, AccountInfo>? data,
    SyriusException? error,
  }) {
    return MultipleBalanceState(
      status: status ?? this.status,
      data: data ?? this.data,
      error: error ?? this.error,
    );
  }

  @override
  List<Object?> get props => <Object?>[status, data, error];
}
