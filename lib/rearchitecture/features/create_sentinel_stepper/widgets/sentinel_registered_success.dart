import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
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
  Widget build(BuildContext context) => NodeRegisteredSuccess(
    animation: const SentinelRegisteredSuccessAnimation(),
    headline: context.l10n.sentinelRegistered,
    subtitle: context.l10n.useZnnControllerDeploySentinel,
    actions: <Widget>[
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
        onPressed: () => unawaited(NavigationUtils.openUrl(kZnnController)),
      ),
    ],
  );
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
