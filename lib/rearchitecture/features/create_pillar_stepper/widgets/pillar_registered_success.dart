import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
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
    final String headline = (pillarName != null && pillarName!.isNotEmpty)
        ? context.l10n.nameIsRegistered(pillarName!)
        : context.l10n.pillarRegistered;

    return NodeRegisteredSuccess(
      animation: const PillarRegisteredSuccessAnimation(),
      headline: headline,
      subtitle: context.l10n.joinsProducersWithinAFewMomentums,
      actions: <Widget>[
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
