import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Form for reviewing and joining a validated native P2P swap.
class JoinP2pSwapForm extends StatefulWidget {
  /// Creates a [JoinP2pSwapForm].
  const JoinP2pSwapForm({
    required this.accountInfo,
    required this.initialHtlc,
    required this.token,
    super.key,
  });

  /// Current account information for the address joining the swap.
  final AccountInfo accountInfo;

  /// The fetched and validated initial HTLC.
  final HtlcInfo initialHtlc;

  /// Token locked in the initial HTLC.
  final Token token;

  @override
  State<JoinP2pSwapForm> createState() => _JoinP2pSwapFormState();
}

class _JoinP2pSwapFormState extends State<JoinP2pSwapForm> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.########');

  final TextEditingController _amountController = TextEditingController();
  final ValueNotifier<Token> _tokenNotifier = ValueNotifier<Token>(kZnnCoin);

  Token get _token => _tokenNotifier.value;

  @override
  void dispose() {
    _amountController.dispose();
    _tokenNotifier.dispose();
    super.dispose();
  }

  String _formatBalance(BigInt raw, int decimals) {
    final String plain = raw.addDecimals(decimals);
    final double? parsed = double.tryParse(plain);
    return parsed != null ? _amountFormat.format(parsed) : plain;
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<JoinSwapAvailabilityCubit>(
      create: (_) => JoinSwapAvailabilityCubit(initialHtlc: widget.initialHtlc),
      child: _buildContent(),
    );
  }

  Widget _buildContent() {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String counterpartyDeadlineBullet = context.l10n
        .counterpartyTimeToCompleteSwap(kCounterHtlcDuration.inHours);
    final String reclaimBullet = context.l10n.reclaimFundsIfCounterpartyFails;
    final String recipientAddr = widget.initialHtlc.hashLocked.toString();
    final String recipientLabel =
        kAddressLabelMap[recipientAddr] ??
        widget.initialHtlc.hashLocked.toShortString();

    return BlocConsumer<JoinP2pSwapBloc, JoinP2pSwapState>(
      listener: _onJoinP2pSwapStateChanged,
      builder: (_, JoinP2pSwapState state) {
        final bool isSwapLoading = state is JoinP2pSwapLoading;

        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            _amountController,
            _tokenNotifier,
          ]),
          builder: (_, _) {
            final String amount = _amountController.text;
            final BigInt balance = widget.accountInfo.getBalance(
              _token.tokenStandard,
            );
            final List<Token> availableTokens = getTokensWithBalance(
              accountInfo: widget.accountInfo,
            );
            final String? amountError = InputValidators.correctValue(
              amount,
              balance,
              _token.decimals,
              BigInt.zero,
              l10n: context.l10n,
            );
            final bool isAmountValid = amount.isNotEmpty && amountError == null;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Text(
                            context.l10n.youSend.toUpperCase(),
                            style: tokens.microLabelStyle(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$recipientLabel · '
                              '${_formatBalance(balance, _token.decimals)} '
                              '${_token.symbol}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: tokens.monoStyle(
                                fontSize: 11.5,
                                color: tokens.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              key: const Key('join_p2p_swap_amount_field'),
                              controller: _amountController,
                              enabled: !isSwapLoading,
                              inputFormatters:
                                  FormatUtils.getAmountTextInputFormatters(
                                    _amountController.text,
                                  ),
                              style: tokens.monoStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w500,
                                color: tokens.textPrimary,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                                hintText: '0',
                                hintStyle: tokens.monoStyle(
                                  fontSize: 22,
                                  color: tokens.textMuted,
                                ),
                                errorText: amount.isNotEmpty
                                    ? amountError
                                    : null,
                              ),
                            ),
                          ),
                          if (balance > BigInt.zero) ...<Widget>[
                            InkWell(
                              borderRadius: BorderRadius.circular(4),
                              onTap: isSwapLoading
                                  ? null
                                  : () {
                                      _amountController.text = balance
                                          .addDecimals(_token.decimals);
                                    },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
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
                          ],
                          _buildTokenPicker(
                            tokens,
                            availableTokens: availableTokens,
                            enabled: !isSwapLoading,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Center(
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tokens.surfaceLevel3,
                        shape: BoxShape.circle,
                        border: Border.all(color: tokens.border),
                      ),
                      child: Icon(
                        Icons.arrow_downward_rounded,
                        size: 15,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
                HtlcCard.fromHtlcInfo(
                  title: context.l10n.youAreReceiving,
                  htlc: widget.initialHtlc,
                  token: widget.token,
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: _buildExchangeRateWidget(),
                ),
                const SizedBox(height: 10),
                _buildAvailabilitySection(
                  tokens,
                  amount: amount,
                  counterpartyDeadlineBullet: counterpartyDeadlineBullet,
                  isAmountValid: isAmountValid,
                  reclaimBullet: reclaimBullet,
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTokenPicker(
    SyriusThemeTokens tokens, {
    required List<Token> availableTokens,
    required bool enabled,
  }) {
    return PopupMenuButton<Token>(
      enabled: enabled,
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      onSelected: (Token next) => _tokenNotifier.value = next,
      itemBuilder: (_) => availableTokens
          .map(
            (Token t) => PopupMenuItem<Token>(
              value: t,
              height: 36,
              child: Row(
                children: <Widget>[
                  SyriusTokenAvatar(
                    symbol: t.symbol,
                    color: ColorUtils.getTokenColor(t.tokenStandard),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    t.symbol,
                    style: TextStyle(fontSize: 13, color: tokens.textPrimary),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: tokens.surfaceLevel3,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SyriusTokenAvatar(
              symbol: _token.symbol,
              color: ColorUtils.getTokenColor(_token.tokenStandard),
              size: 18,
            ),
            const SizedBox(width: 6),
            Text(
              _token.symbol,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down, size: 14, color: tokens.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildAvailabilitySection(
    SyriusThemeTokens tokens, {
    required String amount,
    required String counterpartyDeadlineBullet,
    required bool isAmountValid,
    required String reclaimBullet,
  }) {
    return BlocBuilder<JoinSwapAvailabilityCubit, JoinSwapAvailabilityState>(
      builder: (_, JoinSwapAvailabilityState state) => switch (state) {
        JoinSwapAvailable(:final int minutesLeftToJoin) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            BulletPointCard(
              bulletPoints: <String>[
                context.l10n.minutesLeftToJoinSwap(minutesLeftToJoin),
                counterpartyDeadlineBullet,
                reclaimBullet,
              ],
            ),
            if (!isTrustedToken(
              widget.token.tokenStandard.toString(),
            )) ...<Widget>[
              const SizedBox(height: 10),
              _buildThemedWarning(
                tokens,
                context.l10n.verifyNonFavoriteToken(
                  widget.token.tokenStandard.toString(),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: tokens.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.experimentalSwapWarning,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            JoinSwapButton(
              fromAmount: amount,
              fromToken: _token,
              initialHtlc: widget.initialHtlc,
              isEnabled: isAmountValid,
              toToken: widget.token,
            ),
          ],
        ),
        JoinSwapUnavailable() => _buildThemedWarning(
          tokens,
          context.l10n.cannotJoinSwapExpiresTooSoon,
        ),
      },
    );
  }

  Widget _buildThemedWarning(SyriusThemeTokens tokens, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 16, color: tokens.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onJoinP2pSwapStateChanged(
    BuildContext context,
    JoinP2pSwapState state,
  ) {
    if (state is JoinP2pSwapDone) {
      Navigator.pop(context, state.swap.id);
    } else if (state case JoinP2pSwapFailure(
      :final SyriusException exception,
    )) {
      unawaited(
        NotificationUtils.showForegroundError(
          context,
          exception,
          context.l10n.errorJoiningSwap,
        ),
      );
    }
  }

  Widget _buildExchangeRateWidget() {
    return ExchangeRate(
      fromAmount: _amountController.text.extractDecimals(_token.decimals),
      toAmount: widget.initialHtlc.amount,
      fromToken: _token,
      toToken: widget.token,
    );
  }
}
