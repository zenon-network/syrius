part of 'transfer_token_bloc.dart';

/// Base class for transfer-token events.
sealed class TransferTokenEvent extends Equatable {
  /// Creates a [TransferTokenEvent].
  const TransferTokenEvent();

  @override
  List<Object?> get props => <Object?>[];
}

/// Requests transferring ownership of a token to a new address.
final class TransferTokenRequested extends TransferTokenEvent {
  /// Creates a [TransferTokenRequested] event.
  const TransferTokenRequested({
    required this.newOwnerAddress,
    required this.token,
  });

  /// Address that will become the token owner.
  final Address newOwnerAddress;

  /// Token whose ownership will be transferred.
  final Token token;

  @override
  List<Object?> get props => <Object?>[newOwnerAddress, token];
}

/// Requests updating a ZTS token's mintable and burnable flags on-chain.
final class UpdateTokenFlagsRequested extends TransferTokenEvent {
  /// Creates an [UpdateTokenFlagsRequested] event.
  const UpdateTokenFlagsRequested({
    required this.token,
    required this.isMintable,
    required this.isBurnable,
  });

  /// Token whose flags will be updated.
  final Token token;

  /// Updated mintable flag.
  final bool isMintable;

  /// Updated burnable flag.
  final bool isBurnable;

  @override
  List<Object?> get props => <Object?>[token, isMintable, isBurnable];
}
