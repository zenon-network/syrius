import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Step that displays the token issuance address and checks available ZNN.
class TokenZnnCheckStep extends StatelessWidget {
  /// Creates a [TokenZnnCheckStep].
  const TokenZnnCheckStep({
    required this.accountInfo,
    required this.addressController,
    required this.onContinuePressed,
    required this.tokenData,
    super.key,
  });

  /// Account info for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed by the address card.
  final TextEditingController addressController;

  /// Called when the user can continue to token details.
  final VoidCallback onContinuePressed;

  /// Token data draft updated by this step.
  final ValueNotifier<NewTokenData> tokenData;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt znnBalance = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final bool hasEnoughZnn = znnBalance >= tokenZtsIssueFeeInZnn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.tokenCreation,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.tokenIssuanceAddressDescription,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.l10n.address.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              const SizedBox(height: 4),
              Text(
                addressController.text,
                overflow: TextOverflow.ellipsis,
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: tokens.border),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    context.l10n.available.toUpperCase(),
                    style: tokens.microLabelStyle(),
                  ),
                  Text(
                    '${znnBalance.addDecimals(coinDecimals)} '
                    '${kZnnCoin.symbol}',
                    style: tokens.monoStyle(
                      fontWeight: FontWeight.w600,
                      color: hasEnoughZnn ? tokens.znnGreen : tokens.error,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        SyriusGradientButton(
          key: const Key('token_znn_next_button'),
          label: context.l10n.continueText,
          onPressed: hasEnoughZnn
              ? () {
                  tokenData.value = tokenData.value.copyWith(
                    address: addressController.text,
                  );
                  onContinuePressed();
                }
              : null,
        ),
      ],
    );
  }
}
