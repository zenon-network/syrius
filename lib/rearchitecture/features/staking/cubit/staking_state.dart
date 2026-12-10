part of 'staking_cubit.dart';

/// This class manages a [StakeList] object representing the list of active
/// staking entries.
/// It tracks the loading, success, or failure of fetching staking data within
/// the [StakingCubit].
class StakingState extends TimerState<StakeList> {
  /// Constructs a new [StakingState] with optional values for [status],
  /// [data], and [error].
  ///
  /// The [data] field holds a [StakeList] object, which contains the list of
  /// active staking entries for a particular address.
  const StakingState({
    super.status,
    super.data,
    super.error,
  });

  /// {@macro state_copy_with}
  @override
  TimerState<StakeList> copyWith({
    TimerStatus? status,
    StakeList? data,
    SyriusException? error,
  }) {
    return StakingState(
      status: status ?? this.status,
      data: data ?? this.data,
      error: error ?? this.error,
    );
  }
}
