import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Success UI shown after a token has been created (Screen 20 / 25 shape).
class TokenCreatedSuccess extends StatelessWidget {
  /// Creates a [TokenCreatedSuccess].
  const TokenCreatedSuccess({
    required this.onCreateAnotherTokenPressed,
    required this.onViewTokensPressed,
    this.tokenName,
    super.key,
  });

  /// Called when the user wants to create another token.
  final VoidCallback onCreateAnotherTokenPressed;

  /// Called when the user wants to return to the tokens view.
  final VoidCallback onViewTokensPressed;

  /// Optional name of the newly issued token.
  final String? tokenName;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SyriusHoverLottie(
              assetPath: 'assets/lottie/ic_anim_zts.lottie',
              width: 180,
              height: 180,
              replayOnHover: false,
              fallbackIcon: Icons.toll_outlined,
              fallbackColor: tokens.znnInk,
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.tokenCreated,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            if (tokenName != null && tokenName!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                tokenName!,
                style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
              ),
            ],
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: <Widget>[
                SyriusGradientButton(
                  label: context.l10n.viewMyTokens,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  onPressed: onViewTokensPressed,
                ),
                SyriusPillButton(
                  label: context.l10n.createAnotherToken,
                  height: 38,
                  onPressed: onCreateAnotherTokenPressed,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Animated token success illustration.
class TokenCreatedSuccessAnimation extends StatelessWidget {
  /// Creates a [TokenCreatedSuccessAnimation].
  const TokenCreatedSuccessAnimation({super.key});

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Positioned(
      right: 50,
      child: SizedBox(
        width: 400,
        height: 400,
        child: Center(
          child: SyriusHoverLottie(
            assetPath: 'assets/lottie/ic_anim_zts.lottie',
            width: 320,
            height: 320,
            replayOnHover: false,
            fallbackIcon: Icons.toll_outlined,
            fallbackColor: tokens.znnInk,
          ),
        ),
      ),
    );
  }
}
