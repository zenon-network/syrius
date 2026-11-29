part of 'send_transaction_bloc.dart';

/// The base class for events in `SendPaymentBloc`.
sealed class SendTransactionEvent extends Equatable {}

/// Event to initiate sending a transfer.
class SendTransactionInitiate extends SendTransactionEvent {
  /// Creates a [SendTransactionInitiate] event.
  SendTransactionInitiate({
    required this.fromAddress,
    required this.toAddress,
    required this.amount,
    required this.token,
    this.data,
    this.inFlightTrackerId,
    this.requestId,
  });

  /// The address from which the payment is sent.
  final String fromAddress;

  /// The address to which the payment is sent.
  final String toAddress;

  /// The amount to be transferred.
  final BigInt amount;

  /// Optional data associated with the transfer.
  final List<int>? data;

  /// The token being transferred.
  final Token token;

  /// Optional [InFlightTxTracker] entry ID updated directly by
  /// [SendTransactionBloc] upon broadcast or failure so navigating away mid-PoW
  /// never strands the tracker.
  final String? inFlightTrackerId;

  /// Optional correlation ID echoed onto emitted [SendTransactionState]s so
  /// root and tab listeners match terminal outcomes strictly to the send that
  /// originated them (preventing stale pre-lock sends from corrupting newer
  /// sends after unlock).
  final String? requestId;

  /// Correlation ID carried onto emitted states, defaulting to
  /// [inFlightTrackerId] when [requestId] is omitted.
  String? get effectiveRequestId => requestId ?? inFlightTrackerId;

  @override
  List<Object?> get props => <Object?>[
    fromAddress,
    toAddress,
    amount,
    token,
    data,
    inFlightTrackerId,
    requestId,
  ];
}

/// Event to initiate sending a transfer using an existing account block.
class SendTransactionInitiateFromBlock extends SendTransactionEvent {
  /// Creates a [SendTransactionInitiateFromBlock] event.
  SendTransactionInitiateFromBlock({
    required this.block,
    required this.fromAddress,
    required this.reasonForGeneratingPlasma,
    this.inFlightTrackerId,
    this.requestId,
  });

  /// The account block template representing the transfer.
  final AccountBlockTemplate block;

  /// The address from which the payment is sent.
  final String fromAddress;

  /// The reason for generating plasma that will be displayed to the user, in a
  /// notification.
  final String reasonForGeneratingPlasma;

  /// Optional [InFlightTxTracker] entry ID updated directly by
  /// [SendTransactionBloc] upon broadcast or failure.
  final String? inFlightTrackerId;

  /// Optional correlation ID echoed onto emitted [SendTransactionState]s.
  final String? requestId;

  /// Correlation ID carried onto emitted states, defaulting to
  /// [inFlightTrackerId] when [requestId] is omitted.
  String? get effectiveRequestId => requestId ?? inFlightTrackerId;

  @override
  List<Object?> get props => <Object?>[
    block,
    fromAddress,
    inFlightTrackerId,
    requestId,
  ];
}
