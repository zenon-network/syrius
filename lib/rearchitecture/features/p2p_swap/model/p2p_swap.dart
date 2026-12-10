import 'package:equatable/equatable.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'p2p_swap.g.dart';

// The name of the variables are self-explanatory
// ignore_for_file: public_member_api_docs
enum P2pSwapType {
  native,
  crosschain,
}

enum P2pSwapState {
  pending,
  active,
  completed,
  reclaimable,
  unsuccessful,
  error,
}

enum P2pSwapMode {
  htlc,
}

enum P2pSwapDirection {
  outgoing,
  incoming,
}

enum P2pSwapChain {
  nom,
  btc,
  other,
}

const Object _unset = Object();

T? _resolveOptionalCopyField<T>(
  Object? value,
  T? current,
  String parameterName,
) {
  if (identical(value, _unset)) {
    return current;
  }
  if (value is T?) {
    return value;
  }
  throw ArgumentError.value(value, parameterName, 'Expected $T or null');
}

sealed class P2pSwap extends Equatable {
  const P2pSwap._();

  const factory P2pSwap.htlc({
    required String hashLock,
    required String initialHtlcId,
    required int initialHtlcExpirationTime,
    required int hashType,
    required String id,
    required int chainId,
    required P2pSwapType type,
    required P2pSwapDirection direction,
    required String selfAddress,
    required String counterpartyAddress,
    required BigInt fromAmount,
    required Token fromToken,
    required P2pSwapChain fromChain,
    required P2pSwapChain toChain,
    required int startTime,
    required P2pSwapState state,
    P2pSwapMode mode,
    BigInt? toAmount,
    Token? toToken,
    String? counterHtlcId,
    int? counterHtlcExpirationTime,
    String? preimage,
  }) = HtlcSwap;

  factory P2pSwap.fromJson(Map<String, dynamic> json) =>
      HtlcSwap.fromJson(json);

  String get hashLock;
  String get initialHtlcId;
  int get initialHtlcExpirationTime;
  int get hashType;
  String get id;
  int get chainId;
  P2pSwapType get type;
  P2pSwapDirection get direction;
  String get selfAddress;
  String get counterpartyAddress;
  BigInt get fromAmount;
  Token get fromToken;
  P2pSwapChain get fromChain;
  P2pSwapChain get toChain;
  int get startTime;
  P2pSwapState get state;
  P2pSwapMode get mode;
  BigInt? get toAmount;
  Token? get toToken;
  String? get counterHtlcId;
  int? get counterHtlcExpirationTime;
  String? get preimage;

  Map<String, dynamic> toJson();

  P2pSwap copyWith({
    String? hashLock,
    String? initialHtlcId,
    int? initialHtlcExpirationTime,
    int? hashType,
    String? id,
    int? chainId,
    P2pSwapType? type,
    P2pSwapDirection? direction,
    String? selfAddress,
    String? counterpartyAddress,
    BigInt? fromAmount,
    Token? fromToken,
    P2pSwapChain? fromChain,
    P2pSwapChain? toChain,
    int? startTime,
    P2pSwapState? state,
    P2pSwapMode? mode,
    Object? toAmount = _unset,
    Object? toToken = _unset,
    Object? counterHtlcId = _unset,
    Object? counterHtlcExpirationTime = _unset,
    Object? preimage = _unset,
  });
}

@JsonSerializable(explicitToJson: true)
class HtlcSwap extends P2pSwap {
  const HtlcSwap({
    required this.hashLock,
    required this.initialHtlcId,
    required this.initialHtlcExpirationTime,
    required this.hashType,
    required this.id,
    required this.chainId,
    required this.type,
    required this.direction,
    required this.selfAddress,
    required this.counterpartyAddress,
    required this.fromAmount,
    required this.fromToken,
    required this.fromChain,
    required this.toChain,
    required this.startTime,
    required this.state,
    this.mode = P2pSwapMode.htlc,
    this.toAmount,
    this.toToken,
    this.counterHtlcId,
    this.counterHtlcExpirationTime,
    this.preimage,
  }) : super._();

  factory HtlcSwap.fromJson(Map<String, dynamic> json) =>
      _$HtlcSwapFromJson(_normalizeTokenJson(json));

  @override
  final String hashLock;

  @override
  final String initialHtlcId;

  @override
  final int initialHtlcExpirationTime;

  @override
  final int hashType;

  @override
  final String id;

  @override
  final int chainId;

  @override
  final P2pSwapType type;

  @override
  final P2pSwapDirection direction;

  @override
  final String selfAddress;

  @override
  final String counterpartyAddress;

  @override
  final BigInt fromAmount;

  @override
  final Token fromToken;

  @override
  final P2pSwapChain fromChain;

  @override
  final P2pSwapChain toChain;

  @override
  final int startTime;

  @override
  final P2pSwapState state;

  @override
  final P2pSwapMode mode;

  @override
  final BigInt? toAmount;

  @override
  final Token? toToken;

  @override
  final String? counterHtlcId;

  @override
  final int? counterHtlcExpirationTime;

  @override
  final String? preimage;

  @override
  Map<String, dynamic> toJson() => _$HtlcSwapToJson(this);

  @override
  HtlcSwap copyWith({
    String? hashLock,
    String? initialHtlcId,
    int? initialHtlcExpirationTime,
    int? hashType,
    String? id,
    int? chainId,
    P2pSwapType? type,
    P2pSwapDirection? direction,
    String? selfAddress,
    String? counterpartyAddress,
    BigInt? fromAmount,
    Token? fromToken,
    P2pSwapChain? fromChain,
    P2pSwapChain? toChain,
    int? startTime,
    P2pSwapState? state,
    P2pSwapMode? mode,
    Object? toAmount = _unset,
    Object? toToken = _unset,
    Object? counterHtlcId = _unset,
    Object? counterHtlcExpirationTime = _unset,
    Object? preimage = _unset,
  }) => HtlcSwap(
    hashLock: hashLock ?? this.hashLock,
    initialHtlcId: initialHtlcId ?? this.initialHtlcId,
    initialHtlcExpirationTime:
        initialHtlcExpirationTime ?? this.initialHtlcExpirationTime,
    hashType: hashType ?? this.hashType,
    id: id ?? this.id,
    chainId: chainId ?? this.chainId,
    type: type ?? this.type,
    direction: direction ?? this.direction,
    selfAddress: selfAddress ?? this.selfAddress,
    counterpartyAddress: counterpartyAddress ?? this.counterpartyAddress,
    fromAmount: fromAmount ?? this.fromAmount,
    fromToken: fromToken ?? this.fromToken,
    fromChain: fromChain ?? this.fromChain,
    toChain: toChain ?? this.toChain,
    startTime: startTime ?? this.startTime,
    state: state ?? this.state,
    mode: mode ?? this.mode,
    toAmount: _resolveOptionalCopyField<BigInt>(
      toAmount,
      this.toAmount,
      'toAmount',
    ),
    toToken: _resolveOptionalCopyField<Token>(
      toToken,
      this.toToken,
      'toToken',
    ),
    counterHtlcId: _resolveOptionalCopyField<String>(
      counterHtlcId,
      this.counterHtlcId,
      'counterHtlcId',
    ),
    counterHtlcExpirationTime: _resolveOptionalCopyField<int>(
      counterHtlcExpirationTime,
      this.counterHtlcExpirationTime,
      'counterHtlcExpirationTime',
    ),
    preimage: _resolveOptionalCopyField<String>(
      preimage,
      this.preimage,
      'preimage',
    ),
  );

  @override
  String toString() =>
      'HtlcSwap(id: $id, chainId: $chainId, mode: $mode, type: $type, '
      'direction: $direction, state: $state, '
      'preimage: ${preimage == null ? 'null' : '[REDACTED]'})';

  @override
  List<Object?> get props => <Object?>[
    hashLock,
    initialHtlcId,
    initialHtlcExpirationTime,
    hashType,
    id,
    chainId,
    type,
    direction,
    selfAddress,
    counterpartyAddress,
    fromAmount,
    fromToken,
    fromChain,
    toChain,
    startTime,
    state,
    mode,
    toAmount,
    toToken,
    counterHtlcId,
    counterHtlcExpirationTime,
    preimage,
  ];
}

Map<String, dynamic> _normalizeTokenJson(Map<String, dynamic> json) {
  final Map<String, dynamic> normalizedJson = Map<String, dynamic>.of(json);

  normalizedJson['fromToken'] ??= _legacyTokenJson(
    tokenStandard: json['fromTokenStandard'] as String,
    symbol: json['fromSymbol'] as String,
    decimals: (json['fromDecimals'] as num).toInt(),
  );

  if (normalizedJson['toToken'] == null &&
      json['toTokenStandard'] != null &&
      json['toSymbol'] != null &&
      json['toDecimals'] != null) {
    normalizedJson['toToken'] = _legacyTokenJson(
      tokenStandard: json['toTokenStandard'] as String,
      symbol: json['toSymbol'] as String,
      decimals: (json['toDecimals'] as num).toInt(),
    );
  }

  return normalizedJson;
}

Map<String, dynamic> _legacyTokenJson({
  required String tokenStandard,
  required String symbol,
  required int decimals,
}) => <String, dynamic>{
  'name': symbol,
  'symbol': symbol,
  'domain': '',
  'totalSupply': '0',
  'decimals': decimals,
  'owner': emptyAddress.toString(),
  'tokenStandard': tokenStandard,
  'maxSupply': '0',
  'isBurnable': false,
  'isMintable': false,
  'isUtility': false,
};
