import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';

/// QSR cost and deposit values required to create a pillar.
class CreatePillarQsrInfoData extends Equatable implements QsrSlotInfoData {
  /// Creates pillar QSR info data.
  const CreatePillarQsrInfoData({
    required this.cost,
    required this.deposit,
  });

  /// QSR amount required to create the pillar.
  @override
  final BigInt cost;

  /// QSR amount deposited for pillar creation.
  @override
  final BigInt deposit;

  @override
  List<Object?> get props => <Object?>[cost, deposit];
}
