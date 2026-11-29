import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// QSR deposit and withdrawal management step for the sentinel creation flow.
class SentinelQsrManagementStep extends StatefulWidget {
  /// Creates a [SentinelQsrManagementStep].
  const SentinelQsrManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.qsrAmountController,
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

  /// Interval between follow-up QSR info polls after a deposit or withdrawal.
  final Duration postTxPollInterval;

  /// Maximum number of follow-up QSR info poll attempts after a transaction.
  final int maxPostTxPollAttempts;

  @override
  State<SentinelQsrManagementStep> createState() =>
      _SentinelQsrManagementStepState();
}

class _SentinelQsrManagementStepState extends State<SentinelQsrManagementStep> {
  BigInt? _lastSyncedMaxDeposit;
  BigInt? _pendingDepositTarget;
  String? _pendingDepositAddress;
  Timer? _postTxPollTimer;
  int _postTxPollAttempts = 0;
  String? _pollingAddress;
  bool Function(CreateSentinelQsrInfoData data)? _isPollTargetReached;

  @override
  void dispose() {
    _cancelPostTxPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<
      CreateSentinelQsrInfoBloc,
      FetchState<CreateSentinelQsrInfoData>
    >(
      listener:
          (BuildContext context, FetchState<CreateSentinelQsrInfoData> state) {
            final String? address = _pollingAddress;
            if (address != null && widget.addressController.text != address) {
              _cancelPostTxPolling();
              return;
            }
            final bool Function(CreateSentinelQsrInfoData)? isReached =
                _isPollTargetReached;
            final CreateSentinelQsrInfoBloc bloc = context
                .read<CreateSentinelQsrInfoBloc>();
            if (address != null &&
                isReached != null &&
                state is FetchPopulated<CreateSentinelQsrInfoData> &&
                bloc.loadedAddress?.toString() == address &&
                isReached(state.data)) {
              _cancelPostTxPolling();
              _refreshBalance();
            }
          },
      builder: (_, FetchState<CreateSentinelQsrInfoData> state) =>
          switch (state) {
            FetchFailure<CreateSentinelQsrInfoData>() => SyriusErrorWidget(
              state.exception,
            ),
            FetchInitial<CreateSentinelQsrInfoData>() => const Padding(
              padding: EdgeInsets.all(8),
              child: SyriusLoadingWidget(),
            ),
            FetchPopulated<CreateSentinelQsrInfoData>() =>
              _buildQsrManagementStepBody(
                context,
                widget.accountInfo,
                state.data,
              ),
          },
    );
  }

  Widget _buildQsrManagementStepBody(
    BuildContext context,
    AccountInfo accountInfo,
    CreateSentinelQsrInfoData qsrInfo,
  ) {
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
          context.l10n.requiredForSentinelNode(costFormatted, kQsrCoin.symbol),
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
                    _WithdrawButton(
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
                  child: _WithdrawButton(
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
        _InfoBanner(
          tokens: tokens,
          text: context.l10n.cannotReuseAddressForSentinel,
          isWarning: true,
        ),
        const SizedBox(height: 10),
        _InfoBanner(
          tokens: tokens,
          text: context.l10n.disassembleSentinelToUnlockCoin(kQsrCoin.symbol),
        ),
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
                builder: (_, TextEditingValue value, _) {
                  return _DepositButton(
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
                  );
                },
              ),
            if (qsrCostCovered)
              KeyedSubtree(
                key: const Key('sentinel_qsr_next_button'),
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
          key: const Key('sentinel_qsr_amount_field'),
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

  void _refreshSentinelQsrInfo() {
    context.read<CreateSentinelQsrInfoBloc>().add(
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

  void _startPostTxPolling({
    required bool Function(CreateSentinelQsrInfoData data) isTargetReached,
  }) {
    _stopPostTxTimer();
    final String address = widget.addressController.text;
    final CreateSentinelQsrInfoBloc bloc = context
        .read<CreateSentinelQsrInfoBloc>();
    final FetchState<CreateSentinelQsrInfoData> currentState = bloc.state;
    if (bloc.loadedAddress?.toString() == address &&
        currentState is FetchPopulated<CreateSentinelQsrInfoData> &&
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
    final bool Function(CreateSentinelQsrInfoData data)? isReached =
        _isPollTargetReached;
    if (!mounted ||
        address == null ||
        isReached == null ||
        widget.addressController.text != address) {
      _cancelPostTxPolling();
      return;
    }
    final CreateSentinelQsrInfoBloc bloc = context
        .read<CreateSentinelQsrInfoBloc>();
    final FetchState<CreateSentinelQsrInfoData> currentState = bloc.state;
    if (currentState is FetchPopulated<CreateSentinelQsrInfoData> &&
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
      isTargetReached: (CreateSentinelQsrInfoData data) =>
          target != null ? data.deposit >= target : data.deposit >= data.cost,
    );
    _refreshSentinelQsrInfo();
  }

  void _onWithdrawDone() {
    _pendingDepositTarget = null;
    _pendingDepositAddress = null;
    _startPostTxPolling(
      isTargetReached: (CreateSentinelQsrInfoData data) =>
          data.deposit == BigInt.zero,
    );
    _refreshSentinelQsrInfo();
  }

  bool _canDeposit({
    required AccountInfo accountInfo,
    required BigInt maxQsrAmount,
    required String qsrAmountText,
  }) =>
      _hasQsrBalance(accountInfo) &&
      _qsrAmountValidator(value: qsrAmountText, maxQsrAmount: maxQsrAmount) ==
          null;

  bool _hasQsrBalance(AccountInfo accountInfo) =>
      accountInfo.qsr()! > BigInt.zero;

  void _onDepositButtonPressed({
    required String qsrAmountText,
    required CreateSentinelQsrInfoData qsrInfo,
  }) {
    final BigInt qsrAmount = qsrAmountText.extractDecimals(coinDecimals);
    final String address = widget.addressController.text;
    final CreateSentinelQsrInfoBloc qsrInfoBloc = context
        .read<CreateSentinelQsrInfoBloc>();
    _cancelPostTxPolling();
    if (qsrInfoBloc.loadedAddress?.toString() == address) {
      _pendingDepositTarget = qsrInfo.deposit + qsrAmount;
      _pendingDepositAddress = address;
    }

    context.read<SentinelDepositQsrBloc>().add(
      SentinelDepositQsrRequested(
        address: Address.parse(address),
        amount: qsrAmount,
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.tokens,
    required this.text,
    this.isWarning = false,
  });

  final SyriusThemeTokens tokens;
  final String text;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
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

class _DepositButton extends StatelessWidget {
  const _DepositButton({
    required this.onDone,
    required this.onFailure,
    required this.onPressed,
  });

  final ValueChanged<BigInt?> onDone;
  final VoidCallback onFailure;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SentinelDepositQsrBloc, SentinelDepositQsrState>(
      listener: (_, SentinelDepositQsrState state) {
        if (state is SentinelDepositQsrDone) {
          onDone(state.expectedDepositedQsr);
        } else if (state is SentinelDepositQsrFailure) {
          onFailure();
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorWhileDepositing(kQsrCoin.symbol),
            ),
          );
        }
      },
      builder: (BuildContext context, SentinelDepositQsrState state) {
        final bool loading = state is SentinelDepositQsrLoading;
        return KeyedSubtree(
          key: const Key('sentinel_qsr_deposit_button'),
          child: SyriusGradientButton(
            label: context.l10n.deposit,
            height: 38,
            isLoading: loading,
            onPressed: loading ? null : onPressed,
          ),
        );
      },
    );
  }
}

class _WithdrawButton extends StatelessWidget {
  const _WithdrawButton({
    required this.address,
    required this.onStarted,
    required this.onDone,
    required this.onFailure,
  });

  final String address;
  final VoidCallback onStarted;
  final VoidCallback onDone;
  final VoidCallback onFailure;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SentinelWithdrawQsrBloc, SentinelWithdrawQsrState>(
      listener: (_, SentinelWithdrawQsrState state) {
        if (state is SentinelWithdrawQsrFailure) {
          onFailure();
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorWhileWithdrawing(kQsrCoin.symbol),
            ),
          );
        } else if (state is SentinelWithdrawQsrPopulated) {
          onDone();
        }
      },
      builder: (BuildContext context, SentinelWithdrawQsrState state) {
        final bool loading = state is SentinelWithdrawQsrLoading;
        return SyriusPillButton(
          label: context.l10n.withdraw,
          compact: true,
          isLoading: loading,
          onPressed: loading
              ? null
              : () {
                  onStarted();
                  context.read<SentinelWithdrawQsrBloc>().add(
                    SentinelWithdrawQsrRequested(
                      address: Address.parse(address),
                    ),
                  );
                },
        );
      },
    );
  }
}
