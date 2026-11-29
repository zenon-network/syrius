import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Opens the Syrius-styled mobile receive modal bottom sheet for [address].
Future<void> showMobileReceiveSheet({
  required BuildContext context,
  required String address,
  String? addressLabel,
  Future<void> Function(String text)? onShareText,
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
      );
    },
  );
}

/// Touch-first receive view matching the Syrius redesign aesthetic: crisp
/// hairline surface, mono address box, QR code, and Syrius pill actions.
class MobileReceiveSheet extends StatelessWidget {
  /// Creates a [MobileReceiveSheet].
  const MobileReceiveSheet({
    required this.address,
    this.addressLabel,
    this.onShareText,
    super.key,
  });

  /// Zenon Bech32 address to display and share.
  final String address;

  /// Optional user-assigned label for [address].
  final String? addressLabel;

  /// Optional override for sharing text (used in widget tests).
  final Future<void> Function(String text)? onShareText;

  Future<void> _copyAddress(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.addressCopied)));
  }

  Future<void> _shareAddress() async {
    if (onShareText != null) {
      await onShareText!(address);
      return;
    }
    await SharePlus.instance.share(ShareParams(text: address));
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final QrImage qrImage = QrImage(
      QrCode.fromData(data: address, errorCorrectLevel: QrErrorCorrectLevel.H),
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
                      if (addressLabel != null && addressLabel!.isNotEmpty)
                        Text(
                          addressLabel!,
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
                    key: ValueKey<String>(address),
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
                address,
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
                  child: SyriusGradientButton(
                    key: const Key('mobile_receive_share_button'),
                    label: context.l10n.share,
                    icon: Icons.share_rounded,
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    expanded: true,
                    onPressed: () => unawaited(_shareAddress()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
