import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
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
  static const int _kLookalikeCacheMaxEntries = 64;

  TransferMode _mode = TransferMode.send;
  ShellNavigationController? _navController;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatService;
  bool _fiatPollingAcquired = false;
  int _lastHandledNonce = -1;
  int _uiPrefsVersion = 0;

  // Lookalike scan cache invalidated by tx list identity/length & prefs version
  final Map<String, LookalikeAddressMatch?> _lookalikeCache =
      <String, LookalikeAddressMatch?>{};
  List<AccountBlock>? _lastLookalikeTxData;
  int _lastLookalikeTxLength = -1;
  int _lastLookalikeUiPrefsVersion = -1;
  int _lastLookalikeOwnCount = -1;
  int _lastLookalikeLabelsCount = -1;

  // Receive AllTokens sorted memoization
  List<Token>? _cachedAllTokensInput;
  int _cachedAllTokensLength = -1;
  List<Token>? _cachedSortedReceiveTokens;

  // Send state
  final TextEditingController _recipientController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final ValueNotifier<bool> _lookalikeDismissedNotifier = ValueNotifier<bool>(
    false,
  );
  String _senderAddress = kSelectedAddress ?? '';
  Token _selectedToken = kZnnCoin;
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
  final _DistinctValueNotifier<BigInt> _receiveAmountRawNotifier =
      _DistinctValueNotifier<BigInt>(BigInt.zero);
  Token _receiveToken = kZnnCoin;

  // Zap state
  final TextEditingController _zapAddressController = TextEditingController();
  final TextEditingController _zapZnnController = TextEditingController(
    text: '1',
  );
  final TextEditingController _zapQsrController = TextEditingController(
    text: '10',
  );
  final TextEditingController _zapMessageController = TextEditingController();
  final ValueNotifier<bool> _zapLookalikeDismissedNotifier =
      ValueNotifier<bool>(false);
  bool _isZapping = false;
  bool _zapDialogOpen = false;
  bool _zapZnnCompleted = false;
  bool _zapQsrCompleted = false;
  String? _zapCompletedSender;
  String? _zapCompletedRecipient;
  String? _zapCompletedMessage;
  bool _zapCandidatesLoaded = false;
  bool _loadingZapCandidates = false;
  List<String> _networkZapCandidates = <String>[];

  @override
  void initState() {
    super.initState();
    _receiveAmountController.addListener(_onReceiveAmountChanged);
  }

  void _onReceiveAmountChanged() {
    _receiveAmountRawNotifier.value = _parseReceiveAmount();
  }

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

  void _onUiPrefsChanged() {
    _uiPrefsVersion += 1;
    _lookalikeCache.clear();
    _syncFiatPolling();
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
      _uiPrefsNotifier?.removeListener(_onUiPrefsChanged);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_onUiPrefsChanged);
      _uiPrefsVersion += 1;
      _lookalikeCache.clear();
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
          _zapLookalikeDismissedNotifier.value = false;
          _clearZapCompletion();
        } else {
          _recipientController.text = req.recipientAddress!;
          _lookalikeDismissedNotifier.value = false;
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
    _uiPrefsNotifier?.removeListener(_onUiPrefsChanged);
    _releaseFiatPolling();
    _navController?.transferRequest.removeListener(_onTransferRequest);
    _receiveAmountController.removeListener(_onReceiveAmountChanged);
    _recipientController.dispose();
    _amountController.dispose();
    _lookalikeDismissedNotifier.dispose();
    _receiveAmountController.dispose();
    _receiveAmountRawNotifier.dispose();
    _zapAddressController.dispose();
    _zapZnnController.dispose();
    _zapQsrController.dispose();
    _zapMessageController.dispose();
    _zapLookalikeDismissedNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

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
                _buildMainCard(context, tokens),
                const SizedBox(height: 12),
                _ToReceiveCard(
                  senderAddress: _senderAddress,
                  showEmptyState: _mode == TransferMode.receive,
                ),
              ],
            ),
          ),
        ),
      ),
    );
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

  int _nodeBlocksBehind(BuildContext context, {bool listen = false}) {
    final NodeSyncStatusCubit? syncCubit = _tryReadSyncCubit(
      context,
      listen: listen,
    );
    if (syncCubit == null) {
      return 0;
    }
    return _blocksBehindFromState(syncCubit.state);
  }

  bool _isNodeBehind(BuildContext context, {bool listen = false}) =>
      _nodeBlocksBehind(context, listen: listen) > 2;

  static bool _accountInfoDiffers(AccountInfo? a, AccountInfo? b) {
    if (identical(a, b)) {
      return false;
    }
    if (a == null || b == null) {
      return true;
    }
    final List<BalanceInfoListItem> listA =
        a.balanceInfoList ?? const <BalanceInfoListItem>[];
    final List<BalanceInfoListItem> listB =
        b.balanceInfoList ?? const <BalanceInfoListItem>[];
    if (listA.length != listB.length) {
      return true;
    }
    for (int i = 0; i < listA.length; i += 1) {
      if (listA[i].balance != listB[i].balance ||
          listA[i].token?.tokenStandard != listB[i].token?.tokenStandard) {
        return true;
      }
    }
    return false;
  }

  Widget _buildMainCard(BuildContext context, SyriusThemeTokens tokens) {
    final List<String> walletAddresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final String effectiveSender = walletAddresses.contains(_senderAddress)
        ? _senderAddress
        : (kSelectedAddress ??
              (walletAddresses.isNotEmpty ? walletAddresses.first : ''));

    return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
      buildWhen: (MultipleBalanceState prev, MultipleBalanceState curr) =>
          _accountInfoDiffers(
            prev.data?[effectiveSender],
            curr.data?[effectiveSender],
          ),
      builder: (BuildContext context, MultipleBalanceState balState) {
        final Map<String, AccountInfo> balances =
            balState.data ?? const <String, AccountInfo>{};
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

        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_mode == TransferMode.send || _mode == TransferMode.zap)
                _NodeBehindBanner(
                  builder: (BuildContext context, int behind) =>
                      _buildBehindBanner(context, tokens, behind),
                ),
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
                    effectiveSender: effectiveSender,
                    accountInfo: accountInfo,
                    availableTokens: availableTokens,
                  ),
                  TransferMode.receive => _buildReceiveBody(
                    context,
                    tokens,
                    effectiveSender: effectiveSender,
                    fallbackTokens: availableTokens,
                  ),
                  TransferMode.zap => _buildZapBody(
                    context,
                    effectiveSender: effectiveSender,
                    accountInfo: accountInfo,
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
  ) {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final String label = currentAddress.isNotEmpty
        ? ZenonAddressUtils.getLabel(currentAddress)
        : context.l10n.addressNumber(1);
    final bool showBalance = _mode == TransferMode.send && info != null;

    Widget buildPill({required bool hideBalances}) {
      final String formattedZnn = hideBalances
          ? '••••'
          : _formatRaw(info?.znn() ?? BigInt.zero, kZnnCoin.decimals);
      final String balSuffix = showBalance ? ' · $formattedZnn ZNN' : '';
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

    if (!showBalance) {
      return buildPill(hideBalances: false);
    }
    return Selector<AppUiPreferencesNotifier, bool>(
      selector: (_, AppUiPreferencesNotifier prefs) => prefs.hideBalances,
      builder: (BuildContext context, bool hideBalances, _) =>
          buildPill(hideBalances: hideBalances),
    );
  }

  Widget _buildSendBody(
    BuildContext context, {
    required String effectiveSender,
    required AccountInfo? accountInfo,
    required List<Token> availableTokens,
  }) {
    return Selector<AppUiPreferencesNotifier, _SendUiPrefsSlice>(
      selector: (_, AppUiPreferencesNotifier prefs) => _SendUiPrefsSlice(
        hideBalances: prefs.hideBalances,
        showFiatValues: prefs.showFiatValues,
        contacts: prefs.contacts,
        recipientLastUsedMs: prefs.recipientLastUsedMs,
      ),
      shouldRebuild: (_SendUiPrefsSlice prev, _SendUiPrefsSlice next) =>
          prev.differsFrom(next),
      builder: (BuildContext context, _SendUiPrefsSlice uiSlice, _) {
        final AppUiPreferencesNotifier uiPrefs = context
            .read<AppUiPreferencesNotifier>();
        return _SendFormView(
          effectiveSender: effectiveSender,
          accountInfo: accountInfo,
          selectedToken: _selectedToken,
          availableTokens: availableTokens,
          recipientController: _recipientController,
          amountController: _amountController,
          lookalikeDismissedNotifier: _lookalikeDismissedNotifier,
          isSending: _isSending,
          sendDialogOpen: _sendDialogOpen,
          hideBalances: uiSlice.hideBalances,
          showFiatValues: uiSlice.showFiatValues,
          recentEntries: _buildRecentRecipients(uiPrefs),
          onTokenSelected: (Token t) => setState(() => _selectedToken = t),
          detectLookalike:
              (BuildContext ctx, String typed, {bool skipValidation = false}) =>
                  _detectLookalikeAddress(
                    ctx,
                    typed,
                    uiPrefs,
                    skipValidationCheck: skipValidation,
                  ),
          buildAddressBookOptions: (String currentRecipient) =>
              _buildAddressBookOptions(
                uiPrefs,
                currentRecipient: currentRecipient,
              ),
          buildLookalikeWarning:
              (
                BuildContext ctx,
                SyriusThemeTokens tokens,
                LookalikeAddressMatch match,
                String typed,
              ) => _buildLookalikeWarning(
                ctx,
                tokens,
                match,
                typed,
                onUseMatch: () {
                  _recipientController.text = match.address;
                  _lookalikeDismissedNotifier.value = false;
                },
                onDismissAnyway: () {
                  _lookalikeDismissedNotifier.value = true;
                },
              ),
          buildTokenSelector: _buildTokenSelector,
          onConfirmAndSend:
              (
                BuildContext ctx, {
                required String fromAddress,
                required String toAddress,
                required String amountText,
                required Token token,
                required String? knownLabel,
              }) => unawaited(
                _confirmAndSend(
                  ctx,
                  uiPrefs: uiPrefs,
                  fromAddress: fromAddress,
                  toAddress: toAddress,
                  amountText: amountText,
                  token: token,
                  knownLabel: knownLabel,
                ),
              ),
        );
      },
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
    LookalikeAddressMatch match,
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
                    () {
                      _recipientController.text = match.address;
                      _lookalikeDismissedNotifier.value = false;
                    },
              ),
              SyriusGhostButton(
                label: context.l10n.sendToTypedAddressAnyway,
                onPressed:
                    onDismissAnyway ??
                    () {
                      _lookalikeDismissedNotifier.value = true;
                    },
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
        children: buildDiffHighlightedAddressSpans(
          address: address,
          dimStyle: dimStyle,
          middleStyle: midStyle,
        ),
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
    required List<Token> fallbackTokens,
  }) {
    final String label = effectiveSender.isNotEmpty
        ? ZenonAddressUtils.getLabel(effectiveSender)
        : context.l10n.addressNumber(1);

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
                fallbackTokens: fallbackTokens,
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
    required List<Token> fallbackTokens,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ListenableBuilder(
          listenable: _receiveAmountRawNotifier,
          builder: (BuildContext context, _) {
            final BigInt reqAmount = _receiveAmountRawNotifier.value;
            final String qrPayload =
                '${_receiveToken.symbol.toLowerCase()}:$effectiveSender'
                '?zts=${_receiveToken.tokenStandard}&amount=$reqAmount';
            return Container(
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
            );
          },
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
                        inputFormatters: const <TextInputFormatter>[
                          _DecimalAmountInputFormatter(),
                        ],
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
                      child: _buildReceiveTokenSelector(
                        context,
                        tokens,
                        fallbackTokens: fallbackTokens,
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

  Widget _buildReceiveTokenSelector(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required List<Token> fallbackTokens,
  }) {
    final AllTokensBloc? allTokensBloc = _tryReadProvider<AllTokensBloc>(
      context,
    );
    if (allTokensBloc == null) {
      return _buildTokenSelector(
        tokens,
        fallbackTokens,
        selected: _receiveToken,
        onSelected: (Token t) => setState(() {
          _receiveToken = t;
          _receiveAmountRawNotifier.setValue(
            _parseReceiveAmount(),
            notify: false,
          );
        }),
      );
    }
    return BlocBuilder<AllTokensBloc, AllTokensState>(
      bloc: allTokensBloc,
      buildWhen: (AllTokensState prev, AllTokensState curr) {
        if (identical(prev, curr)) {
          return false;
        }
        if (prev is AllTokensPopulated && curr is AllTokensPopulated) {
          return !identical(prev.data, curr.data) ||
              prev.data.length != curr.data.length;
        }
        return true;
      },
      builder: (BuildContext context, AllTokensState allTokensState) {
        final List<Token> options =
            allTokensState is AllTokensPopulated &&
                allTokensState.data.isNotEmpty
            ? _memoizeReceiveTokens(allTokensState.data)
            : fallbackTokens;
        return _buildTokenSelector(
          tokens,
          options,
          selected: _receiveToken,
          onSelected: (Token t) => setState(() {
            _receiveToken = t;
            _receiveAmountRawNotifier.setValue(
              _parseReceiveAmount(),
              notify: false,
            );
          }),
        );
      },
    );
  }

  Widget _buildZapBody(
    BuildContext context, {
    required String effectiveSender,
    required AccountInfo? accountInfo,
  }) {
    return Selector<AppUiPreferencesNotifier, _ZapUiPrefsSlice>(
      selector: (_, AppUiPreferencesNotifier prefs) => _ZapUiPrefsSlice(
        hideBalances: prefs.hideBalances,
        showFiatValues: prefs.showFiatValues,
        contacts: prefs.contacts,
      ),
      shouldRebuild: (_ZapUiPrefsSlice prev, _ZapUiPrefsSlice next) =>
          prev.differsFrom(next),
      builder: (BuildContext context, _ZapUiPrefsSlice uiSlice, _) {
        final AppUiPreferencesNotifier uiPrefs = context
            .read<AppUiPreferencesNotifier>();
        return _ZapFormView(
          effectiveSender: effectiveSender,
          accountInfo: accountInfo,
          addressController: _zapAddressController,
          znnController: _zapZnnController,
          qsrController: _zapQsrController,
          messageController: _zapMessageController,
          lookalikeDismissedNotifier: _zapLookalikeDismissedNotifier,
          isZapping: _isZapping,
          zapDialogOpen: _zapDialogOpen,
          isSending: _isSending,
          loadingZapCandidates: _loadingZapCandidates,
          networkZapCandidatesCount: _networkZapCandidates.length,
          hideBalances: uiSlice.hideBalances,
          showFiatValues: uiSlice.showFiatValues,
          isZnnCompletedForDraft: (String sender, String target, String msg) =>
              _zapZnnCompleted &&
              _matchesZapDraft(sender: sender, recipient: target, message: msg),
          isQsrCompletedForDraft: (String sender, String target, String msg) =>
              _zapQsrCompleted &&
              _matchesZapDraft(sender: sender, recipient: target, message: msg),
          onClearZapCompletion: _clearZapCompletion,
          onClearZnnCompletion: () => _zapZnnCompleted = false,
          onClearQsrCompletion: () => _zapQsrCompleted = false,
          onPickRandomAlien: (BuildContext ctx) =>
              unawaited(_pickRandomAlien(ctx)),
          detectLookalike:
              (BuildContext ctx, String typed, {bool skipValidation = false}) =>
                  _detectLookalikeAddress(
                    ctx,
                    typed,
                    uiPrefs,
                    skipValidationCheck: skipValidation,
                  ),
          buildAddressBookOptions: (String currentRecipient) =>
              _buildAddressBookOptions(
                uiPrefs,
                currentRecipient: currentRecipient,
              ),
          buildLookalikeWarning:
              (
                BuildContext ctx,
                SyriusThemeTokens tokens,
                LookalikeAddressMatch match,
                String typed,
              ) => _buildLookalikeWarning(
                ctx,
                tokens,
                match,
                typed,
                onUseMatch: () {
                  _zapAddressController.text = match.address;
                  _zapLookalikeDismissedNotifier.value = false;
                  _clearZapCompletion();
                },
                onDismissAnyway: () {
                  _zapLookalikeDismissedNotifier.value = true;
                },
              ),
          onConfirmAndZap:
              (
                BuildContext ctx, {
                required String fromAddress,
                required String toAddress,
                required BigInt znnAmount,
                required BigInt qsrAmount,
                required List<String> amountParts,
                required String? zapUsdText,
                required String message,
                required String? knownLabel,
              }) => unawaited(
                _confirmAndZap(
                  ctx,
                  uiPrefs: uiPrefs,
                  fromAddress: fromAddress,
                  toAddress: toAddress,
                  znnAmount: znnAmount,
                  qsrAmount: qsrAmount,
                  amountParts: amountParts,
                  zapUsdText: zapUsdText,
                  message: message,
                  knownLabel: knownLabel,
                ),
              ),
        );
      },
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
    // node (lightweight bounded parallel RPC batches).
    bool networkDiscoverySucceeded = false;
    final Zenon? client = zenon;
    if (client != null) {
      try {
        final Momentum frontier = await client.ledger.getFrontierMomentum();
        if (!mounted) {
          return;
        }
        final int height = frontier.height;
        const int sevenDaysMomentums = 7 * 24 * kMomentumsPerHour;
        final int minHeight = max(1, height - sevenDaysMomentums);
        const int batchSize = 20;
        const int sampleBatches = 4;
        final int span = max(1, height - minHeight);

        final List<DetailedMomentumList?> pages =
            await Future.wait<DetailedMomentumList?>(
              List<Future<DetailedMomentumList?>>.generate(sampleBatches, (
                int i,
              ) async {
                final int startHeight = max(
                  1,
                  height - batchSize - ((span * i) ~/ sampleBatches),
                );
                try {
                  return await client.ledger.getDetailedMomentumsByHeight(
                    startHeight,
                    batchSize,
                  );
                } on Object {
                  return null;
                }
              }),
            );
        if (!mounted) {
          return;
        }
        bool anyPageSucceeded = false;
        for (final DetailedMomentumList? page in pages) {
          if (page == null) {
            continue;
          }
          anyPageSucceeded = true;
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
        networkDiscoverySucceeded = anyPageSucceeded;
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
    _zapLookalikeDismissedNotifier.value = false;
    _clearZapCompletion();
    _zapAddressController.text = chosen;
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
          _lookalikeDismissedNotifier.value = false;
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

  LookalikeAddressMatch? _detectLookalikeAddress(
    BuildContext context,
    String typed,
    AppUiPreferencesNotifier uiPrefs, {
    bool skipValidationCheck = false,
  }) {
    final String trimmed = typed.trim();
    if (trimmed.length != Address.addressLength || !trimmed.startsWith('z1')) {
      return null;
    }
    if (!skipValidationCheck && InputValidators.checkAddress(trimmed) != null) {
      return null;
    }
    final LatestTransactionsBloc? txBloc =
        _tryReadProvider<LatestTransactionsBloc>(context);
    final List<AccountBlock> txData =
        txBloc?.state.data ?? const <AccountBlock>[];
    final bool cacheStale =
        !identical(txData, _lastLookalikeTxData) ||
        txData.length != _lastLookalikeTxLength ||
        _uiPrefsVersion != _lastLookalikeUiPrefsVersion ||
        kDefaultAddressList.length != _lastLookalikeOwnCount ||
        kAddressLabelMap.length != _lastLookalikeLabelsCount;
    if (cacheStale) {
      _lookalikeCache.clear();
      _lastLookalikeTxData = txData;
      _lastLookalikeTxLength = txData.length;
      _lastLookalikeUiPrefsVersion = _uiPrefsVersion;
      _lastLookalikeOwnCount = kDefaultAddressList.length;
      _lastLookalikeLabelsCount = kAddressLabelMap.length;
    } else if (_lookalikeCache.containsKey(trimmed)) {
      return _lookalikeCache[trimmed];
    }
    final LookalikeAddressMatch? match = detectLookalikeAddress(
      candidate: trimmed,
      ownAddresses: kDefaultAddressList,
      contacts: uiPrefs.contacts,
      recentRecipients: uiPrefs.recentRecipientAddresses(limit: 50),
      transactionHistory: txData,
      addressLabels: kAddressLabelMap,
    );
    if (_lookalikeCache.length >= _kLookalikeCacheMaxEntries &&
        _lookalikeCache.isNotEmpty) {
      _lookalikeCache.remove(_lookalikeCache.keys.first);
    }
    _lookalikeCache[trimmed] = match;
    return match;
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

  List<Token> _memoizeReceiveTokens(List<Token> allTokens) {
    if (identical(allTokens, _cachedAllTokensInput) &&
        allTokens.length == _cachedAllTokensLength &&
        _cachedSortedReceiveTokens != null) {
      return _cachedSortedReceiveTokens!;
    }
    final Map<String, Token> merged = <String, Token>{
      for (final Token t in kDualCoin) t.tokenStandard.toString(): t,
      for (final Token t in allTokens) t.tokenStandard.toString(): t,
    };
    final List<Token> sorted = sortAssets(merged.values.toList());
    _cachedAllTokensInput = allTokens;
    _cachedAllTokensLength = allTokens.length;
    _cachedSortedReceiveTokens = sorted;
    return sorted;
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

T? _tryReadTransferProvider<T>(BuildContext context) {
  try {
    return Provider.of<T>(context, listen: false);
  } on Object {
    return null;
  }
}

String? _validateAddressFast(BuildContext context, String address) {
  if (address.isEmpty) {
    return null;
  }
  if (address.length != Address.addressLength || !address.startsWith('z1')) {
    return context.l10n.invalidAddress;
  }
  return InputValidators.checkAddress(address, l10n: context.l10n);
}

/// ChangeNotifier holding a value that only notifies listeners when the new
/// value differs (`!=`), and supports silent sync during parent rebuilds.
class _DistinctValueNotifier<T> extends ChangeNotifier {
  _DistinctValueNotifier(this._value);

  T _value;

  T get value => _value;

  set value(T next) {
    if (_value == next) {
      return;
    }
    _value = next;
    notifyListeners();
  }

  void setValue(T next, {required bool notify}) {
    if (_value == next) {
      return;
    }
    _value = next;
    if (notify) {
      notifyListeners();
    }
  }
}

/// Const decimal amount formatter matching
/// [FormatUtils.getAmountTextInputFormatters] without per-keystroke rebuilds.
class _DecimalAmountInputFormatter extends TextInputFormatter {
  const _DecimalAmountInputFormatter();

  static final RegExp _allowedPattern = RegExp(r'^\d*\.?\d*?$');
  static final RegExp _deniedLeadingZeroPattern = RegExp(r'^0\d+');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final String text = newValue.text;
    if (text.isEmpty) {
      return newValue;
    }
    if (!_allowedPattern.hasMatch(text) ||
        _deniedLeadingZeroPattern.hasMatch(text)) {
      return oldValue;
    }
    return newValue;
  }
}

/// Scoped sync warning banner watching [NodeSyncStatusCubit] only when
/// `behind > 2`.
class _NodeBehindBanner extends StatelessWidget {
  const _NodeBehindBanner({required this.builder});

  final Widget Function(BuildContext context, int behind) builder;

  @override
  Widget build(BuildContext context) {
    final NodeSyncStatusCubit? syncCubit =
        _tryReadTransferProvider<NodeSyncStatusCubit>(context);
    if (syncCubit == null) {
      return const SizedBox.shrink();
    }
    return BlocSelector<NodeSyncStatusCubit, NodeSyncStatusState, int>(
      bloc: syncCubit,
      selector: (NodeSyncStatusState state) {
        final int behind = _TransferTabChildState._blocksBehindFromState(state);
        return behind > 2 ? behind : 0;
      },
      builder: (BuildContext context, int behind) {
        if (behind <= 2) {
          return const SizedBox.shrink();
        }
        return builder(context, behind);
      },
    );
  }
}

/// Scoped boolean selector for submit CTAs watching whether the node is > 2
/// momentums behind.
class _NodeBehindSelector extends StatelessWidget {
  const _NodeBehindSelector({required this.builder});

  final Widget Function(BuildContext context, {required bool isNodeBehind})
  builder;

  @override
  Widget build(BuildContext context) {
    final NodeSyncStatusCubit? syncCubit =
        _tryReadTransferProvider<NodeSyncStatusCubit>(context);
    if (syncCubit == null) {
      return builder(context, isNodeBehind: false);
    }
    return BlocSelector<NodeSyncStatusCubit, NodeSyncStatusState, bool>(
      bloc: syncCubit,
      selector: (NodeSyncStatusState state) =>
          _TransferTabChildState._blocksBehindFromState(state) > 2,
      builder: (BuildContext context, bool isBehind) =>
          builder(context, isNodeBehind: isBehind),
    );
  }
}

/// Scoped fiat spot-price selector that rebuilds only when ZNN/QSR prices
/// change.
class _OptionalTransferFiatSelector extends StatelessWidget {
  const _OptionalTransferFiatSelector({required this.builder});

  final Widget Function(BuildContext context, FiatPriceService? fiatService)
  builder;

  @override
  Widget build(BuildContext context) {
    final FiatPriceService? fiat = _tryReadTransferProvider<FiatPriceService>(
      context,
    );
    if (fiat == null) {
      return builder(context, null);
    }
    return Selector<FiatPriceService, (double?, double?)>(
      selector: (_, FiatPriceService service) =>
          (service.znnUsd, service.qsrUsd),
      builder: (BuildContext context, _, _) =>
          builder(context, context.read<FiatPriceService>()),
    );
  }
}

class _SendUiPrefsSlice {
  const _SendUiPrefsSlice({
    required this.hideBalances,
    required this.showFiatValues,
    required this.contacts,
    required this.recipientLastUsedMs,
  });

  final bool hideBalances;
  final bool showFiatValues;
  final Map<String, String> contacts;
  final Map<String, int> recipientLastUsedMs;

  bool differsFrom(_SendUiPrefsSlice other) =>
      hideBalances != other.hideBalances ||
      showFiatValues != other.showFiatValues ||
      !mapEquals(contacts, other.contacts) ||
      !mapEquals(recipientLastUsedMs, other.recipientLastUsedMs);
}

class _ZapUiPrefsSlice {
  const _ZapUiPrefsSlice({
    required this.hideBalances,
    required this.showFiatValues,
    required this.contacts,
  });

  final bool hideBalances;
  final bool showFiatValues;
  final Map<String, String> contacts;

  bool differsFrom(_ZapUiPrefsSlice other) =>
      hideBalances != other.hideBalances ||
      showFiatValues != other.showFiatValues ||
      !mapEquals(contacts, other.contacts);
}

typedef _LookalikeDetector =
    LookalikeAddressMatch? Function(
      BuildContext context,
      String typed, {
      bool skipValidation,
    });

typedef _LookalikeWarningBuilder =
    Widget Function(
      BuildContext context,
      SyriusThemeTokens tokens,
      LookalikeAddressMatch match,
      String typed,
    );

typedef _TokenSelectorBuilder =
    Widget Function(
      SyriusThemeTokens tokens,
      List<Token> options, {
      required Token selected,
      required ValueChanged<Token> onSelected,
    });

/// Keystroke-isolated Send form view using distinct leaf notifiers so typing
/// never rebuilds the surrounding tab, pending receives, or unaffected fields.
class _SendFormView extends StatefulWidget {
  const _SendFormView({
    required this.effectiveSender,
    required this.accountInfo,
    required this.selectedToken,
    required this.availableTokens,
    required this.recipientController,
    required this.amountController,
    required this.lookalikeDismissedNotifier,
    required this.isSending,
    required this.sendDialogOpen,
    required this.hideBalances,
    required this.showFiatValues,
    required this.recentEntries,
    required this.onTokenSelected,
    required this.detectLookalike,
    required this.buildAddressBookOptions,
    required this.buildLookalikeWarning,
    required this.buildTokenSelector,
    required this.onConfirmAndSend,
  });

  final String effectiveSender;
  final AccountInfo? accountInfo;
  final Token selectedToken;
  final List<Token> availableTokens;
  final TextEditingController recipientController;
  final TextEditingController amountController;
  final ValueNotifier<bool> lookalikeDismissedNotifier;
  final bool isSending;
  final bool sendDialogOpen;
  final bool hideBalances;
  final bool showFiatValues;
  final List<MapEntry<String, String>> recentEntries;
  final ValueChanged<Token> onTokenSelected;
  final _LookalikeDetector detectLookalike;
  final List<SyriusPopupMenuOption<String>> Function(String currentRecipient)
  buildAddressBookOptions;
  final _LookalikeWarningBuilder buildLookalikeWarning;
  final _TokenSelectorBuilder buildTokenSelector;
  final void Function(
    BuildContext context, {
    required String fromAddress,
    required String toAddress,
    required String amountText,
    required Token token,
    required String? knownLabel,
  })
  onConfirmAndSend;

  @override
  State<_SendFormView> createState() => _SendFormViewState();
}

class _SendFormViewState extends State<_SendFormView> {
  final _DistinctValueNotifier<(String?, bool, bool, String?)>
  _recipientFieldNotifier =
      _DistinctValueNotifier<(String?, bool, bool, String?)>((
        null,
        false,
        true,
        null,
      ));
  final _DistinctValueNotifier<(LookalikeAddressMatch?, String, String?)>
  _lookalikeOrRecentNotifier =
      _DistinctValueNotifier<(LookalikeAddressMatch?, String, String?)>((
        null,
        '',
        null,
      ));
  final _DistinctValueNotifier<String?> _knownLabelNotifier =
      _DistinctValueNotifier<String?>(null);
  final _DistinctValueNotifier<String?> _amountFieldNotifier =
      _DistinctValueNotifier<String?>(null);
  final _DistinctValueNotifier<double?> _typedAmountNumNotifier =
      _DistinctValueNotifier<double?>(null);
  final _DistinctValueNotifier<(String, bool)> _submitStateNotifier =
      _DistinctValueNotifier<(String, bool)>(('', false));

  String _lastRecipient = '';
  String? _lastRecipientError;
  LookalikeAddressMatch? _lastLookalike;
  String _lastRecipientText = '';
  String _lastAmountText = '';
  String? _lastAmountError;
  bool _updatingLookalikeDismissed = false;

  BigInt get _available =>
      widget.accountInfo?.getBalance(widget.selectedToken.tokenStandard) ??
      BigInt.zero;

  @override
  void initState() {
    super.initState();
    _lastRecipientText = widget.recipientController.text.trim();
    widget.recipientController.addListener(_onRecipientChanged);
    widget.amountController.addListener(_onAmountChanged);
    widget.lookalikeDismissedNotifier.addListener(_onLookalikeDismissedChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _recomputeAll(notify: false);
  }

  @override
  void didUpdateWidget(covariant _SendFormView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.recipientController, widget.recipientController)) {
      oldWidget.recipientController.removeListener(_onRecipientChanged);
      _lastRecipientText = widget.recipientController.text.trim();
      widget.recipientController.addListener(_onRecipientChanged);
    }
    if (!identical(oldWidget.amountController, widget.amountController)) {
      oldWidget.amountController.removeListener(_onAmountChanged);
      widget.amountController.addListener(_onAmountChanged);
    }
    if (!identical(
      oldWidget.lookalikeDismissedNotifier,
      widget.lookalikeDismissedNotifier,
    )) {
      oldWidget.lookalikeDismissedNotifier.removeListener(
        _onLookalikeDismissedChanged,
      );
      widget.lookalikeDismissedNotifier.addListener(
        _onLookalikeDismissedChanged,
      );
    }
    _recomputeAll(notify: false);
  }

  @override
  void dispose() {
    widget.recipientController.removeListener(_onRecipientChanged);
    widget.amountController.removeListener(_onAmountChanged);
    widget.lookalikeDismissedNotifier.removeListener(
      _onLookalikeDismissedChanged,
    );
    _recipientFieldNotifier.dispose();
    _lookalikeOrRecentNotifier.dispose();
    _knownLabelNotifier.dispose();
    _amountFieldNotifier.dispose();
    _typedAmountNumNotifier.dispose();
    _submitStateNotifier.dispose();
    super.dispose();
  }

  void _onRecipientChanged() {
    if (!mounted) {
      return;
    }
    final String trimmed = widget.recipientController.text.trim();
    if (trimmed == _lastRecipientText) {
      return;
    }
    _lastRecipientText = trimmed;
    if (widget.lookalikeDismissedNotifier.value) {
      _updatingLookalikeDismissed = true;
      widget.lookalikeDismissedNotifier.value = false;
      _updatingLookalikeDismissed = false;
    }
    _recomputeRecipient(notify: true);
    _recomputeSubmit(notify: true);
  }

  void _onLookalikeDismissedChanged() {
    if (!mounted || _updatingLookalikeDismissed) {
      return;
    }
    _recomputeRecipient(notify: true);
    _recomputeSubmit(notify: true);
  }

  void _onAmountChanged() {
    if (!mounted) {
      return;
    }
    _recomputeAmount(notify: true);
    _recomputeSubmit(notify: true);
  }

  void _recomputeAll({required bool notify}) {
    _recomputeRecipient(notify: notify);
    _recomputeAmount(notify: notify);
    _recomputeSubmit(notify: notify);
  }

  String? _resolveKnownLabel(AppUiPreferencesNotifier uiPrefs, String addr) {
    if (addr.isEmpty) {
      return null;
    }
    return uiPrefs.contactLabelFor(addr) ??
        (kAddressLabelMap.containsKey(addr) &&
                kDefaultAddressList.contains(addr)
            ? kAddressLabelMap[addr]
            : null);
  }

  void _recomputeRecipient({required bool notify}) {
    final String recipient = widget.recipientController.text.trim();
    final String? recipientError = _validateAddressFast(context, recipient);
    final LookalikeAddressMatch? lookalike =
        widget.lookalikeDismissedNotifier.value ||
            recipient.isEmpty ||
            recipientError != null
        ? null
        : widget.detectLookalike(context, recipient, skipValidation: true);

    _lastRecipient = recipient;
    _lastRecipientError = recipientError;
    _lastLookalike = lookalike;

    final AppUiPreferencesNotifier uiPrefs = context
        .read<AppUiPreferencesNotifier>();
    final String? knownLabel = _resolveKnownLabel(uiPrefs, recipient);
    final String? selectedContactKey = knownLabel != null ? recipient : null;

    String? activeRecentKey;
    if (lookalike == null && recipient.isNotEmpty) {
      for (final MapEntry<String, String> entry in widget.recentEntries) {
        if (entry.key == recipient) {
          activeRecentKey = recipient;
          break;
        }
      }
    }

    String? knownLabelWithRecency;
    if (knownLabel != null && lookalike == null) {
      final int? lastSentMs = uiPrefs.lastUsedTimestampFor(recipient);
      if (lastSentMs != null) {
        final String ago = _TransferTabChildState._formatDurationAgo(
          context,
          lastSentMs,
        );
        knownLabelWithRecency = '$knownLabel. ${context.l10n.lastSentAgo(ago)}';
      } else {
        knownLabelWithRecency = knownLabel;
      }
    }

    final (String?, bool, bool, String?) fieldVal = (
      recipientError,
      lookalike != null,
      recipient.isEmpty,
      selectedContactKey,
    );
    final (LookalikeAddressMatch?, String, String?) bannerVal = (
      lookalike,
      lookalike != null ? recipient : '',
      activeRecentKey,
    );

    _recipientFieldNotifier.setValue(fieldVal, notify: notify);
    _lookalikeOrRecentNotifier.setValue(bannerVal, notify: notify);
    _knownLabelNotifier.setValue(knownLabelWithRecency, notify: notify);
  }

  void _recomputeAmount({required bool notify}) {
    final String amountText = widget.amountController.text.trim();
    final String? amountError = amountText.isNotEmpty
        ? InputValidators.correctValue(
            amountText,
            _available,
            widget.selectedToken.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;
    final double? parsed = amountText.isNotEmpty
        ? double.tryParse(amountText)
        : null;
    final double? positiveNum = parsed != null && parsed > 0 ? parsed : null;

    _lastAmountText = amountText;
    _lastAmountError = amountError;

    _amountFieldNotifier.setValue(amountError, notify: notify);
    _typedAmountNumNotifier.setValue(positiveNum, notify: notify);
  }

  void _recomputeSubmit({required bool notify}) {
    final bool canSubmit =
        widget.accountInfo != null &&
        _lastRecipient.isNotEmpty &&
        _lastAmountText.isNotEmpty &&
        _lastRecipientError == null &&
        _lastAmountError == null &&
        _lastLookalike == null &&
        !widget.isSending &&
        !widget.sendDialogOpen;
    final (String, bool) next = (_lastAmountText, canSubmit);
    _submitStateNotifier.setValue(next, notify: notify);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt available = _available;
    final String formattedAvailable = widget.hideBalances
        ? '••••'
        : _TransferTabChildState._formatRaw(
            available,
            widget.selectedToken.decimals,
          );

    final Widget form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ListenableBuilder(
          listenable: _recipientFieldNotifier,
          builder: (BuildContext context, _) {
            final (
              String? recipientError,
              bool hasLookalike,
              bool isEmpty,
              String? selectedContactKey,
            ) = _recipientFieldNotifier.value;
            final List<SyriusPopupMenuOption<String>> contactOptions = widget
                .buildAddressBookOptions(selectedContactKey ?? '');
            return TextField(
              key: const Key('send_recipient_field'),
              controller: widget.recipientController,
              style: tokens.monoStyle(
                fontSize: 13.5,
                color: tokens.textPrimary,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceSubtle,
                hintText: context.l10n.recipientAddress,
                errorText: recipientError,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: hasLookalike ? tokens.warning : tokens.border,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: hasLookalike ? tokens.warning : tokens.borderStrong,
                  ),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (contactOptions.isNotEmpty)
                      SyriusPopupMenuButton<String>(
                        tooltip: context.l10n.contacts,
                        options: contactOptions,
                        onSelected: (String addr) {
                          widget.lookalikeDismissedNotifier.value = false;
                          widget.recipientController.text = addr;
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.menu_book_outlined,
                            size: 16,
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    if (isEmpty)
                      IconButton(
                        iconSize: 16,
                        tooltip: context.l10n.pasteFromClipboard,
                        color: tokens.textMuted,
                        onPressed: () async {
                          final ClipboardData? clip = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          if (clip?.text != null && mounted) {
                            widget.lookalikeDismissedNotifier.value = false;
                            widget.recipientController.text = clip!.text!
                                .trim();
                          }
                        },
                        icon: const Icon(Icons.content_paste_rounded),
                      )
                    else
                      IconButton(
                        iconSize: 16,
                        tooltip: context.l10n.clear,
                        color: tokens.textMuted,
                        onPressed: () {
                          widget.lookalikeDismissedNotifier.value = false;
                          widget.recipientController.clear();
                        },
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        ListenableBuilder(
          listenable: _lookalikeOrRecentNotifier,
          builder: (BuildContext context, _) {
            final (
              LookalikeAddressMatch? lookalike,
              String matchedTyped,
              String? activeRecentKey,
            ) = _lookalikeOrRecentNotifier.value;
            if (lookalike != null) {
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: widget.buildLookalikeWarning(
                  context,
                  tokens,
                  lookalike,
                  matchedTyped,
                ),
              );
            }
            if (widget.recentEntries.isEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    context.l10n.recent,
                    style: TextStyle(fontSize: 12, color: tokens.textMuted),
                  ),
                  ...widget.recentEntries.map((MapEntry<String, String> entry) {
                    return SyriusPillButton(
                      label: entry.value,
                      compact: true,
                      height: 27,
                      highlighted: entry.key == activeRecentKey,
                      onPressed: () {
                        widget.lookalikeDismissedNotifier.value = false;
                        widget.recipientController.text = entry.key;
                      },
                    );
                  }),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: ListenableBuilder(
                listenable: _amountFieldNotifier,
                builder: (BuildContext context, _) {
                  return TextField(
                    key: const Key('send_amount_field'),
                    controller: widget.amountController,
                    inputFormatters: const <TextInputFormatter>[
                      _DecimalAmountInputFormatter(),
                    ],
                    style: tokens.monoStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: tokens.surfaceSubtle,
                      hintText: '0.0',
                      errorText: _amountFieldNotifier.value,
                      suffixIcon: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            foregroundColor: tokens.znnInk,
                            minimumSize: const Size(40, 32),
                          ),
                          onPressed: available > BigInt.zero
                              ? () {
                                  final int decimals =
                                      widget.selectedToken.decimals;
                                  final String currentText =
                                      widget.amountController.text.trim();
                                  BigInt? currentAmount;
                                  if (currentText.isNotEmpty) {
                                    final List<String> parts =
                                        currentText.split('.');
                                    final bool validFormat =
                                        parts.length <= 2 &&
                                        (parts.length == 1 ||
                                            parts[1].length <= decimals);
                                    if (validFormat) {
                                      try {
                                        currentAmount = currentText
                                            .extractDecimals(decimals);
                                      } on Object {
                                        currentAmount = null;
                                      }
                                    }
                                  }
                                  final String? nextText = resolveMaxAmountText(
                                    maxBalance: available,
                                    decimals: decimals,
                                    currentAmount: currentAmount,
                                  );
                                  if (nextText != null) {
                                    widget.amountController.text = nextText;
                                  }
                                }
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
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 170,
              child: widget.buildTokenSelector(
                tokens,
                widget.availableTokens,
                selected: widget.selectedToken,
                onSelected: widget.onTokenSelected,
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
                      text:
                          '$formattedAvailable ${widget.selectedToken.symbol}',
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.showFiatValues)
              _OptionalTransferFiatSelector(
                builder: (BuildContext context, FiatPriceService? fiatService) {
                  if (fiatService == null) {
                    return const SizedBox.shrink();
                  }
                  return ListenableBuilder(
                    listenable: _typedAmountNumNotifier,
                    builder: (BuildContext context, _) {
                      final double? typedNum = _typedAmountNumNotifier.value;
                      if (typedNum == null) {
                        return const SizedBox.shrink();
                      }
                      final double? typedUsd = fiatService.usdValueForDecimal(
                        tokenStandard: widget.selectedToken.tokenStandard,
                        coinAmount: typedNum,
                      );
                      if (typedUsd == null) {
                        return const SizedBox.shrink();
                      }
                      return Text(
                        FiatPriceService.formatUsd(
                          typedUsd,
                          approximate: true,
                          hidden: widget.hideBalances,
                        ),
                        style: tokens.monoStyle(color: tokens.textMuted),
                      );
                    },
                  );
                },
              ),
          ],
        ),
        ListenableBuilder(
          listenable: _knownLabelNotifier,
          builder: (BuildContext context, _) {
            final String? labelText = _knownLabelNotifier.value;
            if (labelText == null) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: <Widget>[
                  Icon(Icons.info_outline, size: 14, color: tokens.textMuted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      labelText,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        KeyedSubtree(
          key: const Key('send_submit_button'),
          child: _NodeBehindSelector(
            builder: (BuildContext context, {required bool isNodeBehind}) {
              return ListenableBuilder(
                listenable: _submitStateNotifier,
                builder: (BuildContext context, _) {
                  final (String amountText, bool canSubmit) =
                      _submitStateNotifier.value;
                  return SyriusGradientButton(
                    expanded: true,
                    height: 46,
                    fontSize: 16,
                    isLoading: widget.isSending,
                    icon: isNodeBehind ? null : Icons.arrow_upward_rounded,
                    label: isNodeBehind
                        ? context.l10n.waitingForNode
                        : amountText.isNotEmpty
                        ? '${context.l10n.send} $amountText '
                              '${widget.selectedToken.symbol}'
                        : context.l10n.send,
                    onPressed: canSubmit && !isNodeBehind
                        ? () {
                            final String liveRecipient = widget
                                .recipientController
                                .text
                                .trim();
                            final String liveAmount = widget
                                .amountController
                                .text
                                .trim();
                            final AppUiPreferencesNotifier prefs = context
                                .read<AppUiPreferencesNotifier>();
                            widget.onConfirmAndSend(
                              context,
                              fromAddress: widget.effectiveSender,
                              toAddress: liveRecipient,
                              amountText: liveAmount,
                              token: widget.selectedToken,
                              knownLabel: _resolveKnownLabel(
                                prefs,
                                liveRecipient,
                              ),
                            );
                          }
                        : null,
                  );
                },
              );
            },
          ),
        ),
      ],
    );

    final LatestTransactionsBloc? txBloc =
        _tryReadTransferProvider<LatestTransactionsBloc>(context);
    if (txBloc == null) {
      return form;
    }
    return BlocListener<
      LatestTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      bloc: txBloc,
      listenWhen:
          (
            InfiniteListState<AccountBlock> prev,
            InfiniteListState<AccountBlock> curr,
          ) => !identical(prev.data, curr.data),
      listener: (BuildContext context, _) {
        if (_lastRecipient.length == Address.addressLength) {
          _recomputeRecipient(notify: true);
          _recomputeSubmit(notify: true);
        }
      },
      child: form,
    );
  }
}

/// Keystroke-isolated Zap form view using distinct leaf notifiers.
class _ZapFormView extends StatefulWidget {
  const _ZapFormView({
    required this.effectiveSender,
    required this.accountInfo,
    required this.addressController,
    required this.znnController,
    required this.qsrController,
    required this.messageController,
    required this.lookalikeDismissedNotifier,
    required this.isZapping,
    required this.zapDialogOpen,
    required this.isSending,
    required this.loadingZapCandidates,
    required this.networkZapCandidatesCount,
    required this.hideBalances,
    required this.showFiatValues,
    required this.isZnnCompletedForDraft,
    required this.isQsrCompletedForDraft,
    required this.onClearZapCompletion,
    required this.onClearZnnCompletion,
    required this.onClearQsrCompletion,
    required this.onPickRandomAlien,
    required this.detectLookalike,
    required this.buildAddressBookOptions,
    required this.buildLookalikeWarning,
    required this.onConfirmAndZap,
  });

  final String effectiveSender;
  final AccountInfo? accountInfo;
  final TextEditingController addressController;
  final TextEditingController znnController;
  final TextEditingController qsrController;
  final TextEditingController messageController;
  final ValueNotifier<bool> lookalikeDismissedNotifier;
  final bool isZapping;
  final bool zapDialogOpen;
  final bool isSending;
  final bool loadingZapCandidates;
  final int networkZapCandidatesCount;
  final bool hideBalances;
  final bool showFiatValues;
  final bool Function(String sender, String target, String trimmedMsg)
  isZnnCompletedForDraft;
  final bool Function(String sender, String target, String trimmedMsg)
  isQsrCompletedForDraft;
  final VoidCallback onClearZapCompletion;
  final VoidCallback onClearZnnCompletion;
  final VoidCallback onClearQsrCompletion;
  final ValueChanged<BuildContext> onPickRandomAlien;
  final _LookalikeDetector detectLookalike;
  final List<SyriusPopupMenuOption<String>> Function(String currentRecipient)
  buildAddressBookOptions;
  final _LookalikeWarningBuilder buildLookalikeWarning;
  final void Function(
    BuildContext context, {
    required String fromAddress,
    required String toAddress,
    required BigInt znnAmount,
    required BigInt qsrAmount,
    required List<String> amountParts,
    required String? zapUsdText,
    required String message,
    required String? knownLabel,
  })
  onConfirmAndZap;

  @override
  State<_ZapFormView> createState() => _ZapFormViewState();
}

class _ZapFormViewState extends State<_ZapFormView> {
  final _DistinctValueNotifier<(String?, bool, bool, String?)>
  _targetFieldNotifier = _DistinctValueNotifier<(String?, bool, bool, String?)>(
    (null, false, false, null),
  );
  final _DistinctValueNotifier<(LookalikeAddressMatch?, String)>
  _lookalikeNotifier = _DistinctValueNotifier<(LookalikeAddressMatch?, String)>(
    (null, ''),
  );
  final _DistinctValueNotifier<String?> _znnErrorNotifier =
      _DistinctValueNotifier<String?>(null);
  final _DistinctValueNotifier<String?> _qsrErrorNotifier =
      _DistinctValueNotifier<String?>(null);
  final _DistinctValueNotifier<int> _msgBytesNotifier =
      _DistinctValueNotifier<int>(0);
  final _DistinctValueNotifier<(bool, bool, BigInt, BigInt, String, bool)>
  _summaryNotifier =
      _DistinctValueNotifier<(bool, bool, BigInt, BigInt, String, bool)>((
        false,
        false,
        BigInt.zero,
        BigInt.zero,
        '',
        false,
      ));

  String _lastTarget = '';
  String? _lastTargetError;
  LookalikeAddressMatch? _lastLookalike;
  bool _updatingLookalikeDismissed = false;
  bool _truncatingMessage = false;

  BigInt get _availableZnn =>
      widget.accountInfo?.getBalance(kZnnCoin.tokenStandard) ?? BigInt.zero;

  BigInt get _availableQsr =>
      widget.accountInfo?.getBalance(kQsrCoin.tokenStandard) ?? BigInt.zero;

  String _lastZapRecipientText = '';

  @override
  void initState() {
    super.initState();
    _lastZapRecipientText = widget.addressController.text.trim();
    widget.addressController.addListener(_onAddressChanged);
    widget.znnController.addListener(_onZnnChanged);
    widget.qsrController.addListener(_onQsrChanged);
    widget.messageController.addListener(_onMessageChanged);
    widget.lookalikeDismissedNotifier.addListener(_onLookalikeDismissedChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _recomputeAll(notify: false);
  }

  @override
  void didUpdateWidget(covariant _ZapFormView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.addressController, widget.addressController)) {
      oldWidget.addressController.removeListener(_onAddressChanged);
      _lastZapRecipientText = widget.addressController.text.trim();
      widget.addressController.addListener(_onAddressChanged);
    }
    if (!identical(oldWidget.znnController, widget.znnController)) {
      oldWidget.znnController.removeListener(_onZnnChanged);
      widget.znnController.addListener(_onZnnChanged);
    }
    if (!identical(oldWidget.qsrController, widget.qsrController)) {
      oldWidget.qsrController.removeListener(_onQsrChanged);
      widget.qsrController.addListener(_onQsrChanged);
    }
    if (!identical(oldWidget.messageController, widget.messageController)) {
      oldWidget.messageController.removeListener(_onMessageChanged);
      widget.messageController.addListener(_onMessageChanged);
    }
    if (!identical(
      oldWidget.lookalikeDismissedNotifier,
      widget.lookalikeDismissedNotifier,
    )) {
      oldWidget.lookalikeDismissedNotifier.removeListener(
        _onLookalikeDismissedChanged,
      );
      widget.lookalikeDismissedNotifier.addListener(
        _onLookalikeDismissedChanged,
      );
    }
    _recomputeAll(notify: false);
  }

  @override
  void dispose() {
    widget.addressController.removeListener(_onAddressChanged);
    widget.znnController.removeListener(_onZnnChanged);
    widget.qsrController.removeListener(_onQsrChanged);
    widget.messageController.removeListener(_onMessageChanged);
    widget.lookalikeDismissedNotifier.removeListener(
      _onLookalikeDismissedChanged,
    );
    _targetFieldNotifier.dispose();
    _lookalikeNotifier.dispose();
    _znnErrorNotifier.dispose();
    _qsrErrorNotifier.dispose();
    _msgBytesNotifier.dispose();
    _summaryNotifier.dispose();
    super.dispose();
  }

  void _onAddressChanged() {
    if (!mounted) {
      return;
    }
    final String trimmed = widget.addressController.text.trim();
    if (trimmed == _lastZapRecipientText) {
      return;
    }
    _lastZapRecipientText = trimmed;
    if (widget.lookalikeDismissedNotifier.value) {
      _updatingLookalikeDismissed = true;
      widget.lookalikeDismissedNotifier.value = false;
      _updatingLookalikeDismissed = false;
    }
    widget.onClearZapCompletion();
    _recomputeTarget(notify: true);
    _recomputeAmountsAndSummary(notify: true);
  }

  void _onLookalikeDismissedChanged() {
    if (!mounted || _updatingLookalikeDismissed) {
      return;
    }
    _recomputeTarget(notify: true);
    _recomputeAmountsAndSummary(notify: true);
  }

  void _onZnnChanged() {
    if (!mounted) {
      return;
    }
    widget.onClearZnnCompletion();
    _recomputeAmountsAndSummary(notify: true);
  }

  void _onQsrChanged() {
    if (!mounted) {
      return;
    }
    widget.onClearQsrCompletion();
    _recomputeAmountsAndSummary(notify: true);
  }

  void _onMessageChanged() {
    if (!mounted || _truncatingMessage) {
      return;
    }
    final String value = widget.messageController.text;
    final String truncated = ZapMessageCodec.truncateToMaxBytes(value);
    if (truncated != value) {
      _truncatingMessage = true;
      widget.messageController.value = TextEditingValue(
        text: truncated,
        selection: TextSelection.collapsed(offset: truncated.length),
      );
      _truncatingMessage = false;
    }
    widget.onClearZapCompletion();
    _msgBytesNotifier.value = ZapMessageCodec.utf8ByteLength(
      widget.messageController.text,
    );
    _recomputeAmountsAndSummary(notify: true);
  }

  void _recomputeAll({required bool notify}) {
    _recomputeTarget(notify: notify);
    final int byteLen = ZapMessageCodec.utf8ByteLength(
      widget.messageController.text,
    );
    _msgBytesNotifier.setValue(byteLen, notify: notify);
    _recomputeAmountsAndSummary(notify: notify);
  }

  String? _resolveKnownLabel(AppUiPreferencesNotifier uiPrefs, String addr) {
    if (addr.isEmpty) {
      return null;
    }
    return uiPrefs.contactLabelFor(addr) ??
        (kAddressLabelMap.containsKey(addr) &&
                kDefaultAddressList.contains(addr)
            ? kAddressLabelMap[addr]
            : null);
  }

  void _recomputeTarget({required bool notify}) {
    final String target = widget.addressController.text.trim();
    final String? targetError = _validateAddressFast(context, target);
    final LookalikeAddressMatch? lookalike =
        widget.lookalikeDismissedNotifier.value ||
            target.isEmpty ||
            targetError != null
        ? null
        : widget.detectLookalike(context, target, skipValidation: true);

    _lastTarget = target;
    _lastTargetError = targetError;
    _lastLookalike = lookalike;

    final AppUiPreferencesNotifier uiPrefs = context
        .read<AppUiPreferencesNotifier>();
    final String? selectedContactKey =
        _resolveKnownLabel(uiPrefs, target) != null ? target : null;

    final (String?, bool, bool, String?) fieldVal = (
      targetError,
      lookalike != null,
      target.isNotEmpty,
      selectedContactKey,
    );
    final (LookalikeAddressMatch?, String) lookalikeVal = (
      lookalike,
      lookalike != null ? target : '',
    );

    _targetFieldNotifier.setValue(fieldVal, notify: notify);
    _lookalikeNotifier.setValue(lookalikeVal, notify: notify);
  }

  void _recomputeAmountsAndSummary({required bool notify}) {
    final String znnTxt = widget.znnController.text.trim();
    final String qsrTxt = widget.qsrController.text.trim();
    final String trimmedMsg = widget.messageController.text.trim();
    final bool znnCompleted = widget.isZnnCompletedForDraft(
      widget.effectiveSender,
      _lastTarget,
      trimmedMsg,
    );
    final bool qsrCompleted = widget.isQsrCompletedForDraft(
      widget.effectiveSender,
      _lastTarget,
      trimmedMsg,
    );

    final String? znnError = znnTxt.isNotEmpty && !znnCompleted
        ? InputValidators.correctValue(
            znnTxt,
            _availableZnn,
            kZnnCoin.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;
    final String? qsrError = qsrTxt.isNotEmpty && !qsrCompleted
        ? InputValidators.correctValue(
            qsrTxt,
            _availableQsr,
            kQsrCoin.decimals,
            BigInt.zero,
            l10n: context.l10n,
          )
        : null;

    final BigInt znnAmount = znnTxt.isNotEmpty && znnError == null
        ? _TransferTabChildState._tryExtractDecimals(znnTxt, kZnnCoin.decimals)
        : BigInt.zero;
    final BigInt qsrAmount = qsrTxt.isNotEmpty && qsrError == null
        ? _TransferTabChildState._tryExtractDecimals(qsrTxt, kQsrCoin.decimals)
        : BigInt.zero;

    final bool pendingZnn = znnAmount > BigInt.zero && !znnCompleted;
    final bool pendingQsr = qsrAmount > BigInt.zero && !qsrCompleted;
    final bool validTarget = _lastTarget.isNotEmpty && _lastTargetError == null;
    final bool canZapWithoutSync =
        widget.accountInfo != null &&
        validTarget &&
        _lastLookalike == null &&
        znnError == null &&
        qsrError == null &&
        (pendingZnn || pendingQsr) &&
        !widget.isZapping &&
        !widget.zapDialogOpen &&
        !widget.isSending;

    final List<String> parts = <String>[
      if (pendingZnn) '$znnTxt ZNN',
      if (pendingQsr) '$qsrTxt QSR',
    ];
    final String ctaLabelNoSync = parts.isEmpty
        ? context.l10n.zap
        : '${context.l10n.zap} ${parts.join(' + ')}';

    final (bool, bool, BigInt, BigInt, String, bool) summaryVal = (
      pendingZnn,
      pendingQsr,
      pendingZnn ? znnAmount : BigInt.zero,
      pendingQsr ? qsrAmount : BigInt.zero,
      ctaLabelNoSync,
      canZapWithoutSync,
    );

    _znnErrorNotifier.setValue(znnError, notify: notify);
    _qsrErrorNotifier.setValue(qsrError, notify: notify);
    _summaryNotifier.setValue(summaryVal, notify: notify);
  }

  String? _formatZapUsd(
    FiatPriceService? fiatService, {
    required bool pendingZnn,
    required bool pendingQsr,
    required BigInt znnAmount,
    required BigInt qsrAmount,
  }) {
    if (!widget.showFiatValues ||
        fiatService == null ||
        (!pendingZnn && !pendingQsr)) {
      return null;
    }
    final double? zapUsd = fiatService.totalDualCoinUsd(
      znnRaw: pendingZnn ? znnAmount : BigInt.zero,
      qsrRaw: pendingQsr ? qsrAmount : BigInt.zero,
    );
    if (zapUsd == null) {
      return null;
    }
    return FiatPriceService.formatUsd(
      zapUsd,
      approximate: true,
      hidden: widget.hideBalances,
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    final Widget form = Column(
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
                  widget.networkZapCandidatesCount,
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
              child: ListenableBuilder(
                listenable: _targetFieldNotifier,
                builder: (BuildContext context, _) {
                  final (
                    String? targetError,
                    bool hasLookalike,
                    bool hasTarget,
                    String? selectedContactKey,
                  ) = _targetFieldNotifier.value;
                  final List<SyriusPopupMenuOption<String>> contactOptions =
                      widget.buildAddressBookOptions(selectedContactKey ?? '');
                  return TextField(
                    key: const Key('zap_recipient_field'),
                    controller: widget.addressController,
                    enabled: !widget.isZapping,
                    style: tokens.monoStyle(color: tokens.textPrimary),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: tokens.surfaceSubtle,
                      hintText: context.l10n.recipientAddress,
                      errorText: targetError,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: hasLookalike ? tokens.warning : tokens.border,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: hasLookalike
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
                              onSelected: (String addr) {
                                widget.lookalikeDismissedNotifier.value = false;
                                widget.onClearZapCompletion();
                                widget.addressController.text = addr;
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Icon(
                                  Icons.menu_book_outlined,
                                  size: 16,
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          if (hasTarget)
                            IconButton(
                              iconSize: 15,
                              tooltip: context.l10n.copyAddress,
                              color: tokens.textMuted,
                              onPressed: () => unawaited(
                                Clipboard.setData(
                                  ClipboardData(
                                    text: widget.addressController.text.trim(),
                                  ),
                                ),
                              ),
                              icon: const Icon(Icons.copy_rounded),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            SyriusPillButton(
              label: context.l10n.pickAnother,
              icon: Icons.casino_outlined,
              height: 44,
              isLoading: widget.loadingZapCandidates,
              onPressed: widget.isZapping
                  ? null
                  : () => widget.onPickRandomAlien(context),
            ),
          ],
        ),
        ListenableBuilder(
          listenable: _lookalikeNotifier,
          builder: (BuildContext context, _) {
            final (LookalikeAddressMatch? zapLookalike, String matchedTyped) =
                _lookalikeNotifier.value;
            if (zapLookalike == null) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: widget.buildLookalikeWarning(
                context,
                tokens,
                zapLookalike,
                matchedTyped,
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: ListenableBuilder(
                listenable: _znnErrorNotifier,
                builder: (BuildContext context, _) {
                  return TextField(
                    key: const Key('zap_znn_field'),
                    controller: widget.znnController,
                    enabled: !widget.isZapping,
                    inputFormatters: const <TextInputFormatter>[
                      _DecimalAmountInputFormatter(),
                    ],
                    style: tokens.monoStyle(
                      fontSize: 18,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: tokens.surfaceSubtle,
                      errorText: _znnErrorNotifier.value,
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
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ListenableBuilder(
                listenable: _qsrErrorNotifier,
                builder: (BuildContext context, _) {
                  return TextField(
                    key: const Key('zap_qsr_field'),
                    controller: widget.qsrController,
                    enabled: !widget.isZapping,
                    inputFormatters: const <TextInputFormatter>[
                      _DecimalAmountInputFormatter(),
                    ],
                    style: tokens.monoStyle(
                      fontSize: 18,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: tokens.surfaceSubtle,
                      errorText: _qsrErrorNotifier.value,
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
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Stack(
          children: <Widget>[
            TextField(
              controller: widget.messageController,
              enabled: !widget.isZapping,
              maxLines: 3,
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
              child: ListenableBuilder(
                listenable: _msgBytesNotifier,
                builder: (BuildContext context, _) {
                  return Text(
                    '${_msgBytesNotifier.value}/$kZapMaxMessageBytes',
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: _summaryNotifier,
          builder: (BuildContext context, _) {
            final (
              bool pendingZnn,
              bool pendingQsr,
              BigInt znnAmount,
              BigInt qsrAmount,
              _,
              _,
            ) = _summaryNotifier.value;
            return Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    pendingZnn && pendingQsr
                        ? context.l10n.twoBlocksOnePerCoin
                        : context.l10n.oneBlockWithOptionalMessage,
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                  ),
                ),
                if (widget.showFiatValues)
                  _OptionalTransferFiatSelector(
                    builder:
                        (BuildContext context, FiatPriceService? fiatService) {
                          final String? zapUsdText = _formatZapUsd(
                            fiatService,
                            pendingZnn: pendingZnn,
                            pendingQsr: pendingQsr,
                            znnAmount: znnAmount,
                            qsrAmount: qsrAmount,
                          );
                          if (zapUsdText == null) {
                            return const SizedBox.shrink();
                          }
                          return Text(
                            zapUsdText,
                            style: tokens.monoStyle(color: tokens.textMuted),
                          );
                        },
                  ),
              ],
            );
          },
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
        _NodeBehindSelector(
          builder: (BuildContext context, {required bool isNodeBehind}) {
            return ListenableBuilder(
              listenable: _summaryNotifier,
              builder: (BuildContext context, _) {
                final (
                  bool pendingZnn,
                  bool pendingQsr,
                  BigInt znnAmount,
                  BigInt qsrAmount,
                  String ctaLabelNoSync,
                  bool canZapWithoutSync,
                ) = _summaryNotifier.value;
                return SyriusGradientButton(
                  key: const Key('zap_submit_button'),
                  expanded: true,
                  height: 46,
                  fontSize: 16,
                  icon: isNodeBehind ? null : Icons.bolt_rounded,
                  label: isNodeBehind
                      ? context.l10n.waitingForNode
                      : ctaLabelNoSync,
                  isLoading: widget.isZapping,
                  onPressed: canZapWithoutSync && !isNodeBehind
                      ? () {
                          final String liveTarget = widget
                              .addressController
                              .text
                              .trim();
                          final String liveZnnTxt = widget.znnController.text
                              .trim();
                          final String liveQsrTxt = widget.qsrController.text
                              .trim();
                          final String liveMsg = widget.messageController.text
                              .trim();
                          final List<String> parts = <String>[
                            if (pendingZnn) '$liveZnnTxt ZNN',
                            if (pendingQsr) '$liveQsrTxt QSR',
                          ];
                          final FiatPriceService? fiatService =
                              _tryReadTransferProvider<FiatPriceService>(
                                context,
                              );
                          final AppUiPreferencesNotifier prefs = context
                              .read<AppUiPreferencesNotifier>();
                          widget.onConfirmAndZap(
                            context,
                            fromAddress: widget.effectiveSender,
                            toAddress: liveTarget,
                            znnAmount: pendingZnn ? znnAmount : BigInt.zero,
                            qsrAmount: pendingQsr ? qsrAmount : BigInt.zero,
                            amountParts: parts,
                            zapUsdText: _formatZapUsd(
                              fiatService,
                              pendingZnn: pendingZnn,
                              pendingQsr: pendingQsr,
                              znnAmount: znnAmount,
                              qsrAmount: qsrAmount,
                            ),
                            message: liveMsg,
                            knownLabel: _resolveKnownLabel(prefs, liveTarget),
                          );
                        }
                      : null,
                );
              },
            );
          },
        ),
      ],
    );

    final LatestTransactionsBloc? txBloc =
        _tryReadTransferProvider<LatestTransactionsBloc>(context);
    if (txBloc == null) {
      return form;
    }
    return BlocListener<
      LatestTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      bloc: txBloc,
      listenWhen:
          (
            InfiniteListState<AccountBlock> prev,
            InfiniteListState<AccountBlock> curr,
          ) => !identical(prev.data, curr.data),
      listener: (BuildContext context, _) {
        if (_lastTarget.length == Address.addressLength) {
          _recomputeTarget(notify: true);
          _recomputeAmountsAndSummary(notify: true);
        }
      },
      child: form,
    );
  }
}

/// Isolated pending-receives card rendering rows lazily with a bounded
/// [ListView.separated] instead of eagerly building all rows on every form
/// change.
class _ToReceiveCard extends StatefulWidget {
  const _ToReceiveCard({
    required this.senderAddress,
    required this.showEmptyState,
  });

  final String senderAddress;
  final bool showEmptyState;

  @override
  State<_ToReceiveCard> createState() => _ToReceiveCardState();
}

class _ToReceiveCardState extends State<_ToReceiveCard> {
  static const double _kPendingRowHeight = 52;
  static const double _kPendingListMaxHeight = 360;

  final Set<String> _receivingHashes = <String>{};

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
      final String addr = widget.senderAddress.isNotEmpty
          ? widget.senderAddress
          : (kSelectedAddress ?? '');
      if (addr.isNotEmpty) {
        _tryReadTransferProvider<PendingTransactionsBloc>(
          context,
        )?.add(InfiniteListRefreshRequested(address: Address.parse(addr)));
      }
      final List<String> allAddresses = kDefaultAddressList
          .whereType<String>()
          .toList();
      if (allAddresses.isNotEmpty) {
        _tryReadTransferProvider<MultipleBalanceBloc>(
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
    AccountBlock block, {
    required bool hideBalances,
  }) {
    final String symbol = block.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = block.token?.decimals ?? kZnnCoin.decimals;
    final String formatted = _TransferTabChildState._formatRaw(
      block.amount,
      decimals,
    );
    final String amt = hideBalances ? '•••• $symbol' : '$formatted $symbol';
    final String timeAgo = _TransferTabChildState._formatRelativeTime(
      context,
      block.confirmationTimestampMs,
    );
    final bool isReceiving =
        _receivingHashes.isNotEmpty &&
        _receivingHashes.contains(block.hash.toString());

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Text(
              _TransferTabChildState._shorten(block.address.toString()),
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

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool autoReceiveEnabled = _readAutoReceivePref();

    return BlocBuilder<
      PendingTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      buildWhen:
          (
            InfiniteListState<AccountBlock> prev,
            InfiniteListState<AccountBlock> curr,
          ) =>
              !identical(prev.data, curr.data) ||
              prev.status != curr.status ||
              prev.hasReachedMax != curr.hasReachedMax,
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> pending = state.data ?? const <AccountBlock>[];
        if (pending.isEmpty) {
          if (!widget.showEmptyState) {
            return const SizedBox.shrink();
          }
          return SyriusCard(
            child: SyriusInlineEmptyStrip(
              leadingTitle: context.l10n.toReceive,
              message: context.l10n.noneYet,
            ),
          );
        }

        final double listHeight = min(
          _kPendingListMaxHeight,
          pending.length * _kPendingRowHeight,
        );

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
              Selector<AppUiPreferencesNotifier, bool>(
                selector: (_, AppUiPreferencesNotifier prefs) =>
                    prefs.hideBalances,
                builder: (BuildContext context, bool hideBalances, _) {
                  return SizedBox(
                    height: listHeight,
                    child: ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: pending.length,
                      separatorBuilder: (_, _) => const SyriusDivider(),
                      itemBuilder: (BuildContext context, int index) =>
                          _buildPendingReceiveRow(
                            context,
                            tokens,
                            pending[index],
                            hideBalances: hideBalances,
                          ),
                    ),
                  );
                },
              ),
              if (!state.hasReachedMax) ...<Widget>[
                const SyriusDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: SyriusGhostButton(
                      label: context.l10n.seeMore,
                      onPressed: () {
                        final String addr = widget.senderAddress.isNotEmpty
                            ? widget.senderAddress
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
}
