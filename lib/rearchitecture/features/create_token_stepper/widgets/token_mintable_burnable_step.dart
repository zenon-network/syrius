import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Step that collects token mint and burn options (Screen 25).
class TokenMintableBurnableStep extends StatefulWidget {
  /// Creates a [TokenMintableBurnableStep].
  const TokenMintableBurnableStep({
    required this.onBackPressed,
    required this.onContinuePressed,
    required this.tokenData,
    super.key,
  });

  /// Called when the user wants to go back.
  final VoidCallback onBackPressed;

  /// Called when the user continues.
  final VoidCallback onContinuePressed;

  /// Token data draft updated by this step.
  final ValueNotifier<NewTokenData> tokenData;

  @override
  State<TokenMintableBurnableStep> createState() =>
      _TokenMintableBurnableStepState();
}

class _TokenMintableBurnableStepState extends State<TokenMintableBurnableStep> {
  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildOptionTile(
          tokens: tokens,
          checkboxKey: const Key('token_mintable_checkbox'),
          value: widget.tokenData.value.isMintable,
          title: context.l10n.mintable,
          description: context.l10n.tokenMintableTooltip,
          onChanged: (bool value) {
            widget.tokenData.value = widget.tokenData.value.copyWith(
              isMintable: value,
            );
          },
        ),
        const SizedBox(height: 12),
        _buildOptionTile(
          tokens: tokens,
          checkboxKey: const Key('token_burnable_checkbox'),
          value: widget.tokenData.value.isBurnable,
          title: context.l10n.burnableToken,
          description: context.l10n.tokenBurnTooltip,
          onChanged: (bool value) {
            widget.tokenData.value = widget.tokenData.value.copyWith(
              isBurnable: value,
            );
          },
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.goBack,
              onPressed: widget.onBackPressed,
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              key: const Key('token_options_next_button'),
              label: context.l10n.continueText,
              onPressed: widget.onContinuePressed,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOptionTile({
    required SyriusThemeTokens tokens,
    required Key checkboxKey,
    required bool value,
    required String title,
    required String description,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: value
              ? tokens.znnGreen.withValues(alpha: 0.45)
              : tokens.border,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Checkbox(
            key: checkboxKey,
            activeColor: tokens.znnGreen,
            checkColor: tokens.gradientButtonForeground,
            side: BorderSide(color: tokens.textMuted, width: 1.5),
            value: value,
            onChanged: (bool? next) {
              if (next != null) {
                onChanged(next);
              }
            },
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
