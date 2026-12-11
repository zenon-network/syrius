import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_projects/accelerator_projects.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_project_stepper/create_project_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _ProjectCreationStep { projectCreation, projectDetails, submitProject }

/// Guides the user through creating a new Accelerator-Z project.
class CreateProjectStepperView extends StatefulWidget {
  /// Creates a [CreateProjectStepperView].
  const CreateProjectStepperView({this._onProjectCreated, super.key});

  final VoidCallback? _onProjectCreated;

  @override
  State<CreateProjectStepperView> createState() =>
      _CreateProjectStepperViewState();
}

class _CreateProjectStepperViewState extends State<CreateProjectStepperView> {
  _ProjectCreationStep? _lastCompletedStep;
  _ProjectCreationStep _currentStep = _ProjectCreationStep.values.first;

  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _projectNameController = TextEditingController();
  final TextEditingController _projectDescriptionController =
      TextEditingController();
  final TextEditingController _projectUrlController = TextEditingController();
  final TextEditingController _projectZnnAmountController =
      TextEditingController();
  final TextEditingController _projectQsrAmountController =
      TextEditingController();

  GlobalKey<FormState> _projectNameKey = GlobalKey<FormState>();
  GlobalKey<FormState> _projectDescriptionKey = GlobalKey<FormState>();
  GlobalKey<FormState> _projectUrlKey = GlobalKey<FormState>();
  GlobalKey<FormState> _projectZnnKey = GlobalKey<FormState>();
  GlobalKey<FormState> _projectQsrKey = GlobalKey<FormState>();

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
    return BlocListener<CreateProjectBloc, CreateProjectState>(
      listener: _onCreateProjectStateChanged,
      child: BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
        builder: (BuildContext context, MultipleBalanceState state) {
          final AccountInfo? accountInfo = state.data?[_addressController.text];
          return switch (state.status) {
            MultipleBalanceStatus.failure => SyriusErrorWidget(state.error!),
            MultipleBalanceStatus.initial => const SyriusLoadingWidget(),
            MultipleBalanceStatus.loading ||
            MultipleBalanceStatus.success when accountInfo != null =>
              _buildWidgetBody(context, accountInfo),
            MultipleBalanceStatus.loading ||
            MultipleBalanceStatus.success => const SyriusLoadingWidget(),
          };
        },
      ),
    );
  }

  void _onCreateProjectStateChanged(
    BuildContext context,
    CreateProjectState state,
  ) {
    switch (state) {
      case CreateProjectInitial() || CreateProjectLoading():
        break;
      case CreateProjectDone():
        widget._onProjectCreated?.call();
        setState(() {
          _lastCompletedStep = _ProjectCreationStep.submitProject;
        });
      case CreateProjectFailure(:final SyriusException exception):
        unawaited(
          NotificationUtils.sendNotificationError(
            exception,
            context.l10n.errorSubmittingProject,
          ),
        );
    }
  }

  Widget _buildWidgetBody(BuildContext context, AccountInfo accountInfo) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompleted =
        _lastCompletedStep == _ProjectCreationStep.values.last;
    final BigInt znnBalance = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final String feeStr =
        '${projectCreationFeeInZnn.addDecimals(coinDecimals)} '
        '${kZnnCoin.symbol}';
    final String haveStr =
        '${znnBalance.addDecimals(coinDecimals)} ${kZnnCoin.symbol}';

    final List<Widget> summaryRows = <Widget>[
      SyriusKeyValueRow(
        label: context.l10n.fee,
        labelWidth: 72,
        value: Text(
          feeStr,
          style: tokens.monoStyle(color: tokens.textPrimary),
        ),
      ),
      SyriusKeyValueRow(
        label: context.l10n.available,
        labelWidth: 72,
        value: Text(
          haveStr,
          style: tokens.monoStyle(color: tokens.textSecondary),
        ),
      ),
      if (_projectNameController.text.isNotEmpty)
        SyriusKeyValueRow(
          label: context.l10n.name,
          labelWidth: 72,
          value: Text(
            _projectNameController.text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: tokens.textPrimary),
          ),
        ),
      if (_projectZnnAmountController.text.isNotEmpty ||
          _projectQsrAmountController.text.isNotEmpty)
        SyriusKeyValueRow(
          label: context.l10n.budget,
          labelWidth: 72,
          value: Text(
            '${_projectZnnAmountController.text.isEmpty
                    ? '0'
                    : _projectZnnAmountController.text} '
            '${kZnnCoin.symbol} · '
            '${_projectQsrAmountController.text.isEmpty
                    ? '0'
                    : _projectQsrAmountController.text} '
            '${kQsrCoin.symbol}',
            style: tokens.monoStyle(
              fontSize: 12,
              color: tokens.textSecondary,
            ),
          ),
        ),
    ];

    final Widget stepContent = isCompleted
        ? _buildCompletedView(context, tokens)
        : switch (_currentStep) {
            _ProjectCreationStep.projectCreation =>
              _buildProjectCreationStepContent(context, tokens, accountInfo),
            _ProjectCreationStep.projectDetails =>
              _buildProjectDetailsStepContent(context, tokens, accountInfo),
            _ProjectCreationStep.submitProject =>
              _buildSubmitProjectStepContent(context, tokens),
          };

    return SyriusSplitStepperScaffold(
      steps: <String>[
        context.l10n.projectCreation,
        context.l10n.projectDetails,
        context.l10n.submitProject,
      ],
      currentStep: isCompleted ? 3 : _currentStep.index,
      summaryRows: summaryRows,
      stepContent: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: stepContent,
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
            context.l10n.projectSubmitted,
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
                label: context.l10n.createAnotherProject,
                icon: Icons.refresh_rounded,
                onPressed: () {
                  _clearInput();
                  setState(() {
                    _currentStep = _ProjectCreationStep.values.first;
                    _lastCompletedStep = null;
                  });
                },
              ),
              const SizedBox(width: 12),
              SyriusGradientButton(
                label: context.l10n.viewProjects,
                height: 38,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _clearInput() {
    _projectNameController.clear();
    _projectDescriptionController.clear();
    _projectUrlController.clear();
    _projectZnnAmountController.clear();
    _projectQsrAmountController.clear();
    _projectNameKey = GlobalKey<FormState>();
    _projectDescriptionKey = GlobalKey<FormState>();
    _projectUrlKey = GlobalKey<FormState>();
    _projectZnnKey = GlobalKey<FormState>();
    _projectQsrKey = GlobalKey<FormState>();
  }

  Widget _buildProjectCreationStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
    AccountInfo accountInfo,
  ) {
    final BigInt znnBalance = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final bool hasEnoughZnn = hasSufficientProjectCreationFee(znnBalance);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.yourProjectOwnerAddress.toUpperCase(),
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
          child: Row(
            children: <Widget>[
              Expanded(
                child: SelectableText(
                  _addressController.text,
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SyriusStatusBadge(
                label:
                    '${znnBalance.addDecimals(coinDecimals)} '
                    '${kZnnCoin.symbol}',
                tone: hasEnoughZnn
                    ? SyriusBadgeTone.success
                    : SyriusBadgeTone.warning,
              ),
            ],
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
                  context.l10n.creatingProjectConsumesZnn(
                    projectCreationFeeInZnn.addDecimals(coinDecimals),
                    kZnnCoin.symbol,
                  ),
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
              key: const Key('create_project_step1_continue_button'),
              label: context.l10n.continueText,
              height: 38,
              onPressed: hasEnoughZnn
                  ? () {
                      setState(() {
                        _lastCompletedStep =
                            _ProjectCreationStep.projectCreation;
                        _currentStep = _ProjectCreationStep.projectDetails;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProjectDetailsStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
    AccountInfo accountInfo,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.projectName.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _projectNameKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            key: const Key('create_project_name_field'),
            controller: _projectNameController,
            style: TextStyle(fontSize: 14, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.projectName,
            ),
            onChanged: (_) => setState(() {}),
            validator: Validations.projectName,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.projectDescription.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _projectDescriptionKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            key: const Key('create_project_description_field'),
            controller: _projectDescriptionController,
            minLines: 2,
            maxLines: 4,
            style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.projectDescription,
            ),
            onChanged: (_) => setState(() {}),
            validator: Validations.projectDescription,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.projectUrl.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _projectUrlKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: TextFormField(
            key: const Key('create_project_url_field'),
            controller: _projectUrlController,
            style: tokens.monoStyle(color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.projectUrl,
              helperText: context.l10n.linkToProjectArticle,
              helperStyle: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            onChanged: (_) => setState(() {}),
            validator: (String? value) =>
                InputValidators.checkUrl(value, l10n: context.l10n),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          context.l10n.totalProjectBudget.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Form(
                key: _projectZnnKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: TextFormField(
                  key: const Key('create_project_znn_amount_field'),
                  controller: _projectZnnAmountController,
                  inputFormatters: FormatUtils.getAmountTextInputFormatters(
                    _projectZnnAmountController.text,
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
                          _projectZnnAmountController.text =
                              kZnnProjectMaximumFunds.addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => InputValidators.correctValue(
                    value,
                    kZnnProjectMaximumFunds,
                    kZnnCoin.decimals,
                    kZnnProjectMinimumFunds,
                    canBeEqualToMin: true,
                    l10n: context.l10n,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Form(
                key: _projectQsrKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: TextFormField(
                  key: const Key('create_project_qsr_amount_field'),
                  controller: _projectQsrAmountController,
                  inputFormatters: FormatUtils.getAmountTextInputFormatters(
                    _projectQsrAmountController.text,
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
                          _projectQsrAmountController.text =
                              kQsrProjectMaximumFunds.addDecimals(coinDecimals);
                        });
                      },
                    ),
                  ),
                  validator: (String? value) => InputValidators.correctValue(
                    value,
                    kQsrProjectMaximumFunds,
                    kQsrCoin.decimals,
                    kQsrProjectMinimumFunds,
                    canBeEqualToMin: true,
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
              label: context.l10n.goBack,
              onPressed: () {
                setState(() {
                  _currentStep = _ProjectCreationStep.projectCreation;
                  _lastCompletedStep = null;
                });
              },
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              key: const Key('create_project_step2_continue_button'),
              label: context.l10n.continueText,
              height: 38,
              onPressed: _areInputDetailsValid(accountInfo)
                  ? () {
                      setState(() {
                        _lastCompletedStep =
                            _ProjectCreationStep.projectDetails;
                        _currentStep = _ProjectCreationStep.submitProject;
                      });
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSubmitProjectStepContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return BlocBuilder<CreateProjectBloc, CreateProjectState>(
      builder: (BuildContext context, CreateProjectState state) {
        final bool isLoading = state is CreateProjectLoading;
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
                    label: context.l10n.name,
                    labelWidth: 100,
                    value: Text(
                      _projectNameController.text,
                      style: TextStyle(fontSize: 13, color: tokens.textPrimary),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.projectUrl,
                    labelWidth: 100,
                    value: Text(
                      _projectUrlController.text,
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
                      '${_projectZnnAmountController.text} '
                      '${kZnnCoin.symbol} · '
                      '${_projectQsrAmountController.text} '
                      '${kQsrCoin.symbol}',
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.fee,
                    labelWidth: 100,
                    value: Text(
                      '${projectCreationFeeInZnn.addDecimals(coinDecimals)} '
                      '${kZnnCoin.symbol}',
                      style: tokens.monoStyle(color: tokens.znnInk),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.consumeZnnToSubmitProject(
                projectCreationFeeInZnn.addDecimals(coinDecimals),
                kZnnCoin.symbol,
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
                            _currentStep = _ProjectCreationStep.projectDetails;
                            _lastCompletedStep =
                                _ProjectCreationStep.projectCreation;
                          });
                        },
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  key: const Key('create_project_submit_button'),
                  label: context.l10n.submit,
                  height: 38,
                  isLoading: isLoading,
                  onPressed: isLoading
                      ? null
                      : () {
                          context.read<CreateProjectBloc>().add(
                            CreateProjectRequested(
                              address: Address.parse(_addressController.text),
                              name: _projectNameController.text,
                              description: _projectDescriptionController.text,
                              url: _projectUrlController.text,
                              znnFundsNeeded: _projectZnnAmountController.text
                                  .extractDecimals(coinDecimals),
                              qsrFundsNeeded: _projectQsrAmountController.text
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

  bool _areInputDetailsValid(AccountInfo accountInfo) =>
      Validations.projectName(_projectNameController.text) == null &&
      Validations.projectDescription(_projectDescriptionController.text) ==
          null &&
      InputValidators.checkUrl(_projectUrlController.text) == null &&
      InputValidators.correctValue(
            _projectZnnAmountController.text,
            kZnnProjectMaximumFunds,
            kZnnCoin.decimals,
            kZnnProjectMinimumFunds,
            canBeEqualToMin: true,
          ) ==
          null &&
      InputValidators.correctValue(
            _projectQsrAmountController.text,
            kQsrProjectMaximumFunds,
            kQsrCoin.decimals,
            kQsrProjectMinimumFunds,
            canBeEqualToMin: true,
          ) ==
          null &&
      isValidAcceleratorProjectBudget(
        ownerZnnBalance: accountInfo.getBalance(kZnnCoin.tokenStandard),
        znnNeeded: _projectZnnAmountController.text.extractDecimals(
          coinDecimals,
        ),
        qsrNeeded: _projectQsrAmountController.text.extractDecimals(
          coinDecimals,
        ),
      );

  @override
  void dispose() {
    _addressController.dispose();
    _projectNameController.dispose();
    _projectDescriptionController.dispose();
    _projectUrlController.dispose();
    _projectZnnAmountController.dispose();
    _projectQsrAmountController.dispose();
    super.dispose();
  }
}
