import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_donation_stepper/accelerator_donation_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_phase_stepper/create_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _PhaseCreationStep { phaseDetails, submitPhase }

/// Guides the project owner through creating a new Accelerator phase.
class CreatePhaseStepperView extends StatefulWidget {
  /// Creates a [CreatePhaseStepperView].
  const CreatePhaseStepperView({
    required this._project,
    this._onPhaseCreated,
    super.key,
  });

  final Project _project;
  final VoidCallback? _onPhaseCreated;

  @override
  State<CreatePhaseStepperView> createState() => _CreatePhaseStepperViewState();
}

class _CreatePhaseStepperViewState extends State<CreatePhaseStepperView> {
  _PhaseCreationStep? _lastCompletedStep;
  _PhaseCreationStep _currentStep = _PhaseCreationStep.values.first;

  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _phaseNameController = TextEditingController();
  final TextEditingController _phaseDescriptionController =
      TextEditingController();
  final TextEditingController _phaseUrlController = TextEditingController();
  final TextEditingController _phaseZnnAmountController =
      TextEditingController();
  final TextEditingController _phaseQsrAmountController =
      TextEditingController();

  GlobalKey<FormState> _phaseNameKey = GlobalKey<FormState>();
  GlobalKey<FormState> _phaseDescriptionKey = GlobalKey<FormState>();
  GlobalKey<FormState> _phaseUrlKey = GlobalKey<FormState>();
  GlobalKey<FormState> _phaseZnnAmountKey = GlobalKey<FormState>();
  GlobalKey<FormState> _phaseQsrAmountKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _addressController.text = kSelectedAddress!;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompleted =
        _lastCompletedStep == _PhaseCreationStep.values.last;
    final BigInt remZnn = widget._project.getRemainingZnnFunds();
    final BigInt remQsr = widget._project.getRemainingQsrFunds();

    return BlocListener<CreatePhaseBloc, CreatePhaseState>(
      listener: (BuildContext context, CreatePhaseState state) {
        switch (state) {
          case CreatePhaseInitial() || CreatePhaseLoading():
            break;
          case CreatePhaseDone():
            widget._onPhaseCreated?.call();
            setState(() {
              _lastCompletedStep = _PhaseCreationStep.values.last;
            });
          case CreatePhaseFailure(:final SyriusException exception):
            unawaited(
              NotificationUtils.sendNotificationError(
                exception,
                context.l10n.errorCreatingPhase,
              ),
            );
        }
      },
      child: SyriusSplitStepperScaffold(
        steps: <String>[context.l10n.phaseDetails, context.l10n.submitPhase],
        currentStep: isCompleted ? 2 : _currentStep.index,
        summaryRows: <Widget>[
          SyriusKeyValueRow(
            label: context.l10n.name,
            labelWidth: 82,
            value: Text(
              widget._project.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: tokens.textPrimary),
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.available,
            labelWidth: 82,
            value: Text(
              '${remZnn.addDecimals(coinDecimals)} ${kZnnCoin.symbol}\n'
              '${remQsr.addDecimals(coinDecimals)} ${kQsrCoin.symbol}',
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
        stepContent: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: isCompleted
              ? _buildCompletedView(context, tokens)
              : switch (_currentStep) {
                  _PhaseCreationStep.phaseDetails =>
                    _buildPhaseDetailsStepContent(context, tokens),
                  _PhaseCreationStep.submitPhase =>
                    _buildSubmitPhaseStepContent(context, tokens),
                },
        ),
      ),
    );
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
            fallbackIcon: Icons.check_circle_outline_rounded,
            fallbackColor: tokens.znnInk,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.submitPhase,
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
                label: context.l10n.createAnotherPhase,
                icon: Icons.refresh_rounded,
                onPressed: () {
                  _clearInput();
                  setState(() {
                    _currentStep = _PhaseCreationStep.values.first;
                    _lastCompletedStep = null;
                  });
                },
              ),
              const SizedBox(width: 12),
              SyriusGradientButton(
                label: context.l10n.viewPhases,
                height: 38,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPhaseDetailsStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.phaseBelongsToProject(
            widget._project.id.toShortString(),
          ),
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.phaseName.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _phaseNameKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            controller: _phaseNameController,
            style: TextStyle(fontSize: 14, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.phaseName,
            ),
            onChanged: (_) => setState(() {}),
            validator: Validations.projectName,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.phaseDescription.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _phaseDescriptionKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            controller: _phaseDescriptionController,
            minLines: 2,
            maxLines: 4,
            style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.phaseDescription,
            ),
            onChanged: (_) => setState(() {}),
            validator: Validations.projectDescription,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.phaseUrl.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _phaseUrlKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            controller: _phaseUrlController,
            style: tokens.monoStyle(color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.phaseUrl,
              helperText: context.l10n.showcaseProgressOfProject,
              helperStyle: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            onChanged: (_) => setState(() {}),
            validator: (String? value) =>
                InputValidators.checkUrl(value, l10n: context.l10n),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          context.l10n.totalPhaseBudget.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Form(
                key: _phaseZnnAmountKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: TextFormField(
                  controller: _phaseZnnAmountController,
                  inputFormatters: FormatUtils.getAmountTextInputFormatters(
                    _phaseZnnAmountController.text,
                  ),
                  style: tokens.monoStyle(
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: tokens.surfaceElevated,
                    hintText: context.l10n.znnAmount,
                    suffixIcon: _buildMaxSuffix(
                      tokens,
                      symbol: kZnnCoin.symbol,
                      symbolColor: tokens.znnInk,
                      onMax: () {
                        setState(() {
                          _phaseZnnAmountController.text = widget._project
                              .getRemainingZnnFunds()
                              .addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => validateAcceleratorAmount(
                    value: value,
                    maxValue: widget._project.getRemainingZnnFunds(),
                    decimals: coinDecimals,
                    minValue: BigInt.zero,
                    l10n: context.l10n,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Form(
                key: _phaseQsrAmountKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: TextFormField(
                  controller: _phaseQsrAmountController,
                  inputFormatters: FormatUtils.getAmountTextInputFormatters(
                    _phaseQsrAmountController.text,
                  ),
                  style: tokens.monoStyle(
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: tokens.surfaceElevated,
                    hintText: context.l10n.qsrAmount,
                    suffixIcon: _buildMaxSuffix(
                      tokens,
                      symbol: kQsrCoin.symbol,
                      symbolColor: tokens.qsrBlue,
                      onMax: () {
                        setState(() {
                          _phaseQsrAmountController.text = widget._project
                              .getRemainingQsrFunds()
                              .addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => validateAcceleratorAmount(
                    value: value,
                    maxValue: widget._project.getRemainingQsrFunds(),
                    decimals: coinDecimals,
                    minValue: BigInt.zero,
                    l10n: context.l10n,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
          ],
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
              label: context.l10n.continueText,
              height: 38,
              onPressed: _areInputDetailsValid()
                  ? () {
                      setState(() {
                        _lastCompletedStep = _PhaseCreationStep.phaseDetails;
                        _currentStep = _PhaseCreationStep.submitPhase;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSubmitPhaseStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final BigInt remainingZnnBudget =
        widget._project.getRemainingZnnFunds() -
        _tryExtractAmount(_phaseZnnAmountController.text);
    final BigInt remainingQsrBudget =
        widget._project.getRemainingQsrFunds() -
        _tryExtractAmount(_phaseQsrAmountController.text);

    return BlocBuilder<CreatePhaseBloc, CreatePhaseState>(
      builder: (BuildContext context, CreatePhaseState state) {
        final bool isLoading = state is CreatePhaseLoading;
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
                    label: context.l10n.phaseName,
                    labelWidth: 100,
                    value: Text(
                      _phaseNameController.text,
                      style: TextStyle(fontSize: 13, color: tokens.textPrimary),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.phaseUrl,
                    labelWidth: 100,
                    value: Text(
                      _phaseUrlController.text,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.budget,
                    labelWidth: 100,
                    value: Text(
                      '${_phaseZnnAmountController.text} ${kZnnCoin.symbol} · '
                      '${_phaseQsrAmountController.text} ${kQsrCoin.symbol}',
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.remainingBudgetForNextPhases(
                remainingZnnBudget.addDecimals(coinDecimals),
                kZnnCoin.symbol,
                remainingQsrBudget.addDecimals(coinDecimals),
                kQsrCoin.symbol,
              ),
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textSecondary,
                height: 1.4,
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
                            _currentStep = _PhaseCreationStep.phaseDetails;
                            _lastCompletedStep = null;
                          });
                        },
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  label: context.l10n.submit,
                  height: 38,
                  isLoading: isLoading,
                  onPressed: isLoading
                      ? null
                      : () {
                          context.read<CreatePhaseBloc>().add(
                            CreatePhaseRequested(
                              address: Address.parse(_addressController.text),
                              projectId: widget._project.id,
                              name: _phaseNameController.text,
                              description: _phaseDescriptionController.text,
                              url: _phaseUrlController.text,
                              znnFundsNeeded: _phaseZnnAmountController.text
                                  .extractDecimals(coinDecimals),
                              qsrFundsNeeded: _phaseQsrAmountController.text
                                  .extractDecimals(coinDecimals),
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

  BigInt _tryExtractAmount(String value) {
    if (value.isEmpty) {
      return BigInt.zero;
    }
    try {
      return value.extractDecimals(coinDecimals);
    } on Object {
      return BigInt.zero;
    }
  }

  bool _areInputDetailsValid() =>
      Validations.projectName(_phaseNameController.text) == null &&
      Validations.projectDescription(_phaseDescriptionController.text) ==
          null &&
      InputValidators.checkUrl(_phaseUrlController.text) == null &&
      validateAcceleratorAmount(
            value: _phaseZnnAmountController.text,
            maxValue: widget._project.getRemainingZnnFunds(),
            decimals: coinDecimals,
            minValue: BigInt.zero,
          ) ==
          null &&
      validateAcceleratorAmount(
            value: _phaseQsrAmountController.text,
            maxValue: widget._project.getRemainingQsrFunds(),
            decimals: coinDecimals,
            minValue: BigInt.zero,
          ) ==
          null;

  void _clearInput() {
    _phaseNameController.clear();
    _phaseDescriptionController.clear();
    _phaseUrlController.clear();
    _phaseZnnAmountController.clear();
    _phaseQsrAmountController.clear();
    _phaseNameKey = GlobalKey<FormState>();
    _phaseDescriptionKey = GlobalKey<FormState>();
    _phaseUrlKey = GlobalKey<FormState>();
    _phaseZnnAmountKey = GlobalKey<FormState>();
    _phaseQsrAmountKey = GlobalKey<FormState>();
  }

  @override
  void dispose() {
    _addressController.dispose();
    _phaseNameController.dispose();
    _phaseDescriptionController.dispose();
    _phaseUrlController.dispose();
    _phaseZnnAmountController.dispose();
    _phaseQsrAmountController.dispose();
    super.dispose();
  }
}
