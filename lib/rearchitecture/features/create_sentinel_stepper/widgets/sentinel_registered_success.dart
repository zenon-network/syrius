import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Reskinned completion view shown after a sentinel has been registered
/// (Screen 20 "Same shape").
class SentinelRegisteredSuccess extends StatelessWidget {
  /// Creates a [SentinelRegisteredSuccess].
  const SentinelRegisteredSuccess({
    required this.onViewSentinelsPressed,
    this.onDonePressed,
    super.key,
  });

  /// Called when the user wants to return to the sentinels view.
  final VoidCallback onViewSentinelsPressed;

  /// Optional secondary dismiss callback.
  final VoidCallback? onDonePressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SentinelRegisteredSuccessAnimation(),
            Transform.translate(
              offset: const Offset(0, -14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    context.l10n.sentinelRegistered,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.l10n.useZnnControllerDeploySentinel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: <Widget>[
                      SyriusGradientButton(
                        label: context.l10n.viewSentinels,
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        onPressed: onViewSentinelsPressed,
                      ),
                      if (onDonePressed != null)
                        SyriusPillButton(
                          label: context.l10n.done,
                          height: 38,
                          onPressed: onDonePressed,
                        ),
                      SyriusGhostButton(
                        label: context.l10n.znnController,
                        icon: Icons.open_in_new_rounded,
                        onPressed: () =>
                            unawaited(NavigationUtils.openUrl(kZnnController)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Animated sentinel success illustration.
class SentinelRegisteredSuccessAnimation extends StatelessWidget {
  /// Creates a [SentinelRegisteredSuccessAnimation].
  const SentinelRegisteredSuccessAnimation({super.key});

  @override
  Widget build(BuildContext context) {
    return const SyriusHoverLottie(
      assetPath: 'assets/lottie/ic_anim_sentinel.lottie',
      width: 340,
      height: 340,
      fallbackIcon: Icons.shield_outlined,
    );
  }
}
