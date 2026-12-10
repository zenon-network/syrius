import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// ZNN collateral verification step for the pillar creation flow.
class PillarZnnManagementStep extends StatelessWidget {
  /// Creates a [PillarZnnManagementStep].
  const PillarZnnManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.znnAmountController,
    this.onBackPressed,
    super.key,
  });

  /// Account balances for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed by the read-only header.
  final TextEditingController addressController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  /// Controller containing the required ZNN amount.
  final TextEditingController znnAmountController;

  @override
  Widget build(BuildContext context) => NodeZnnManagementStep(
    accountInfo: accountInfo,
    addressController: addressController,
    onNextPressed: onNextPressed,
    onBackPressed: onBackPressed,
    znnAmountController: znnAmountController,
    requiredZnn: pillarRegisterZnnAmount,
    description: context.l10n.disassemblePillarToUnlockCoin(kZnnCoin.symbol),
    nextButtonKey: const Key('pillar_znn_next_button'),
  );
}
