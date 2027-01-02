import 'package:ai_barcode_scanner/ai_barcode_scanner.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';

/// User-facing messages for [MobileScannerErrorCode].
extension MobileScannerErrorCodeExtension on MobileScannerErrorCode {
  /// Describes why the camera could not be used for scanning.
  String localizedMessage(AppLocalizations l10n) => switch (this) {
    MobileScannerErrorCode.permissionDenied =>
      l10n.cameraAccessOffTurnOnInSettings,
    MobileScannerErrorCode.unsupported => l10n.cameraNotAvailableOnThisDevice,
    _ => l10n.cameraCouldNotBeStarted,
  };
}
