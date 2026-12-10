import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Reskinned completion view shown after a pillar has been registered
/// (Screen 20).
class PillarRegisteredSuccess extends StatelessWidget {
  /// Creates a [PillarRegisteredSuccess].
  const PillarRegisteredSuccess({
    required this.onRegisterAnotherPressed,
    required this.onViewPillarsPressed,
    this.pillarName,
    this.onDonePressed,
    super.key,
  });

  /// Registered Pillar name, when available.
  final String? pillarName;

  /// Called when the user wants to register another pillar.
  final VoidCallback onRegisterAnotherPressed;

  /// Called when the user wants to view the registered pillar.
  final VoidCallback onViewPillarsPressed;

  /// Optional callback when the user dismisses the stepper.
  final VoidCallback? onDonePressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String headline = (pillarName != null && pillarName!.isNotEmpty)
        ? context.l10n.nameIsRegistered(pillarName!)
        : context.l10n.pillarRegistered;

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const PillarRegisteredSuccessAnimation(),
            Transform.translate(
              offset: const Offset(0, -14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    headline,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.l10n.joinsProducersWithinAFewMomentums,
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
                        label: context.l10n.viewPillar,
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        onPressed: onViewPillarsPressed,
                      ),
                      if (onDonePressed != null)
                        SyriusPillButton(
                          label: context.l10n.done,
                          height: 38,
                          onPressed: onDonePressed,
                        ),
                      SyriusGhostButton(
                        label: context.l10n.registerAnotherPillar,
                        onPressed: onRegisterAnotherPressed,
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

/// Animated pillar success illustration.
class PillarRegisteredSuccessAnimation extends StatelessWidget {
  /// Creates a [PillarRegisteredSuccessAnimation].
  const PillarRegisteredSuccessAnimation({super.key});

  @override
  Widget build(BuildContext context) {
    return const SyriusHoverLottie(
      assetPath: 'assets/lottie/ic_anim_pillar.lottie',
      width: 340,
      height: 340,
      fallbackIcon: Icons.dns_outlined,
    );
  }
}
