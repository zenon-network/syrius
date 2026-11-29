import 'dart:async';

import 'package:ai_barcode_scanner/ai_barcode_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Full-screen camera QR scanner recognizing both Zenon payment addresses and
/// WalletConnect v2 pairing URIs.
class MobileQrScannerScreen extends StatefulWidget {
  /// Creates a [MobileQrScannerScreen].
  const MobileQrScannerScreen({super.key});

  @override
  State<MobileQrScannerScreen> createState() => _MobileQrScannerScreenState();
}

class _MobileQrScannerScreenState extends State<MobileQrScannerScreen> {
  final Logger _logger = Logger('MobileQrScannerScreen');
  final AiBarcodeScannerController _controller = AiBarcodeScannerController(
    facing: platformCapabilities.isMobile
        ? CameraFacing.back
        : CameraFacing.front,
  );
  Timer? _errorPopTimer;
  bool _hasDetected = false;
  bool _hasTriggeredErrorHaptic = false;

  @override
  void dispose() {
    _errorPopTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  MobileQrScanResult? _extractResult(BarcodeCapture capture) {
    for (final Barcode barcode in capture.barcodes) {
      final MobileQrScanResult? result = parseMobileQrPayload(
        barcode.rawValue ?? barcode.displayValue,
      );
      if (result != null) {
        return result;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.scanQr)),
      body: SafeArea(
        child: AiBarcodeScanner(
          controller: _controller,
          validator: (BarcodeCapture capture) =>
              _extractResult(capture) != null,
          onDetect: (BarcodeCapture capture) {
            if (_hasDetected) {
              return;
            }
            final MobileQrScanResult? result = _extractResult(capture);
            if (result == null) {
              return;
            }
            _hasDetected = true;
            unawaited(HapticFeedback.selectionClick());
            _logger.info('Detected valid QR code in mobile scanner');
            if (mounted && Navigator.of(context).canPop()) {
              Navigator.of(context).pop(result);
            }
          },
          errorBuilder:
              (BuildContext errorContext, MobileScannerException error) {
                if (!_hasTriggeredErrorHaptic) {
                  _hasTriggeredErrorHaptic = true;
                  unawaited(HapticFeedback.heavyImpact());
                }
                _errorPopTimer ??= Timer(const Duration(seconds: 10), () {
                  if (mounted && Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                });
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.videocam_off_outlined,
                          size: 40,
                          color: tokens.error,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          context.l10n.qrCodeScanFailed,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${error.errorCode}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
        ),
      ),
    );
  }
}
