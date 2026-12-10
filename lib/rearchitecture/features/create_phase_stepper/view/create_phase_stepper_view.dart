import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_donation_stepper/accelerator_donation_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_phase_stepper/create_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _PhaseStep { phaseDetails, submitPhase }

/// Input payload captured by [AcceleratorPhaseStepperView] on submission.
class AcceleratorPhaseFormSubmission {
  /// Creates an [AcceleratorPhaseFormSubmission].
  const AcceleratorPhaseFormSubmission({
    required this.address,
    required this.projectId,
    required this.name,
    required this.description,
    required this.url,
    required this.znnFundsNeeded,
    required this.qsrFundsNeeded,
  });

  /// Selected owner address submitting the transaction.
  final Address address;

  /// Parent Accelerator-Z project hash.
  final Hash projectId;

  /// Phase title.
  final String name;

  /// Phase description.
  final String description;

  /// Phase showcase URL.
  final String url;

  /// ZNN budget requested for the phase.
  final BigInt znnFundsNeeded;

  /// QSR budget requested for the phase.
  final BigInt qsrFundsNeeded;
}

/// Guides the project owner through creating a new Accelerator phase.
class CreatePhaseStepperView extends StatelessWidget {
  /// Creates a [CreatePhaseStepperView].
  const CreatePhaseStepperView({
    required this._project,
    this._onPhaseCreated,
    super.key,
  });

  final Project _project;
  final VoidCallback? _onPhaseCreated;

  @override
  Widget build(BuildContext context) {
    return AcceleratorPhaseStepperView<CreatePhaseBloc, CreatePhaseState>(
      project: _project,
      onCompleted: _onPhaseCreated,
      isLoading: (CreatePhaseState state) => state is CreatePhaseLoading,
      isDone: (CreatePhaseState state) => state is CreatePhaseDone,
      failureException: (CreatePhaseState state) =>
          state is CreatePhaseFailure ? state.exception : null,
      secondStepLabel: context.l10n.submitPhase,
      submitButtonLabel: context.l10n.submit,
      errorTitle: context.l10n.errorCreatingPhase,
      urlHelperText: context.l10n.showcaseProgressOfProject,
      showUrlAndRemainingBudgetInSummary: true,
      allowCreateAnother: true,
      onSubmit: (BuildContext context, AcceleratorPhaseFormSubmission data) {
        context.read<CreatePhaseBloc>().add(
          CreatePhaseRequested(
            address: data.address,
            projectId: data.projectId,
            name: data.name,
            description: data.description,
            url: data.url,
            znnFundsNeeded: data.znnFundsNeeded,
            qsrFundsNeeded: data.qsrFundsNeeded,
          ),
        );
      },
    );
  }
}

/// Shared two-step Accelerator phase form used by both create and update phase
/// steppers.
class AcceleratorPhaseStepperView<B extends StateStreamable<S>, S>
    extends StatefulWidget {
  /// Creates an [AcceleratorPhaseStepperView].
  const AcceleratorPhaseStepperView({
    required this.project,
    required this.isLoading,
    required this.isDone,
    required this.failureException,
    required this.secondStepLabel,
    required this.submitButtonLabel,
    required this.errorTitle,
    required this.onSubmit,
    this.initialPhase,
    this.onCompleted,
    this.urlHelperText,
    this.warningText,
    this.showUrlAndRemainingBudgetInSummary = false,
    this.allowCreateAnother = false,
    super.key,
  });

  /// Parent Accelerator-Z project.
  final Project project;

  /// Optional existing phase used to prefill form fields when updating.
  final Phase? initialPhase;

  /// Optional callback invoked once the phase transaction completes.
  final VoidCallback? onCompleted;

  /// Returns whether a state represents an in-flight submission.
  final bool Function(S state) isLoading;

  /// Returns whether a state represents a completed submission.
  final bool Function(S state) isDone;

  /// Extracts the failure exception from a state, or `null` if not failed.
  final SyriusException? Function(S state) failureException;

  /// Localized label for the confirmation step and completion title.
  final String secondStepLabel;

  /// Localized label for the primary submit button.
  final String submitButtonLabel;

  /// Localized error notification title on submission failure.
  final String errorTitle;

  /// Optional helper text shown under the phase URL field.
  final String? urlHelperText;

  /// Optional warning callout shown on the confirmation step.
  final String? warningText;

  /// Whether the confirmation step displays the phase URL and remaining budget.
  final bool showUrlAndRemainingBudgetInSummary;

  /// Whether the completion view offers a "Create another phase" reset button.
  final bool allowCreateAnother;

  /// Dispatches the create or update event to [B].
  final void Function(BuildContext context, AcceleratorPhaseFormSubmission data)
  onSubmit;

  @override
  State<AcceleratorPhaseStepperView<B, S>> createState() =>
      _AcceleratorPhaseStepperViewState<B, S>();
}

class _AcceleratorPhaseStepperViewState<B extends StateStreamable<S>, S>
    extends State<AcceleratorPhaseStepperView<B, S>> {
  _PhaseStep? _lastCompletedStep;
  _PhaseStep _currentStep = _PhaseStep.phaseDetails;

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
    final Phase? phase = widget.initialPhase;
    if (phase != null) {
      _phaseNameController.text = phase.name;
      _phaseDescriptionController.text = phase.description;
      _phaseUrlController.text = phase.url;
      _phaseZnnAmountController.text = phase.znnFundsNeeded.addDecimals(
        coinDecimals,
      );
      _phaseQsrAmountController.text = phase.qsrFundsNeeded.addDecimals(
        coinDecimals,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompleted = _lastCompletedStep == _PhaseStep.submitPhase;
    final BigInt remZnn = widget.project.getRemainingZnnFunds();
    final BigInt remQsr = widget.project.getRemainingQsrFunds();

    return BlocListener<B, S>(
      listener: (BuildContext context, S state) {
        if (widget.isDone(state)) {
          widget.onCompleted?.call();
          setState(() {
            _lastCompletedStep = _PhaseStep.submitPhase;
          });
          return;
        }
        final SyriusException? exception = widget.failureException(state);
        if (exception != null) {
          unawaited(
            NotificationUtils.sendNotificationError(
              exception,
              widget.errorTitle,
            ),
          );
        }
      },
      child: SyriusSplitStepperScaffold(
        steps: <String>[context.l10n.phaseDetails, widget.secondStepLabel],
        currentStep: isCompleted ? 2 : _currentStep.index,
        summaryRows: <Widget>[
          SyriusKeyValueRow(
            label: context.l10n.name,
            labelWidth: 82,
            value: Text(
              widget.project.name,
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
                  _PhaseStep.phaseDetails => _buildPhaseDetailsStepContent(
                    context,
                    tokens,
                  ),
                  _PhaseStep.submitPhase => _buildSubmitStepContent(
                    context,
                    tokens,
                  ),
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
            widget.secondStepLabel,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 22),
          if (widget.allowCreateAnother)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.createAnotherPhase,
                  icon: Icons.refresh_rounded,
                  onPressed: () {
                    _clearInput();
                    setState(() {
                      _currentStep = _PhaseStep.phaseDetails;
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
            )
          else
            SyriusGradientButton(
              label: context.l10n.viewPhases,
              height: 38,
              onPressed: () => Navigator.pop(context),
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
            widget.project.id.toShortString(),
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
              helperText: widget.urlHelperText,
              helperStyle: widget.urlHelperText == null
                  ? null
                  : TextStyle(fontSize: 11.5, color: tokens.textMuted),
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
                          _phaseZnnAmountController.text = widget.project
                              .getRemainingZnnFunds()
                              .addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => validateAcceleratorAmount(
                    value: value,
                    maxValue: widget.project.getRemainingZnnFunds(),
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
                          _phaseQsrAmountController.text = widget.project
                              .getRemainingQsrFunds()
                              .addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => validateAcceleratorAmount(
                    value: value,
                    maxValue: widget.project.getRemainingQsrFunds(),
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
                        _lastCompletedStep = _PhaseStep.phaseDetails;
                        _currentStep = _PhaseStep.submitPhase;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSubmitStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final BigInt remainingZnnBudget =
        widget.project.getRemainingZnnFunds() -
        _tryExtractAmount(_phaseZnnAmountController.text);
    final BigInt remainingQsrBudget =
        widget.project.getRemainingQsrFunds() -
        _tryExtractAmount(_phaseQsrAmountController.text);

    return BlocBuilder<B, S>(
      builder: (BuildContext context, S state) {
        final bool isLoading = widget.isLoading(state);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (widget.warningText != null) ...<Widget>[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.warningSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: tokens.warning.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: tokens.warning,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.warningText!,
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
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
                  if (widget.showUrlAndRemainingBudgetInSummary)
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
            if (widget.showUrlAndRemainingBudgetInSummary) ...<Widget>[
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
            ],
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.goBack,
                  onPressed: isLoading
                      ? null
                      : () {
                          setState(() {
                            _currentStep = _PhaseStep.phaseDetails;
                            _lastCompletedStep = null;
                          });
                        },
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  label: widget.submitButtonLabel,
                  height: 38,
                  isLoading: isLoading,
                  onPressed: isLoading
                      ? null
                      : () => widget.onSubmit(
                          context,
                          AcceleratorPhaseFormSubmission(
                            address: Address.parse(_addressController.text),
                            projectId: widget.project.id,
                            name: _phaseNameController.text,
                            description: _phaseDescriptionController.text,
                            url: _phaseUrlController.text,
                            znnFundsNeeded: _phaseZnnAmountController.text
                                .extractDecimals(coinDecimals),
                            qsrFundsNeeded: _phaseQsrAmountController.text
                                .extractDecimals(coinDecimals),
                          ),
                        ),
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
            maxValue: widget.project.getRemainingZnnFunds(),
            decimals: coinDecimals,
            minValue: BigInt.zero,
          ) ==
          null &&
      validateAcceleratorAmount(
            value: _phaseQsrAmountController.text,
            maxValue: widget.project.getRemainingQsrFunds(),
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
