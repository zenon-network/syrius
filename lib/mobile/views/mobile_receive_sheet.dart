import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Opens the Syrius-styled mobile receive modal bottom sheet for [address].
Future<void> showMobileReceiveSheet({
  required BuildContext context,
  required String address,
  String? addressLabel,
  Future<void> Function(String text)? onShareText,
  WalletBackupStatusCubit? backupStatusCubit,
  WalletBackupStore? backupStore,
  VoidCallback? onBackUpPressed,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.syriusTheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: context.syriusTheme.border),
    ),
    builder: (BuildContext sheetContext) {
      return MobileReceiveSheet(
        address: address,
        addressLabel: addressLabel,
        onShareText: onShareText,
        backupStatusCubit: backupStatusCubit,
        backupStore: backupStore,
        onBackUpPressed: onBackUpPressed,
      );
    },
  );
}

/// Touch-first receive view matching the Syrius redesign aesthetic: crisp
/// hairline surface, mono address box, QR code, optional payment-request QR
/// (`?zts=...&amount=...`), in-sheet address switcher, and Syrius pill actions.
class MobileReceiveSheet extends StatefulWidget {
  /// Creates a [MobileReceiveSheet].
  const MobileReceiveSheet({
    required this.address,
    this.addressLabel,
    this.onShareText,
    this.backupStatusCubit,
    this.backupStore,
    this.onBackUpPressed,
    super.key,
  });

  /// Zenon Bech32 address to display and share initially.
  final String address;

  /// Optional user-assigned label for [address].
  final String? addressLabel;

  /// Optional override for sharing text (used in widget tests).
  final Future<void> Function(String text)? onShareText;

  /// Optional backup status cubit used to check and record the non-blocking
  /// first-receive backup tip.
  final WalletBackupStatusCubit? backupStatusCubit;

  /// Optional backup store override when [backupStatusCubit] is not provided.
  final WalletBackupStore? backupStore;

  /// Optional callback invoked when the user taps "Back Up Now" from the
  /// first-receive tip banner.
  final VoidCallback? onBackUpPressed;

  @override
  State<MobileReceiveSheet> createState() => _MobileReceiveSheetState();
}

class _MobileReceiveSheetState extends State<MobileReceiveSheet> {
  late String _selectedAddress = widget.address;
  bool _showFirstReceiveTip = false;
  bool _showPaymentRequest = false;
  Token _requestToken = kZnnCoin;
  final TextEditingController _amountController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initFirstReceiveTip();
  }

  @override
  void didUpdateWidget(covariant MobileReceiveSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) {
      _selectedAddress = widget.address;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  void _initFirstReceiveTip() {
    final WalletBackupStatusCubit? cubit = widget.backupStatusCubit;
    if (cubit != null) {
      if (cubit.state.shouldShowFirstReceiveTip) {
        _showFirstReceiveTip = true;
        unawaited(cubit.markFirstReceivePromptShown());
      }
      return;
    }

    final WalletBackupStore store = widget.backupStore ?? WalletBackupStore();
    final WalletBackupRecord? record = store.read();
    final bool isHardwareWallet = kWalletFile?.isHardwareWallet ?? false;
    if (record != null &&
        !record.isBackedUp &&
        !record.firstReceivePromptShown &&
        !isHardwareWallet) {
      _showFirstReceiveTip = true;
      unawaited(store.markFirstReceivePromptShown());
    }
  }

  List<String> _availableAddresses() {
    final List<String> list = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList();
    if (_selectedAddress.isNotEmpty && !list.contains(_selectedAddress)) {
      list.insert(0, _selectedAddress);
    }
    return list;
  }

  List<Token> _availableRequestTokens(BuildContext context) {
    final Map<String, Token> tokens = <String, Token>{
      kZnnCoin.tokenStandard.toString(): kZnnCoin,
      kQsrCoin.tokenStandard.toString(): kQsrCoin,
    };
    try {
      final MultipleBalanceState balState = context
          .read<MultipleBalanceBloc>()
          .state;
      final AccountInfo? info = balState.data?[_selectedAddress];
      for (final BalanceInfoListItem item
          in info?.balanceInfoList ?? const <BalanceInfoListItem>[]) {
        final Token? token = item.token;
        if (token != null) {
          tokens[token.tokenStandard.toString()] = token;
        }
      }
    } on Object {
      // Optional in standalone widget tests.
    }
    return tokens.values.toList(growable: false);
  }

  String? _validateRequestAmount(BuildContext context, Token token) {
    if (!_showPaymentRequest) {
      return null;
    }
    final String raw = _amountController.text.trim();
    if (raw.isEmpty) {
      return null;
    }
    final List<String> parts = raw.split('.');
    if (parts.length > 2) {
      return context.l10n.enterValidAmount;
    }
    final String frac = parts.length == 2 ? parts[1] : '';
    if (frac.isNotEmpty) {
      if (token.decimals == 0) {
        return context.l10n.enterWholeNumberAmount;
      }
      if (frac.length > token.decimals) {
        return context.l10n.inputtedNumberHasTooManyDecimals;
      }
    }
    try {
      final BigInt parsed = raw.extractDecimals(token.decimals);
      return parsed > BigInt.zero ? null : context.l10n.enterValidAmount;
    } on Object {
      return context.l10n.enterValidAmount;
    }
  }

  BigInt _parsedRequestAmount(Token token) {
    if (!_showPaymentRequest) {
      return BigInt.zero;
    }
    final String raw = _amountController.text.trim();
    if (raw.isEmpty) {
      return BigInt.zero;
    }
    final List<String> parts = raw.split('.');
    if (parts.length > 2) {
      return BigInt.zero;
    }
    if (parts.length == 2 && parts[1].length > token.decimals) {
      return BigInt.zero;
    }
    try {
      final BigInt parsed = raw.extractDecimals(token.decimals);
      return parsed > BigInt.zero ? parsed : BigInt.zero;
    } on Object {
      return BigInt.zero;
    }
  }

  String _activeQrPayload(Token token) {
    final BigInt amount = _parsedRequestAmount(token);
    if (!_showPaymentRequest || amount <= BigInt.zero) {
      return _selectedAddress;
    }
    return '${token.symbol.toLowerCase()}:$_selectedAddress'
        '?zts=${token.tokenStandard}&amount=$amount';
  }

  String? _resolvedAddressLabel() {
    if (_selectedAddress == widget.address &&
        widget.addressLabel != null &&
        widget.addressLabel!.isNotEmpty) {
      return widget.addressLabel;
    }
    final String? mapped = kAddressLabelMap[_selectedAddress];
    if (mapped != null && mapped.isNotEmpty) {
      return mapped;
    }
    return null;
  }

  Future<void> _copyText(
    BuildContext context,
    String text, {
    required String feedbackMessage,
  }) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(feedbackMessage)));
  }

  Rect _resolveSharePositionOrigin(BuildContext buttonContext) {
    final RenderObject? buttonRender = buttonContext.findRenderObject();
    if (buttonRender is RenderBox &&
        buttonRender.hasSize &&
        !buttonRender.size.isEmpty) {
      return buttonRender.localToGlobal(Offset.zero) & buttonRender.size;
    }
    final RenderObject? sheetRender = context.findRenderObject();
    if (sheetRender is RenderBox &&
        sheetRender.hasSize &&
        !sheetRender.size.isEmpty) {
      return sheetRender.localToGlobal(Offset.zero) & sheetRender.size;
    }
    final Size screenSize = MediaQuery.sizeOf(context);
    if (!screenSize.isEmpty) {
      return Rect.fromCenter(
        center: Offset(screenSize.width / 2, screenSize.height / 2),
        width: 1,
        height: 1,
      );
    }
    return const Rect.fromLTWH(0, 0, 1, 1);
  }

  Future<void> _sharePayload(BuildContext buttonContext, String payload) async {
    if (widget.onShareText != null) {
      await widget.onShareText!(payload);
      return;
    }
    final Rect origin = _resolveSharePositionOrigin(buttonContext);
    await SharePlus.instance.share(
      ShareParams(text: payload, sharePositionOrigin: origin),
    );
  }

  WalletBackupStatusCubit? _resolveBackupCubit(BuildContext context) {
    if (widget.backupStatusCubit != null) {
      return widget.backupStatusCubit;
    }
    try {
      return context.read<WalletBackupStatusCubit>();
    } on Object {
      return null;
    }
  }

  void _handleBackUpNow(BuildContext context) {
    final VoidCallback? callback = widget.onBackUpPressed;
    final NavigatorState navigator = Navigator.of(context);
    if (callback != null) {
      if (navigator.canPop()) {
        navigator.pop();
      }
      callback();
      return;
    }
    final WalletBackupStatusCubit? resolvedCubit = _resolveBackupCubit(context);
    final MaterialPageRoute<bool> route = MaterialPageRoute<bool>(
      builder: (_) => GuidedWalletBackupScreen(
        backupStatusCubit: resolvedCubit,
        backupStore: widget.backupStore,
      ),
    );
    if (navigator.canPop()) {
      navigator.pushReplacement<bool, void>(route);
    } else {
      navigator.push<bool>(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final List<String> addresses = _availableAddresses();
    final List<Token> requestTokens = _availableRequestTokens(context);
    final Token selectedRequestToken = requestTokens.any(
      (Token t) => t.tokenStandard == _requestToken.tokenStandard,
    )
        ? requestTokens.firstWhere(
            (Token t) => t.tokenStandard == _requestToken.tokenStandard,
          )
        : kZnnCoin;
    final String? requestAmountError = _validateRequestAmount(
      context,
      selectedRequestToken,
    );
    final String qrPayload = _activeQrPayload(selectedRequestToken);
    final bool hasPaymentRequestPayload = qrPayload != _selectedAddress;
    final String? displayLabel = _resolvedAddressLabel();
    final QrImage qrImage = QrImage(
      QrCode.fromData(
        data: qrPayload,
        errorCorrectLevel: QrErrorCorrectLevel.H,
      ),
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: tokens.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                SyriusTokenAvatar(
                  symbol: _showPaymentRequest
                      ? selectedRequestToken.symbol
                      : kZnnCoin.symbol,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        context.l10n.receive,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (displayLabel != null && displayLabel.isNotEmpty)
                        Text(
                          displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                SyriusGhostButton(
                  label: context.l10n.close,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const SyriusDivider(),
            if (_showFirstReceiveTip) ...<Widget>[
              const SizedBox(height: 14),
              _buildFirstReceiveTipBanner(context, tokens),
            ],
            if (addresses.length > 1) ...<Widget>[
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                key: const Key('mobile_receive_address_dropdown'),
                initialValue: addresses.contains(_selectedAddress)
                    ? _selectedAddress
                    : addresses.first,
                isExpanded: true,
                dropdownColor: tokens.surfaceElevated,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceElevated,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: tokens.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: tokens.borderStrong),
                  ),
                ),
                items: addresses
                    .map(
                      (String addr) => DropdownMenuItem<String>(
                        value: addr,
                        child: Text(
                          '${ZenonAddressUtils.getLabel(addr)} '
                          '(${WalletUtils.shortenAddress(addr)})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (String? value) {
                  if (value != null && value != _selectedAddress) {
                    setState(() {
                      _selectedAddress = value;
                      final List<Token> nextTokens = _availableRequestTokens(
                        context,
                      );
                      final bool stillAvailable = nextTokens.any(
                        (Token t) =>
                            t.tokenStandard == _requestToken.tokenStandard,
                      );
                      if (!stillAvailable) {
                        _requestToken = kZnnCoin;
                      }
                    });
                  }
                },
              ),
            ],
            const SizedBox(height: 18),
            Center(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.border),
                ),
                child: SizedBox.square(
                  dimension: 196,
                  child: PrettyQrView(
                    key: ValueKey<String>(qrPayload),
                    qrImage: qrImage,
                    decoration: const PrettyQrDecoration(
                      shape: PrettyQrSmoothSymbol(roundFactor: 0),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.receiveAddress.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            SyriusCard(
              backgroundColor: tokens.surfaceSubtle,
              borderRadius: 10,
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                _selectedAddress,
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              key: const Key('mobile_receive_request_toggle'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() {
                _showPaymentRequest = !_showPaymentRequest;
                if (!_showPaymentRequest) {
                  _amountController.clear();
                }
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.requestSpecificAmount,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    Icon(
                      _showPaymentRequest
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            if (_showPaymentRequest) ...<Widget>[
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 112,
                    child: DropdownButtonFormField<TokenStandard>(
                      key: const Key('mobile_receive_request_token_dropdown'),
                      initialValue: selectedRequestToken.tokenStandard,
                      isExpanded: true,
                      dropdownColor: tokens.surfaceElevated,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: tokens.surfaceElevated,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      items: requestTokens
                          .map(
                            (Token token) => DropdownMenuItem<TokenStandard>(
                              value: token.tokenStandard,
                              child: Text(
                                token.symbol,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (TokenStandard? value) {
                        if (value == null) {
                          return;
                        }
                        final Token next = requestTokens.firstWhere(
                          (Token t) => t.tokenStandard == value,
                          orElse: () => selectedRequestToken,
                        );
                        setState(() => _requestToken = next);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('mobile_receive_request_amount_field'),
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: FormatUtils.getAmountTextInputFormatters(
                        _amountController.text,
                      ),
                      onChanged: (_) => setState(() {}),
                      style: tokens.monoStyle(
                        fontSize: 14,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: tokens.surfaceElevated,
                        hintText: context.l10n.amount,
                        errorText: requestAmountError,
                        errorMaxLines: 2,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (hasPaymentRequestPayload) ...<Widget>[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: SyriusGhostButton(
                    key: const Key('mobile_receive_copy_link_button'),
                    label: context.l10n.copyPaymentLink,
                    icon: Icons.link_rounded,
                    color: tokens.znnGreen,
                    onPressed: () => unawaited(
                      _copyText(
                        context,
                        qrPayload,
                        feedbackMessage: context.l10n.copiedToClipboard,
                      ),
                    ),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  child: SyriusPillButton(
                    key: const Key('mobile_receive_copy_button'),
                    label: context.l10n.copyAddress,
                    icon: Icons.copy_rounded,
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () => unawaited(
                      _copyText(
                        context,
                        _selectedAddress,
                        feedbackMessage: context.l10n.addressCopied,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Builder(
                    builder: (BuildContext buttonContext) {
                      return SyriusGradientButton(
                        key: const Key('mobile_receive_share_button'),
                        label: context.l10n.share,
                        icon: Icons.share_rounded,
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        expanded: true,
                        onPressed: () => unawaited(
                          _sharePayload(buttonContext, qrPayload),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFirstReceiveTipBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('mobile_receive_backup_tip_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.infoSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.shield_outlined, size: 18, color: tokens.infoForeground),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.aboutToReceiveFundsBackUp,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 4),
                SyriusGhostButton(
                  key: const Key('mobile_receive_backup_now_button'),
                  label: context.l10n.backUpNow,
                  color: tokens.infoForeground,
                  onPressed: () => _handleBackUpNow(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
