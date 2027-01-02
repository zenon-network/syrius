import 'dart:async';

import 'package:ai_barcode_scanner/ai_barcode_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Categories of QR code payloads supported by [MobileQrScannerScreen].
enum MobileQrPayloadType {
  /// A Zenon Bech32 recipient address or `znn:` payment request URI.
  payment,

  /// A WalletConnect v2 pairing URI (`wc:...`).
  walletConnect,
}

/// Full-screen camera QR scanner recognizing Zenon payment addresses and
/// WalletConnect v2 pairing URIs, optionally restricted to [allowedTypes].
class MobileQrScannerScreen extends StatefulWidget {
  /// Creates a [MobileQrScannerScreen].
  ///
  /// When [allowedTypes] is non-null and non-empty, only matching QR payloads
  /// dismiss the scanner; any other scanned QR displays an inline hint instead
  /// of popping with an unexpected payload.
  const MobileQrScannerScreen({
    this.allowedTypes,
    this.errorPopTimeout = const Duration(seconds: 10),
    @visibleForTesting this.scannerBuilder,
    super.key,
  });

  /// Optional caller-allowed QR payload types.
  ///
  /// When `null` or empty, all supported [MobileQrPayloadType] values are
  /// accepted.
  final Set<MobileQrPayloadType>? allowedTypes;

  /// Timeout after a camera initialization failure before automatically
  /// closing this scanner route (only when this route is still current).
  final Duration errorPopTimeout;

  /// Optional test seam replacing [AiBarcodeScanner] without touching native
  /// camera platform channels.
  @visibleForTesting
  final Widget Function(
    BuildContext context, {
    required bool Function(BarcodeCapture capture) validator,
    required void Function(BarcodeCapture capture) onDetect,
    required Widget Function(BuildContext, MobileScannerException) errorBuilder,
    required ScannerLabels labels,
  })?
  scannerBuilder;

  @override
  State<MobileQrScannerScreen> createState() => _MobileQrScannerScreenState();
}

class _MobileQrScannerScreenState extends State<MobileQrScannerScreen> {
  static const Duration _hintDisplayDuration = Duration(seconds: 3);

  final Logger _logger = Logger('MobileQrScannerScreen');
  AiBarcodeScannerController? _controller;
  Timer? _errorPopTimer;
  Timer? _hintClearTimer;
  String? _unsupportedHint;
  bool _hasDetected = false;
  bool _hasTriggeredErrorHaptic = false;

  @override
  void initState() {
    super.initState();
    if (widget.scannerBuilder == null) {
      _controller = AiBarcodeScannerController(
        facing: platformCapabilities.isMobile
            ? CameraFacing.back
            : CameraFacing.front,
      );
    }
  }

  @override
  void dispose() {
    _errorPopTimer?.cancel();
    _hintClearTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Set<MobileQrPayloadType> get _effectiveAllowedTypes {
    final Set<MobileQrPayloadType>? configured = widget.allowedTypes;
    if (configured == null || configured.isEmpty) {
      return const <MobileQrPayloadType>{
        MobileQrPayloadType.payment,
        MobileQrPayloadType.walletConnect,
      };
    }
    return configured;
  }

  MobileQrPayloadType _payloadTypeFor(MobileQrScanResult result) {
    return switch (result) {
      MobileQrPayment() => MobileQrPayloadType.payment,
      MobileQrWalletConnect() => MobileQrPayloadType.walletConnect,
    };
  }

  bool _isAllowed(MobileQrScanResult result) {
    return _effectiveAllowedTypes.contains(_payloadTypeFor(result));
  }

  bool _hasNonEmptyBarcode(BarcodeCapture capture) {
    for (final Barcode barcode in capture.barcodes) {
      final String? raw = barcode.rawValue ?? barcode.displayValue;
      if (raw != null && raw.trim().isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  MobileQrScanResult? _extractAllowedResult(BarcodeCapture capture) {
    for (final Barcode barcode in capture.barcodes) {
      final MobileQrScanResult? result = parseMobileQrPayload(
        barcode.rawValue ?? barcode.displayValue,
      );
      if (result != null && _isAllowed(result)) {
        return result;
      }
    }
    return null;
  }

  String _scanHintText(BuildContext context) {
    final Set<MobileQrPayloadType> allowed = _effectiveAllowedTypes;
    if (allowed.length == 1) {
      if (allowed.contains(MobileQrPayloadType.walletConnect)) {
        return context.l10n.scanWalletConnectQrFromDapp;
      }
      if (allowed.contains(MobileQrPayloadType.payment)) {
        return context.l10n.recipientAddress;
      }
    }
    return context.l10n.scanAddressOrWalletConnectQr;
  }

  String _unsupportedHintText(BuildContext context) {
    final Set<MobileQrPayloadType> allowed = _effectiveAllowedTypes;
    if (allowed.length == 1) {
      if (allowed.contains(MobileQrPayloadType.walletConnect)) {
        return context.l10n.pleaseScanValidWalletConnectQr;
      }
      if (allowed.contains(MobileQrPayloadType.payment)) {
        return context.l10n.invalidAddress;
      }
    }
    return context.l10n.invalidQrCode;
  }

  void _showUnsupportedHint(BuildContext context) {
    if (!mounted) {
      return;
    }
    final String message = _unsupportedHintText(context);
    _hintClearTimer?.cancel();
    _hintClearTimer = Timer(_hintDisplayDuration, () {
      if (mounted && _unsupportedHint != null) {
        setState(() => _unsupportedHint = null);
      }
    });
    if (_unsupportedHint != message) {
      setState(() => _unsupportedHint = message);
    }
  }

  bool _validateCapture(BuildContext context, BarcodeCapture capture) {
    if (!_hasNonEmptyBarcode(capture)) {
      return false;
    }
    final MobileQrScanResult? result = _extractAllowedResult(capture);
    if (result != null) {
      return true;
    }
    _showUnsupportedHint(context);
    return false;
  }

  void _handleDetect(BuildContext context, BarcodeCapture capture) {
    if (_hasDetected) {
      return;
    }
    final MobileQrScanResult? result = _extractAllowedResult(capture);
    if (result == null) {
      if (_hasNonEmptyBarcode(capture)) {
        _showUnsupportedHint(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) {
      return;
    }
    if (!Navigator.of(context).canPop()) {
      return;
    }
    _hasDetected = true;
    _hintClearTimer?.cancel();
    unawaited(HapticFeedback.selectionClick());
    _logger.info('Detected valid QR code in mobile scanner');
    Navigator.of(context).pop(result);
  }

  Widget _buildErrorView(
    BuildContext errorContext,
    MobileScannerException error,
    SyriusThemeTokens tokens,
  ) {
    if (!_hasTriggeredErrorHaptic) {
      _hasTriggeredErrorHaptic = true;
      unawaited(HapticFeedback.heavyImpact());
    }
    _errorPopTimer ??= Timer(widget.errorPopTimeout, () {
      if (!mounted) {
        return;
      }
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      if (route == null || !route.isCurrent) {
        return;
      }
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    });
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.videocam_off_outlined, size: 40, color: tokens.error),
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
              error.errorCode.localizedMessage(context.l10n),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnsupportedHintBanner(SyriusThemeTokens tokens, String message) {
    return Positioned(
      left: 16,
      right: 16,
      bottom: 20,
      child: IgnorePointer(
        child: Container(
          key: const Key('mobile_qr_unsupported_hint'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.errorSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tokens.errorBorder),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.info_outline_rounded, size: 18, color: tokens.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.error,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final ScannerLabels labels = ScannerLabels(
      scanHint: _scanHintText(context),
      invalidBarcode: _unsupportedHintText(context),
    );

    bool validator(BarcodeCapture capture) =>
        _validateCapture(context, capture);
    void onDetect(BarcodeCapture capture) => _handleDetect(context, capture);
    Widget errorBuilder(
      BuildContext errorContext,
      MobileScannerException error,
    ) => _buildErrorView(errorContext, error, tokens);

    final Widget scanner =
        widget.scannerBuilder?.call(
          context,
          validator: validator,
          onDetect: onDetect,
          errorBuilder: errorBuilder,
          labels: labels,
        ) ??
        AiBarcodeScanner(
          controller: _controller,
          labels: labels,
          validator: validator,
          onDetect: onDetect,
          errorBuilder: errorBuilder,
        );

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.scanQr)),
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            Positioned.fill(child: scanner),
            if (_unsupportedHint != null)
              _buildUnsupportedHintBanner(tokens, _unsupportedHint!),
          ],
        ),
      ),
    );
  }
}
