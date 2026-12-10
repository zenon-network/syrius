import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/utils/pillar_rules_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Shared interface for Pillar and Sentinel QSR slot cost and deposit figures.
abstract interface class QsrSlotInfoData {
  /// Required QSR amount to register the node slot.
  BigInt get cost;

  /// QSR amount already deposited for the address.
  BigInt get deposit;
}

/// Shared plasma verification step for Pillar and Sentinel creation flows.
class NodePlasmaCheckStep extends StatelessWidget {
  /// Creates a [NodePlasmaCheckStep].
  const NodePlasmaCheckStep({
    required this.addressController,
    required this.onNextPressed,
    required this.requiredPlasma,
    required this.nextButtonKey,
    super.key,
  });

  /// Selected address controller displayed in the read-only header.
  final TextEditingController addressController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  /// Minimum plasma threshold required to proceed.
  final int requiredPlasma;

  /// Stable test key applied to the next button.
  final Key nextButtonKey;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlasmaInfo?>(
      future: zenon!.embedded.plasma.get(Address.parse(kSelectedAddress!)),
      builder: (_, AsyncSnapshot<PlasmaInfo?> snapshot) {
        if (snapshot.hasError) {
          return SyriusErrorWidget(snapshot.error!);
        } else if (snapshot.hasData) {
          return _NodePlasmaCheckBody(
            addressController: addressController,
            onNextPressed: onNextPressed,
            plasmaInfo: snapshot.data!,
            requiredPlasma: requiredPlasma,
            nextButtonKey: nextButtonKey,
          );
        }
        return const Padding(
          padding: EdgeInsets.all(8),
          child: SyriusLoadingWidget(),
        );
      },
    );
  }
}

class _NodePlasmaCheckBody extends StatelessWidget {
  const _NodePlasmaCheckBody({
    required this.addressController,
    required this.onNextPressed,
    required this.plasmaInfo,
    required this.requiredPlasma,
    required this.nextButtonKey,
  });

  final TextEditingController addressController;
  final VoidCallback onNextPressed;
  final PlasmaInfo plasmaInfo;
  final int requiredPlasma;
  final Key nextButtonKey;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool sufficient = hasSufficientSpawnPlasma(
      currentPlasma: plasmaInfo.currentPlasma,
      requiredPlasma: requiredPlasma,
    );
    final double ratio = requiredPlasma > 0
        ? (plasmaInfo.currentPlasma / requiredPlasma).clamp(0.0, 1.0)
        : 1.0;
    final String address = addressController.text;
    final String label = kAddressLabelMap[address] ?? address;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.plasmaCheck,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          sufficient
              ? context.l10n.sufficientPlasma
              : context.l10n.morePlasmaRequired,
          style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 18),
        SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.owner.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (label != address) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            address,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SyriusStatusBadge(
                    label: sufficient
                        ? context.l10n.sufficientPlasma
                        : context.l10n.plasma,
                    tone: sufficient
                        ? SyriusBadgeTone.success
                        : SyriusBadgeTone.warning,
                    icon: sufficient ? Icons.check_rounded : Icons.bolt_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SyriusPlasmaBar(progress: ratio),
              const SizedBox(height: 8),
              Text(
                '${plasmaInfo.currentPlasma} / $requiredPlasma '
                '${context.l10n.plasma.toLowerCase()}',
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        KeyedSubtree(
          key: nextButtonKey,
          child: SyriusGradientButton(
            label: context.l10n.next,
            height: 38,
            onPressed: sufficient ? onNextPressed : null,
          ),
        ),
      ],
    );
  }
}

/// Shared ZNN collateral verification step for Pillar and Sentinel creation
/// flows.
class NodeZnnManagementStep extends StatelessWidget {
  /// Creates a [NodeZnnManagementStep].
  const NodeZnnManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.znnAmountController,
    required this.requiredZnn,
    required this.description,
    required this.nextButtonKey,
    this.onBackPressed,
    super.key,
  });

  /// Account balances for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed in the read-only header.
  final TextEditingController addressController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  /// Controller containing the required ZNN amount.
  final TextEditingController znnAmountController;

  /// Minimum ZNN collateral required to spawn the node.
  final BigInt requiredZnn;

  /// Localized description shown below the step heading.
  final String description;

  /// Stable test key applied to the next button.
  final Key nextButtonKey;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt znnBalance = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final bool sufficient = hasSufficientSpawnZnn(
      znnBalance: znnBalance,
      requiredZnn: requiredZnn,
    );
    final String address = addressController.text;
    final String label = kAddressLabelMap[address] ?? address;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.management(kZnnCoin.symbol),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          description,
          style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 16),
        SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SyriusKeyValueRow(
                label: context.l10n.owner,
                value: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
                ),
              ),
              SyriusKeyValueRow(
                label: context.l10n.locks,
                value: Text.rich(
                  TextSpan(
                    children: <InlineSpan>[
                      TextSpan(
                        text: '${znnAmountController.text} ',
                        style: tokens.monoStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: kZnnCoin.symbol,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.znnGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SyriusKeyValueRow(
                label: context.l10n.have,
                value: Row(
                  children: <Widget>[
                    Text(
                      '${znnBalance.addDecimals(coinDecimals)} '
                      '${kZnnCoin.symbol}',
                      style: tokens.monoStyle(
                        fontSize: 13.5,
                        color: sufficient ? tokens.textPrimary : tokens.error,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SyriusStatusBadge(
                      label: sufficient
                          ? context.l10n.active
                          : context.l10n.locks,
                      tone: sufficient
                          ? SyriusBadgeTone.success
                          : SyriusBadgeTone.error,
                      icon: sufficient
                          ? Icons.check_rounded
                          : Icons.warning_amber_rounded,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            if (onBackPressed != null) ...<Widget>[
              SyriusPillButton(
                label: context.l10n.back,
                height: 38,
                onPressed: onBackPressed,
              ),
              const SizedBox(width: 10),
            ],
            KeyedSubtree(
              key: nextButtonKey,
              child: SyriusGradientButton(
                label: context.l10n.next,
                height: 38,
                onPressed: sufficient ? onNextPressed : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Shared completion view shown after registering a Pillar or Sentinel.
class NodeRegisteredSuccess extends StatelessWidget {
  /// Creates a [NodeRegisteredSuccess].
  const NodeRegisteredSuccess({
    required this.animation,
    required this.headline,
    required this.subtitle,
    required this.actions,
    super.key,
  });

  /// Lottie/icon illustration rendered above the headline.
  final Widget animation;

  /// Primary success headline.
  final String headline;

  /// Secondary guidance copy beneath [headline].
  final String subtitle;

  /// Action buttons arranged in a centered wrap row.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            animation,
            Transform.translate(
              offset: const Offset(0, -14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    headline,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Informational or warning banner displayed inside [NodeQsrManagementStep].
class NodeQsrInfoBanner extends StatelessWidget {
  /// Creates a [NodeQsrInfoBanner].
  const NodeQsrInfoBanner({
    required this.text,
    this.isWarning = false,
    super.key,
  });

  /// Banner message text.
  final String text;

  /// Whether to render warning colors and icon instead of informational style.
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isWarning ? tokens.warningSurface : tokens.infoSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isWarning
              ? tokens.warningBorder
              : tokens.qsrBlue.withValues(alpha: 0.28),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isWarning
                ? Icons.warning_amber_rounded
                : Icons.info_outline_rounded,
            size: 16,
            color: isWarning ? tokens.warning : tokens.infoForeground,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared QSR deposit and withdrawal management step used by both Pillar and
/// Sentinel creation flows.
class NodeQsrManagementStep<B extends FetchBloc<D>, D extends QsrSlotInfoData>
    extends StatefulWidget {
  /// Creates a [NodeQsrManagementStep].
  const NodeQsrManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.qsrAmountController,
    required this.subtitleBuilder,
    required this.bannersBuilder,
    required this.amountFieldKey,
    required this.nextButtonKey,
    required this.depositButtonBuilder,
    required this.withdrawButtonBuilder,
    required this.onDepositRequested,
    this.onBackPressed,
    this.postTxPollInterval = const Duration(seconds: 3),
    this.maxPostTxPollAttempts = 40,
    super.key,
  });

  /// Account balances for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed in the read-only header.
  final TextEditingController addressController;

  /// Controller containing the QSR amount to deposit.
  final TextEditingController qsrAmountController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  /// Builds the localized subtitle given the formatted slot cost.
  final String Function(BuildContext context, String costFormatted)
  subtitleBuilder;

  /// Builds the informational/warning banners shown below the amount field.
  final List<Widget> Function(BuildContext context) bannersBuilder;

  /// Stable test key applied to the QSR amount input field.
  final Key amountFieldKey;

  /// Stable test key applied to the next button.
  final Key nextButtonKey;

  /// Builds the role-specific deposit CTA button.
  final Widget Function({
    required ValueChanged<BigInt?> onDone,
    required VoidCallback onFailure,
    required VoidCallback? onPressed,
  })
  depositButtonBuilder;

  /// Builds the role-specific withdraw button.
  final Widget Function({
    required String address,
    required VoidCallback onStarted,
    required VoidCallback onDone,
    required VoidCallback onFailure,
  })
  withdrawButtonBuilder;

  /// Dispatches the role-specific QSR deposit event.
  final void Function(BuildContext context, Address address, BigInt amount)
  onDepositRequested;

  /// Interval between follow-up QSR info polls after a deposit or withdrawal.
  final Duration postTxPollInterval;

  /// Maximum number of follow-up QSR info poll attempts after a transaction.
  final int maxPostTxPollAttempts;

  @override
  State<NodeQsrManagementStep<B, D>> createState() =>
      _NodeQsrManagementStepState<B, D>();
}

class _NodeQsrManagementStepState<
  B extends FetchBloc<D>,
  D extends QsrSlotInfoData
>
    extends State<NodeQsrManagementStep<B, D>> {
  BigInt? _lastSyncedMaxDeposit;
  BigInt? _pendingDepositTarget;
  String? _pendingDepositAddress;
  Timer? _postTxPollTimer;
  int _postTxPollAttempts = 0;
  String? _pollingAddress;
  bool Function(D data)? _isPollTargetReached;

  @override
  void dispose() {
    _cancelPostTxPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<B, FetchState<D>>(
      listener: (BuildContext context, FetchState<D> state) {
        final String? address = _pollingAddress;
        if (address != null && widget.addressController.text != address) {
          _cancelPostTxPolling();
          return;
        }
        final bool Function(D)? isReached = _isPollTargetReached;
        final B bloc = context.read<B>();
        if (address != null &&
            isReached != null &&
            state is FetchPopulated<D> &&
            bloc.loadedAddress?.toString() == address &&
            isReached(state.data)) {
          _cancelPostTxPolling();
          _refreshBalance();
        }
      },
      builder: (_, FetchState<D> state) => switch (state) {
        FetchFailure<D>() => SyriusErrorWidget(state.exception),
        FetchInitial<D>() => const Padding(
          padding: EdgeInsets.all(8),
          child: SyriusLoadingWidget(),
        ),
        FetchPopulated<D>() => _buildBody(
          context,
          widget.accountInfo,
          state.data,
        ),
      },
    );
  }

  Widget _buildBody(BuildContext context, AccountInfo accountInfo, D qsrInfo) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt qsrBalance = accountInfo.getBalance(kQsrCoin.tokenStandard);
    final PillarQsrDepositSummary summary = computePillarQsrDepositSummary(
      qsrBalance: qsrBalance,
      qsrCost: qsrInfo.cost,
      qsrDeposit: qsrInfo.deposit,
    );

    if (_lastSyncedMaxDeposit != summary.maxDeposit) {
      _lastSyncedMaxDeposit = summary.maxDeposit;
      widget.qsrAmountController.text = summary.maxDeposit.addDecimals(
        coinDecimals,
      );
    }

    final bool qsrCostCovered = summary.isCovered;
    final BigInt maxQsrAmount = summary.maxDeposit;
    final String depositedFormatted = qsrInfo.deposit.addDecimals(coinDecimals);
    final String costFormatted = qsrInfo.cost.addDecimals(coinDecimals);
    final String availableFormatted = qsrBalance.addDecimals(coinDecimals);
    final List<Widget> banners = widget.bannersBuilder(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.depositQsr,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          widget.subtitleBuilder(context, costFormatted),
          style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 16),
        SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.deposited(kQsrCoin.symbol).toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 4),
                        Text.rich(
                          TextSpan(
                            children: <InlineSpan>[
                              TextSpan(
                                text: '$depositedFormatted ',
                                style: tokens.monoStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              TextSpan(
                                text: kQsrCoin.symbol,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.qsrBlue,
                                ),
                              ),
                              TextSpan(
                                text: ' / $costFormatted ${kQsrCoin.symbol}',
                                style: tokens.monoStyle(
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (qsrCostCovered)
                    SyriusStatusBadge(
                      label: context.l10n.deposited(kQsrCoin.symbol),
                      tone: SyriusBadgeTone.success,
                      icon: Icons.check_rounded,
                    )
                  else if (summary.canWithdraw)
                    widget.withdrawButtonBuilder(
                      address: widget.addressController.text,
                      onStarted: _cancelPostTxPolling,
                      onDone: _onWithdrawDone,
                      onFailure: _cancelPostTxPolling,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SyriusPlasmaBar(progress: summary.depositedFraction),
              if (qsrCostCovered && summary.canWithdraw) ...<Widget>[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: widget.withdrawButtonBuilder(
                    address: widget.addressController.text,
                    onStarted: _cancelPostTxPolling,
                    onDone: _onWithdrawDone,
                    onFailure: _cancelPostTxPolling,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!qsrCostCovered) ...<Widget>[
          const SizedBox(height: 16),
          _buildQsrAmountField(
            context,
            tokens,
            maxQsrAmount: maxQsrAmount,
            availableFormatted: availableFormatted,
          ),
        ],
        const SizedBox(height: 14),
        for (int i = 0; i < banners.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 10),
          banners[i],
        ],
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            if (widget.onBackPressed != null) ...<Widget>[
              SyriusPillButton(
                label: context.l10n.back,
                height: 38,
                onPressed: widget.onBackPressed,
              ),
              const SizedBox(width: 10),
            ],
            if (!qsrCostCovered)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.qsrAmountController,
                builder: (_, TextEditingValue value, _) =>
                    widget.depositButtonBuilder(
                      onDone: _onDepositDone,
                      onFailure: _cancelPostTxPolling,
                      onPressed:
                          _canDeposit(
                            accountInfo: accountInfo,
                            maxQsrAmount: maxQsrAmount,
                            qsrAmountText: value.text,
                          )
                          ? () => _onDepositButtonPressed(
                              qsrAmountText: value.text,
                              qsrInfo: qsrInfo,
                            )
                          : null,
                    ),
              ),
            if (qsrCostCovered)
              KeyedSubtree(
                key: widget.nextButtonKey,
                child: SyriusGradientButton(
                  label: context.l10n.next,
                  height: 38,
                  onPressed: widget.onNextPressed,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildQsrAmountField(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required BigInt maxQsrAmount,
    required String availableFormatted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.amount.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextFormField(
          key: widget.amountFieldKey,
          autovalidateMode: AutovalidateMode.always,
          controller: widget.qsrAmountController,
          cursorColor: tokens.qsrBlue,
          style: tokens.monoStyle(fontSize: 15, color: tokens.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: tokens.surfaceElevated,
            hintText: context.l10n.amount,
            hintStyle: TextStyle(fontSize: 13.5, color: tokens.textMuted),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.qsrBlue),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.error),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.error),
            ),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  InkWell(
                    onTap: maxQsrAmount > BigInt.zero
                        ? () {
                            widget.qsrAmountController.text = maxQsrAmount
                                .addDecimals(coinDecimals);
                          }
                        : null,
                    child: Text(
                      context.l10n.max,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.qsrBlue,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    context.l10n.ofAmountSymbol(
                      availableFormatted,
                      kQsrCoin.symbol,
                    ),
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          inputFormatters: FormatUtils.getAmountTextInputFormatters(
            widget.qsrAmountController.text,
          ),
          validator: (String? value) =>
              _qsrAmountValidator(maxQsrAmount: maxQsrAmount, value: value),
        ),
      ],
    );
  }

  String? _qsrAmountValidator({
    required BigInt maxQsrAmount,
    required String? value,
  }) => InputValidators.correctValue(
    value,
    maxQsrAmount,
    kQsrCoin.decimals,
    BigInt.one,
    canBeEqualToMin: true,
    l10n: context.l10n,
  );

  void _refreshBalance() {
    if (!sl.isRegistered<MultipleBalanceBloc>()) {
      return;
    }
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  void _refreshQsrInfo() {
    context.read<B>().add(
      FetchRequestData(address: Address.parse(widget.addressController.text)),
    );
  }

  void _stopPostTxTimer() {
    _postTxPollTimer?.cancel();
    _postTxPollTimer = null;
  }

  void _cancelPostTxPolling() {
    _stopPostTxTimer();
    _postTxPollAttempts = 0;
    _pollingAddress = null;
    _isPollTargetReached = null;
    _pendingDepositTarget = null;
    _pendingDepositAddress = null;
  }

  void _startPostTxPolling({required bool Function(D data) isTargetReached}) {
    _stopPostTxTimer();
    final String address = widget.addressController.text;
    final B bloc = context.read<B>();
    final FetchState<D> currentState = bloc.state;
    if (bloc.loadedAddress?.toString() == address &&
        currentState is FetchPopulated<D> &&
        isTargetReached(currentState.data)) {
      _cancelPostTxPolling();
      _refreshBalance();
      return;
    }
    _pollingAddress = address;
    _isPollTargetReached = isTargetReached;
    _postTxPollAttempts = 0;
    if (widget.maxPostTxPollAttempts <= 0) {
      return;
    }
    _postTxPollTimer = Timer.periodic(
      widget.postTxPollInterval,
      (_) => _onPostTxPollTick(),
    );
  }

  void _onPostTxPollTick() {
    final String? address = _pollingAddress;
    final bool Function(D data)? isReached = _isPollTargetReached;
    if (!mounted ||
        address == null ||
        isReached == null ||
        widget.addressController.text != address) {
      _cancelPostTxPolling();
      return;
    }
    final B bloc = context.read<B>();
    final FetchState<D> currentState = bloc.state;
    if (currentState is FetchPopulated<D> &&
        bloc.loadedAddress?.toString() == address &&
        isReached(currentState.data)) {
      _cancelPostTxPolling();
      _refreshBalance();
      return;
    }
    if (bloc.isLoadingListenable.value) {
      return;
    }
    if (_postTxPollAttempts >= widget.maxPostTxPollAttempts) {
      _cancelPostTxPolling();
      return;
    }
    _postTxPollAttempts += 1;
    bloc.add(FetchRequestData(address: Address.parse(address)));
    if (_postTxPollAttempts >= widget.maxPostTxPollAttempts) {
      _stopPostTxTimer();
    }
  }

  void _onDepositDone(BigInt? expectedDepositedQsr) {
    final String address = widget.addressController.text;
    final BigInt? pendingTarget = _pendingDepositAddress == address
        ? _pendingDepositTarget
        : null;
    final BigInt? target = expectedDepositedQsr ?? pendingTarget;
    _pendingDepositTarget = null;
    _pendingDepositAddress = null;
    _startPostTxPolling(
      isTargetReached: (D data) =>
          target != null ? data.deposit >= target : data.deposit >= data.cost,
    );
    _refreshQsrInfo();
  }

  void _onWithdrawDone() {
    _pendingDepositTarget = null;
    _pendingDepositAddress = null;
    _startPostTxPolling(
      isTargetReached: (D data) => data.deposit == BigInt.zero,
    );
    _refreshQsrInfo();
  }

  bool _canDeposit({
    required AccountInfo accountInfo,
    required BigInt maxQsrAmount,
    required String qsrAmountText,
  }) =>
      accountInfo.qsr()! > BigInt.zero &&
      _qsrAmountValidator(value: qsrAmountText, maxQsrAmount: maxQsrAmount) ==
          null;

  void _onDepositButtonPressed({
    required String qsrAmountText,
    required D qsrInfo,
  }) {
    final BigInt qsrAmount = qsrAmountText.extractDecimals(coinDecimals);
    final String address = widget.addressController.text;
    final B qsrInfoBloc = context.read<B>();
    _cancelPostTxPolling();
    if (qsrInfoBloc.loadedAddress?.toString() == address) {
      _pendingDepositTarget = qsrInfo.deposit + qsrAmount;
      _pendingDepositAddress = address;
    }

    widget.onDepositRequested(context, Address.parse(address), qsrAmount);
  }
}

/// Shared responsive split-pane/compact stepper layout used by Pillar and
/// Sentinel creation views.
class CreateNodeStepperShell<B extends FetchBloc<D>, D extends QsrSlotInfoData>
    extends StatelessWidget {
  /// Creates a [CreateNodeStepperShell].
  const CreateNodeStepperShell({
    required this.accountInfo,
    required this.stepIndex,
    required this.completed,
    required this.navigatingForward,
    required this.requiredZnn,
    required this.fallbackSlotFeeText,
    required this.activeContent,
    this.completedTrailingSummaryRow,
    super.key,
  });

  /// Account balances for the selected owner address.
  final AccountInfo accountInfo;

  /// Active zero-based step index (or total step count when [completed]).
  final int stepIndex;

  /// Whether the flow has reached the completion screen.
  final bool completed;

  /// Direction of the compact step slide transition.
  final bool navigatingForward;

  /// Required ZNN collateral formatted in the summary rail.
  final BigInt requiredZnn;

  /// Placeholder QSR slot fee string shown before [B] populates.
  final String fallbackSlotFeeText;

  /// Active step or completion screen widget.
  final Widget activeContent;

  /// Optional replacement for the "Have" summary row when [completed].
  final Widget? completedTrailingSummaryRow;

  static bool _isHideBalancesEnabled(BuildContext context) {
    try {
      return context.watch<AppUiPreferencesNotifier>().hideBalances;
    } on ProviderNotFoundException {
      return false;
    }
  }

  /// Renders a standardized micro-label + value row inside the summary rail.
  static Widget buildSummaryRow(
    SyriusThemeTokens tokens,
    String label,
    Widget value,
  ) {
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

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool hideBalances = _isHideBalancesEnabled(context);
    final BigInt znnHave = accountInfo.getBalance(kZnnCoin.tokenStandard);
    final String haveValue = hideBalances
        ? '•••••• ${kZnnCoin.symbol}'
        : '${znnHave.addDecimals(coinDecimals)} ${kZnnCoin.symbol}';
    final String lockedZnn = requiredZnn.addDecimals(coinDecimals);
    final List<String> steps = <String>[
      context.l10n.plasmaCheck,
      context.l10n.depositQsr,
      context.l10n.management(kZnnCoin.symbol),
      context.l10n.register,
    ];

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool isCompact = constraints.maxWidth < 900;
        final Widget constrainedContent = completed
            ? activeContent
            : Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isCompact ? double.infinity : 620,
                  ),
                  child: activeContent,
                ),
              );

        if (isCompact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SyriusCompactStepBar(steps: steps, currentStep: stepIndex),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder:
                      (Widget child, Animation<double> animation) {
                        final double beginX = navigatingForward ? 0.04 : -0.04;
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
                      child: constrainedContent,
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
            BlocBuilder<B, FetchState<D>>(
              builder: (_, FetchState<D> qsrState) {
                final (
                  String slotFeeValue,
                  bool isDeposited,
                ) = switch (qsrState) {
                  FetchPopulated<D>(:final D data) => (
                    '${data.cost.addDecimals(coinDecimals)} '
                        '${kQsrCoin.symbol}',
                    data.deposit >= data.cost && data.cost > BigInt.zero,
                  ),
                  _ => (fallbackSlotFeeText, false),
                };
                return buildSummaryRow(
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
            buildSummaryRow(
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
            if (completed && completedTrailingSummaryRow != null)
              completedTrailingSummaryRow!
            else
              buildSummaryRow(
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
          stepContent: constrainedContent,
        );
      },
    );
  }
}
