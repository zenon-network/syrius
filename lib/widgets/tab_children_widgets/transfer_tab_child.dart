import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Tab content rendering the unified Send / Receive / Zap experience and
/// pending receives card (Screens 07–12).
class TransferTabChild extends StatefulWidget {
  /// Creates a [TransferTabChild].
  const TransferTabChild({super.key});

  @override
  State<TransferTabChild> createState() => _TransferTabChildState();
}

class _TransferTabChildState extends State<TransferTabChild> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');

  TransferMode _mode = TransferMode.send;
  ShellNavigationController? _navController;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatService;
  bool _fiatPollingAcquired = false;
  int _lastHandledNonce = -1;

  // Send state
  final TextEditingController _recipientController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  String _senderAddress = kSelectedAddress ?? '';
  Token _selectedToken = kZnnCoin;
  bool _lookalikeDismissed = false;
  bool _isSending = false;
  bool _sendDialogOpen = false;
  int _sendRequestSeq = 0;
  _PendingSendSummary? _pendingSendSummary;

  // Receive state
  bool _showQr = false;
  bool _showAmountRequest = false;
  bool _copiedReceiveAddress = false;
  bool _copiedQrFeedback = false;
  Timer? _copyFeedbackTimer;
  final TextEditingController _receiveAmountController =
      TextEditingController();
  Token _receiveToken = kZnnCoin;

  // Pending manual-receive hashes
  final Set<String> _receivingHashes = <String>{};

  // Zap state
  final TextEditingController _zapAddressController = TextEditingController();
  final TextEditingController _zapZnnController = TextEditingController(
    text: '1',
  );
  final TextEditingController _zapQsrController = TextEditingController(
    text: '10',
  );
  final TextEditingController _zapMessageController = TextEditingController();
  bool _isZapping = false;
  bool _zapDialogOpen = false;
  bool _zapLookalikeDismissed = false;
  bool _zapZnnCompleted = false;
  bool _zapQsrCompleted = false;
  String? _zapCompletedSender;
  String? _zapCompletedRecipient;
  String? _zapCompletedMessage;
  bool _zapCandidatesLoaded = false;
  bool _loadingZapCandidates = false;
  List<String> _networkZapCandidates = <String>[];

  void _clearZapCompletion() {
    _zapZnnCompleted = false;
    _zapQsrCompleted = false;
    _zapCompletedSender = null;
    _zapCompletedRecipient = null;
    _zapCompletedMessage = null;
  }

  bool _matchesZapDraft({
    required String sender,
    required String recipient,
    required String message,
  }) {
    return _zapCompletedSender == sender &&
        _zapCompletedRecipient == recipient &&
        _zapCompletedMessage == message;
  }

  T? _tryReadProvider<T>(BuildContext context, {bool listen = false}) {
    try {
      return listen ? context.watch<T>() : context.read<T>();
    } on Object {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_senderAddress.isEmpty && kSelectedAddress != null) {
      _senderAddress = kSelectedAddress!;
    }
    final AppUiPreferencesNotifier? uiPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    if (!identical(uiPrefs, _uiPrefsNotifier)) {
      _uiPrefsNotifier?.removeListener(_syncFiatPolling);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_syncFiatPolling);
    }
    final FiatPriceService? fiat = _tryReadProvider<FiatPriceService>(context);
    if (!identical(fiat, _fiatService)) {
      _releaseFiatPolling();
      _fiatService = fiat;
    }
    _syncFiatPolling();
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    if (!identical(nav, _navController)) {
      _navController?.transferRequest.removeListener(_onTransferRequest);
      _navController = nav;
      _navController?.transferRequest.addListener(_onTransferRequest);
      _onTransferRequest();
    }
  }

  void _syncFiatPolling() {
    final bool shouldPoll =
        _fiatService != null && (_uiPrefsNotifier?.showFiatValues ?? false);
    if (shouldPoll && !_fiatPollingAcquired) {
      _fiatService!.acquirePolling();
      _fiatPollingAcquired = true;
    } else if (!shouldPoll && _fiatPollingAcquired) {
      _releaseFiatPolling();
    }
  }

  void _releaseFiatPolling() {
    if (_fiatPollingAcquired) {
      _fiatService?.releasePolling();
      _fiatPollingAcquired = false;
    }
  }

  void _onTransferRequest() {
    final TransferNavigationRequest? req =
        _navController?.transferRequest.value;
    if (req == null || req.nonce <= 0 || req.nonce == _lastHandledNonce) {
      return;
    }
    _lastHandledNonce = req.nonce;
    _navController?.consumeTransferRequest(req.nonce);
    if (!mounted) {
      return;
    }
    setState(() {
      _mode = req.mode;
      if (req.token != null) {
        _selectedToken = req.token!;
      }
      if (req.recipientAddress != null && req.recipientAddress!.isNotEmpty) {
        if (req.mode == TransferMode.zap) {
          _zapAddressController.text = req.recipientAddress!;
          _zapLookalikeDismissed = false;
          _clearZapCompletion();
        } else {
          _recipientController.text = req.recipientAddress!;
          _lookalikeDismissed = false;
        }
      }
    });
    if (req.mode == TransferMode.zap) {
      unawaited(_ensureZapCandidatesLoaded());
    }
  }

  @override
  void dispose() {
    _copyFeedbackTimer?.cancel();
    _uiPrefsNotifier?.removeListener(_syncFiatPolling);
    _releaseFiatPolling();
    _navController?.transferRequest.removeListener(_onTransferRequest);
    _recipientController.dispose();
    _amountController.dispose();
    _receiveAmountController.dispose();
    _zapAddressController.dispose();
    _zapZnnController.dispose();
    _zapQsrController.dispose();
    _zapMessageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final FiatPriceService? fiatService = _tryReadProvider<FiatPriceService>(
      context,
      listen: true,
    );

    return BlocListener<SendTransactionBloc, SendTransactionState>(
      listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
          prev.status != curr.status ||
          prev.requestId != curr.requestId ||
          prev.data?.hash != curr.data?.hash,
      listener: _onSendStateChanged,
      child: Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildMainCard(context, tokens, uiPrefs, fiatService),
                const SizedBox(height: 12),
                _buildToReceiveCard(context, tokens, uiPrefs),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _nodeBlocksBehind(BuildContext context, {bool listen = true}) {
    final NodeSyncStatusCubit? syncCubit = _tryReadSyncCubit(
      context,
      listen: listen,
    );
    final SyncInfo? syncInfo = syncCubit?.state.data?.second;
    if (syncInfo == null) {
      return 0;
    }
    if (syncInfo.state != SyncState.syncing &&
        syncInfo.state != SyncState.unknown) {
      return 0;
    }
    return syncInfo.targetHeight > syncInfo.currentHeight
        ? syncInfo.targetHeight - syncInfo.currentHeight
        : 0;
  }

  bool _isNodeBehind(BuildContext context, {bool listen = false}) =>
      _nodeBlocksBehind(context, listen: listen) > 2;

  Widget _buildMainCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
      builder: (BuildContext context, MultipleBalanceState balState) {
        final Map<String, AccountInfo> balances =
            balState.data ?? const <String, AccountInfo>{};
        final List<String> walletAddresses = kDefaultAddressList
            .whereType<String>()
            .toList();
        final String effectiveSender = walletAddresses.contains(_senderAddress)
            ? _senderAddress
            : (kSelectedAddress ??
                  (walletAddresses.isNotEmpty ? walletAddresses.first : ''));
        final AccountInfo? accountInfo = balances[effectiveSender];
        final List<Token> availableTokens = <Token>[...kDualCoin];
        if (accountInfo != null) {
          fillAvailableTokens(
            initialTokens: kDualCoin,
            list: availableTokens,
            tokensWithBalance: getTokensWithBalance(accountInfo: accountInfo),
          );
        }
        if (!availableTokens.any(
          (Token t) => t.tokenStandard == _selectedToken.tokenStandard,
        )) {
          availableTokens.add(_selectedToken);
        }
        final List<Token> receiveTokens = _readReceiveTokens(
          context,
          fallback: availableTokens,
        );

        final int behind = _nodeBlocksBehind(context);
        final bool isBehind = behind > 2;

        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if ((_mode == TransferMode.send || _mode == TransferMode.zap) &&
                  isBehind)
                _buildBehindBanner(context, tokens, behind),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                child: Row(
                  children: <Widget>[
                    SyriusSegmentedControl<TransferMode>(
                      selected: _mode,
                      onChanged: (TransferMode next) {
                        setState(() => _mode = next);
                        if (next == TransferMode.zap) {
                          unawaited(_ensureZapCandidatesLoaded());
                        }
                      },
                      options: <SyriusSegmentOption<TransferMode>>[
                        SyriusSegmentOption<TransferMode>(
                          value: TransferMode.send,
                          label: context.l10n.send,
                        ),
                        SyriusSegmentOption<TransferMode>(
                          value: TransferMode.receive,
                          label: context.l10n.receive,
                        ),
                        SyriusSegmentOption<TransferMode>(
                          value: TransferMode.zap,
                          label: context.l10n.zap,
                        ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _buildAddressPillSelector(
                          context,
                          tokens,
                          effectiveSender,
                          accountInfo,
                          uiPrefs,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SyriusDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: switch (_mode) {
                  TransferMode.send => _buildSendBody(
                    context,
                    tokens,
                    uiPrefs,
                    fiatService,
                    effectiveSender: effectiveSender,
                    accountInfo: accountInfo,
                    availableTokens: availableTokens,
                    isNodeBehind: isBehind,
                  ),
                  TransferMode.receive => _buildReceiveBody(
                    context,
                    tokens,
                    effectiveSender: effectiveSender,
                    availableTokens: receiveTokens,
                  ),
                  TransferMode.zap => _buildZapBody(
                    context,
                    tokens,
                    uiPrefs,
                    fiatService,
                    effectiveSender: effectiveSender,
                    accountInfo: accountInfo,
                    isNodeBehind: isBehind,
                  ),
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBehindBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
    int behind,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        border: Border(bottom: BorderSide(color: tokens.warningBorder)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 16, color: tokens.warning),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
                children: <InlineSpan>[
                  TextSpan(
                    text: '${context.l10n.nodeMomentumsBehind(behind)} ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: context.l10n.sendWaitsUntilCaughtUp,
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddressPillSelector(
    BuildContext context,
    SyriusThemeTokens tokens,
    String currentAddress,
    AccountInfo? info,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final String label = currentAddress.isNotEmpty
        ? ZenonAddressUtils.getLabel(currentAddress)
        : context.l10n.addressNumber(1);
    final String formattedZnn = info == null
        ? ''
        : (uiPrefs.hideBalances
              ? '••••'
              : _formatRaw(info.znn() ?? BigInt.zero, kZnnCoin.decimals));
    final String balSuffix = _mode == TransferMode.send && info != null
        ? ' · $formattedZnn ZNN'
        : '';

    return SyriusPopupMenuButton<String>(
      enabled: !_isZapping && !_isSending && addresses.isNotEmpty,
      onSelected: (String value) {
        setState(() {
          _senderAddress = value;
          _selectedToken = kZnnCoin;
          _clearZapCompletion();
        });
        final PendingTransactionsBloc? pendingBloc =
            _tryReadProvider<PendingTransactionsBloc>(context);
        if (pendingBloc != null && value.isNotEmpty) {
          pendingBloc.add(
            InfiniteListRefreshRequested(address: Address.parse(value)),
          );
        }
      },
      options: addresses.map((String addr) {
        return SyriusPopupMenuOption<String>(
          value: addr,
          label: ZenonAddressUtils.getLabel(addr),
          trailing: _shorten(addr),
          selected: addr == currentAddress,
        );
      }).toList(),
      child: Container(
        height: 31,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Text(
                '$label$balSuffix',
                overflow: TextOverflow.ellipsis,
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 15,
              color: tokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSendBody(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService, {
    required String effectiveSender,
    required AccountInfo? accountInfo,
    required List<Token> availableTokens,
    required bool isNodeBehind,
  }) {
    final String recipient = _recipientController.text.trim();
    final String amountText = _amountController.text.trim();
    final BigInt available =
        accountInfo?.getBalance(_selectedToken.tokenStandard) ?? BigInt.zero;

    final String? recipientError = recipient.isNotEmpty
        ? InputValidators.checkAddress(recipient, l10n: context.l10n)
        : null;
    final String? amountError = amountText.isNotEmpty
        ? InputValidators.correctValue(
            amountText,
            available,
            _selectedToken.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;

    final _LookalikeMatch? lookalike = _lookalikeDismissed
        ? null
        : _detectLookalikeAddress(context, recipient, uiPrefs);

    final bool valid =
        accountInfo != null &&
        recipient.isNotEmpty &&
        amountText.isNotEmpty &&
        recipientError == null &&
        amountError == null &&
        lookalike == null &&
        !isNodeBehind;

    final List<MapEntry<String, String>> recentEntries = _buildRecentRecipients(
      uiPrefs,
    );
    final String? knownLabel =
        uiPrefs.contactLabelFor(recipient) ??
        (kDefaultAddressList.contains(recipient) &&
                kAddressLabelMap.containsKey(recipient)
            ? kAddressLabelMap[recipient]
            : null);
    final int? lastSentMs = recipient.isNotEmpty
        ? uiPrefs.lastUsedTimestampFor(recipient)
        : null;
    final String formattedAvailable = uiPrefs.hideBalances
        ? '••••'
        : _formatRaw(available, _selectedToken.decimals);
    final String lastSentAgoText = lastSentMs != null
        ? context.l10n.lastSentAgo(_formatDurationAgo(context, lastSentMs))
        : '';
    final String? knownLabelWithRecency = knownLabel == null
        ? null
        : (lastSentMs != null ? '$knownLabel. $lastSentAgoText' : knownLabel);

    final double? typedAmountNum = double.tryParse(amountText);
    final double? typedUsd =
        uiPrefs.showFiatValues &&
            typedAmountNum != null &&
            typedAmountNum > 0 &&
            fiatService != null
        ? fiatService.usdValueForDecimal(
            tokenStandard: _selectedToken.tokenStandard,
            coinAmount: typedAmountNum,
          )
        : null;
    final String? typedUsdText = typedUsd != null
        ? FiatPriceService.formatUsd(
            typedUsd,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;

    final List<SyriusPopupMenuOption<String>> contactOptions =
        _buildAddressBookOptions(uiPrefs, currentRecipient: recipient);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const Key('send_recipient_field'),
          controller: _recipientController,
          onChanged: (_) => setState(() => _lookalikeDismissed = false),
          style: tokens.monoStyle(fontSize: 13.5, color: tokens.textPrimary),
          decoration: InputDecoration(
            filled: true,
            fillColor: tokens.surfaceSubtle,
            hintText: context.l10n.recipientAddress,
            errorText: recipientError,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(
                color: lookalike != null ? tokens.warning : tokens.border,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(
                color: lookalike != null ? tokens.warning : tokens.borderStrong,
              ),
            ),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (contactOptions.isNotEmpty)
                  SyriusPopupMenuButton<String>(
                    tooltip: context.l10n.contacts,
                    options: contactOptions,
                    onSelected: (String addr) => setState(() {
                      _recipientController.text = addr;
                      _lookalikeDismissed = false;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.menu_book_outlined,
                        size: 16,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                if (recipient.isEmpty)
                  IconButton(
                    iconSize: 16,
                    tooltip: context.l10n.pasteFromClipboard,
                    color: tokens.textMuted,
                    onPressed: () async {
                      final ClipboardData? clip = await Clipboard.getData(
                        Clipboard.kTextPlain,
                      );
                      if (clip?.text != null && mounted) {
                        setState(() {
                          _recipientController.text = clip!.text!.trim();
                          _lookalikeDismissed = false;
                        });
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded),
                  )
                else
                  IconButton(
                    iconSize: 16,
                    tooltip: context.l10n.clear,
                    color: tokens.textMuted,
                    onPressed: () => setState(() {
                      _recipientController.clear();
                      _lookalikeDismissed = false;
                    }),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),
        ),
        if (lookalike != null) ...<Widget>[
          const SizedBox(height: 12),
          _buildLookalikeWarning(context, tokens, lookalike, recipient),
        ] else if (recentEntries.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                context.l10n.recent,
                style: TextStyle(fontSize: 12, color: tokens.textMuted),
              ),
              ...recentEntries.map((MapEntry<String, String> entry) {
                final bool active = entry.key == recipient;
                return SyriusPillButton(
                  label: entry.value,
                  compact: true,
                  height: 27,
                  highlighted: active,
                  onPressed: () => setState(() {
                    _recipientController.text = entry.key;
                    _lookalikeDismissed = false;
                  }),
                );
              }),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('send_amount_field'),
                controller: _amountController,
                onChanged: (_) => setState(() {}),
                inputFormatters: FormatUtils.getAmountTextInputFormatters(
                  _amountController.text,
                ),
                style: tokens.monoStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceSubtle,
                  hintText: '0.0',
                  errorText: amountError,
                  suffixIcon: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: tokens.znnInk,
                        minimumSize: const Size(40, 32),
                      ),
                      onPressed: available > BigInt.zero
                          ? () => setState(() {
                              _amountController.text = available.addDecimals(
                                _selectedToken.decimals,
                              );
                            })
                          : null,
                      child: Text(
                        context.l10n.max,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.znnInk,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 170,
              child: _buildTokenSelector(
                tokens,
                availableTokens,
                selected: _selectedToken,
                onSelected: (Token t) => setState(() => _selectedToken = t),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                  children: <InlineSpan>[
                    TextSpan(text: '${context.l10n.available} '),
                    TextSpan(
                      text: '$formattedAvailable ${_selectedToken.symbol}',
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
            if (typedUsdText != null)
              Text(
                typedUsdText,
                style: tokens.monoStyle(color: tokens.textMuted),
              ),
          ],
        ),
        if (knownLabelWithRecency != null && lookalike == null) ...<Widget>[
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Icon(Icons.info_outline, size: 14, color: tokens.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  knownLabelWithRecency,
                  style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        KeyedSubtree(
          key: const Key('send_submit_button'),
          child: SyriusGradientButton(
            expanded: true,
            height: 46,
            fontSize: 16,
            isLoading: _isSending,
            icon: isNodeBehind ? null : Icons.arrow_upward_rounded,
            label: isNodeBehind
                ? context.l10n.waitingForNode
                : amountText.isNotEmpty
                ? '${context.l10n.send} $amountText ${_selectedToken.symbol}'
                : context.l10n.send,
            onPressed: valid && !_isSending && !_sendDialogOpen
                ? () => unawaited(
                    _confirmAndSend(
                      context,
                      uiPrefs: uiPrefs,
                      fromAddress: effectiveSender,
                      toAddress: recipient,
                      amountText: amountText,
                      token: _selectedToken,
                      knownLabel: knownLabel,
                    ),
                  )
                : null,
          ),
        ),
      ],
    );
  }

  List<SyriusPopupMenuOption<String>> _buildAddressBookOptions(
    AppUiPreferencesNotifier uiPrefs, {
    required String currentRecipient,
  }) {
    final Map<String, String> entries = <String, String>{...uiPrefs.contacts};
    for (final String? addr in kDefaultAddressList) {
      if (addr != null && !entries.containsKey(addr)) {
        entries[addr] = ZenonAddressUtils.getLabel(addr);
      }
    }
    return entries.entries.map((MapEntry<String, String> e) {
      return SyriusPopupMenuOption<String>(
        value: e.key,
        label: e.value,
        trailing: _shorten(e.key),
        selected: e.key == currentRecipient,
      );
    }).toList();
  }

  Widget _buildLookalikeWarning(
    BuildContext context,
    SyriusThemeTokens tokens,
    _LookalikeMatch match,
    String typed, {
    VoidCallback? onUseMatch,
    VoidCallback? onDismissAnyway,
  }) {
    final AccountBlock? dustBlock = _findRecentDustFrom(context, typed);
    final String dustWhen = dustBlock != null
        ? _formatDurationAgo(context, dustBlock.confirmationTimestampMs)
        : '';
    final String dustSuffix = dustBlock != null
        ? ' ${context.l10n.dustTransferArrivedAgo(dustWhen)}'
        : '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: tokens.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.looksLikeContactButIsNot(match.label),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${context.l10n.sameFirstAndLastDifferentMiddle}$dustSuffix',
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          const SizedBox(height: 10),
          SyriusKeyValueRow(
            label: match.label,
            labelWidth: 68,
            value: _buildDiffHighlightedAddress(
              tokens,
              address: match.address,
              middleColor: tokens.textPrimary,
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.typed,
            labelWidth: 68,
            value: _buildDiffHighlightedAddress(
              tokens,
              address: typed,
              middleColor: tokens.warning,
              boldMiddle: true,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              SyriusPillButton(
                label: context.l10n.useName(match.label),
                compact: true,
                onPressed:
                    onUseMatch ??
                    () => setState(() {
                      _recipientController.text = match.address;
                      _lookalikeDismissed = false;
                    }),
              ),
              SyriusGhostButton(
                label: context.l10n.sendToTypedAddressAnyway,
                onPressed:
                    onDismissAnyway ??
                    () => setState(() => _lookalikeDismissed = true),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDiffHighlightedAddress(
    SyriusThemeTokens tokens, {
    required String address,
    required Color middleColor,
    bool boldMiddle = false,
  }) {
    if (address.length <= 12) {
      return Text(
        address,
        style: tokens.monoStyle(fontSize: 12.5, color: middleColor),
      );
    }
    final String prefix = address.substring(0, 6);
    final String middle = address.substring(6, address.length - 4);
    final String suffix = address.substring(address.length - 4);
    final TextStyle dimStyle = tokens.monoStyle(
      fontSize: 12.5,
      color: tokens.textMuted,
    );
    final TextStyle midStyle = tokens.monoStyle(
      fontSize: 12.5,
      color: middleColor,
      fontWeight: boldMiddle ? FontWeight.w600 : FontWeight.w500,
    );

    return SelectableText.rich(
      TextSpan(
        children: <InlineSpan>[
          TextSpan(text: prefix, style: dimStyle),
          TextSpan(text: middle, style: midStyle),
          TextSpan(text: suffix, style: dimStyle),
        ],
      ),
    );
  }

  AccountBlock? _findRecentDustFrom(BuildContext context, String sender) {
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context);
    final List<AccountBlock> history =
        txBloc?.state.data ?? const <AccountBlock>[];
    for (final AccountBlock block in history) {
      final bool isReceive = BlockUtils.isReceiveBlock(block.blockType);
      if (!isReceive) {
        continue;
      }
      final AccountBlock info = block.pairedAccountBlock ?? block;
      if (info.address.toString() != sender) {
        continue;
      }
      final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
      final BigInt dustCeiling = decimals >= 2
          ? BigInt.from(10).pow(decimals - 2)
          : BigInt.one;
      if (info.amount > BigInt.zero && info.amount <= dustCeiling) {
        return info;
      }
    }
    return null;
  }

  bool _hasFusedPlasmaForSend(BuildContext context, String fromAddress) {
    final PlasmaStatsBloc? plasmaBloc = _tryReadProvider<PlasmaStatsBloc>(
      context,
    );
    final List<PlasmaInfoWrapper> entries =
        plasmaBloc?.state.data ?? const <PlasmaInfoWrapper>[];
    for (final PlasmaInfoWrapper item in entries) {
      if (item.address == fromAddress) {
        return item.plasmaInfo.currentPlasma >= minPlasmaAmount.toInt();
      }
    }
    return false;
  }

  Future<void> _confirmAndSend(
    BuildContext context, {
    required AppUiPreferencesNotifier uiPrefs,
    required String fromAddress,
    required String toAddress,
    required String amountText,
    required Token token,
    String? knownLabel,
  }) async {
    if (_isSending || _sendDialogOpen) {
      return;
    }
    setState(() => _sendDialogOpen = true);
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isLedger = kWalletFile?.isHardwareWallet ?? false;
    final bool hasFusedPlasma = _hasFusedPlasmaForSend(context, fromAddress);
    final bool isFirstTimeRecipient =
        knownLabel == null && uiPrefs.lastUsedTimestampFor(toAddress) == null;

    bool? confirmed;
    try {
      confirmed = await showSyriusBlurredDialog<bool>(
        context: context,
        maxWidth: 440,
        barrierDismissible: false,
        builder: (BuildContext dialogContext) {
          bool handled = false;
          return SyriusModalShell(
            title: '${context.l10n.send} $amountText ${token.symbol}?',
            showCloseButton: false,
            actions: <Widget>[
              SyriusPillButton(
                label: context.l10n.cancel,
                onPressed: () {
                  if (handled) {
                    return;
                  }
                  handled = true;
                  Navigator.of(dialogContext).pop(false);
                },
              ),
              SyriusGradientButton(
                label: context.l10n.send,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                onPressed: () {
                  if (handled) {
                    return;
                  }
                  handled = true;
                  Navigator.of(dialogContext).pop(true);
                },
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SyriusKeyValueRow(
                  label: context.l10n.to,
                  value: Wrap(
                    spacing: 8,
                    children: <Widget>[
                      if (knownLabel != null)
                        Text(
                          knownLabel,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                      Text(
                        _shorten(toAddress),
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                SyriusKeyValueRow(
                  label: context.l10n.from,
                  value: Text(
                    ZenonAddressUtils.getLabel(fromAddress),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                SyriusKeyValueRow(
                  label: context.l10n.plasma,
                  value: Text(
                    hasFusedPlasma
                        ? context.l10n.fromFusedQsrNoWait
                        : context.l10n.powWillBeGenerated,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                if (isFirstTimeRecipient) ...<Widget>[
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.info_outline,
                        size: 14,
                        color: tokens.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          context.l10n.firstTimeSendingToAddress,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (isLedger) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.usb_rounded,
                          size: 16,
                          color: tokens.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.l10n.confirmOnLedgerAfterSend,
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
    } finally {
      if (mounted) {
        setState(() => _sendDialogOpen = false);
      }
    }

    if (!mounted || !(confirmed ?? false) || _isSending) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (_isNodeBehind(context)) {
      unawaited(
        NotificationUtils.sendNotificationError(
          SyriusException(context.l10n.waitingForNode),
          context.l10n.send,
        ),
      );
      return;
    }

    final InFlightTxTracker? tracker = _tryReadProvider<InFlightTxTracker>(
      context,
    );
    final String? trackerId = tracker?.trackSending(
      fromAddress: fromAddress,
      label: context.l10n.sendingAmount(amountText, token.symbol),
      amountDisplay: amountText,
      symbol: token.symbol,
      recipientAddress: toAddress,
      recipientLabel: knownLabel,
    );
    final String requestId = trackerId ?? 'send_${++_sendRequestSeq}';

    _navController?.pendingSend = PendingSendRecord(
      amount: amountText,
      recipient: toAddress,
      sender: fromAddress,
      symbol: token.symbol,
      trackerId: trackerId,
      requestId: requestId,
    );
    setState(() {
      _isSending = true;
      _pendingSendSummary = _PendingSendSummary(
        amount: amountText,
        recipient: toAddress,
        sender: fromAddress,
        symbol: token.symbol,
        trackerId: trackerId,
        requestId: requestId,
      );
    });
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiate(
        amount: amountText.extractDecimals(token.decimals),
        fromAddress: fromAddress,
        toAddress: toAddress,
        token: token,
        inFlightTrackerId: trackerId,
        requestId: requestId,
      ),
    );
  }

  Widget _buildReceiveBody(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String effectiveSender,
    required List<Token> availableTokens,
  }) {
    final String label = effectiveSender.isNotEmpty
        ? ZenonAddressUtils.getLabel(effectiveSender)
        : context.l10n.addressNumber(1);
    final BigInt reqAmount = _parseReceiveAmount();
    final String qrPayload =
        '${_receiveToken.symbol.toLowerCase()}:$effectiveSender'
        '?zts=${_receiveToken.tokenStandard}&amount=$reqAmount';

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      switchInCurve: const Cubic(0.2, 0.8, 0.2, 1),
      switchOutCurve: Curves.easeOut,
      transitionBuilder: (Widget child, Animation<double> anim) {
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.03),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        );
      },
      child: _showQr
          ? KeyedSubtree(
              key: const ValueKey<bool>(true),
              child: _buildExpandedReceiveBody(
                context,
                tokens,
                effectiveSender: effectiveSender,
                qrPayload: qrPayload,
                availableTokens: availableTokens,
              ),
            )
          : KeyedSubtree(
              key: const ValueKey<bool>(false),
              child: _buildCollapsedReceiveBody(
                context,
                tokens,
                label: label,
                effectiveSender: effectiveSender,
              ),
            ),
    );
  }

  void _copyReceiveAddress(String address) {
    if (address.isEmpty) {
      return;
    }
    unawaited(Clipboard.setData(ClipboardData(text: address)));
    _copyFeedbackTimer?.cancel();
    setState(() => _copiedReceiveAddress = true);
    _copyFeedbackTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) {
        setState(() => _copiedReceiveAddress = false);
      }
    });
  }

  Future<void> _copyQrPaymentOrImage(String qrPayload) async {
    await Clipboard.setData(ClipboardData(text: qrPayload));
    if (!mounted) {
      return;
    }
    _copyFeedbackTimer?.cancel();
    setState(() => _copiedQrFeedback = true);
    _copyFeedbackTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) {
        setState(() => _copiedQrFeedback = false);
      }
    });
  }

  Future<void> _saveQrPng(String qrPayload) async {
    final Uint8List? pngBytes = await ReceiveQrImage.renderPngBytes(
      data: qrPayload,
      tokenStandard: _receiveToken.tokenStandard,
    );
    if (pngBytes == null || !mounted) {
      return;
    }
    String? initialDirectory;
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      try {
        initialDirectory = (await getApplicationDocumentsDirectory()).path;
      } on Object {
        initialDirectory = null;
      }
    }
    final FileSaveLocation? location = await getSaveLocation(
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(label: 'PNG', extensions: <String>['png']),
      ],
      initialDirectory: initialDirectory,
      suggestedName: 'syrius-${_receiveToken.symbol.toLowerCase()}-qr.png',
    );
    if (location == null || location.path.isEmpty) {
      return;
    }
    await File(location.path).writeAsBytes(pngBytes);
  }

  Widget _buildCollapsedReceiveBody(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String label,
    required String effectiveSender,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 4),
        Center(
          child: Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        ),
        const SizedBox(height: 12),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SelectableText(
              effectiveSender,
              textAlign: TextAlign.center,
              style: tokens.monoStyle(
                fontSize: 17,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
                letterSpacing: 0.17,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            SyriusGradientButton(
              label: _copiedReceiveAddress
                  ? context.l10n.copiedToClipboard
                  : context.l10n.copyAddress,
              icon: _copiedReceiveAddress
                  ? Icons.check_rounded
                  : Icons.copy_rounded,
              height: 38,
              onPressed: effectiveSender.isEmpty
                  ? null
                  : () => _copyReceiveAddress(effectiveSender),
            ),
            const SizedBox(width: 8),
            SyriusPillButton(
              label: context.l10n.showQr,
              icon: Icons.qr_code_2_rounded,
              height: 38,
              onPressed: () => setState(() => _showQr = true),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const SyriusDivider(),
        const SizedBox(height: 8),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() {
            _showQr = true;
            _showAmountRequest = true;
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    context.l10n.requestSpecificAmount,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpandedReceiveBody(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String effectiveSender,
    required String qrPayload,
    required List<Token> availableTokens,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 196,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ReceiveQrImage(
                  data: qrPayload,
                  tokenStandard: _receiveToken.tokenStandard,
                  size: 146,
                  showLegacyActions: false,
                  foregroundColor: ReceiveQrImage.defaultLightSurfaceInk,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  SyriusGhostButton(
                    label: _copiedQrFeedback
                        ? context.l10n.copiedToClipboard
                        : context.l10n.copyPaymentLink,
                    icon: _copiedQrFeedback
                        ? Icons.check_rounded
                        : Icons.link_rounded,
                    fontSize: 11.5,
                    onPressed: () =>
                        unawaited(_copyQrPaymentOrImage(qrPayload)),
                  ),
                  SyriusGhostButton(
                    label: context.l10n.save,
                    icon: Icons.download_rounded,
                    fontSize: 11.5,
                    onPressed: () => unawaited(_saveQrPng(qrPayload)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SelectableText(
                effectiveSender,
                style: tokens.monoStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  SyriusGradientButton(
                    label: _copiedReceiveAddress
                        ? context.l10n.copiedToClipboard
                        : context.l10n.copyAddress,
                    icon: _copiedReceiveAddress
                        ? Icons.check_rounded
                        : Icons.copy_rounded,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    fontSize: 12.5,
                    onPressed: () => _copyReceiveAddress(effectiveSender),
                  ),
                  SyriusPillButton(
                    label: context.l10n.hideQr,
                    icon: Icons.qr_code_2_rounded,
                    height: 34,
                    compact: true,
                    onPressed: () => setState(() => _showQr = false),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const SyriusDivider(),
              const SizedBox(height: 10),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () =>
                    setState(() => _showAmountRequest = !_showAmountRequest),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          context.l10n.requestSpecificAmount,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: _showAmountRequest ? 0.25 : 0,
                        duration: const Duration(milliseconds: 220),
                        curve: const Cubic(0.2, 0.8, 0.2, 1),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAmountRequest) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _receiveAmountController,
                        onChanged: (_) => setState(() {}),
                        inputFormatters:
                            FormatUtils.getAmountTextInputFormatters(
                              _receiveAmountController.text,
                            ),
                        style: tokens.monoStyle(
                          fontSize: 18,
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: tokens.surfaceSubtle,
                          hintText: '100',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 150,
                      child: _buildTokenSelector(
                        tokens,
                        availableTokens,
                        selected: _receiveToken,
                        onSelected: (Token t) =>
                            setState(() => _receiveToken = t),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.qrCarriesAmount,
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildZapBody(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService, {
    required String effectiveSender,
    required AccountInfo? accountInfo,
    required bool isNodeBehind,
  }) {
    final String target = _zapAddressController.text.trim();
    final String znnTxt = _zapZnnController.text.trim();
    final String qsrTxt = _zapQsrController.text.trim();
    final String msg = _zapMessageController.text;
    final String trimmedMsg = msg.trim();
    final int messageByteLength = ZapMessageCodec.utf8ByteLength(msg);
    final bool draftMatches = _matchesZapDraft(
      sender: effectiveSender,
      recipient: target,
      message: trimmedMsg,
    );
    final bool znnCompleted = _zapZnnCompleted && draftMatches;
    final bool qsrCompleted = _zapQsrCompleted && draftMatches;
    final BigInt availableZnn =
        accountInfo?.getBalance(kZnnCoin.tokenStandard) ?? BigInt.zero;
    final BigInt availableQsr =
        accountInfo?.getBalance(kQsrCoin.tokenStandard) ?? BigInt.zero;

    final String? znnError = znnTxt.isNotEmpty && !znnCompleted
        ? InputValidators.correctValue(
            znnTxt,
            availableZnn,
            kZnnCoin.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;
    final String? qsrError = qsrTxt.isNotEmpty && !qsrCompleted
        ? InputValidators.correctValue(
            qsrTxt,
            availableQsr,
            kQsrCoin.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;

    final BigInt znnAmount = znnTxt.isNotEmpty && znnError == null
        ? _tryExtractDecimals(znnTxt, kZnnCoin.decimals)
        : BigInt.zero;
    final BigInt qsrAmount = qsrTxt.isNotEmpty && qsrError == null
        ? _tryExtractDecimals(qsrTxt, kQsrCoin.decimals)
        : BigInt.zero;

    final bool pendingZnn = znnAmount > BigInt.zero && !znnCompleted;
    final bool pendingQsr = qsrAmount > BigInt.zero && !qsrCompleted;
    final String? targetError = target.isNotEmpty
        ? InputValidators.checkAddress(target, l10n: context.l10n)
        : null;
    final _LookalikeMatch? zapLookalike = _zapLookalikeDismissed
        ? null
        : _detectLookalikeAddress(context, target, uiPrefs);
    final String? knownZapLabel =
        uiPrefs.contactLabelFor(target) ??
        (kDefaultAddressList.contains(target) &&
                kAddressLabelMap.containsKey(target)
            ? kAddressLabelMap[target]
            : null);
    final bool validTarget = target.isNotEmpty && targetError == null;
    final bool canZap =
        accountInfo != null &&
        validTarget &&
        zapLookalike == null &&
        znnError == null &&
        qsrError == null &&
        (pendingZnn || pendingQsr) &&
        !isNodeBehind &&
        !_isZapping &&
        !_zapDialogOpen &&
        !_isSending;

    final List<String> parts = <String>[
      if (pendingZnn) '$znnTxt ZNN',
      if (pendingQsr) '$qsrTxt QSR',
    ];
    final String ctaLabel = isNodeBehind
        ? context.l10n.waitingForNode
        : parts.isEmpty
        ? context.l10n.zap
        : '${context.l10n.zap} ${parts.join(' + ')}';

    final double? zapUsd =
        uiPrefs.showFiatValues &&
            fiatService != null &&
            (pendingZnn || pendingQsr)
        ? fiatService.totalDualCoinUsd(
            znnRaw: pendingZnn ? znnAmount : BigInt.zero,
            qsrRaw: pendingQsr ? qsrAmount : BigInt.zero,
          )
        : null;
    final String? zapUsdText = zapUsd != null
        ? FiatPriceService.formatUsd(
            zapUsd,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;
    final List<SyriusPopupMenuOption<String>> contactOptions =
        _buildAddressBookOptions(uiPrefs, currentRecipient: target);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              context.l10n.randomAlien.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.receivedInLastSevenDaysFound(
                  _networkZapCandidates.length,
                ),
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('zap_recipient_field'),
                controller: _zapAddressController,
                enabled: !_isZapping,
                onChanged: (_) => setState(() {
                  _zapLookalikeDismissed = false;
                  _clearZapCompletion();
                }),
                style: tokens.monoStyle(color: tokens.textPrimary),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceSubtle,
                  hintText: context.l10n.recipientAddress,
                  errorText: targetError,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: zapLookalike != null
                          ? tokens.warning
                          : tokens.border,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: zapLookalike != null
                          ? tokens.warning
                          : tokens.borderStrong,
                    ),
                  ),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (contactOptions.isNotEmpty)
                        SyriusPopupMenuButton<String>(
                          tooltip: context.l10n.contacts,
                          options: contactOptions,
                          onSelected: (String addr) => setState(() {
                            _zapAddressController.text = addr;
                            _zapLookalikeDismissed = false;
                            _clearZapCompletion();
                          }),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(
                              Icons.menu_book_outlined,
                              size: 16,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                      if (target.isNotEmpty)
                        IconButton(
                          iconSize: 15,
                          tooltip: context.l10n.copyAddress,
                          color: tokens.textMuted,
                          onPressed: () => unawaited(
                            Clipboard.setData(ClipboardData(text: target)),
                          ),
                          icon: const Icon(Icons.copy_rounded),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SyriusPillButton(
              label: context.l10n.pickAnother,
              icon: Icons.casino_outlined,
              height: 44,
              isLoading: _loadingZapCandidates,
              onPressed: _isZapping
                  ? null
                  : () => unawaited(_pickRandomAlien(context)),
            ),
          ],
        ),
        if (zapLookalike != null) ...<Widget>[
          const SizedBox(height: 12),
          _buildLookalikeWarning(
            context,
            tokens,
            zapLookalike,
            target,
            onUseMatch: () => setState(() {
              _zapAddressController.text = zapLookalike.address;
              _zapLookalikeDismissed = false;
              _clearZapCompletion();
            }),
            onDismissAnyway: () =>
                setState(() => _zapLookalikeDismissed = true),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('zap_znn_field'),
                controller: _zapZnnController,
                enabled: !_isZapping,
                onChanged: (_) => setState(() {
                  _zapZnnCompleted = false;
                }),
                inputFormatters: FormatUtils.getAmountTextInputFormatters(
                  _zapZnnController.text,
                ),
                style: tokens.monoStyle(
                  fontSize: 18,
                  color: tokens.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceSubtle,
                  errorText: znnError,
                  prefixIcon: const Padding(
                    padding: EdgeInsets.all(10),
                    child: SyriusTokenAvatar(symbol: 'ZNN', size: 22),
                  ),
                  suffixText: 'ZNN',
                  suffixStyle: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.znnInk,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const Key('zap_qsr_field'),
                controller: _zapQsrController,
                enabled: !_isZapping,
                onChanged: (_) => setState(() {
                  _zapQsrCompleted = false;
                }),
                inputFormatters: FormatUtils.getAmountTextInputFormatters(
                  _zapQsrController.text,
                ),
                style: tokens.monoStyle(
                  fontSize: 18,
                  color: tokens.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceSubtle,
                  errorText: qsrError,
                  prefixIcon: const Padding(
                    padding: EdgeInsets.all(10),
                    child: SyriusTokenAvatar(symbol: 'QSR', size: 22),
                  ),
                  suffixText: 'QSR',
                  suffixStyle: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.qsrInk,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Stack(
          children: <Widget>[
            TextField(
              controller: _zapMessageController,
              enabled: !_isZapping,
              maxLines: 3,
              onChanged: (String value) {
                final String truncated = ZapMessageCodec.truncateToMaxBytes(
                  value,
                );
                if (truncated != value) {
                  _zapMessageController.value = TextEditingValue(
                    text: truncated,
                    selection: TextSelection.collapsed(
                      offset: truncated.length,
                    ),
                  );
                }
                setState(_clearZapCompletion);
              },
              style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceSubtle,
                hintText: context.l10n.youGotZappedHaveAGreatDay,
              ),
            ),
            Positioned(
              right: 12,
              bottom: 8,
              child: Text(
                '$messageByteLength/$kZapMaxMessageBytes',
                style: tokens.monoStyle(
                  fontSize: 11.5,
                  color: tokens.textMuted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                pendingZnn && pendingQsr
                    ? context.l10n.twoBlocksOnePerCoin
                    : context.l10n.oneBlockWithOptionalMessage,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ),
            if (zapUsdText != null)
              Text(
                zapUsdText,
                style: tokens.monoStyle(color: tokens.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.info_outline,
                size: 14,
                color: tokens.textMuted,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                context.l10n.pickedFromWhatYourNodeReports,
                style: TextStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SyriusGradientButton(
          key: const Key('zap_submit_button'),
          expanded: true,
          height: 46,
          fontSize: 16,
          icon: isNodeBehind ? null : Icons.bolt_rounded,
          label: ctaLabel,
          isLoading: _isZapping,
          onPressed: canZap
              ? () => unawaited(
                  _confirmAndZap(
                    context,
                    uiPrefs: uiPrefs,
                    fromAddress: effectiveSender,
                    toAddress: target,
                    znnAmount: pendingZnn ? znnAmount : BigInt.zero,
                    qsrAmount: pendingQsr ? qsrAmount : BigInt.zero,
                    amountParts: parts,
                    zapUsdText: zapUsdText,
                    message: trimmedMsg,
                    knownLabel: knownZapLabel,
                  ),
                )
              : null,
        ),
      ],
    );
  }

  Future<void> _confirmAndZap(
    BuildContext context, {
    required AppUiPreferencesNotifier uiPrefs,
    required String fromAddress,
    required String toAddress,
    required BigInt znnAmount,
    required BigInt qsrAmount,
    required List<String> amountParts,
    required String message,
    String? zapUsdText,
    String? knownLabel,
  }) async {
    if (_isZapping || _isSending || _zapDialogOpen) {
      return;
    }
    setState(() => _zapDialogOpen = true);
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isLedger = kWalletFile?.isHardwareWallet ?? false;
    final bool hasFusedPlasma = _hasFusedPlasmaForSend(context, fromAddress);
    final bool isFirstTimeRecipient =
        knownLabel == null && uiPrefs.lastUsedTimestampFor(toAddress) == null;
    final String amountSummary = amountParts.join(' + ');

    bool? confirmed;
    try {
      confirmed = await showSyriusBlurredDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext dialogContext) {
          bool handled = false;
          return SyriusModalShell(
            title: '${context.l10n.zap} $amountSummary?',
            leadingIcon: Icons.bolt_rounded,
            leadingIconColor: tokens.pinkInk,
            showCloseButton: false,
            actions: <Widget>[
              SyriusPillButton(
                label: context.l10n.cancel,
                onPressed: () {
                  if (handled) {
                    return;
                  }
                  handled = true;
                  Navigator.of(dialogContext).pop(false);
                },
              ),
              SyriusGradientButton(
                key: const Key('zap_confirm_dialog_button'),
                label: context.l10n.zap,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                onPressed: () {
                  if (handled) {
                    return;
                  }
                  handled = true;
                  Navigator.of(dialogContext).pop(true);
                },
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SyriusKeyValueRow(
                  label: context.l10n.to,
                  value: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (knownLabel != null)
                        Text(
                          knownLabel,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                      SelectableText(
                        toAddress,
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: knownLabel != null
                              ? tokens.textSecondary
                              : tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                SyriusKeyValueRow(
                  label: context.l10n.from,
                  value: Text(
                    ZenonAddressUtils.getLabel(fromAddress),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                SyriusKeyValueRow(
                  label: context.l10n.amount,
                  value: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        amountSummary,
                        style: tokens.monoStyle(
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (zapUsdText != null)
                        Text(
                          zapUsdText,
                          style: tokens.monoStyle(
                            fontSize: 12,
                            color: tokens.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                if (message.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.message.toUpperCase(),
                    style: tokens.microLabelStyle(),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Text(
                      message,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                SyriusKeyValueRow(
                  label: context.l10n.plasma,
                  value: Text(
                    hasFusedPlasma
                        ? context.l10n.fromFusedQsrNoWait
                        : context.l10n.powWillBeGenerated,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                if (isFirstTimeRecipient) ...<Widget>[
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.info_outline,
                        size: 14,
                        color: tokens.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          context.l10n.firstTimeSendingToAddress,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (isLedger) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.usb_rounded,
                          size: 16,
                          color: tokens.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.l10n.confirmOnLedgerAfterSend,
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
    } finally {
      if (mounted) {
        setState(() => _zapDialogOpen = false);
      }
    }

    if (!mounted || !(confirmed ?? false) || _isZapping || _isSending) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (_isNodeBehind(context)) {
      unawaited(
        NotificationUtils.sendNotificationError(
          SyriusException(context.l10n.waitingForNode),
          context.l10n.zap,
        ),
      );
      return;
    }

    await _executeZap(
      context,
      uiPrefs: uiPrefs,
      fromAddress: fromAddress,
      toAddress: toAddress,
      znnAmount: znnAmount,
      qsrAmount: qsrAmount,
      message: message,
    );
  }

  Future<void> _ensureZapCandidatesLoaded() async {
    if (_zapCandidatesLoaded || _loadingZapCandidates) {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _loadingZapCandidates = true);

    final Set<String> ownAddresses = kDefaultAddressList
        .whereType<String>()
        .toSet();
    final Set<String> discovered = <String>{};

    // Merge local activity counterparties first.
    final LatestTransactionsBloc? historyBloc =
        _tryReadProvider<LatestTransactionsBloc>(context);
    final List<AccountBlock> localHistory =
        historyBloc?.state.data ?? const <AccountBlock>[];
    for (final AccountBlock block in localHistory) {
      _maybeAddZapCandidate(discovered, block.address, ownAddresses);
      _maybeAddZapCandidate(discovered, block.toAddress, ownAddresses);
    }

    // Sample recent detailed momentums across the last 7 days via the active
    // node (lightweight bounded RPC batches).
    bool networkDiscoverySucceeded = false;
    final Zenon? client = zenon;
    if (client != null) {
      try {
        final Momentum frontier = await client.ledger.getFrontierMomentum();
        final int height = frontier.height;
        const int sevenDaysMomentums = 7 * 24 * kMomentumsPerHour;
        final int minHeight = max(1, height - sevenDaysMomentums);
        const int batchSize = 20;
        const int sampleBatches = 4;
        final int span = max(1, height - minHeight);

        for (int i = 0; i < sampleBatches && mounted; i++) {
          final int startHeight = max(
            1,
            height - batchSize - ((span * i) ~/ sampleBatches),
          );
          final DetailedMomentumList page = await client.ledger
              .getDetailedMomentumsByHeight(startHeight, batchSize);
          final List<DetailedMomentum> momentums =
              page.list ?? const <DetailedMomentum>[];
          for (final DetailedMomentum dm in momentums) {
            for (final AccountBlock block in dm.blocks) {
              if (BlockUtils.isReceiveBlock(block.blockType)) {
                _maybeAddZapCandidate(discovered, block.address, ownAddresses);
              } else {
                _maybeAddZapCandidate(
                  discovered,
                  block.toAddress,
                  ownAddresses,
                );
              }
            }
          }
        }
        networkDiscoverySucceeded = true;
      } on Object {
        // Keep _zapCandidatesLoaded false when network discovery fails with no
        // local candidates so returning online can retry discovery cleanly.
      }
    }

    if (!mounted) {
      return;
    }
    final List<String> list = discovered.toList();
    setState(() {
      _networkZapCandidates = list;
      _zapCandidatesLoaded = networkDiscoverySucceeded;
      _loadingZapCandidates = false;
    });
  }

  void _maybeAddZapCandidate(
    Set<String> target,
    Address addr,
    Set<String> ownAddresses,
  ) {
    if (addr == emptyAddress ||
        addr.isEmbedded() ||
        embeddedContractAddresses.contains(addr)) {
      return;
    }
    final String s = addr.toString();
    if (ownAddresses.contains(s) || InputValidators.checkAddress(s) != null) {
      return;
    }
    target.add(s);
  }

  Future<void> _pickRandomAlien(BuildContext context) async {
    if (!_zapCandidatesLoaded && !_loadingZapCandidates) {
      await _ensureZapCandidatesLoaded();
      if (!mounted || !context.mounted) {
        return;
      }
    }
    final Set<String> candidates = <String>{..._networkZapCandidates};
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context);
    final List<AccountBlock> history =
        txBloc?.state.data ?? const <AccountBlock>[];
    final Set<String> own = kDefaultAddressList.whereType<String>().toSet();
    for (final AccountBlock block in history) {
      _maybeAddZapCandidate(candidates, block.address, own);
      _maybeAddZapCandidate(candidates, block.toAddress, own);
    }
    if (candidates.isEmpty) {
      for (final String? addr in kDefaultAddressList) {
        if (addr != null && addr != kSelectedAddress) {
          candidates.add(addr);
        }
      }
    }
    if (candidates.isEmpty) {
      return;
    }
    final String current = _zapAddressController.text.trim();
    final List<String> pool = candidates.length > 1
        ? candidates.where((String a) => a != current).toList()
        : candidates.toList();
    final String chosen = pool[Random().nextInt(pool.length)];
    setState(() {
      _zapAddressController.text = chosen;
      _zapLookalikeDismissed = false;
      _clearZapCompletion();
    });
  }

  Future<void> _executeZap(
    BuildContext context, {
    required AppUiPreferencesNotifier uiPrefs,
    required String fromAddress,
    required String toAddress,
    required BigInt znnAmount,
    required BigInt qsrAmount,
    required String message,
  }) async {
    if (_isZapping || _isSending) {
      return;
    }
    final bool draftMatchedAtStart = _matchesZapDraft(
      sender: fromAddress,
      recipient: toAddress,
      message: message,
    );
    final bool alreadyZnn = _zapZnnCompleted && draftMatchedAtStart;
    final bool alreadyQsr = _zapQsrCompleted && draftMatchedAtStart;
    bool isCurrentDraft() {
      final List<String> walletAddresses = kDefaultAddressList
          .whereType<String>()
          .toList();
      final String activeSender = walletAddresses.contains(_senderAddress)
          ? _senderAddress
          : (kSelectedAddress ??
                (walletAddresses.isNotEmpty ? walletAddresses.first : ''));
      return activeSender == fromAddress &&
          _zapAddressController.text.trim() == toAddress &&
          _zapMessageController.text.trim() == message;
    }

    setState(() => _isZapping = true);
    final InFlightTxTracker? tracker = _tryReadProvider<InFlightTxTracker>(
      context,
    );
    final SendTransactionBloc zapBloc = SendTransactionBloc();
    final String zapReason = context.l10n.zap;
    try {
      final List<int> messageBytes = ZapMessageCodec.encode(message);
      final List<int> markerOnlyBytes = ZapMessageCodec.encode('');

      Future<bool> submitBlock(
        AccountBlockTemplate block, {
        required String label,
        required String amountDisplay,
        required String symbol,
      }) async {
        final String? trackId = tracker?.trackSending(
          fromAddress: fromAddress,
          label: label,
          amountDisplay: amountDisplay,
          symbol: symbol,
          recipientAddress: toAddress,
        );
        final Future<SendTransactionState> resultFuture = zapBloc.stream
            .firstWhere(
              (SendTransactionState s) =>
                  s.status == SendTransactionStatus.success ||
                  s.status == SendTransactionStatus.failure,
            );
        zapBloc.add(
          SendTransactionInitiateFromBlock(
            block: block,
            fromAddress: fromAddress,
            reasonForGeneratingPlasma: zapReason,
            inFlightTrackerId: trackId,
          ),
        );
        final SendTransactionState result = await resultFuture;
        if (result.status == SendTransactionStatus.failure) {
          if (trackId != null) {
            tracker?.markFailed(trackId, error: result.error);
          }
          if (result.error != null) {
            await NotificationUtils.sendNotificationError(
              result.error!,
              zapReason,
            );
          }
          return false;
        }
        if (trackId != null && result.data != null) {
          tracker?.markBroadcast(trackId, hash: result.data!.hash);
        }
        return true;
      }

      bool allSucceeded = true;
      if (znnAmount > BigInt.zero && !alreadyZnn) {
        final String znnDisp = _formatRaw(znnAmount, kZnnCoin.decimals);
        final AccountBlockTemplate znnBlock = AccountBlockTemplate.send(
          Address.parse(toAddress),
          kZnnCoin.tokenStandard,
          znnAmount,
          messageBytes,
        );
        allSucceeded = await submitBlock(
          znnBlock,
          label: '${context.l10n.zap} $znnDisp ZNN',
          amountDisplay: znnDisp,
          symbol: kZnnCoin.symbol,
        );
        if (allSucceeded && mounted && isCurrentDraft()) {
          setState(() {
            _zapZnnCompleted = true;
            _zapCompletedSender = fromAddress;
            _zapCompletedRecipient = toAddress;
            _zapCompletedMessage = message;
          });
        }
      }
      if (allSucceeded && qsrAmount > BigInt.zero && !alreadyQsr) {
        final String qsrDisp = _formatRaw(qsrAmount, kQsrCoin.decimals);
        final AccountBlockTemplate qsrBlock = AccountBlockTemplate.send(
          Address.parse(toAddress),
          kQsrCoin.tokenStandard,
          qsrAmount,
          znnAmount > BigInt.zero ? markerOnlyBytes : messageBytes,
        );
        allSucceeded = await submitBlock(
          qsrBlock,
          label: '$zapReason $qsrDisp QSR',
          amountDisplay: qsrDisp,
          symbol: kQsrCoin.symbol,
        );
        if (allSucceeded && mounted && isCurrentDraft()) {
          setState(() {
            _zapQsrCompleted = true;
            _zapCompletedSender = fromAddress;
            _zapCompletedRecipient = toAddress;
            _zapCompletedMessage = message;
          });
        }
      }
      if (allSucceeded && mounted && isCurrentDraft()) {
        unawaited(uiPrefs.recordRecipientUsed(toAddress));
        setState(() {
          _zapMessageController.clear();
          _clearZapCompletion();
        });
      }
    } finally {
      await zapBloc.close();
      if (mounted) {
        setState(() => _isZapping = false);
      }
    }
  }

  Widget _buildToReceiveCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final bool autoReceiveEnabled = _readAutoReceivePref();
    return BlocBuilder<
      PendingTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> pending = state.data ?? const <AccountBlock>[];
        if (pending.isEmpty) {
          if (_mode != TransferMode.receive) {
            return const SizedBox.shrink();
          }
          return SyriusCard(
            child: SyriusInlineEmptyStrip(
              leadingTitle: context.l10n.toReceive,
              message: context.l10n.noneYet,
            ),
          );
        }

        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
                child: Row(
                  children: <Widget>[
                    Text(
                      context.l10n.toReceive,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${pending.length}',
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                      ),
                    ),
                    const Spacer(),
                    SyriusPillButton(
                      label: autoReceiveEnabled
                          ? context.l10n.autoReceiveOn
                          : context.l10n.autoReceiveOff,
                      compact: true,
                      onPressed: () {
                        final bool next = !autoReceiveEnabled;
                        if (sharedPrefsService != null) {
                          unawaited(
                            sharedPrefsService!.put(kAutoReceiveKey, next),
                          );
                        }
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ),
              const SyriusDivider(),
              for (int i = 0; i < pending.length; i++) ...<Widget>[
                if (i > 0) const SyriusDivider(),
                _buildPendingReceiveRow(context, tokens, uiPrefs, pending[i]),
              ],
              if (!state.hasReachedMax) ...<Widget>[
                const SyriusDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: SyriusGhostButton(
                      label: context.l10n.seeMore,
                      onPressed: () {
                        final String addr = _senderAddress.isNotEmpty
                            ? _senderAddress
                            : (kSelectedAddress ?? '');
                        if (addr.isNotEmpty) {
                          context.read<PendingTransactionsBloc>().add(
                            InfiniteListMoreRequested(
                              address: Address.parse(addr),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _receiveSingleBlock(BuildContext context, Hash hash) async {
    final String hashKey = hash.toString();
    if (_receivingHashes.contains(hashKey) ||
        !sl.isRegistered<AutoReceiveTxWorker>()) {
      return;
    }
    setState(() => _receivingHashes.add(hashKey));
    try {
      await sl<AutoReceiveTxWorker>().autoReceiveTransactionHash(hash);
      if (!mounted || !context.mounted) {
        return;
      }
      final String addr = _senderAddress.isNotEmpty
          ? _senderAddress
          : (kSelectedAddress ?? '');
      if (addr.isNotEmpty) {
        _tryReadProvider<PendingTransactionsBloc>(
          context,
        )?.add(InfiniteListRefreshRequested(address: Address.parse(addr)));
      }
      final List<String> allAddresses = kDefaultAddressList
          .whereType<String>()
          .toList();
      if (allAddresses.isNotEmpty) {
        _tryReadProvider<MultipleBalanceBloc>(
          context,
        )?.add(MultipleBalanceFetch(addresses: allAddresses));
      }
    } finally {
      if (mounted) {
        setState(() => _receivingHashes.remove(hashKey));
      }
    }
  }

  Widget _buildPendingReceiveRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    AccountBlock block,
  ) {
    final String symbol = block.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = block.token?.decimals ?? kZnnCoin.decimals;
    final String amt = uiPrefs.hideBalances
        ? '•••• $symbol'
        : '${_formatRaw(block.amount, decimals)} $symbol';
    final String timeAgo = _formatRelativeTime(
      context,
      block.confirmationTimestampMs,
    );
    final bool isReceiving = _receivingHashes.contains(block.hash.toString());

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Text(
              _shorten(block.address.toString()),
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(color: tokens.textSecondary),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              amt,
              textAlign: TextAlign.right,
              style: tokens.monoStyle(
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
          SizedBox(
            width: 60,
            child: Text(
              timeAgo,
              textAlign: TextAlign.right,
              style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
            ),
          ),
          const SizedBox(width: 14),
          SyriusPillButton(
            label: isReceiving ? context.l10n.receiving : context.l10n.receive,
            compact: true,
            height: 26,
            isLoading: isReceiving,
            onPressed: isReceiving
                ? null
                : () => unawaited(_receiveSingleBlock(context, block.hash)),
          ),
        ],
      ),
    );
  }

  Widget _buildTokenSelector(
    SyriusThemeTokens tokens,
    List<Token> options, {
    required Token selected,
    required ValueChanged<Token> onSelected,
  }) {
    return PopupMenuButton<Token>(
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      position: PopupMenuPosition.under,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      onSelected: onSelected,
      itemBuilder: (_) => options.map((Token t) {
        final bool isCurrent = t.tokenStandard == selected.tokenStandard;
        return PopupMenuItem<Token>(
          value: t,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isCurrent ? tokens.surfaceLevel3 : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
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
        );
      }).toList(),
      child: Container(
        height: 49,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: tokens.surfaceSubtle,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          children: <Widget>[
            SyriusTokenAvatar(
              symbol: selected.symbol,
              color: ColorUtils.getTokenColor(selected.tokenStandard),
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                selected.symbol,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: tokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  void _onSendStateChanged(BuildContext context, SendTransactionState state) {
    final _PendingSendSummary? summary = _pendingSendSummary;
    if (summary == null) {
      return;
    }
    final String? expectedRequestId = summary.effectiveRequestId;
    if (expectedRequestId != null && state.requestId != expectedRequestId) {
      return;
    }
    final bool rootHandles = _navController?.rootHandlesSendCompletion ?? false;
    final InFlightTxTracker? tracker = _tryReadProvider<InFlightTxTracker>(
      context,
    );
    if (state.status == SendTransactionStatus.loading) {
      if (!_isSending) {
        setState(() => _isSending = true);
      }
    } else if (state.status == SendTransactionStatus.success) {
      _pendingSendSummary = null;
      if (!rootHandles) {
        final AppUiPreferencesNotifier? uiPrefs =
            _tryReadProvider<AppUiPreferencesNotifier>(context);
        unawaited(uiPrefs?.recordRecipientUsed(summary.recipient));
        final String recipientLabel = ZenonAddressUtils.getLabel(
          summary.recipient,
        );
        final String senderLabel = ZenonAddressUtils.getLabel(summary.sender);
        if (state.data != null) {
          if (summary.trackerId != null) {
            tracker?.markBroadcast(summary.trackerId!, hash: state.data!.hash);
          }
          if (sl.isRegistered<NotificationsBloc>()) {
            unawaited(
              sl.get<NotificationsBloc>().addNotification(
                WalletNotification(
                  title: context.l10n.sentDetails(
                    summary.amount,
                    recipientLabel,
                    senderLabel,
                    summary.symbol,
                  ),
                  timestamp: DateTime.now().millisecondsSinceEpoch,
                  details: context.l10n.hashValue(state.data!.hash.toString()),
                  type: NotificationType.paymentSent,
                ),
              ),
            );
          }
        }
      }
      setState(() {
        _isSending = false;
        if (_amountController.text.trim() == summary.amount &&
            _recipientController.text.trim() == summary.recipient) {
          _amountController.clear();
          _recipientController.clear();
          _lookalikeDismissed = false;
        }
      });
    } else if (state.status == SendTransactionStatus.failure) {
      _pendingSendSummary = null;
      if (!rootHandles) {
        if (summary.trackerId != null) {
          tracker?.markFailed(summary.trackerId!, error: state.error);
        }
        if (state.error != null) {
          unawaited(
            NotificationUtils.sendNotificationError(
              state.error!,
              context.l10n.couldNotSend(
                summary.amount,
                ZenonAddressUtils.getLabel(summary.recipient),
                summary.symbol,
              ),
            ),
          );
        }
      }
      setState(() => _isSending = false);
    }
  }

  _LookalikeMatch? _detectLookalikeAddress(
    BuildContext context,
    String typed,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    if (typed.length < 16 || InputValidators.checkAddress(typed) != null) {
      return null;
    }
    // Restrict the trusted known set strictly to:
    // 1. Own wallet addresses (kDefaultAddressList),
    // 2. Saved contacts (uiPrefs.contacts),
    // 3. Addresses the user actually sent to (recent recipients + outgoing
    //    send-block recipients ONLY — never incoming senders!).
    final Set<String> ownAddresses = <String>{};
    final Map<String, String> known = <String, String>{};
    for (final String? own in kDefaultAddressList) {
      if (own != null && own.length >= 16) {
        ownAddresses.add(own);
        known[own] = kAddressLabelMap[own] ?? ZenonAddressUtils.getLabel(own);
      }
    }
    for (final MapEntry<String, String> contact in uiPrefs.contacts.entries) {
      if (contact.key.length >= 16) {
        known[contact.key] = contact.value;
      }
    }
    for (final String recent in uiPrefs.recentRecipientAddresses(limit: 50)) {
      if (recent.length >= 16) {
        known.putIfAbsent(recent, () => _shorten(recent));
      }
    }
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context);
    final List<AccountBlock> history =
        txBloc?.state.data ?? const <AccountBlock>[];
    for (final AccountBlock block in history) {
      if (!BlockUtils.isSendBlock(block.blockType)) {
        continue;
      }
      if (ownAddresses.isNotEmpty &&
          !ownAddresses.contains(block.address.toString())) {
        continue;
      }
      final Address recipient = block.toAddress;
      if (recipient == emptyAddress ||
          recipient.isEmbedded() ||
          embeddedContractAddresses.contains(recipient)) {
        continue;
      }
      final String recipientStr = recipient.toString();
      if (recipientStr.length >= 16) {
        known.putIfAbsent(recipientStr, () => _shorten(recipientStr));
      }
    }
    // Never flag an address that is itself already in the trusted known set.
    if (known.containsKey(typed)) {
      return null;
    }
    final String prefix = typed.substring(0, 6);
    final String suffix = typed.substring(typed.length - 4);
    for (final MapEntry<String, String> entry in known.entries) {
      final String addr = entry.key;
      if (addr == typed || addr.length < 16) {
        continue;
      }
      if (addr.startsWith(prefix) && addr.endsWith(suffix)) {
        return _LookalikeMatch(address: addr, label: entry.value);
      }
    }
    return null;
  }

  List<MapEntry<String, String>> _buildRecentRecipients(
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final Map<String, String> out = <String, String>{};
    for (final String addr in uiPrefs.recentRecipientAddresses()) {
      if (addr == _senderAddress) {
        continue;
      }
      final String label =
          uiPrefs.contactLabelFor(addr) ??
          (kAddressLabelMap.containsKey(addr)
              ? kAddressLabelMap[addr]!
              : _shorten(addr));
      out[addr] = label;
    }
    for (final MapEntry<String, String> c in uiPrefs.contacts.entries) {
      if (out.length >= 5) {
        break;
      }
      out.putIfAbsent(c.key, () => c.value);
    }
    for (final String? addr in kDefaultAddressList) {
      if (out.length >= 5) {
        break;
      }
      if (addr != null && addr != _senderAddress) {
        out.putIfAbsent(addr, () => ZenonAddressUtils.getLabel(addr));
      }
    }
    return out.entries.take(5).toList();
  }

  BigInt _parseReceiveAmount() {
    try {
      if (_receiveAmountController.text.trim().isEmpty) {
        return BigInt.zero;
      }
      return _receiveAmountController.text.trim().extractDecimals(
        _receiveToken.decimals,
      );
    } on Object catch (_) {
      return BigInt.zero;
    }
  }

  bool _readAutoReceivePref() {
    try {
      return sharedPrefsService?.get(
                kAutoReceiveKey,
                defaultValue: kAutoReceiveDefaultValue,
              )
              as bool? ??
          kAutoReceiveDefaultValue;
    } on Object catch (_) {
      return kAutoReceiveDefaultValue;
    }
  }

  List<Token> _readReceiveTokens(
    BuildContext context, {
    required List<Token> fallback,
  }) {
    try {
      final AllTokensState allTokensState = context
          .watch<AllTokensBloc>()
          .state;
      if (allTokensState is AllTokensPopulated &&
          allTokensState.data.isNotEmpty) {
        final Map<String, Token> merged = <String, Token>{
          for (final Token t in kDualCoin) t.tokenStandard.toString(): t,
          for (final Token t in allTokensState.data)
            t.tokenStandard.toString(): t,
        };
        return sortAssets(merged.values.toList());
      }
    } on Object catch (_) {
      // Fallback when AllTokensBloc is not provided in isolated widget tests.
    }
    return fallback;
  }

  static BigInt _tryExtractDecimals(String text, int decimals) {
    try {
      return text.extractDecimals(decimals);
    } on Object catch (_) {
      return BigInt.zero;
    }
  }

  NodeSyncStatusCubit? _tryReadSyncCubit(
    BuildContext context, {
    bool listen = true,
  }) {
    try {
      return listen
          ? context.watch<NodeSyncStatusCubit>()
          : context.read<NodeSyncStatusCubit>();
    } on Object catch (_) {
      return null;
    }
  }

  static String _formatRaw(BigInt raw, int decimals) {
    final String s = raw.addDecimals(decimals);
    final double? n = double.tryParse(s);
    return n != null ? _amountFormat.format(n) : s;
  }

  static String _shorten(String address) {
    if (address.length <= 14) {
      return address;
    }
    return '${address.substring(0, 6)}…'
        '${address.substring(address.length - 4)}';
  }

  static String _formatRelativeTime(BuildContext context, int? timestampMs) {
    if (timestampMs == null) {
      return '';
    }
    final Duration diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(timestampMs),
    );
    if (diff.inMinutes < 1) {
      return context.l10n.now;
    }
    if (diff.inHours < 1) {
      return '${diff.inMinutes} min';
    }
    if (diff.inDays < 1) {
      return '${diff.inHours} h';
    }
    return context.l10n.daysShortCount(diff.inDays);
  }

  static String _formatDurationAgo(BuildContext context, int timestampMs) {
    final Duration diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(timestampMs),
    );
    if (diff.inMinutes < 1) {
      return context.l10n.now;
    }
    if (diff.inHours < 1) {
      return '${diff.inMinutes} min';
    }
    if (diff.inDays < 1) {
      return '${diff.inHours} h';
    }
    return context.l10n.daysShortCount(diff.inDays);
  }
}

class _LookalikeMatch {
  const _LookalikeMatch({required this.address, required this.label});

  final String address;
  final String label;
}

class _PendingSendSummary {
  const _PendingSendSummary({
    required this.amount,
    required this.recipient,
    required this.sender,
    required this.symbol,
    this.trackerId,
    this.requestId,
  });

  final String amount;
  final String recipient;
  final String sender;
  final String symbol;
  final String? trackerId;
  final String? requestId;

  String? get effectiveRequestId => requestId ?? trackerId;
}
