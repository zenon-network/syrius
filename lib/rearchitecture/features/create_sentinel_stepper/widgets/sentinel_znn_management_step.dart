import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/utils/pillar_rules_utils.dart';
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
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt znnBalance = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final bool sufficient = hasSufficientSpawnZnn(
      znnBalance: znnBalance,
      requiredZnn: sentinelRegisterZnnAmount,
    );
    final String address = addressController.text;
    final String label = kAddressLabelMap[address] ?? address;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.management(kZnnCoin.symbol),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.disassembleSentinelToUnlockCoin(kZnnCoin.symbol),
          style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 16),
        SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SyriusKeyValueRow(
                label: context.l10n.owner,
                value: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
                ),
              ),
              SyriusKeyValueRow(
                label: context.l10n.locks,
                value: Text.rich(
                  TextSpan(
                    children: <InlineSpan>[
                      TextSpan(
                        text: '${znnAmountController.text} ',
                        style: tokens.monoStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: kZnnCoin.symbol,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.znnGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SyriusKeyValueRow(
                label: context.l10n.have,
                value: Row(
                  children: <Widget>[
                    Text(
                      '${znnBalance.addDecimals(coinDecimals)} '
                      '${kZnnCoin.symbol}',
                      style: tokens.monoStyle(
                        fontSize: 13.5,
                        color: sufficient ? tokens.textPrimary : tokens.error,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SyriusStatusBadge(
                      label: sufficient
                          ? context.l10n.active
                          : context.l10n.locks,
                      tone: sufficient
                          ? SyriusBadgeTone.success
                          : SyriusBadgeTone.error,
                      icon: sufficient
                          ? Icons.check_rounded
                          : Icons.warning_amber_rounded,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            if (onBackPressed != null) ...<Widget>[
              SyriusPillButton(
                label: context.l10n.back,
                height: 38,
                onPressed: onBackPressed,
              ),
              const SizedBox(width: 10),
            ],
            KeyedSubtree(
              key: const Key('sentinel_znn_next_button'),
              child: SyriusGradientButton(
                label: context.l10n.next,
                height: 38,
                onPressed: sufficient ? onNextPressed : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
