import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _Step {
  pillarDetails,
  pillarMomentumReward,
  pillarUpdate,
}

/// Split-pane stepper aiding the user in updating Pillar details
/// (Screen 19 "Same shape").
class UpdatePillarStepperView extends StatefulWidget {
  /// {@macro default_constructor}
  const UpdatePillarStepperView({required this._pillarInfo, super.key});

  final PillarInfo _pillarInfo;

  @override
  State<UpdatePillarStepperView> createState() =>
      _UpdatePillarStepperViewState();
}

class _UpdatePillarStepperViewState extends State<UpdatePillarStepperView> {
  final TextEditingController _pillarNameController = TextEditingController();
  final TextEditingController _pillarRewardController = TextEditingController();
  final TextEditingController _pillarProducerController =
      TextEditingController();

  // When value is null, it means the stepper has completed.
  final ValueNotifier<_Step?> _currentStep = ValueNotifier<_Step?>(
    _Step.pillarDetails,
  );
  bool _navigatingForward = true;

  late final ValueNotifier<double> _momentumRewardPercentageGiven;
  late final ValueNotifier<double> _delegateRewardPercentageGiven;

  @override
  void initState() {
    super.initState();
    _pillarNameController.text = widget._pillarInfo.name;
    _pillarRewardController.text = widget._pillarInfo.withdrawAddress
        .toString();
    _pillarProducerController.text = widget._pillarInfo.producerAddress
        .toString();
    _momentumRewardPercentageGiven = ValueNotifier<double>(
      widget._pillarInfo.giveMomentumRewardPercentage.toDouble(),
    );
    _delegateRewardPercentageGiven = ValueNotifier<double>(
      widget._pillarInfo.giveDelegateRewardPercentage.toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ValueListenableBuilder<_Step?>(
      valueListenable: _currentStep,
      builder: (_, _Step? currentStep, _) {
        final bool completed = currentStep == null;
        final int stepIndex = completed
            ? _Step.values.length
            : currentStep.index;
        final List<String> steps = <String>[
          context.l10n.pillarDetails,
          context.l10n.rewardSharing,
          context.l10n.pillarUpdate,
        ];

        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool isCompact = constraints.maxWidth < 900;
            final Widget activeContent = completed
                ? PillarUpdatedSuccess(
                    pillarName: widget._pillarInfo.name,
                    onViewPillarsPressed: _onViewPillarsPressed,
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isCompact ? double.infinity : 620,
                      ),
                      child: _buildActiveStep(currentStep),
                    ),
                  );

            if (isCompact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildCompactStepBar(tokens, steps, stepIndex),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (Widget child, Animation<double> animation) {
                            final double beginX = _navigatingForward
                                ? 0.04
                                : -0.04;
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(beginX, 0),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                      child: KeyedSubtree(
                        key: ValueKey<int>(stepIndex),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 16,
                          ),
                          child: activeContent,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }

            return SyriusSplitStepperScaffold(
              steps: steps,
              currentStep: stepIndex,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 28,
                vertical: 24,
              ),
              summaryRows: <Widget>[
                _summaryRow(
                  tokens,
                  context.l10n.pillar,
                  Text(
                    widget._pillarInfo.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: Listenable.merge(<Listenable>[
                    _momentumRewardPercentageGiven,
                    _delegateRewardPercentageGiven,
                  ]),
                  builder: (_, _) => _summaryRow(
                    tokens,
                    context.l10n.sharing,
                    Text(
                      '${_momentumRewardPercentageGiven.value.round()}%'
                      ' / '
                      '${_delegateRewardPercentageGiven.value.round()}%',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
              stepContent: activeContent,
            );
          },
        );
      },
    );
  }

  Widget _buildActiveStep(_Step step) {
    return switch (step) {
      _Step.pillarDetails => PillarUpdateDetailsStep(
        onCancelPressed: _onCancelPressed,
        onNextPressed: _navigateToNextStep,
        pillarNameController: _pillarNameController,
        pillarProducerController: _pillarProducerController,
        pillarRewardController: _pillarRewardController,
      ),
      _Step.pillarMomentumReward => PillarUpdateRewardsStep(
        delegateRewardPercentage: _delegateRewardPercentageGiven,
        momentumRewardPercentage: _momentumRewardPercentageGiven,
        onBackPressed: _navigateToPreviousStep,
        onNextPressed: _navigateToNextStep,
      ),
      _Step.pillarUpdate => SubmitPillarUpdateStep(
        delegateRewardPercentage: _delegateRewardPercentageGiven,
        momentumRewardPercentage: _momentumRewardPercentageGiven,
        onBackPressed: _navigateToPreviousStep,
        onUpdateDone: _onUpdateDone,
        pillarNameController: _pillarNameController,
        pillarProducerController: _pillarProducerController,
        pillarRewardController: _pillarRewardController,
      ),
    };
  }

  Widget _buildCompactStepBar(
    SyriusThemeTokens tokens,
    List<String> steps,
    int currentStep,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (int i = 0; i < steps.length; i++) ...<Widget>[
              if (i > 0)
                Container(
                  width: 20,
                  height: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  color: i <= currentStep
                      ? tokens.znnGreen.withValues(alpha: 0.45)
                      : tokens.border,
                ),
              _buildCompactStepChip(tokens, i, steps[i], currentStep),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompactStepChip(
    SyriusThemeTokens tokens,
    int index,
    String label,
    int currentStep,
  ) {
    final bool completed = index < currentStep;
    final bool active = index == currentStep;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: completed ? tokens.znnGreen : Colors.transparent,
            border: Border.all(
              color: completed || active ? tokens.znnGreen : tokens.border,
              width: 1.4,
            ),
          ),
          child: completed
              ? Icon(
                  Icons.check,
                  size: 12,
                  color: tokens.gradientButtonForeground,
                )
              : Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: active ? tokens.znnGreen : tokens.textMuted,
                  ),
                ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? tokens.textPrimary : tokens.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(SyriusThemeTokens tokens, String label, Widget value) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 76,
          child: Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        ),
        Expanded(child: value),
      ],
    );
  }

  void _onCancelPressed() {
    Navigator.pop<bool>(context, false);
  }

  void _onViewPillarsPressed() {
    Navigator.pop<bool>(context, true);
  }

  void _onUpdateDone() {
    _navigatingForward = true;
    _currentStep.value = null;
  }

  void _navigateToNextStep() {
    _navigatingForward = true;
    final int currentStepIndex = _currentStep.value!.index;
    _currentStep.value = _Step.values[currentStepIndex + 1];
  }

  void _navigateToPreviousStep() {
    _navigatingForward = false;
    final int currentStepIndex = _currentStep.value!.index;
    _currentStep.value = _Step.values[currentStepIndex - 1];
  }

  @override
  void dispose() {
    _pillarNameController.dispose();
    _pillarRewardController.dispose();
    _pillarProducerController.dispose();
    _momentumRewardPercentageGiven.dispose();
    _delegateRewardPercentageGiven.dispose();
    _currentStep.dispose();
    super.dispose();
  }
}
