import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Reskinned completion view shown after a pillar has been updated.
class PillarUpdatedSuccess extends StatelessWidget {
  /// Creates a [PillarUpdatedSuccess].
  const PillarUpdatedSuccess({
    required this.onViewPillarsPressed,
    this.pillarName,
    super.key,
  });

  /// Updated Pillar name, when available.
  final String? pillarName;

  /// Called when the user wants to return to the pillars view.
  final VoidCallback onViewPillarsPressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String headline = (pillarName != null && pillarName!.isNotEmpty)
        ? context.l10n.nameUpdated(pillarName!)
        : context.l10n.pillarUpdated;

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const PillarUpdatedSuccessAnimation(),
            Transform.translate(
              offset: const Offset(0, -12),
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
                    context.l10n.updatedAddressesAndSharesNextMomentum,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SyriusGradientButton(
                    label: context.l10n.viewPillar,
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    onPressed: onViewPillarsPressed,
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
class PillarUpdatedSuccessAnimation extends StatelessWidget {
  /// Creates a [PillarUpdatedSuccessAnimation].
  const PillarUpdatedSuccessAnimation({super.key});

  @override
  Widget build(BuildContext context) {
    return const SyriusHoverLottie(
      assetPath: 'assets/lottie/ic_anim_pillar.lottie',
      width: 280,
      height: 280,
      fallbackIcon: Icons.dns_outlined,
    );
  }
}
