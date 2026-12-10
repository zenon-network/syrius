import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// ZNN collateral verification step for the sentinel creation flow.
class SentinelZnnManagementStep extends StatelessWidget {
  /// Creates a [SentinelZnnManagementStep].
  const SentinelZnnManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.znnAmountController,
    this.onBackPressed,
    super.key,
  });

  /// Account balances for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed in the read-only header.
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
    requiredZnn: sentinelRegisterZnnAmount,
    description: context.l10n.disassembleSentinelToUnlockCoin(kZnnCoin.symbol),
    nextButtonKey: const Key('sentinel_znn_next_button'),
  );
}
