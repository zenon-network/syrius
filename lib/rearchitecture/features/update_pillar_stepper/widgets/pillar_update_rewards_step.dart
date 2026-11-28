import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_pillar_stepper/widgets/pillar_reward_sliders.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Reward distribution step for updating a pillar.
class PillarUpdateRewardsStep extends StatelessWidget {
  /// Creates a [PillarUpdateRewardsStep].
  const PillarUpdateRewardsStep({
    required this.delegateRewardPercentage,
    required this.momentumRewardPercentage,
    required this.onBackPressed,
    required this.onNextPressed,
    super.key,
  });

  /// Percentage of delegation rewards given to delegators.
  final ValueNotifier<double> delegateRewardPercentage;

  /// Percentage of momentum rewards given to delegators.
  final ValueNotifier<double> momentumRewardPercentage;

  /// Called when the user returns to the previous step.
  final VoidCallback onBackPressed;

  /// Called when the user continues to the submit step.
  final VoidCallback onNextPressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.rewardSharing,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 16),
        PillarRewardSliders(
          delegateRewardPercentage: delegateRewardPercentage,
          momentumRewardPercentage: momentumRewardPercentage,
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.back,
              height: 38,
              onPressed: onBackPressed,
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              label: context.l10n.next,
              height: 38,
              onPressed: onNextPressed,
            ),
          ],
        ),
      ],
    );
  }
}
