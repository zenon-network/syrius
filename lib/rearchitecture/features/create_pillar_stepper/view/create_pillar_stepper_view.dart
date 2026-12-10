import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/navigation_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _Step { checkPlasma, qsrManagement, znnManagement, deployPillar }

/// Split-pane stepper guiding the user through spawning a Pillar
/// (Screens 19–20).
class CreatePillarStepperView extends StatefulWidget {
  /// Creates a [CreatePillarStepperView].
  const CreatePillarStepperView({super.key});

  @override
  State<CreatePillarStepperView> createState() => _MainPillarState();
}

class _MainPillarState extends State<CreatePillarStepperView> {
  final TextEditingController _qsrAmountController = TextEditingController();
  final TextEditingController _znnAmountController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();

  // When value is null, it means the stepper has completed.
  final ValueNotifier<_Step?> _currentStep = ValueNotifier<_Step?>(
    _Step.checkPlasma,
  );
  bool _navigatingForward = true;
  String? _registeredPillarName;
  String? _registeredBlockHash;

  String _selectedExplorer(BuildContext context) {
    try {
      return context.read<AppUiPreferencesNotifier>().selectedExplorer;
    } on ProviderNotFoundException {
      return kExplorer;
    }
  }

  @override
  void initState() {
    super.initState();
    _znnAmountController.text = pillarRegisterZnnAmount.addDecimals(
      coinDecimals,
    );
    _addressController.text = kSelectedAddress!;
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
      builder: (_, MultipleBalanceState state) {
        final AccountInfo? accountInfo = state.data?[_addressController.text];
        return switch (state.status) {
          MultipleBalanceStatus.failure => SyriusErrorWidget(state.error!),
          MultipleBalanceStatus.initial => const SyriusLoadingWidget(),
          MultipleBalanceStatus.loading ||
          MultipleBalanceStatus.success when accountInfo != null => _buildBody(
            context,
            accountInfo,
          ),
          MultipleBalanceStatus.loading ||
          MultipleBalanceStatus.success => const SyriusLoadingWidget(),
        };
      },
    );
  }

  Widget _buildBody(BuildContext context, AccountInfo accountInfo) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ValueListenableBuilder<_Step?>(
      valueListenable: _currentStep,
      builder: (_, _Step? currentStep, _) {
        final bool completed = currentStep == null;
        final int stepIndex = completed
            ? _Step.values.length
            : currentStep.index;
        final Widget? blockSummaryRow =
            completed &&
                _registeredBlockHash != null &&
                _registeredBlockHash!.isNotEmpty
            ? CreateNodeStepperShell.buildSummaryRow(
                tokens,
                context.l10n.block,
                InkWell(
                  onTap: () => unawaited(
                    NavigationUtils.openUrl(
                      '${_selectedExplorer(context)}/transaction/'
                      '$_registeredBlockHash',
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        _shortenHash(_registeredBlockHash!),
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 12,
                        color: tokens.textMuted,
                      ),
                    ],
                  ),
                ),
              )
            : null;

        return CreateNodeStepperShell<
          CreatePillarQsrInfoBloc,
          CreatePillarQsrInfoData
        >(
          accountInfo: accountInfo,
          stepIndex: stepIndex,
          completed: completed,
          navigatingForward: _navigatingForward,
          requiredZnn: pillarRegisterZnnAmount,
          fallbackSlotFeeText: '— ${kQsrCoin.symbol}',
          completedTrailingSummaryRow: blockSummaryRow,
          activeContent: completed
              ? PillarRegisteredSuccess(
                  pillarName: _registeredPillarName,
                  onViewPillarsPressed: () =>
                      Navigator.of(context).pop<String>(_registeredPillarName),
                  onDonePressed: () => Navigator.of(context).pop<String>(),
                  onRegisterAnotherPressed: _onRegisterAnotherPressed,
                )
              : _buildActiveStep(currentStep, accountInfo),
        );
      },
    );
  }

  Widget _buildActiveStep(_Step step, AccountInfo accountInfo) {
    return switch (step) {
      _Step.checkPlasma => PillarPlasmaCheckStep(
        addressController: _addressController,
        onNextPressed: _onPlasmaCheckNextPressed,
      ),
      _Step.qsrManagement => PillarQsrManagementStep(
        accountInfo: accountInfo,
        addressController: _addressController,
        onBackPressed: _navigateToPreviousStep,
        onNextPressed: _navigateToNextStep,
        qsrAmountController: _qsrAmountController,
      ),
      _Step.znnManagement => PillarZnnManagementStep(
        accountInfo: accountInfo,
        addressController: _addressController,
        onBackPressed: _navigateToPreviousStep,
        onNextPressed: _navigateToNextStep,
        znnAmountController: _znnAmountController,
      ),
      _Step.deployPillar => DeployPillarStep(
        onBackPressed: _navigateToPreviousStep,
        onDeployDone: _onDeployDone,
        onDeployDoneWithName: (String name) {
          _registeredPillarName = name;
        },
        onDeployDoneWithBlock: (AccountBlockTemplate block) {
          try {
            final String hash = block.hash.toString();
            if (hash.isNotEmpty && hash != emptyHash.toString()) {
              _registeredBlockHash = hash;
            }
          } on Object {
            // Mock blocks in widget tests may leave hash uninitialized.
          }
        },
      ),
    };
  }

  void _onRegisterAnotherPressed() {
    _navigatingForward = false;
    _registeredPillarName = null;
    _registeredBlockHash = null;
    _qsrAmountController.clear();
    _currentStep.value = _Step.checkPlasma;
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
    context.read<CreatePillarQsrInfoBloc>().add(
      FetchRequestData(address: Address.parse(_addressController.text)),
    );
  }

  void _onDeployDone() {
    _navigatingForward = true;
    _currentStep.value = null;
  }

  void _navigateToNextStep() {
    _navigatingForward = true;
    final int currentStepIndex = _currentStep.value!.index;
    _currentStep.value = _Step.values[currentStepIndex + 1];
  }

  void _navigateToPreviousStep() {
    final _Step? current = _currentStep.value;
    if (current == null || current.index == 0) {
      return;
    }
    _navigatingForward = false;
    _currentStep.value = _Step.values[current.index - 1];
  }

  void _onPlasmaCheckNextPressed() {
    _navigateToNextStep();
    context.read<CreatePillarQsrInfoBloc>().add(
      FetchRequestData(address: Address.parse(_addressController.text)),
    );
  }

  static String _shortenHash(String hash) {
    if (hash.length <= 12) {
      return hash;
    }
    return '${hash.substring(0, 4)}…${hash.substring(hash.length - 4)}';
  }

  @override
  void dispose() {
    _qsrAmountController.dispose();
    _znnAmountController.dispose();
    _addressController.dispose();
    _currentStep.dispose();
    super.dispose();
  }
}
