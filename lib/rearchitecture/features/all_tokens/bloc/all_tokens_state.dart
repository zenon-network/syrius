part of 'all_tokens_bloc.dart';

/// Base class for states emitted while retrieving network tokens.
sealed class AllTokensState extends Equatable {
  /// Creates a token state.
  const AllTokensState();

  @override
  List<Object?> get props => <Object?>[];
}

/// Initial state before all tokens have been requested.
final class AllTokensInitial extends AllTokensState {
  /// Creates the initial token state.
  const AllTokensInitial();
}

/// Failure state emitted when retrieving all tokens fails.
final class AllTokensFailure extends AllTokensState {
  /// Creates a token failure state.
  const AllTokensFailure({required this.exception});

  /// The error that prevented all tokens from being retrieved.
  final SyriusException exception;

  @override
  List<Object?> get props => <Object?>[exception];
}

/// Populated state containing every token available on the network.
final class AllTokensPopulated extends AllTokensState {
  /// Creates a populated token state.
  const AllTokensPopulated({required this.data});

  /// The available all tokens.
  final List<Token> data;

  @override
  List<Object?> get props => <Object?>[data];
}
