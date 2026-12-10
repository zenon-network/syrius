import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';

/// QSR deposit and cost data required for sentinel creation.
class CreateSentinelQsrInfoData extends Equatable implements QsrSlotInfoData {
  /// Creates a new [CreateSentinelQsrInfoData].
  const CreateSentinelQsrInfoData({
    required this.cost,
    required this.deposit,
  });

  /// The QSR cost required to register a sentinel.
  @override
  final BigInt cost;

  /// The QSR already deposited by the address.
  @override
  final BigInt deposit;

  @override
  List<Object?> get props => <Object?>[cost, deposit];
}
