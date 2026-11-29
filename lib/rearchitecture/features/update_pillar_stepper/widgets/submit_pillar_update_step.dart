import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Final step that reviews and submits the pillar update transaction.
class SubmitPillarUpdateStep extends StatelessWidget {
  /// Creates a [SubmitPillarUpdateStep].
  const SubmitPillarUpdateStep({
    required this.delegateRewardPercentage,
    required this.momentumRewardPercentage,
    required this.onBackPressed,
    required this.onUpdateDone,
    required this.pillarNameController,
    required this.pillarProducerController,
    required this.pillarRewardController,
    super.key,
  });

  /// Percentage of delegation rewards given to delegators.
  final ValueNotifier<double> delegateRewardPercentage;

  /// Percentage of momentum rewards given to delegators.
  final ValueNotifier<double> momentumRewardPercentage;

  /// Called when the user returns to the previous step.
  final VoidCallback onBackPressed;

  /// Called when the update operation completes successfully.
  final VoidCallback onUpdateDone;

  /// Controller containing the pillar name.
  final TextEditingController pillarNameController;

  /// Controller containing the reward address.
  final TextEditingController pillarRewardController;

  /// Controller containing the producer address.
  final TextEditingController pillarProducerController;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocConsumer<UpdatePillarBloc, UpdatePillarState>(
      listener: (BuildContext context, UpdatePillarState state) {
        if (state is UpdatePillarDone) {
          onUpdateDone();
        } else if (state is UpdatePillarFailure) {
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorUpdatingPillar,
            ),
          );
        }
      },
      builder: (BuildContext context, UpdatePillarState state) {
        final bool submitting = state is UpdatePillarLoading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.pillarUpdate,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            SyriusCard(
              backgroundColor: tokens.surfaceElevated,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.name,
                    value: Text(
                      pillarNameController.text,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.producer,
                    value: Text(
                      pillarProducerController.text,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.reward,
                    value: Text(
                      pillarRewardController.text,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.sharing,
                    value: Text(
                      context.l10n.blockAndDelegateShare(
                        momentumRewardPercentage.value.round(),
                        delegateRewardPercentage.value.round(),
                      ),
                      style: tokens.monoStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.back,
                  height: 38,
                  onPressed: submitting ? null : onBackPressed,
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  label: context.l10n.update,
                  height: 38,
                  isLoading: submitting,
                  onPressed: submitting
                      ? null
                      : () => _onUpdatePressed(context),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _onUpdatePressed(BuildContext context) {
    context.read<UpdatePillarBloc>().add(
      UpdatePillarRequested(
        pillarName: pillarNameController.text,
        blockProducingAddress: Address.parse(pillarProducerController.text),
        rewardAddress: Address.parse(pillarRewardController.text),
        giveBlockRewardPercentage: momentumRewardPercentage.value.toInt(),
        giveDelegateRewardPercentage: delegateRewardPercentage.value.toInt(),
      ),
    );
  }
}
