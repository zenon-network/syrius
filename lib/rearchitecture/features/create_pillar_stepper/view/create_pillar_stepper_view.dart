import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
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

  bool _isHideBalancesEnabled(BuildContext context) {
    try {
      return context.watch<AppUiPreferencesNotifier>().hideBalances;
    } on ProviderNotFoundException {
      return false;
    }
  }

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
        final bool hideBalances = _isHideBalancesEnabled(context);
        final BigInt znnHave = accountInfo.getBalance(kZnnCoin.tokenStandard);
        final String haveValue = hideBalances
            ? '•••••• ${kZnnCoin.symbol}'
            : '${znnHave.addDecimals(coinDecimals)} ${kZnnCoin.symbol}';
        final String lockedZnn = pillarRegisterZnnAmount.addDecimals(
          coinDecimals,
        );
        final List<String> steps = <String>[
          context.l10n.plasmaCheck,
          context.l10n.depositQsr,
          context.l10n.management(kZnnCoin.symbol),
          context.l10n.register,
        ];

        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool isCompact = constraints.maxWidth < 900;
            final Widget activeContent = completed
                ? PillarRegisteredSuccess(
                    pillarName: _registeredPillarName,
                    onViewPillarsPressed: () => Navigator.of(
                      context,
                    ).pop<String>(_registeredPillarName),
                    onDonePressed: () => Navigator.of(context).pop<String>(),
                    onRegisterAnotherPressed: _onRegisterAnotherPressed,
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isCompact ? double.infinity : 620,
                      ),
                      child: _buildActiveStep(currentStep, accountInfo),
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
                BlocBuilder<
                  CreatePillarQsrInfoBloc,
                  FetchState<CreatePillarQsrInfoData>
                >(
                  builder: (_, FetchState<CreatePillarQsrInfoData> qsrState) {
                    final (String slotFeeValue, bool isDeposited) =
                        switch (qsrState) {
                          FetchPopulated<CreatePillarQsrInfoData>(
                            :final CreatePillarQsrInfoData data,
                          ) =>
                            (
                              '${data.cost.addDecimals(coinDecimals)} '
                                  '${kQsrCoin.symbol}',
                              data.deposit >= data.cost &&
                                  data.cost > BigInt.zero,
                            ),
                          _ => ('— ${kQsrCoin.symbol}', false),
                        };
                    return _summaryRow(
                      tokens,
                      context.l10n.slotFee,
                      Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            TextSpan(
                              text: slotFeeValue,
                              style: tokens.monoStyle(
                                fontSize: 12.5,
                                color: tokens.textPrimary,
                              ),
                            ),
                            if (isDeposited && !completed)
                              TextSpan(
                                text: ' ${context.l10n.depositedLowercase}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.znnInk,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                _summaryRow(
                  tokens,
                  completed ? context.l10n.lockedText : context.l10n.locks,
                  Text(
                    '$lockedZnn ${kZnnCoin.symbol}',
                    style: tokens.monoStyle(
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (completed &&
                    _registeredBlockHash != null &&
                    _registeredBlockHash!.isNotEmpty)
                  _summaryRow(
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
                else
                  _summaryRow(
                    tokens,
                    context.l10n.have,
                    Text(
                      haveValue,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textPrimary,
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
