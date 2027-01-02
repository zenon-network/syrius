import 'dart:async';

import 'package:big_decimal/big_decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/error_widget.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/loading_widget.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// A modal containing the form used to start a native P2P swap (Screen 27).
class StartP2pSwapModal extends StatelessWidget {
  /// Creates a native-swap modal.
  const StartP2pSwapModal({super.key});

  @override
  Widget build(BuildContext context) {
    return const _View();
  }
}

class _View extends StatefulWidget {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.########');

  final ValueNotifier<Token> _tokenNotifier = ValueNotifier<Token>(kZnnCoin);
  final ValueNotifier<Token> _receiveTokenNotifier = ValueNotifier<Token>(
    kQsrCoin,
  );
  final ValueNotifier<String> _sender = ValueNotifier<String>(
    kSelectedAddress!,
  );
  final TextEditingController _counterpartyAddressController =
      TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _receiveAmountController =
      TextEditingController();
  double _reverseTurns = 0;

  /// Marks the gap between the two cards, where the reverse button sits.
  final LayerLink _reverseSeamLink = LayerLink();
  FiatPriceService? _fiatService;
  bool _fiatPollingAcquired = false;

  Token get _token => _tokenNotifier.value;
  Token get _receiveToken => _receiveTokenNotifier.value;
  String get _amount => _amountController.text;
  String get _receiveAmount => _receiveAmountController.text;
  String get _counterpartyAddress => _counterpartyAddressController.text;
  String? get _counterpartyAddressError =>
      _validateCounterpartyAddress(_counterpartyAddress);

  @override
  void initState() {
    super.initState();
    context.read<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final FiatPriceService? service = Provider.of<FiatPriceService?>(
      context,
      listen: false,
    );
    final AppUiPreferencesNotifier? uiPrefs =
        Provider.of<AppUiPreferencesNotifier?>(context, listen: false);
    final bool wantsPolling =
        service != null && (uiPrefs?.showFiatValues ?? true);

    if (!identical(service, _fiatService)) {
      if (_fiatPollingAcquired) {
        _fiatService?.releasePolling();
        _fiatPollingAcquired = false;
      }
      _fiatService = service;
    }
    if (wantsPolling && !_fiatPollingAcquired) {
      _fiatService?.acquirePolling();
      _fiatPollingAcquired = true;
    } else if (!wantsPolling && _fiatPollingAcquired) {
      _fiatService?.releasePolling();
      _fiatPollingAcquired = false;
    }
  }

  @override
  void dispose() {
    if (_fiatPollingAcquired) {
      _fiatService?.releasePolling();
      _fiatPollingAcquired = false;
    }
    _tokenNotifier.dispose();
    _receiveTokenNotifier.dispose();
    _sender.dispose();
    _counterpartyAddressController.dispose();
    _amountController.dispose();
    _receiveAmountController.dispose();
    super.dispose();
  }

  String _formatBalance(BigInt amount, int decimals) {
    final String raw = amount.addDecimals(decimals);
    final double? parsed = double.tryParse(raw);
    return parsed != null ? _amountFormat.format(parsed) : raw;
  }

  String _shortenAddress(String address) {
    if (address.length <= 14) {
      return address;
    }
    return '${address.substring(0, 6)}…'
        '${address.substring(address.length - 4)}';
  }

  String? _formatAmountUsd({
    required FiatPriceService? fiatService,
    required bool showFiatValues,
    required bool hideBalances,
    required Token token,
    required String rawInput,
  }) {
    if (!showFiatValues || fiatService == null) {
      return null;
    }
    final String trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final double? coinAmount = double.tryParse(trimmed);
    if (coinAmount == null || coinAmount <= 0) {
      return null;
    }
    final bool isPriced =
        token.tokenStandard == kZnnCoin.tokenStandard ||
        token.tokenStandard == kQsrCoin.tokenStandard;
    if (!isPriced) {
      return null;
    }
    if (hideBalances) {
      return FiatPriceService.formatUsd(0, hidden: true);
    }
    final double? usd = fiatService.usdValueForDecimal(
      tokenStandard: token.tokenStandard,
      coinAmount: coinAmount,
    );
    if (usd == null) {
      return null;
    }
    return FiatPriceService.formatUsd(usd);
  }

  bool _canReverseSides(List<Token> availableSendTokens) {
    final bool canSendCurrent = availableSendTokens.any(
      (Token t) => t.tokenStandard == _token.tokenStandard,
    );
    final bool canSendReceive = availableSendTokens.any(
      (Token t) => t.tokenStandard == _receiveToken.tokenStandard,
    );
    return canSendCurrent &&
        canSendReceive &&
        _token.tokenStandard != _receiveToken.tokenStandard;
  }

  void _reverseSides(List<Token> availableSendTokens) {
    if (!_canReverseSides(availableSendTokens)) {
      return;
    }
    setState(() {
      _reverseTurns += 0.5;
    });
    final Token prevSend = _token;
    final Token prevReceive = _receiveToken;
    _tokenNotifier.value = prevReceive;
    _receiveTokenNotifier.value = prevSend;
    final String prevSendText = _amountController.text;
    final String prevReceiveText = _receiveAmountController.text;
    _amountController.text = prevReceiveText;
    _receiveAmountController.text = prevSendText;
  }

  String? _computePlannedRate() {
    final String sendTxt = _amount.trim();
    final String recvTxt = _receiveAmount.trim();
    if (sendTxt.isEmpty || recvTxt.isEmpty) {
      return null;
    }
    final BigDecimal? sendVal = BigDecimal.tryParse(sendTxt);
    final BigDecimal? recvVal = BigDecimal.tryParse(recvTxt);
    if (sendVal == null ||
        recvVal == null ||
        sendVal <= BigDecimal.zero ||
        recvVal <= BigDecimal.zero) {
      return null;
    }
    final BigDecimal rate = recvVal.divide(
      sendVal,
      scale: 5,
      roundingMode: RoundingMode.DOWN,
    );
    return '1 ${_token.symbol} = '
        '${rate.toDouble().toStringFixedNumDecimals(5)} '
        '${_receiveToken.symbol}';
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
        builder: (_, MultipleBalanceState balanceState) {
          return switch (balanceState.status) {
            MultipleBalanceStatus.failure => SyriusModalShell(
              title: context.l10n.startSwap,
              headerTrailing: _buildHowItWorksButton(context, tokens),
              child: SyriusErrorWidget(balanceState.error!),
            ),
            MultipleBalanceStatus.initial ||
            MultipleBalanceStatus.loading => SyriusModalShell(
              title: context.l10n.startSwap,
              headerTrailing: _buildHowItWorksButton(context, tokens),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: SyriusLoadingWidget(),
              ),
            ),
            MultipleBalanceStatus.success => _buildLoadedShell(
              context,
              tokens,
              balances: balanceState.data!,
            ),
          };
        },
      ),
    );
  }

  Widget _buildHowItWorksButton(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return SyriusGhostButton(
      label: context.l10n.howItWorks,
      onPressed: () {
        unawaited(NavigationUtils.openUrl(kP2pSwapTutorialLink));
      },
    );
  }

  Widget _buildLoadedShell(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required Map<String, AccountInfo> balances,
  }) {
    final AppUiPreferencesNotifier? uiPrefs =
        Provider.of<AppUiPreferencesNotifier?>(context);
    final FiatPriceService? fiatService = Provider.of<FiatPriceService?>(
      context,
    );
    final Map<String, String> contacts =
        uiPrefs?.contacts ?? const <String, String>{};
    final bool showFiatValues = uiPrefs?.showFiatValues ?? true;
    final bool hideBalances = uiPrefs?.hideBalances ?? false;

    return BlocConsumer<StartP2pSwapBloc, StartP2pSwapState>(
      listener: _onStartP2pSwapStateChanged,
      builder: (BuildContext context, StartP2pSwapState swapState) {
        final bool isSwapLoading = swapState is StartP2pSwapLoading;

        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable?>[
            _amountController,
            _receiveAmountController,
            _counterpartyAddressController,
            _sender,
            _tokenNotifier,
            _receiveTokenNotifier,
          ]),
          builder: (_, _) {
            final AccountInfo? accountInfo =
                balances[_sender.value] ??
                (balances.isNotEmpty ? balances.values.first : null);
            final List<Token> sendableTokens = accountInfo != null
                ? getTokensWithBalance(accountInfo: accountInfo)
                : const <Token>[];
            final List<Token> availableTokens = sendableTokens.isNotEmpty
                ? sendableTokens
                : <Token>[kZnnCoin, kQsrCoin];
            final bool canReverseSides = _canReverseSides(sendableTokens);
            final List<Token> receiveTokenOptions = _buildReceiveTokenOptions(
              balances,
            );
            final BigInt balance =
                accountInfo?.getBalance(_token.tokenStandard) ?? BigInt.zero;
            final String? amountError = InputValidators.correctValue(
              _amount,
              balance,
              _token.decimals,
              BigInt.zero,
              l10n: context.l10n,
            );
            final bool isInputValid =
                _counterpartyAddress.isNotEmpty &&
                _counterpartyAddressError == null &&
                _amount.isNotEmpty &&
                amountError == null;

            final String senderLabel =
                kAddressLabelMap[_sender.value] ??
                _shortenAddress(_sender.value);
            final String? plannedRate = _computePlannedRate();
            final String? sendUsd = _formatAmountUsd(
              fiatService: fiatService,
              showFiatValues: showFiatValues,
              hideBalances: hideBalances,
              token: _token,
              rawInput: _amount,
            );
            final String? receiveUsd = _formatAmountUsd(
              fiatService: fiatService,
              showFiatValues: showFiatValues,
              hideBalances: hideBalances,
              token: _receiveToken,
              rawInput: _receiveAmount,
            );

            return SyriusModalShell(
              title: context.l10n.startSwap,
              headerTrailing: _buildHowItWorksButton(context, tokens),
              actions: <Widget>[
                SyriusPillButton(
                  label: context.l10n.cancel,
                  onPressed: isSwapLoading
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
                SyriusGradientButton(
                  key: const Key('start_p2p_swap_submit_button'),
                  label: context.l10n.startSwap,
                  height: 36,
                  isLoading: isSwapLoading,
                  onPressed: isInputValid && !isSwapLoading
                      ? () => _onStartButtonPressed(context)
                      : null,
                ),
              ],
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Stack(
                    children: <Widget>[
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          _buildSendCard(
                            context,
                            tokens,
                            senderLabel: senderLabel,
                            balance: balance,
                            hideBalances: hideBalances,
                            usdText: sendUsd,
                            availableTokens: availableTokens,
                            amountError: amountError,
                            isSwapLoading: isSwapLoading,
                          ),
                          CompositedTransformTarget(
                            link: _reverseSeamLink,
                            child: const SizedBox(height: 8),
                          ),
                          _buildReceiveCard(
                            context,
                            tokens,
                            senderLabel: senderLabel,
                            usdText: receiveUsd,
                            receiveTokenOptions: receiveTokenOptions,
                            isSwapLoading: isSwapLoading,
                          ),
                        ],
                      ),
                      // The cards differ in height, so the button follows the
                      // gap between them instead of the middle of the stack.
                      Positioned(
                        left: 0,
                        top: 0,
                        child: CompositedTransformFollower(
                          link: _reverseSeamLink,
                          targetAnchor: Alignment.center,
                          followerAnchor: Alignment.center,
                          child: _buildReverseSeamButton(
                            tokens,
                            enabled: !isSwapLoading && canReverseSides,
                            onPressed: () => _reverseSides(sendableTokens),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.counterparty.toUpperCase(),
                    style: tokens.microLabelStyle(),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('start_p2p_swap_counterparty_address_field'),
                    controller: _counterpartyAddressController,
                    enabled: !isSwapLoading,
                    style: tokens.monoStyle(
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: tokens.surfaceElevated,
                      hintText: context.l10n.enterNomAddress,
                      errorText: _counterpartyAddress.isNotEmpty
                          ? _counterpartyAddressError
                          : null,
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (contacts.isNotEmpty)
                            SyriusPopupMenuButton<String>(
                              tooltip: context.l10n.address,
                              enabled: !isSwapLoading,
                              onSelected: (String address) {
                                _counterpartyAddressController.text = address;
                              },
                              options: contacts.entries
                                  .map(
                                    (MapEntry<String, String> entry) =>
                                        SyriusPopupMenuOption<String>(
                                          value: entry.key,
                                          label: entry.value,
                                          trailing: _shortenAddress(entry.key),
                                        ),
                                  )
                                  .toList(),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Icons.menu_book_outlined,
                                  size: 16,
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          PasteContentButton(
                            controller: _counterpartyAddressController,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      if (plannedRate != null) ...<Widget>[
                        Flexible(
                          child: Text.rich(
                            overflow: TextOverflow.ellipsis,
                            TextSpan(
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textSecondary,
                              ),
                              children: <InlineSpan>[
                                TextSpan(text: '${context.l10n.plannedRate} '),
                                TextSpan(
                                  text: plannedRate,
                                  style: tokens.monoStyle(
                                    fontSize: 12.5,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else
                        const SizedBox.shrink(),
                      Flexible(
                        child: Text(
                          context.l10n.theyJoinWithinWindow(
                            '${kInitialHtlcDuration.inHours} h',
                          ),
                          textAlign: TextAlign.right,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: tokens.infoForeground,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.l10n.htlcFundingLocksOnlySentAmount,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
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
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSendCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String senderLabel,
    required BigInt balance,
    required bool hideBalances,
    required String? usdText,
    required List<Token> availableTokens,
    required String? amountError,
    required bool isSwapLoading,
  }) {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final String balanceStr = hideBalances
        ? '••••'
        : _formatBalance(balance, _token.decimals);

    return Container(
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
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SyriusPopupMenuButton<String>(
                    enabled: !isSwapLoading && addresses.length > 1,
                    onSelected: (String value) {
                      _sender.value = value;
                    },
                    options: addresses
                        .map(
                          (String addr) => SyriusPopupMenuOption<String>(
                            value: addr,
                            label:
                                kAddressLabelMap[addr] ?? _shortenAddress(addr),
                            trailing: _shortenAddress(addr),
                            selected: addr == _sender.value,
                          ),
                        )
                        .toList(),
                    child: Text(
                      '$senderLabel · $balanceStr ${_token.symbol}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 11.5,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      key: const Key('start_p2p_swap_amount_field'),
                      controller: _amountController,
                      enabled: !isSwapLoading,
                      inputFormatters: FormatUtils.getAmountTextInputFormatters(
                        _amountController.text,
                      ),
                      style: tokens.monoStyle(
                        fontSize: 24,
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
                          fontSize: 24,
                          color: tokens.textMuted,
                        ),
                        errorText: _amount.isNotEmpty ? amountError : null,
                      ),
                    ),
                    if (usdText != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        usdText,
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
              _buildTokenChipPicker(
                tokens: tokens,
                selected: _token,
                options: availableTokens,
                enabled: !isSwapLoading,
                onSelected: (Token next) {
                  _tokenNotifier.value = next;
                  if (next.tokenStandard == _receiveToken.tokenStandard) {
                    _receiveTokenNotifier.value =
                        next.tokenStandard == kZnnCoin.tokenStandard
                        ? kQsrCoin
                        : kZnnCoin;
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReceiveCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String senderLabel,
    required String? usdText,
    required List<Token> receiveTokenOptions,
    required bool isSwapLoading,
  }) {
    return Container(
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
              Flexible(
                child: Text(
                  '${context.l10n.youReceive.toUpperCase()} · '
                  '${context.l10n.estimate.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.microLabelStyle(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.toRecipient(senderLabel),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      key: const Key('start_p2p_swap_receive_amount_field'),
                      controller: _receiveAmountController,
                      enabled: !isSwapLoading,
                      inputFormatters: FormatUtils.getAmountTextInputFormatters(
                        _receiveAmountController.text,
                      ),
                      style: tokens.monoStyle(
                        fontSize: 24,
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
                          fontSize: 24,
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                    if (usdText != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        usdText,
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
              _buildTokenChipPicker(
                tokens: tokens,
                selected: _receiveToken,
                options: receiveTokenOptions,
                enabled: !isSwapLoading,
                onSelected: (Token next) {
                  _receiveTokenNotifier.value = next;
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.ratePlannerNotLockedInHtlc,
            style: TextStyle(
              fontSize: 11.5,
              color: tokens.textMuted,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReverseSeamButton(
    SyriusThemeTokens tokens, {
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        key: const Key('start_p2p_swap_reverse_button'),
        customBorder: const CircleBorder(),
        onTap: enabled ? onPressed : null,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tokens.surfaceLevel3,
              shape: BoxShape.circle,
              border: Border.all(color: tokens.border),
            ),
            child: AnimatedRotation(
              turns: _reverseTurns,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: Icon(
                Icons.swap_vert_rounded,
                size: 17,
                color: enabled ? tokens.textPrimary : tokens.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTokenChipPicker({
    required SyriusThemeTokens tokens,
    required Token selected,
    required List<Token> options,
    required bool enabled,
    required ValueChanged<Token> onSelected,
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
      onSelected: onSelected,
      itemBuilder: (_) => options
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
        height: 34,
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
              symbol: selected.symbol,
              color: ColorUtils.getTokenColor(selected.tokenStandard),
              size: 20,
            ),
            const SizedBox(width: 6),
            Text(
              selected.symbol,
              style: TextStyle(
                fontSize: 13.5,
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

  List<Token> _buildReceiveTokenOptions(Map<String, AccountInfo> balances) {
    final Map<String, Token> byStandard = <String, Token>{
      kZnnCoin.tokenStandard.toString(): kZnnCoin,
      kQsrCoin.tokenStandard.toString(): kQsrCoin,
    };
    for (final AccountInfo info in balances.values) {
      for (final BalanceInfoListItem item
          in info.balanceInfoList ?? const <BalanceInfoListItem>[]) {
        final Token? t = item.token;
        if (t != null) {
          byStandard.putIfAbsent(t.tokenStandard.toString(), () => t);
        }
      }
    }
    return byStandard.values.toList();
  }

  void _onStartButtonPressed(BuildContext context) {
    context.read<StartP2pSwapBloc>().add(
      StartP2pSwapRequested(
        selfAddress: Address.parse(_sender.value),
        counterpartyAddress: Address.parse(_counterpartyAddressController.text),
        fromToken: _token,
        fromAmount: _amountController.text.extractDecimals(_token.decimals),
      ),
    );
  }

  void _onStartP2pSwapStateChanged(
    BuildContext context,
    StartP2pSwapState state,
  ) {
    if (state is StartP2pSwapDone) {
      Navigator.pop(context);
    }
  }

  String? _validateCounterpartyAddress(String? address) {
    final String? result = InputValidators.checkAddress(
      address,
      l10n: context.l10n,
    );
    if (result != null) {
      return result;
    }
    return kDefaultAddressList.contains(address)
        ? context.l10n.p2pSwapOwnAddressError
        : null;
  }
}
