import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _Step { checkPlasma, qsrManagement, znnManagement, deploySentinel }

/// Split-pane stepper guiding the user through spawning a Sentinel
/// (Screens 19–20 "Same shape").
class CreateSentinelStepperView extends StatefulWidget {
  /// {@macro default_constructor}
  const CreateSentinelStepperView({super.key});

  @override
  State<CreateSentinelStepperView> createState() => _MainSentinelState();
}

class _MainSentinelState extends State<CreateSentinelStepperView> {
  final TextEditingController _qsrAmountController = TextEditingController();
  final TextEditingController _znnAmountController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();

  // When value is null, it means the stepper has completed.
  final ValueNotifier<_Step?> _currentStep = ValueNotifier<_Step?>(
    _Step.checkPlasma,
  );
  bool _navigatingForward = true;

  @override
  void initState() {
    super.initState();
    _znnAmountController.text = sentinelRegisterZnnAmount.addDecimals(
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
    final String slotQsr = sentinelRegisterQsrAmount.addDecimals(coinDecimals);
    return ValueListenableBuilder<_Step?>(
      valueListenable: _currentStep,
      builder: (_, _Step? currentStep, _) {
        final bool completed = currentStep == null;
        final int stepIndex = completed
            ? _Step.values.length
            : currentStep.index;
        return CreateNodeStepperShell<
          CreateSentinelQsrInfoBloc,
          CreateSentinelQsrInfoData
        >(
          accountInfo: accountInfo,
          stepIndex: stepIndex,
          completed: completed,
          navigatingForward: _navigatingForward,
          requiredZnn: sentinelRegisterZnnAmount,
          fallbackSlotFeeText: '$slotQsr ${kQsrCoin.symbol}',
          activeContent: completed
              ? SentinelRegisteredSuccess(
                  onViewSentinelsPressed: () =>
                      Navigator.of(context).pop<bool>(true),
                  onDonePressed: () => Navigator.of(context).pop<bool>(true),
                )
              : _buildActiveStep(currentStep, accountInfo),
        );
      },
    );
  }

  Widget _buildActiveStep(_Step step, AccountInfo accountInfo) {
    return switch (step) {
      _Step.checkPlasma => SentinelPlasmaCheckStep(
        addressController: _addressController,
        onNextPressed: _onPlasmaCheckNextPressed,
      ),
      _Step.qsrManagement => SentinelQsrManagementStep(
        accountInfo: accountInfo,
        addressController: _addressController,
        onBackPressed: _navigateToPreviousStep,
        onNextPressed: _navigateToNextStep,
        qsrAmountController: _qsrAmountController,
      ),
      _Step.znnManagement => SentinelZnnManagementStep(
        accountInfo: accountInfo,
        addressController: _addressController,
        onBackPressed: _navigateToPreviousStep,
        onNextPressed: _navigateToNextStep,
        znnAmountController: _znnAmountController,
      ),
      _Step.deploySentinel => DeploySentinelStep(
        onBackPressed: _navigateToPreviousStep,
        onDeployDone: _onDeployDone,
      ),
    };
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
    context.read<CreateSentinelQsrInfoBloc>().add(
      FetchRequestData(address: Address.parse(_addressController.text)),
    );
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
