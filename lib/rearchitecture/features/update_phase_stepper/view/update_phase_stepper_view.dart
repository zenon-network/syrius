import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_donation_stepper/accelerator_donation_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/update_phase_stepper/update_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _UpdatePhaseStep { phaseDetails, updatePhase }

/// Guides the project owner through updating an active voting phase.
class UpdatePhaseStepperView extends StatefulWidget {
  /// Creates an [UpdatePhaseStepperView].
  const UpdatePhaseStepperView({
    required this._phase,
    required this._project,
    this._onPhaseUpdated,
    super.key,
  });

  final Phase _phase;
  final Project _project;
  final VoidCallback? _onPhaseUpdated;

  @override
  State<UpdatePhaseStepperView> createState() => _UpdatePhaseStepperViewState();
}

class _UpdatePhaseStepperViewState extends State<UpdatePhaseStepperView> {
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _phaseNameController = TextEditingController();
  final TextEditingController _phaseDescriptionController =
      TextEditingController();
  final TextEditingController _phaseUrlController = TextEditingController();
  final TextEditingController _phaseZnnAmountController =
      TextEditingController();
  final TextEditingController _phaseQsrAmountController =
      TextEditingController();

  final GlobalKey<FormState> _phaseNameKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _phaseDescriptionKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _phaseUrlKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _phaseZnnAmountKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _phaseQsrAmountKey = GlobalKey<FormState>();

  _UpdatePhaseStep? _lastCompletedStep;
  _UpdatePhaseStep _currentStep = _UpdatePhaseStep.values.first;

  @override
  void initState() {
    super.initState();
    _addressController.text = kSelectedAddress!;
    _phaseNameController.text = widget._phase.name;
    _phaseDescriptionController.text = widget._phase.description;
    _phaseUrlController.text = widget._phase.url;
    _phaseZnnAmountController.text = widget._phase.znnFundsNeeded.addDecimals(
      coinDecimals,
    );
    _phaseQsrAmountController.text = widget._phase.qsrFundsNeeded.addDecimals(
      coinDecimals,
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompleted = _lastCompletedStep == _UpdatePhaseStep.updatePhase;
    final BigInt remZnn = widget._project.getRemainingZnnFunds();
    final BigInt remQsr = widget._project.getRemainingQsrFunds();

    return BlocListener<UpdatePhaseBloc, UpdatePhaseState>(
      listener: (BuildContext context, UpdatePhaseState state) {
        switch (state) {
          case UpdatePhaseInitial() || UpdatePhaseLoading():
            break;
          case UpdatePhaseDone():
            widget._onPhaseUpdated?.call();
            setState(() {
              _lastCompletedStep = _UpdatePhaseStep.updatePhase;
            });
          case UpdatePhaseFailure(:final SyriusException exception):
            unawaited(
              NotificationUtils.sendNotificationError(
                exception,
                context.l10n.errorUpdatingPhase,
              ),
            );
        }
      },
      child: SyriusSplitStepperScaffold(
        steps: <String>[context.l10n.phaseDetails, context.l10n.updatePhase],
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
                  _UpdatePhaseStep.phaseDetails =>
                    _buildPhaseDetailsStepContent(context, tokens),
                  _UpdatePhaseStep.updatePhase => _buildUpdatePhaseStepContent(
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
            context.l10n.updatePhase,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 22),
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
                    decimals: kZnnCoin.decimals,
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
                    decimals: kQsrCoin.decimals,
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
                        _lastCompletedStep = _UpdatePhaseStep.phaseDetails;
                        _currentStep = _UpdatePhaseStep.updatePhase;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildUpdatePhaseStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return BlocBuilder<UpdatePhaseBloc, UpdatePhaseState>(
      builder: (BuildContext context, UpdatePhaseState state) {
        final bool isLoading = state is UpdatePhaseLoading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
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
                      context.l10n.updatingPhaseResetsVotes,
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
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.goBack,
                  onPressed: isLoading
                      ? null
                      : () {
                          setState(() {
                            _currentStep = _UpdatePhaseStep.phaseDetails;
                            _lastCompletedStep = null;
                          });
                        },
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  label: context.l10n.update,
                  height: 38,
                  isLoading: isLoading,
                  onPressed: isLoading
                      ? null
                      : () {
                          context.read<UpdatePhaseBloc>().add(
                            UpdatePhaseRequested(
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

  bool _areInputDetailsValid() =>
      Validations.projectName(_phaseNameController.text) == null &&
      Validations.projectDescription(_phaseDescriptionController.text) ==
          null &&
      InputValidators.checkUrl(_phaseUrlController.text) == null &&
      validateAcceleratorAmount(
            value: _phaseZnnAmountController.text,
            maxValue: widget._project.getRemainingZnnFunds(),
            decimals: kZnnCoin.decimals,
            minValue: BigInt.zero,
          ) ==
          null &&
      validateAcceleratorAmount(
            value: _phaseQsrAmountController.text,
            maxValue: widget._project.getRemainingQsrFunds(),
            decimals: kQsrCoin.decimals,
            minValue: BigInt.zero,
          ) ==
          null;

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
