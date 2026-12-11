import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_donation_stepper/accelerator_donation_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _AcceleratorDonationStep {
  donationAddress,
  donationDetails,
  submitDonation,
}

/// Validates an optional Accelerator amount field against [maxValue].
///
/// Unlike [InputValidators.correctValue] alone, this rejects non-zero inputs
/// even when [maxValue] is zero.
String? validateAcceleratorAmount({
  required String? value,
  required BigInt maxValue,
  required int decimals,
  required BigInt minValue,
  bool canBeBlank = false,
  AppLocalizations? l10n,
}) {
  final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
  if (value == null || value.isEmpty) {
    return canBeBlank ? null : resolvedL10n.enterValidAmount;
  }
  if (value.contains('.') && value.split('.')[1].length > decimals) {
    return resolvedL10n.inputtedNumberHasTooManyDecimals;
  }
  final BigInt parsedAmount;
  try {
    parsedAmount = value.extractDecimals(decimals);
  } on Object {
    return resolvedL10n.error;
  }
  if (maxValue == BigInt.zero) {
    if (parsedAmount == BigInt.zero && minValue == BigInt.zero) {
      return null;
    }
    return resolvedL10n.valueMustBeZero;
  }
  return InputValidators.correctValue(
    value,
    maxValue,
    decimals,
    minValue,
    canBeEqualToMin: true,
    canBeBlank: canBeBlank,
    l10n: resolvedL10n,
  );
}

/// Returns whether the provided ZNN and QSR donation inputs are valid and
/// donate a strictly positive combined amount within the available balances.
bool areDonationInputsValid({
  required String znnInput,
  required String qsrInput,
  required BigInt znnBalance,
  required BigInt qsrBalance,
}) {
  final String? znnError = validateAcceleratorAmount(
    value: znnInput,
    maxValue: znnBalance,
    decimals: coinDecimals,
    minValue: BigInt.zero,
    canBeBlank: true,
  );
  final String? qsrError = validateAcceleratorAmount(
    value: qsrInput,
    maxValue: qsrBalance,
    decimals: coinDecimals,
    minValue: BigInt.zero,
    canBeBlank: true,
  );
  if (znnError != null || qsrError != null) {
    return false;
  }

  final BigInt znnAmount = znnInput.isNotEmpty
      ? znnInput.extractDecimals(coinDecimals)
      : BigInt.zero;
  final BigInt qsrAmount = qsrInput.isNotEmpty
      ? qsrInput.extractDecimals(coinDecimals)
      : BigInt.zero;

  return znnAmount <= znnBalance &&
      qsrAmount <= qsrBalance &&
      (znnAmount > BigInt.zero || qsrAmount > BigInt.zero);
}

/// Guides the user through donating ZNN and/or QSR to Accelerator-Z.
class AcceleratorDonationStepperView extends StatefulWidget {
  /// Creates an [AcceleratorDonationStepperView].
  const AcceleratorDonationStepperView({this._onDonationSubmitted, super.key});

  final VoidCallback? _onDonationSubmitted;

  @override
  State<AcceleratorDonationStepperView> createState() =>
      _AcceleratorDonationStepperViewState();
}

class _AcceleratorDonationStepperViewState
    extends State<AcceleratorDonationStepperView> {
  _AcceleratorDonationStep? _lastCompletedStep;
  _AcceleratorDonationStep _currentStep = _AcceleratorDonationStep.values.first;

  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _znnAmountController = TextEditingController();
  final TextEditingController _qsrAmountController = TextEditingController();

  final GlobalKey<FormState> _znnAmountKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _qsrAmountKey = GlobalKey<FormState>();

  BigInt _znnAmount = BigInt.zero;
  BigInt _qsrAmount = BigInt.zero;

  @override
  void initState() {
    super.initState();
    _addressController.text = kSelectedAddress!;
    context.read<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<SubmitDonationBloc, SubmitDonationState>(
      listener: _onSubmitDonationStateChanged,
      child: BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
        builder: (BuildContext context, MultipleBalanceState state) {
          return switch (state.status) {
            MultipleBalanceStatus.failure => SyriusErrorWidget(state.error!),
            MultipleBalanceStatus.initial ||
            MultipleBalanceStatus.loading => const SyriusLoadingWidget(),
            MultipleBalanceStatus.success => _buildLoadedBody(
              context,
              state.data?[_addressController.text],
            ),
          };
        },
      ),
    );
  }

  void _onSubmitDonationStateChanged(
    BuildContext context,
    SubmitDonationState state,
  ) {
    switch (state) {
      case SubmitDonationInitial() || SubmitDonationLoading():
        break;
      case SubmitDonationDone():
        widget._onDonationSubmitted?.call();
        setState(() {
          _lastCompletedStep = _AcceleratorDonationStep.values.last;
        });
      case SubmitDonationFailure(
        :final SyriusException exception,
        :final List<AccountBlockTemplate> sentBlocks,
        :final bool znnSubmitted,
      ):
        if (sentBlocks.isNotEmpty) {
          widget._onDonationSubmitted?.call();
        }
        if (znnSubmitted) {
          setState(() {
            _znnAmount = BigInt.zero;
            _znnAmountController.clear();
          });
        }
        final Object errorPayload = znnSubmitted
            ? context.l10n.znnDonationSubmittedQsrFailed
            : exception is InvalidDonationAmountException
            ? context.l10n.donationAmountMustBePositive
            : exception;
        unawaited(
          NotificationUtils.sendNotificationError(
            errorPayload,
            context.l10n.errorSubmittingDonation,
          ),
        );
    }
  }

  Widget _buildLoadedBody(BuildContext context, AccountInfo? accountInfo) {
    if (accountInfo == null) {
      return SyriusErrorWidget(context.l10n.balanceUnavailableForAddress);
    }
    return _buildWidgetBody(context, accountInfo);
  }

  Widget _buildWidgetBody(BuildContext context, AccountInfo accountInfo) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompleted =
        _lastCompletedStep == _AcceleratorDonationStep.values.last;
    final BigInt znnBalance = accountInfo.znn() ?? BigInt.zero;
    final BigInt qsrBalance = accountInfo.qsr() ?? BigInt.zero;

    final List<Widget> summaryRows = <Widget>[
      SyriusKeyValueRow(
        label: context.l10n.available,
        labelWidth: 82,
        value: Text(
          '${znnBalance.addDecimals(coinDecimals)} ${kZnnCoin.symbol}\n'
          '${qsrBalance.addDecimals(coinDecimals)} ${kQsrCoin.symbol}',
          style: tokens.monoStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ),
      if (_znnAmount > BigInt.zero || _qsrAmount > BigInt.zero)
        SyriusKeyValueRow(
          label: context.l10n.donate,
          labelWidth: 82,
          value: Text(
            _formatDonationSummary(),
            style: tokens.monoStyle(fontSize: 12, color: tokens.textPrimary),
          ),
        ),
    ];

    final Widget stepContent = isCompleted
        ? _buildCompletedView(context, tokens)
        : switch (_currentStep) {
            _AcceleratorDonationStep.donationAddress =>
              _buildDonationAddressStepContent(context, tokens, accountInfo),
            _AcceleratorDonationStep.donationDetails =>
              _buildDonationDetailsStepContent(context, tokens, accountInfo),
            _AcceleratorDonationStep.submitDonation =>
              _buildSubmitDonationStepContent(context, tokens),
          };

    return SyriusSplitStepperScaffold(
      steps: <String>[
        context.l10n.donationAddress,
        context.l10n.donationDetails,
        context.l10n.submitDonation,
      ],
      currentStep: isCompleted ? 3 : _currentStep.index,
      summaryRows: summaryRows,
      stepContent: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: stepContent,
      ),
    );
  }

  String _formatDonationSummary() {
    final List<String> parts = <String>[
      if (_znnAmount > BigInt.zero)
        '${_znnAmount.addDecimals(coinDecimals)} ${kZnnCoin.symbol}',
      if (_qsrAmount > BigInt.zero)
        '${_qsrAmount.addDecimals(coinDecimals)} ${kQsrCoin.symbol}',
    ];
    return parts.isEmpty ? '—' : parts.join(' · ');
  }

  Widget _buildCompletedView(BuildContext context, SyriusThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SyriusHoverLottie(
            assetPath: 'assets/lottie/ic_anim_zts.lottie',
            width: 160,
            height: 160,
            replayOnHover: false,
            fallbackIcon: Icons.volunteer_activism_outlined,
            fallbackColor: tokens.znnInk,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.donationSubmitted,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              SyriusPillButton(
                label: context.l10n.makeAnotherDonation,
                icon: Icons.refresh_rounded,
                onPressed: _resetStepper,
              ),
              const SizedBox(width: 12),
              SyriusGradientButton(
                label: context.l10n.returnToProjectList,
                height: 38,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _resetStepper() {
    _znnAmountController.clear();
    _qsrAmountController.clear();
    _znnAmount = BigInt.zero;
    _qsrAmount = BigInt.zero;
    setState(() {
      _currentStep = _AcceleratorDonationStep.values.first;
      _lastCompletedStep = null;
    });
  }

  Widget _buildDonationAddressStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
    AccountInfo accountInfo,
  ) {
    final BigInt znnBalance = accountInfo.znn() ?? BigInt.zero;
    final BigInt qsrBalance = accountInfo.qsr() ?? BigInt.zero;
    final bool hasBalance =
        znnBalance > BigInt.zero || qsrBalance > BigInt.zero;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.donationAddress.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: SelectableText(
            _addressController.text,
            style: tokens.monoStyle(fontSize: 12.5, color: tokens.textPrimary),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.info_outline, size: 16, color: tokens.qsrBlue),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.allDonatedFundsGoToAccelerator,
                  style: TextStyle(
                    fontSize: 13,
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.cancel,
              onPressed: () => Navigator.pop(context),
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              key: const Key('donate_step1_continue_button'),
              label: context.l10n.continueText,
              height: 38,
              onPressed: hasBalance
                  ? () {
                      setState(() {
                        _lastCompletedStep =
                            _AcceleratorDonationStep.donationAddress;
                        _currentStep = _AcceleratorDonationStep.donationDetails;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDonationDetailsStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
    AccountInfo accountInfo,
  ) {
    final BigInt znnBalance = accountInfo.znn() ?? BigInt.zero;
    final BigInt qsrBalance = accountInfo.qsr() ?? BigInt.zero;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.totalDonationBudget.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.yourDonationMatters,
          style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 14),
        Form(
          key: _znnAmountKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            key: const Key('donate_znn_amount_field'),
            controller: _znnAmountController,
            inputFormatters: FormatUtils.getAmountTextInputFormatters(
              _znnAmountController.text,
            ),
            style: tokens.monoStyle(fontSize: 15, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.znnAmount,
              helperText:
                  '${context.l10n.available}: '
                  '${znnBalance.addDecimals(coinDecimals)} ${kZnnCoin.symbol}',
              helperStyle: tokens.monoStyle(
                fontSize: 11.5,
                color: tokens.textMuted,
              ),
              suffixIcon: _buildMaxSuffix(
                tokens,
                symbol: kZnnCoin.symbol,
                symbolColor: tokens.znnInk,
                onMax: () {
                  final BigInt maxZnn = accountInfo.getBalance(
                    kZnnCoin.tokenStandard,
                  );
                  setState(() {
                    _znnAmountController.text = maxZnn.addDecimals(
                      coinDecimals,
                    );
                  });
                },
              ),
            ),
            validator: (String? value) => validateAcceleratorAmount(
              value: value,
              maxValue: znnBalance,
              decimals: coinDecimals,
              minValue: BigInt.zero,
              canBeBlank: true,
              l10n: context.l10n,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 14),
        Form(
          key: _qsrAmountKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            key: const Key('donate_qsr_amount_field'),
            controller: _qsrAmountController,
            inputFormatters: FormatUtils.getAmountTextInputFormatters(
              _qsrAmountController.text,
            ),
            style: tokens.monoStyle(fontSize: 15, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.qsrAmount,
              helperText:
                  '${context.l10n.available}: '
                  '${qsrBalance.addDecimals(coinDecimals)} ${kQsrCoin.symbol}',
              helperStyle: tokens.monoStyle(
                fontSize: 11.5,
                color: tokens.textMuted,
              ),
              suffixIcon: _buildMaxSuffix(
                tokens,
                symbol: kQsrCoin.symbol,
                symbolColor: tokens.qsrBlue,
                onMax: () {
                  final BigInt maxQsr = accountInfo.getBalance(
                    kQsrCoin.tokenStandard,
                  );
                  setState(() {
                    _qsrAmountController.text = maxQsr.addDecimals(
                      coinDecimals,
                    );
                  });
                },
              ),
            ),
            validator: (String? value) => validateAcceleratorAmount(
              value: value,
              maxValue: qsrBalance,
              decimals: coinDecimals,
              minValue: BigInt.zero,
              canBeBlank: true,
              l10n: context.l10n,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.goBack,
              onPressed: () {
                setState(() {
                  _currentStep = _AcceleratorDonationStep.donationAddress;
                  _lastCompletedStep = null;
                });
              },
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              key: const Key('donate_step2_continue_button'),
              label: context.l10n.continueText,
              height: 38,
              onPressed: _isInputValid(znnBalance, qsrBalance)
                  ? () {
                      setState(() {
                        _znnAmount = _znnAmountController.text.isNotEmpty
                            ? _znnAmountController.text.extractDecimals(
                                coinDecimals,
                              )
                            : BigInt.zero;
                        _qsrAmount = _qsrAmountController.text.isNotEmpty
                            ? _qsrAmountController.text.extractDecimals(
                                coinDecimals,
                              )
                            : BigInt.zero;
                        _lastCompletedStep =
                            _AcceleratorDonationStep.donationDetails;
                        _currentStep = _AcceleratorDonationStep.submitDonation;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  bool _isInputValid(BigInt znnBalance, BigInt qsrBalance) {
    return areDonationInputsValid(
      znnInput: _znnAmountController.text,
      qsrInput: _qsrAmountController.text,
      znnBalance: znnBalance,
      qsrBalance: qsrBalance,
    );
  }

  Widget _buildSubmitDonationStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return BlocBuilder<SubmitDonationBloc, SubmitDonationState>(
      builder: (BuildContext context, SubmitDonationState state) {
        final bool isLoading = state is SubmitDonationLoading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.from,
                    labelWidth: 100,
                    value: Text(
                      _addressController.text,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.donate,
                    labelWidth: 100,
                    value: Text(
                      _formatDonationSummary(),
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.thankYouForSupportingAccelerator,
              style: TextStyle(
                fontSize: 13,
                color: tokens.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.goBack,
                  onPressed: isLoading
                      ? null
                      : () {
                          setState(() {
                            _currentStep =
                                _AcceleratorDonationStep.donationDetails;
                            _lastCompletedStep =
                                _AcceleratorDonationStep.donationAddress;
                          });
                        },
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  key: const Key('donate_submit_button'),
                  label: context.l10n.submit,
                  height: 38,
                  isLoading: isLoading,
                  onPressed: isLoading
                      ? null
                      : () {
                          context.read<SubmitDonationBloc>().add(
                            SubmitDonationRequested(
                              address: Address.parse(_addressController.text),
                              znnAmount: _znnAmount,
                              qsrAmount: _qsrAmount,
                            ),
                          );
                        },
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildMaxSuffix(
    SyriusThemeTokens tokens, {
    required String symbol,
    required Color symbolColor,
    required VoidCallback onMax,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onMax,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                context.l10n.max,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.znnInk,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            symbol,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: symbolColor,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _addressController.dispose();
    _znnAmountController.dispose();
    _qsrAmountController.dispose();
    super.dispose();
  }
}
