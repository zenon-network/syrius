part of 'total_hourly_transactions_cubit.dart';

/// The state class for [TotalHourlyTransactionsCubit]. It tracks the state of
/// fetching hourly transaction data.
class TotalHourlyTransactionsState extends TimerState<int> {
  /// Constructs a new [TotalHourlyTransactionsState] with optional values for
  /// [status], [data], and [error].
  ///
  /// The [data] field holds a map containing the transaction statistics for
  /// the last hour.
  const TotalHourlyTransactionsState({
    super.status,
    super.data,
    super.error,
  });

  /// {@macro state_copy_with}
  @override
  TimerState<int> copyWith({
    TimerStatus? status,
    int? data,
    SyriusException? error,
  }) {
    return TotalHourlyTransactionsState(
      status: status ?? this.status,
      data: data ?? this.data,
      error: error ?? this.error,
    );
  }
}
