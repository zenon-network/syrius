import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as path;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Displays a token-branded QR code with optional actions to share or save as
/// PNG.
class ReceiveQrImage extends StatelessWidget {
  /// Creates a [ReceiveQrImage].
  const ReceiveQrImage({
    required this._data,
    required this._tokenStandard,
    this._size = 200,
    this._foregroundColor,
    this._showLegacyActions = true,
    super.key,
  });

  /// Default dark ink color used when rendering QR modules on a white quiet
  /// zone so codes remain scannable in both dark and light themes.
  static const Color defaultLightSurfaceInk = Color(0xFF0F1110);

  final String _data;
  final double _size;
  final TokenStandard _tokenStandard;
  final Color? _foregroundColor;
  final bool _showLegacyActions;

  /// Renders [data] as a high-contrast PNG byte buffer suitable for saving or
  /// sharing.
  static Future<Uint8List?> renderPngBytes({
    required String data,
    required TokenStandard tokenStandard,
    int size = 512,
    Color foregroundColor = defaultLightSurfaceInk,
    Color backgroundColor = Colors.white,
  }) async {
    try {
      final QrImage qrImage = QrImage(
        QrCode.fromData(
          data: data,
          errorCorrectLevel: QrErrorCorrectLevel.H,
        ),
      );
      final PrettyQrDecoration decoration = PrettyQrDecoration(
        background: backgroundColor,
        shape: PrettyQrSmoothSymbol(
          color: foregroundColor,
          roundFactor: 0,
        ),
        image: _buildDecorationImage(tokenStandard),
      );
      final ByteData? bytes = await qrImage.toImageAsBytes(
        size: size,
        decoration: decoration,
      );
      return bytes?.buffer.asUint8List();
    } on Object {
      return null;
    }
  }

  static PrettyQrDecorationImage _buildDecorationImage(
    TokenStandard tokenStandard,
  ) => PrettyQrDecorationImage(
    colorFilter: ColorFilter.mode(
      ColorUtils.getTokenColor(tokenStandard),
      BlendMode.srcIn,
    ),
    image: const AssetImage(
      'assets/images/qr_code_child_image_znn_cut.png',
    ),
    fit: BoxFit.contain,
  );

  @override
  Widget build(BuildContext context) {
    late Widget qrWidget;
    PrettyQrDecoration? qrDecoration;
    QrImage? qrImage;

    final Color qrCodeColor =
        _foregroundColor ??
        (_showLegacyActions
            ? Theme.of(context).colorScheme.onSurface
            : defaultLightSurfaceInk);

    try {
      qrImage = QrImage(
        QrCode.fromData(
          data: _data,
          errorCorrectLevel: QrErrorCorrectLevel.H,
        ),
      );

      qrDecoration = PrettyQrDecoration(
        shape: PrettyQrSmoothSymbol(
          color: qrCodeColor,
          roundFactor: 0,
        ),
        image: _buildDecorationImage(_tokenStandard),
      );

      qrWidget = PrettyQrView(
        key: ValueKey<String>(_data),
        qrImage: qrImage,
        decoration: qrDecoration,
      );
    } on Exception catch (e) {
      qrWidget = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Lottie.asset(
            'assets/lottie/ic_anim_no_data.json',
            width: 32,
            height: 32,
          ),
          Tooltip(
            message: e.toString(),
            child: Text(
              'Failed to create QR code',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      );
    }

    final Widget qrBox = Tooltip(
      message: _data,
      child: SizedBox.square(
        dimension: _size,
        child: qrWidget,
      ),
    );

    if (!_showLegacyActions) {
      return qrBox;
    }

    return Column(
      children: <Widget>[
        qrBox,
        kVerticalGap16,
        if (qrDecoration != null && qrImage != null)
          Row(
            children: <Widget>[
              IconButton(
                tooltip: context.l10n.shareQr,
                onPressed: () => _shareQR(
                  qrDecoration: qrDecoration!,
                  qrImage: qrImage!,
                ),
                icon: const Icon(
                  Icons.share_rounded,
                  color: AppColors.znnColor,
                ),
              ),
              kHorizontalGap16,
              IconButton(
                tooltip: context.l10n.saveQr,
                onPressed: () => _saveQR(
                  qrDecoration: qrDecoration!,
                  qrImage: qrImage!,
                ),
                icon: const Icon(
                  Icons.save_alt_rounded,
                  color: AppColors.znnColor,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Future<Uint8List?> _getQRImageData({
    required PrettyQrDecoration qrDecoration,
    required QrImage qrImage,
  }) async {
    final ByteData? b = await qrImage.toImageAsBytes(
      size: _size.toInt(),
      decoration: qrDecoration,
    );

    if (b != null) return b.buffer.asUint8List();
    return null;
  }

  Future<void> _saveQR({
    required PrettyQrDecoration qrDecoration,
    required QrImage qrImage,
  }) async {
    final Uint8List? imageData = await _getQRImageData(
      qrDecoration: qrDecoration,
      qrImage: qrImage,
    );
    if (imageData != null) {
      final String fileName = DateTime.now().millisecondsSinceEpoch.toString();
      final File imagePath = await File(
        '${znnDefaultPaths.cache.path}${path.separator}$fileName.png',
      ).create();
      await imagePath.writeAsBytes(imageData);
      await OpenFilex.open(imagePath.path);
    }
  }

  Future<void> _shareQR({
    required PrettyQrDecoration qrDecoration,
    required QrImage qrImage,
  }) async {
    final Uint8List? imageData = await _getQRImageData(
      qrDecoration: qrDecoration,
      qrImage: qrImage,
    );
    if (imageData != null) {
      final String fileName = DateTime.now().millisecondsSinceEpoch.toString();
      final File imagePath = await File(
        '${znnDefaultPaths.cache.path}${path.separator}$fileName.png',
      ).create();
      await imagePath.writeAsBytes(imageData);
      await SharePlus.instance.share(
        ShareParams(files: <XFile>[XFile(imagePath.path)]),
      );
    }
  }
}
