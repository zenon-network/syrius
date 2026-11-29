import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/utils/pillar_rules_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Reward distribution sliders for pillar registration and updates.
class PillarRewardSliders extends StatelessWidget {
  /// Creates [PillarRewardSliders].
  const PillarRewardSliders({
    required this.delegateRewardPercentage,
    required this.momentumRewardPercentage,
    super.key,
  });

  /// Percentage of delegation rewards given to delegators.
  final ValueNotifier<double> delegateRewardPercentage;

  /// Percentage of momentum rewards given to delegators.
  final ValueNotifier<double> momentumRewardPercentage;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ReskinnedRewardSlider(
          sliderKey: const Key('pillar_momentum_reward_slider'),
          label: context.l10n.percentageOfMomentumRewards,
          notifier: momentumRewardPercentage,
        ),
        const SizedBox(height: 16),
        _ReskinnedRewardSlider(
          sliderKey: const Key('pillar_delegation_reward_slider'),
          label: context.l10n.percentageDelegationRewardsGiven,
          notifier: delegateRewardPercentage,
        ),
      ],
    );
  }
}

class _ReskinnedRewardSlider extends StatelessWidget {
  const _ReskinnedRewardSlider({
    required this.label,
    required this.notifier,
    this.sliderKey,
  });

  final Key? sliderKey;
  final String label;
  final ValueNotifier<double> notifier;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ValueListenableBuilder<double>(
      valueListenable: notifier,
      builder: (BuildContext context, double value, _) {
        final int pct = value.round().clamp(
          kMinPillarRewardPercentage,
          kMaxPillarRewardPercentage,
        );
        return SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '$pct%',
                    style: tokens.monoStyle(
                      fontWeight: FontWeight.w600,
                      color: tokens.znnGreen,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: tokens.znnGreen,
                  inactiveTrackColor: tokens.border,
                  thumbColor: tokens.znnGreen,
                  overlayColor: tokens.znnGreen.withValues(alpha: 0.16),
                  valueIndicatorColor: tokens.surfaceSubtle,
                  valueIndicatorTextStyle: tokens.monoStyle(
                    fontSize: 12,
                    color: tokens.textPrimary,
                  ),
                  tickMarkShape: SliderTickMarkShape.noTickMark,
                ),
                child: Slider(
                  key: sliderKey,
                  value: pct.toDouble(),
                  min: kMinPillarRewardPercentage.toDouble(),
                  max: kMaxPillarRewardPercentage.toDouble(),
                  divisions:
                      kMaxPillarRewardPercentage - kMinPillarRewardPercentage,
                  label: '$pct%',
                  onChanged: (double newValue) {
                    notifier.value = newValue.roundToDouble();
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    context.l10n.pillarsWithNumber(
                      computeOwnerRewardPercentage(pct),
                    ),
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                  Text(
                    context.l10n.delegators(pct),
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
