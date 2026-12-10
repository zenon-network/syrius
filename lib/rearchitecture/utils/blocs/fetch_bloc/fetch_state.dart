part of 'fetch_bloc.dart';

/// The generic class for the states used in [FetchBloc].
sealed class FetchState<T extends Object> extends Equatable {
  /// Creates a new instance.
  const FetchState();

  @override
  List<Object> get props => <Object>[];
}

/// State emitted when fetching data fails.
final class FetchFailure<T extends Object> extends FetchState<T> {
  /// Creates a new instance.
  const FetchFailure({required this.exception});

  /// The error that caused the fetch operation to fail.
  final SyriusException exception;

  @override
  List<Object> get props => <Object>[exception];
}

/// Initial state before any fetch action has been taken.
final class FetchInitial<T extends Object> extends FetchState<T> {
  /// Creates a new instance.
  const FetchInitial();
}

/// State emitted when data has been successfully fetched.
final class FetchPopulated<T extends Object> extends FetchState<T> {
  /// Creates a new instance.
  const FetchPopulated({required this.data});

  /// The fetched data.
  final T data;

  @override
  List<Object> get props => <Object>[data];
}
