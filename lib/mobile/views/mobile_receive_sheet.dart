import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/wallet_backup.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';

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
/// hairline surface, mono address box, QR code, and Syrius pill actions.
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

  /// Zenon Bech32 address to display and share.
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
  bool _showFirstReceiveTip = false;

  @override
  void initState() {
    super.initState();
    _initFirstReceiveTip();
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

  Future<void> _copyAddress(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: widget.address));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.addressCopied)));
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

  Future<void> _shareAddress(BuildContext buttonContext) async {
    if (widget.onShareText != null) {
      await widget.onShareText!(widget.address);
      return;
    }
    final Rect origin = _resolveSharePositionOrigin(buttonContext);
    await SharePlus.instance.share(
      ShareParams(text: widget.address, sharePositionOrigin: origin),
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
    final QrImage qrImage = QrImage(
      QrCode.fromData(
        data: widget.address,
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
                const SyriusTokenAvatar(symbol: 'ZNN', size: 28),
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
                      if (widget.addressLabel != null &&
                          widget.addressLabel!.isNotEmpty)
                        Text(
                          widget.addressLabel!,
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
            const SizedBox(height: 20),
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
                    key: ValueKey<String>(widget.address),
                    qrImage: qrImage,
                    decoration: const PrettyQrDecoration(
                      shape: PrettyQrSmoothSymbol(roundFactor: 0),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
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
                widget.address,
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: tokens.textPrimary,
                ),
              ),
            ),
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
                    onPressed: () => unawaited(_copyAddress(context)),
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
                        onPressed: () =>
                            unawaited(_shareAddress(buttonContext)),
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
