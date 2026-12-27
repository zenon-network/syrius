import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_contacts_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_notification_overlay.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_qr_scanner_screen.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Touch-first mobile Send screen adapting the Syrius redesign Transfer card
/// (Screens 07–12) to a compact vertical layout.
class MobileSendScreen extends StatefulWidget {
  /// Creates a [MobileSendScreen].
  const MobileSendScreen({
    required this.network,
    this.initialRecipient,
    this.initialTokenStandard,
    this.initialAmount,
    @visibleForTesting this.scanQr,
    super.key,
  });

  /// Active network context for this send flow.
  final WalletNetwork network;

  /// Optional pre-filled recipient address (for example from QR scan).
  final String? initialRecipient;

  /// Optional pre-selected token standard from a payment request QR.
  final String? initialTokenStandard;

  /// Optional pre-filled atomic amount from a payment request QR.
  final BigInt? initialAmount;

  /// Optional QR scanner hook for widget tests.
  @visibleForTesting
  final Future<MobileQrScanResult?> Function(BuildContext context)? scanQr;

  @override
  State<MobileSendScreen> createState() => _MobileSendScreenState();
}

class _MobileSendScreenState extends State<MobileSendScreen> {
  static const int _kLookalikeCacheMaxEntries = 64;

  final TextEditingController _recipientController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final ValueNotifier<String> _recipientTrimmedNotifier = ValueNotifier<String>(
    '',
  );
  final ValueNotifier<String> _amountTextNotifier = ValueNotifier<String>('');

  final Map<String, LookalikeAddressMatch?> _lookalikeCache =
      <String, LookalikeAddressMatch?>{};
  Map<String, String>? _lookalikeCacheContacts;
  Map<String, int>? _lookalikeCacheRecents;
  List<AccountBlock>? _lookalikeCacheHistory;
  int _lookalikeCacheLabelsLength = -1;

  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatPriceService;
  bool _fiatPollingAcquired = false;

  late String _selectedSender;
  Token _selectedToken = kZnnCoin;
  String? _pendingQrTokenStandard;
  BigInt? _pendingQrAmount;
  String? _qrTokenError;
  String? _dismissedLookalikeAddress;
  String? _lastSubmittedRecipient;
  String? _activeTrackerId;
  bool _sendDialogOpen = false;
  bool _hasPoppedOnSuccess = false;
  bool _hasResolvedInitialQr = false;
  bool _hasShownInitialQrSnackBar = false;

  @override
  void initState() {
    super.initState();
    _selectedSender =
        kSelectedAddress ??
        kDefaultAddressList.whereType<String>().firstOrNull ??
        '';
    if (widget.initialRecipient != null) {
      _recipientController.text = widget.initialRecipient!;
    }
    _recipientTrimmedNotifier.value = _recipientController.text.trim();
    final String? initialZts = widget.initialTokenStandard?.trim();
    if (initialZts != null && initialZts.isNotEmpty) {
      _pendingQrTokenStandard = initialZts;
      _pendingQrAmount = widget.initialAmount;
    } else if (widget.initialAmount != null &&
        widget.initialAmount! > BigInt.zero) {
      _amountController.text = widget.initialAmount!.addDecimals(
        _selectedToken.decimals,
      );
    }
    _amountTextNotifier.value = _amountController.text.trim();
    _recipientController.addListener(_onRecipientControllerChanged);
    _amountController.addListener(_onAmountControllerChanged);
  }

  void _onRecipientControllerChanged() {
    final String trimmed = _recipientController.text.trim();
    if (trimmed != _recipientTrimmedNotifier.value) {
      if (_dismissedLookalikeAddress != null &&
          _dismissedLookalikeAddress != trimmed) {
        _dismissedLookalikeAddress = null;
      }
      _recipientTrimmedNotifier.value = trimmed;
    }
  }

  void _onAmountControllerChanged() {
    final String trimmed = _amountController.text.trim();
    if (trimmed != _amountTextNotifier.value) {
      _amountTextNotifier.value = trimmed;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppUiPreferencesNotifier? nextPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    if (!identical(nextPrefs, _uiPrefsNotifier)) {
      _uiPrefsNotifier?.removeListener(_onUiPrefsChanged);
      _uiPrefsNotifier = nextPrefs;
      _uiPrefsNotifier?.addListener(_onUiPrefsChanged);
      _lookalikeCache.clear();
    }
    final FiatPriceService? nextFiat =
        _tryReadProvider<FiatPriceService>(context) ??
        (sl.isRegistered<FiatPriceService>() ? sl<FiatPriceService>() : null);
    if (!identical(nextFiat, _fiatPriceService)) {
      if (_fiatPollingAcquired) {
        _fiatPriceService?.releasePolling();
        _fiatPollingAcquired = false;
      }
      _fiatPriceService = nextFiat;
    }
    _syncFiatPolling();

    if (!_hasResolvedInitialQr && _pendingQrTokenStandard != null) {
      _hasResolvedInitialQr = true;
      final MultipleBalanceState balanceState = context
          .read<MultipleBalanceBloc>()
          .state;
      _resolvePendingQrToken(context, balanceState);
    }
  }

  void _onUiPrefsChanged() {
    _lookalikeCache.clear();
    _syncFiatPolling();
    if (mounted) {
      setState(() {});
    }
  }

  void _syncFiatPolling() {
    final bool shouldPoll =
        (_uiPrefsNotifier?.showFiatValues ?? false) &&
        _fiatPriceService != null;
    if (shouldPoll && !_fiatPollingAcquired) {
      _fiatPriceService!.acquirePolling();
      _fiatPollingAcquired = true;
    } else if (!shouldPoll && _fiatPollingAcquired) {
      _fiatPriceService?.releasePolling();
      _fiatPollingAcquired = false;
    }
  }

  @override
  void dispose() {
    _uiPrefsNotifier?.removeListener(_onUiPrefsChanged);
    if (_fiatPollingAcquired) {
      _fiatPriceService?.releasePolling();
      _fiatPollingAcquired = false;
    }
    _recipientController
      ..removeListener(_onRecipientControllerChanged)
      ..dispose();
    _amountController
      ..removeListener(_onAmountControllerChanged)
      ..dispose();
    _recipientTrimmedNotifier.dispose();
    _amountTextNotifier.dispose();
    super.dispose();
  }

  List<Token> _tokensForAccount(AccountInfo? info) {
    final Map<String, Token> tokens = <String, Token>{
      kZnnCoin.tokenStandard.toString(): kZnnCoin,
      kQsrCoin.tokenStandard.toString(): kQsrCoin,
    };
    final List<BalanceInfoListItem> items =
        info?.balanceInfoList ?? <BalanceInfoListItem>[];
    for (final BalanceInfoListItem item in items) {
      final Token? token = item.token;
      if (token != null && (item.balance ?? BigInt.zero) > BigInt.zero) {
        tokens[token.tokenStandard.toString()] = token;
      }
    }
    return tokens.values.toList(growable: false);
  }

  bool _isAwaitingInitialBalanceResolution(MultipleBalanceState balanceState) {
    if (_pendingQrTokenStandard == null || _pendingQrTokenStandard!.isEmpty) {
      return false;
    }
    final AccountInfo? accountInfo = balanceState.data?[_selectedSender];
    return accountInfo == null &&
        (balanceState.status == MultipleBalanceStatus.initial ||
            balanceState.status == MultipleBalanceStatus.loading);
  }

  void _resolvePendingQrToken(
    BuildContext context,
    MultipleBalanceState balanceState, {
    bool showSnackBar = true,
  }) {
    final String? requested = _pendingQrTokenStandard;
    if (requested == null || requested.isEmpty) {
      return;
    }
    final AccountInfo? accountInfo = balanceState.data?[_selectedSender];
    final List<Token> availableTokens = _tokensForAccount(accountInfo);
    final MobileQrTokenResolution resolution = resolveMobileQrToken(
      requestedTokenStandard: requested,
      availableTokens: availableTokens,
      fallbackToken: _selectedToken,
    );
    switch (resolution) {
      case MobileQrTokenMatched(:final Token token):
        _selectedToken = token;
        _qrTokenError = null;
        if (_pendingQrAmount != null && _pendingQrAmount! > BigInt.zero) {
          _amountController.text = _pendingQrAmount!.addDecimals(
            token.decimals,
          );
        }
        _pendingQrTokenStandard = null;
        _pendingQrAmount = null;
      case MobileQrTokenUnknown(:final String tokenStandard):
        if (_isAwaitingInitialBalanceResolution(balanceState)) {
          return;
        }
        final String message = context.l10n.tokenNotAvailableInAccount(
          tokenStandard,
        );
        _qrTokenError = message;
        if (showSnackBar && !_hasShownInitialQrSnackBar) {
          _hasShownInitialQrSnackBar = true;
          unawaited(HapticFeedback.heavyImpact());
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) {
              return;
            }
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(message)));
          });
        }
    }
  }

  T? _tryReadProvider<T extends Object>(
    BuildContext context, {
    bool listen = false,
  }) {
    try {
      return Provider.of<T>(context, listen: listen);
    } on Object {
      return null;
    }
  }

  NodeSyncStatusCubit? _tryReadSyncCubit(BuildContext context) {
    final NodeSyncStatusCubit? provided = _tryReadProvider<NodeSyncStatusCubit>(
      context,
    );
    if (provided != null) {
      return provided;
    }
    return sl.isRegistered<NodeSyncStatusCubit>()
        ? sl<NodeSyncStatusCubit>()
        : null;
  }

  static int _blocksBehindFromState(NodeSyncStatusState state) {
    final SyncInfo? syncInfo = state.data?.second;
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

  bool _isNodeBehind(BuildContext context) {
    final NodeSyncStatusCubit? syncCubit = _tryReadSyncCubit(context);
    if (syncCubit == null) {
      return false;
    }
    return _blocksBehindFromState(syncCubit.state) > 0;
  }

  bool _hasFusedPlasmaForSend(BuildContext context, String fromAddress) {
    final PlasmaStatsBloc? plasmaBloc =
        _tryReadProvider<PlasmaStatsBloc>(context) ??
        (sl.isRegistered<PlasmaStatsBloc>() ? sl<PlasmaStatsBloc>() : null);
    final List<PlasmaInfoWrapper> entries =
        plasmaBloc?.state.data ?? const <PlasmaInfoWrapper>[];
    for (final PlasmaInfoWrapper entry in entries) {
      if (entry.address == fromAddress) {
        return entry.plasmaInfo.currentPlasma >= minPlasmaAmount.toInt();
      }
    }
    return false;
  }

  AccountBlock? _findRecentDustFrom(BuildContext context, String sender) {
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context) ??
        (sl.isRegistered<LatestTransactionsBloc>()
            ? sl<LatestTransactionsBloc>()
            : null);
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
        return info.confirmationTimestampMs > 0 ? info : block;
      }
    }
    return null;
  }

  LookalikeAddressMatch? _resolveActiveLookalike(
    BuildContext context,
    String recipient, {
    bool listen = false,
  }) {
    final String trimmed = recipient.trim();
    if (trimmed.isEmpty || _dismissedLookalikeAddress == trimmed) {
      return null;
    }
    final AppUiPreferencesNotifier? uiPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context, listen: listen);
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context, listen: listen) ??
        (sl.isRegistered<LatestTransactionsBloc>()
            ? sl<LatestTransactionsBloc>()
            : null);
    final Map<String, String> contacts =
        uiPrefs?.contacts ?? const <String, String>{};
    final Map<String, int> recents =
        uiPrefs?.recipientLastUsedMs ?? const <String, int>{};
    final List<AccountBlock> history =
        txBloc?.state.data ?? const <AccountBlock>[];
    if (!identical(_lookalikeCacheContacts, contacts) ||
        !identical(_lookalikeCacheRecents, recents) ||
        !identical(_lookalikeCacheHistory, history) ||
        _lookalikeCacheLabelsLength != kAddressLabelMap.length) {
      _lookalikeCache.clear();
      _lookalikeCacheContacts = contacts;
      _lookalikeCacheRecents = recents;
      _lookalikeCacheHistory = history;
      _lookalikeCacheLabelsLength = kAddressLabelMap.length;
    } else if (_lookalikeCache.containsKey(trimmed)) {
      return _lookalikeCache[trimmed];
    }

    final LookalikeAddressMatch? match = detectLookalikeAddress(
      candidate: trimmed,
      ownAddresses: kDefaultAddressList,
      contacts: contacts,
      recentRecipients:
          uiPrefs?.recentRecipientAddresses(limit: 50) ?? const <String>[],
      transactionHistory: history,
      addressLabels: kAddressLabelMap,
    );
    if (_lookalikeCache.length >= _kLookalikeCacheMaxEntries &&
        _lookalikeCache.isNotEmpty) {
      _lookalikeCache.remove(_lookalikeCache.keys.first);
    }
    _lookalikeCache[trimmed] = match;
    return match;
  }

  String? _knownLabelFor(AppUiPreferencesNotifier? uiPrefs, String address) {
    final String? contact = uiPrefs?.contactLabelFor(address);
    if (contact != null && contact.isNotEmpty) {
      return contact;
    }
    final String? ownLabel = kAddressLabelMap[address];
    if (ownLabel != null && ownLabel.isNotEmpty) {
      return ownLabel;
    }
    return null;
  }

  Future<void> _pasteRecipient() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String? text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) {
      return;
    }
    setState(() {
      _dismissedLookalikeAddress = null;
      _recipientController.text = text;
    });
  }

  Future<void> _pickContact(BuildContext context) async {
    final String? picked = await showMobileContactsSheet(
      context: context,
      pickerMode: true,
    );
    if (!mounted || picked == null || picked.isEmpty) {
      return;
    }
    setState(() {
      _dismissedLookalikeAddress = null;
      _recipientController.text = picked;
    });
  }

  Future<void> _scanRecipientQr(BuildContext context) async {
    final MobileQrScanResult? result = widget.scanQr != null
        ? await widget.scanQr!(context)
        : await Navigator.of(context).push<MobileQrScanResult>(
            MaterialPageRoute<MobileQrScanResult>(
              builder: (_) => const MobileQrScannerScreen(
                allowedTypes: <MobileQrPayloadType>{
                  MobileQrPayloadType.payment,
                },
              ),
            ),
          );
    if (!context.mounted || result == null) {
      return;
    }
    if (result is MobileQrPayment) {
      final AccountInfo? accountInfo = context
          .read<MultipleBalanceBloc>()
          .state
          .data?[_selectedSender];
      final List<Token> availableTokens = _tokensForAccount(accountInfo);
      final MobileQrTokenResolution resolution = resolveMobileQrToken(
        requestedTokenStandard: result.tokenStandard,
        availableTokens: availableTokens,
        fallbackToken: _selectedToken,
      );
      switch (resolution) {
        case MobileQrTokenMatched(:final Token token):
          setState(() {
            _qrTokenError = null;
            _pendingQrTokenStandard = null;
            _pendingQrAmount = null;
            _dismissedLookalikeAddress = null;
            _recipientController.text = result.address;
            _selectedToken = token;
            if (result.amount != null && result.amount! > BigInt.zero) {
              _amountController.text = result.amount!.addDecimals(
                token.decimals,
              );
            } else {
              _amountController.clear();
            }
          });
        case MobileQrTokenUnknown(:final String tokenStandard):
          final String message = context.l10n.tokenNotAvailableInAccount(
            tokenStandard,
          );
          unawaited(HapticFeedback.heavyImpact());
          setState(() {
            _qrTokenError = message;
            _pendingQrTokenStandard = tokenStandard;
            _pendingQrAmount = result.amount;
            _dismissedLookalikeAddress = null;
            _recipientController.text = result.address;
            _amountController.clear();
          });
          ScaffoldMessenger.maybeOf(
            context,
          )?.showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> _confirmAndSend(
    BuildContext context,
    Token token,
    BigInt availableBalance, {
    required bool selectedTokenAvailable,
    required String? effectiveTokenError,
  }) async {
    if (_sendDialogOpen) {
      return;
    }
    final String recipient = _recipientController.text.trim();
    final String amountText = _amountController.text.trim();
    final String? recipientError = InputValidators.checkAddress(
      recipient,
      l10n: context.l10n,
    );
    final String? amountError = InputValidators.correctValue(
      amountText,
      availableBalance,
      token.decimals,
      BigInt.zero,
      l10n: context.l10n,
    );
    final LookalikeAddressMatch? lookalike = _resolveActiveLookalike(
      context,
      recipient,
    );
    if (!selectedTokenAvailable ||
        recipientError != null ||
        amountError != null ||
        effectiveTokenError != null ||
        lookalike != null) {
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

    final AppUiPreferencesNotifier? uiPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    final String? knownLabel = _knownLabelFor(uiPrefs, recipient);
    final bool hasFusedPlasma = _hasFusedPlasmaForSend(
      context,
      _selectedSender,
    );
    final bool isFirstTimeRecipient =
        knownLabel == null && uiPrefs?.lastUsedTimestampFor(recipient) == null;
    final SyriusThemeTokens tokens = context.syriusTheme;

    setState(() => _sendDialogOpen = true);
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
                key: const Key('dialog_no_button'),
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
                key: const Key('dialog_yes_button'),
                label: context.l10n.send,
                height: 36,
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
                    runSpacing: 2,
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
                        WalletUtils.shortenAddress(recipient),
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
                    ZenonAddressUtils.getLabel(_selectedSender),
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
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.info_outline,
                          size: 14,
                          color: tokens.textMuted,
                        ),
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

    if (!context.mounted || !(confirmed ?? false)) {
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

    final InFlightTxTracker? tracker =
        _tryReadProvider<InFlightTxTracker>(context) ??
        (sl.isRegistered<InFlightTxTracker>() ? sl<InFlightTxTracker>() : null);
    final String? trackerId = tracker?.trackSending(
      fromAddress: _selectedSender,
      label: context.l10n.sendingAmount(amountText, token.symbol),
      amountDisplay: amountText,
      symbol: token.symbol,
      recipientAddress: recipient,
      recipientLabel: knownLabel,
    );
    _activeTrackerId = trackerId;
    _lastSubmittedRecipient = recipient;
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiate(
        fromAddress: _selectedSender,
        toAddress: recipient,
        amount: amountText.extractDecimals(token.decimals),
        token: token,
        inFlightTrackerId: trackerId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final NodeSyncStatusCubit? syncCubit = _tryReadSyncCubit(context);

    return Scaffold(
      backgroundColor: tokens.shellBackground,
      appBar: AppBar(
        backgroundColor: tokens.shellBackground,
        elevation: 0,
        title: Text(
          context.l10n.send,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: SyriusStatusBadge(
                label: widget.network.chainKind.displayName,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: MobileNotificationOverlay(
          child: BlocConsumer<SendTransactionBloc, SendTransactionState>(
            listenWhen:
                (SendTransactionState previous, SendTransactionState current) =>
                    previous.status != current.status,
            listener: (BuildContext context, SendTransactionState state) {
              if (state.status == SendTransactionStatus.success) {
                unawaited(HapticFeedback.mediumImpact());
                final InFlightTxTracker? tracker =
                    _tryReadProvider<InFlightTxTracker>(context) ??
                    (sl.isRegistered<InFlightTxTracker>()
                        ? sl<InFlightTxTracker>()
                        : null);
                if (_activeTrackerId != null && state.data != null) {
                  tracker?.markBroadcast(
                    _activeTrackerId!,
                    hash: state.data!.hash,
                  );
                }
                _activeTrackerId = null;
                final String? lastSubmitted = _lastSubmittedRecipient?.trim();
                final String submittedRecipient =
                    (lastSubmitted != null && lastSubmitted.isNotEmpty)
                    ? lastSubmitted
                    : _recipientController.text.trim();
                _lastSubmittedRecipient = null;
                if (submittedRecipient.isNotEmpty) {
                  final AppUiPreferencesNotifier? uiPrefs =
                      _tryReadProvider<AppUiPreferencesNotifier>(context);
                  unawaited(uiPrefs?.recordRecipientUsed(submittedRecipient));
                }
                if (sl.isRegistered<NotificationsBloc>() &&
                    state.data != null) {
                  unawaited(
                    sl<NotificationsBloc>().addNotification(
                      WalletNotification(
                        title: context.l10n.sent,
                        details: context.l10n.hashValue(
                          state.data!.hash.toString(),
                        ),
                        timestamp: DateTime.now().millisecondsSinceEpoch,
                        type: NotificationType.paymentSent,
                      ),
                    ),
                  );
                }
                _amountController.clear();
                _recipientController.clear();
                _dismissedLookalikeAddress = null;
                final ModalRoute<dynamic>? currentRoute = ModalRoute.of(
                  context,
                );
                if (!_hasPoppedOnSuccess &&
                    currentRoute != null &&
                    currentRoute.isCurrent &&
                    Navigator.of(context).canPop()) {
                  _hasPoppedOnSuccess = true;
                  Navigator.of(context).pop(true);
                }
              } else if (state.status == SendTransactionStatus.failure) {
                final InFlightTxTracker? tracker =
                    _tryReadProvider<InFlightTxTracker>(context) ??
                    (sl.isRegistered<InFlightTxTracker>()
                        ? sl<InFlightTxTracker>()
                        : null);
                if (_activeTrackerId != null) {
                  tracker?.markFailed(_activeTrackerId!, error: state.error);
                }
                _activeTrackerId = null;
                _lastSubmittedRecipient = null;
                if (state.error != null) {
                  unawaited(HapticFeedback.heavyImpact());
                  unawaited(
                    NotificationUtils.sendNotificationError(
                      state.error!,
                      context.l10n.sendTransaction,
                    ),
                  );
                }
              }
            },
            builder: (BuildContext context, SendTransactionState sendState) {
              final bool isSending =
                  sendState.status == SendTransactionStatus.loading;
              return BlocConsumer<MultipleBalanceBloc, MultipleBalanceState>(
                listener:
                    (BuildContext context, MultipleBalanceState balanceState) {
                      if (_pendingQrTokenStandard != null) {
                        setState(() {
                          _resolvePendingQrToken(context, balanceState);
                        });
                      }
                    },
                builder:
                    (BuildContext context, MultipleBalanceState balanceState) {
                      final Map<String, AccountInfo> balances =
                          balanceState.data ?? <String, AccountInfo>{};
                      final List<String> addresses = kDefaultAddressList
                          .whereType<String>()
                          .where((String a) => a.isNotEmpty)
                          .toList(growable: false);
                      if (_selectedSender.isEmpty && addresses.isNotEmpty) {
                        _selectedSender = addresses.first;
                      }
                      final AccountInfo? accountInfo =
                          balances[_selectedSender];
                      final List<Token> availableTokens = _tokensForAccount(
                        accountInfo,
                      );
                      final bool selectedTokenAvailable = availableTokens.any(
                        (Token t) =>
                            t.tokenStandard == _selectedToken.tokenStandard,
                      );
                      final Token selectedToken = selectedTokenAvailable
                          ? availableTokens.firstWhere(
                              (Token t) =>
                                  t.tokenStandard ==
                                  _selectedToken.tokenStandard,
                            )
                          : _selectedToken;
                      final bool awaitingQrToken =
                          _isAwaitingInitialBalanceResolution(balanceState);
                      final String? unavailableSelectedTokenError =
                          !selectedTokenAvailable &&
                              !awaitingQrToken &&
                              accountInfo != null
                          ? context.l10n.tokenNotAvailableInAccount(
                              _selectedToken.tokenStandard.toString(),
                            )
                          : null;
                      final String? effectiveTokenError =
                          _qrTokenError ?? unavailableSelectedTokenError;
                      final BigInt availableBalance = selectedTokenAvailable
                          ? (accountInfo?.getBalance(
                                  selectedToken.tokenStandard,
                                ) ??
                                BigInt.zero)
                          : BigInt.zero;

                      Widget buildForm({required bool isNodeSyncing}) {
                        return SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                          child: SyriusCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (isNodeSyncing) ...<Widget>[
                                  _buildSyncWarningBanner(context, tokens),
                                  const SizedBox(height: 14),
                                ],
                                if (effectiveTokenError != null) ...<Widget>[
                                  _buildQrTokenErrorBanner(
                                    tokens,
                                    effectiveTokenError,
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                _buildSenderSelector(
                                  context,
                                  tokens,
                                  addresses,
                                  balanceState,
                                ),
                                const SizedBox(height: 16),
                                _buildTokenSelector(
                                  context,
                                  tokens,
                                  availableTokens,
                                  selectedToken,
                                  availableBalance,
                                  selectedTokenAvailable:
                                      selectedTokenAvailable,
                                ),
                                const SizedBox(height: 16),
                                ValueListenableBuilder<String>(
                                  valueListenable: _recipientTrimmedNotifier,
                                  builder:
                                      (
                                        BuildContext context,
                                        String trimmedRecipient,
                                        _,
                                      ) {
                                        final String? recipientError =
                                            trimmedRecipient.isNotEmpty
                                            ? InputValidators.checkAddress(
                                                trimmedRecipient,
                                                l10n: context.l10n,
                                              )
                                            : null;
                                        final LookalikeAddressMatch?
                                        activeLookalike = recipientError == null
                                            ? _resolveActiveLookalike(
                                                context,
                                                trimmedRecipient,
                                              )
                                            : null;
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: <Widget>[
                                            _buildRecipientField(
                                              context,
                                              tokens,
                                              recipientError,
                                              hasLookalikeWarning:
                                                  activeLookalike != null,
                                            ),
                                            _buildRecentRecipientChips(
                                              context,
                                              tokens,
                                            ),
                                            if (activeLookalike !=
                                                null) ...<Widget>[
                                              const SizedBox(height: 12),
                                              _buildLookalikeWarning(
                                                context,
                                                tokens,
                                                activeLookalike,
                                                trimmedRecipient,
                                              ),
                                            ],
                                          ],
                                        );
                                      },
                                ),
                                const SizedBox(height: 16),
                                ValueListenableBuilder<String>(
                                  valueListenable: _amountTextNotifier,
                                  builder:
                                      (
                                        BuildContext context,
                                        String amountText,
                                        _,
                                      ) {
                                        final String? amountError =
                                            amountText.isNotEmpty
                                            ? InputValidators.correctValue(
                                                amountText,
                                                availableBalance,
                                                selectedToken.decimals,
                                                BigInt.zero,
                                                l10n: context.l10n,
                                              )
                                            : null;
                                        return _buildAmountField(
                                          context,
                                          tokens,
                                          selectedToken,
                                          availableBalance,
                                          amountText,
                                          amountError,
                                        );
                                      },
                                ),
                                const SizedBox(height: 22),
                                ListenableBuilder(
                                  listenable: Listenable.merge(<Listenable>[
                                    _recipientTrimmedNotifier,
                                    _amountTextNotifier,
                                  ]),
                                  builder: (BuildContext context, _) {
                                    final String trimmedRecipient =
                                        _recipientTrimmedNotifier.value;
                                    final String amountText =
                                        _amountTextNotifier.value;
                                    final String? recipientError =
                                        trimmedRecipient.isNotEmpty
                                        ? InputValidators.checkAddress(
                                            trimmedRecipient,
                                            l10n: context.l10n,
                                          )
                                        : null;
                                    final LookalikeAddressMatch?
                                    activeLookalike = recipientError == null
                                        ? _resolveActiveLookalike(
                                            context,
                                            trimmedRecipient,
                                          )
                                        : null;
                                    final String? amountError =
                                        amountText.isNotEmpty
                                        ? InputValidators.correctValue(
                                            amountText,
                                            availableBalance,
                                            selectedToken.decimals,
                                            BigInt.zero,
                                            l10n: context.l10n,
                                          )
                                        : null;
                                    final bool canSubmit =
                                        !isSending &&
                                        !isNodeSyncing &&
                                        !awaitingQrToken &&
                                        selectedTokenAvailable &&
                                        effectiveTokenError == null &&
                                        activeLookalike == null &&
                                        _selectedSender.isNotEmpty &&
                                        trimmedRecipient.isNotEmpty &&
                                        amountText.isNotEmpty &&
                                        recipientError == null &&
                                        amountError == null;

                                    return SyriusGradientButton(
                                      key: const Key(
                                        'mobile_send_submit_button',
                                      ),
                                      label: context.l10n.send,
                                      icon: Icons.arrow_upward_rounded,
                                      height: 46,
                                      expanded: true,
                                      isLoading: isSending,
                                      onPressed: canSubmit
                                          ? () => unawaited(
                                              _confirmAndSend(
                                                context,
                                                selectedToken,
                                                availableBalance,
                                                selectedTokenAvailable:
                                                    selectedTokenAvailable,
                                                effectiveTokenError:
                                                    effectiveTokenError,
                                              ),
                                            )
                                          : null,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      if (syncCubit == null) {
                        return buildForm(isNodeSyncing: false);
                      }
                      return BlocBuilder<
                        NodeSyncStatusCubit,
                        NodeSyncStatusState
                      >(
                        bloc: syncCubit,
                        builder: (_, NodeSyncStatusState syncState) {
                          return buildForm(
                            isNodeSyncing:
                                _blocksBehindFromState(syncState) > 0,
                          );
                        },
                      );
                    },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSyncWarningBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('mobile_send_syncing_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.warningBorder),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.sync_rounded, size: 17, color: tokens.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.waitingForNode,
              style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQrTokenErrorBanner(SyriusThemeTokens tokens, String message) {
    return Container(
      key: const Key('mobile_send_token_error_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.errorSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.errorBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 18, color: tokens.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: tokens.error),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(
    SyriusThemeTokens tokens, {
    String? hintText,
    String? errorText,
    Widget? suffixIcon,
    bool highlightWarning = false,
  }) {
    final Color enabledBorderColor = highlightWarning
        ? tokens.warning
        : tokens.border;
    final Color focusedBorderColor = highlightWarning
        ? tokens.warning
        : tokens.borderStrong;
    return InputDecoration(
      filled: true,
      fillColor: tokens.surfaceElevated,
      hintText: hintText,
      errorText: errorText,
      errorMaxLines: 2,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: enabledBorderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: focusedBorderColor),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.error),
      ),
    );
  }

  Widget _buildSenderSelector(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<String> addresses,
    MultipleBalanceState balanceState,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(context.l10n.from.toUpperCase(), style: tokens.microLabelStyle()),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          key: ValueKey<String>(_selectedSender),
          initialValue: addresses.contains(_selectedSender)
              ? _selectedSender
              : null,
          isExpanded: true,
          dropdownColor: tokens.surfaceElevated,
          decoration: _fieldDecoration(tokens),
          items: addresses
              .map(
                (String addr) => DropdownMenuItem<String>(
                  value: addr,
                  child: Text(
                    ZenonAddressUtils.getLabel(addr),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: tokens.textPrimary, fontSize: 13.5),
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (String? value) {
            if (value == null) {
              return;
            }
            setState(() {
              _selectedSender = value;
              if (_pendingQrTokenStandard != null) {
                _resolvePendingQrToken(
                  context,
                  balanceState,
                  showSnackBar: false,
                );
              }
            });
          },
        ),
      ],
    );
  }

  Widget _buildTokenSelector(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<Token> availableTokens,
    Token selectedToken,
    BigInt availableBalance, {
    required bool selectedTokenAvailable,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              context.l10n.asset.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${context.l10n.available}: '
                '${availableBalance.addDecimals(selectedToken.decimals)} '
                '${selectedToken.symbol}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<TokenStandard>(
          key: ValueKey<String>(
            '${selectedToken.tokenStandard}_$selectedTokenAvailable',
          ),
          initialValue: selectedTokenAvailable
              ? selectedToken.tokenStandard
              : null,
          hint: !selectedTokenAvailable
              ? Text(
                  '${selectedToken.symbol} (${selectedToken.name})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.error, fontSize: 13.5),
                )
              : null,
          isExpanded: true,
          dropdownColor: tokens.surfaceElevated,
          decoration: _fieldDecoration(tokens),
          items: availableTokens
              .map(
                (Token token) => DropdownMenuItem<TokenStandard>(
                  value: token.tokenStandard,
                  child: Row(
                    children: <Widget>[
                      SyriusTokenAvatar(symbol: token.symbol, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${token.symbol} (${token.name})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (TokenStandard? value) {
            if (value == null) {
              return;
            }
            final Token next = availableTokens.firstWhere(
              (Token t) => t.tokenStandard == value,
              orElse: () => selectedToken,
            );
            setState(() {
              _selectedToken = next;
              _qrTokenError = null;
              _pendingQrTokenStandard = null;
              _pendingQrAmount = null;
            });
          },
        ),
      ],
    );
  }

  Widget _buildRecipientField(
    BuildContext context,
    SyriusThemeTokens tokens,
    String? errorText, {
    required bool hasLookalikeWarning,
  }) {
    final bool hasContactsProvider = _uiPrefsNotifier != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                context.l10n.recipientAddress.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
            ),
            if (hasContactsProvider)
              SyriusGhostButton(
                key: const Key('mobile_send_contacts_button'),
                label: context.l10n.contacts,
                icon: Icons.contacts_outlined,
                fontSize: 11.5,
                onPressed: () => unawaited(_pickContact(context)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('mobile_send_recipient_field'),
          controller: _recipientController,
          style: tokens.monoStyle(color: tokens.textPrimary),
          decoration: _fieldDecoration(
            tokens,
            hintText: context.l10n.enterAddress,
            errorText: errorText,
            highlightWarning: hasLookalikeWarning,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: context.l10n.paste,
                  color: tokens.textSecondary,
                  onPressed: () => unawaited(_pasteRecipient()),
                  icon: const Icon(Icons.content_paste_rounded, size: 19),
                ),
                if (platformCapabilities.supportsCameraQrScanner)
                  IconButton(
                    tooltip: context.l10n.scanQr,
                    color: tokens.znnGreen,
                    onPressed: () => unawaited(_scanRecipientQr(context)),
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecentRecipientChips(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final AppUiPreferencesNotifier? uiPrefs = _uiPrefsNotifier;
    if (uiPrefs == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: uiPrefs,
      builder: (BuildContext context, _) {
        final List<String> recents = uiPrefs.recentRecipientAddresses(limit: 8);
        if (recents.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                context.l10n.recent.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                key: const Key('mobile_send_recent_recipients'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (int i = 0; i < recents.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: 6),
                      SyriusPillButton(
                        key: Key('mobile_send_recent_chip_${recents[i]}'),
                        label:
                            _knownLabelFor(uiPrefs, recents[i]) ??
                            WalletUtils.shortenAddress(recents[i]),
                        compact: true,
                        onPressed: () => setState(() {
                          _dismissedLookalikeAddress = null;
                          _recipientController.text = recents[i];
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLookalikeWarning(
    BuildContext context,
    SyriusThemeTokens tokens,
    LookalikeAddressMatch match,
    String typed,
  ) {
    final AccountBlock? dustBlock = _findRecentDustFrom(context, typed);
    final int dustTsMs = dustBlock?.confirmationTimestampMs ?? 0;
    final String dustWhen = dustTsMs > 0
        ? formatMobileRelativeAge(context, dustTsMs)
        : '';
    final String dustSuffix = dustBlock != null && dustTsMs > 0
        ? ' ${context.l10n.dustTransferArrivedAgo(dustWhen)}'
        : '';

    return Container(
      key: const Key('mobile_send_lookalike_warning'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: tokens.warning,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.looksLikeContactButIsNot(match.label),
                  style: TextStyle(
                    fontSize: 13,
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
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          _buildLookalikeAddressLine(
            tokens,
            label: match.label,
            address: match.address,
            middleColor: tokens.textPrimary,
          ),
          const SizedBox(height: 6),
          _buildLookalikeAddressLine(
            tokens,
            label: context.l10n.typed,
            address: typed,
            middleColor: tokens.warning,
            boldMiddle: true,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              SyriusPillButton(
                key: const Key('mobile_send_use_trusted_address_button'),
                label: context.l10n.useName(match.label),
                compact: true,
                onPressed: () => setState(() {
                  _dismissedLookalikeAddress = null;
                  _recipientController.text = match.address;
                }),
              ),
              SyriusGhostButton(
                key: const Key('mobile_send_dismiss_lookalike_button'),
                label: context.l10n.sendToTypedAddressAnyway,
                onPressed: () => setState(() {
                  _dismissedLookalikeAddress = typed;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLookalikeAddressLine(
    SyriusThemeTokens tokens, {
    required String label,
    required String address,
    required Color middleColor,
    bool boldMiddle = false,
  }) {
    final TextStyle dimStyle = tokens.monoStyle(
      fontSize: 11.5,
      color: tokens.textMuted,
    );
    final TextStyle midStyle = tokens.monoStyle(
      fontSize: 11.5,
      color: middleColor,
      fontWeight: boldMiddle ? FontWeight.w600 : FontWeight.w500,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.textMuted,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText.rich(
          TextSpan(
            children: buildDiffHighlightedAddressSpans(
              address: address,
              dimStyle: dimStyle,
              middleStyle: midStyle,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAmountField(
    BuildContext context,
    SyriusThemeTokens tokens,
    Token selectedToken,
    BigInt availableBalance,
    String amountText,
    String? errorText,
  ) {
    final double? parsedAmount = double.tryParse(amountText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          context.l10n.amount.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('mobile_send_amount_field'),
          controller: _amountController,
          style: tokens.monoStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: FormatUtils.getAmountTextInputFormatters(
            _amountController.text,
          ),
          decoration: _fieldDecoration(
            tokens,
            hintText: context.l10n.inputAmountToSend,
            errorText: errorText,
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: SyriusGhostButton(
                label: context.l10n.max.toUpperCase(),
                color: tokens.znnGreen,
                onPressed: availableBalance > BigInt.zero
                    ? () {
                        _amountController.text = availableBalance.addDecimals(
                          selectedToken.decimals,
                        );
                      }
                    : null,
              ),
            ),
          ),
        ),
        if (_fiatPriceService != null &&
            _uiPrefsNotifier != null &&
            parsedAmount != null &&
            parsedAmount > 0 &&
            errorText == null)
          ListenableBuilder(
            listenable: Listenable.merge(<Listenable>[
              _fiatPriceService!,
              _uiPrefsNotifier!,
            ]),
            builder: (BuildContext context, _) {
              if (!_uiPrefsNotifier!.showFiatValues) {
                return const SizedBox.shrink();
              }
              final double? usd = _fiatPriceService!.usdValueForDecimal(
                tokenStandard: selectedToken.tokenStandard,
                coinAmount: parsedAmount,
              );
              if (usd == null) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  FiatPriceService.formatUsd(usd, approximate: true),
                  key: const Key('mobile_send_fiat_estimate'),
                  style: tokens.monoStyle(
                    fontSize: 12,
                    color: tokens.textMuted,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
