import 'package:zenon_syrius_wallet_flutter/utils/wallet_connect_uri_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Parsed payload produced by the mobile QR scanner.
sealed class MobileQrScanResult {
  const MobileQrScanResult();
}

/// A WalletConnect v2 pairing URI (`wc:...`).
final class MobileQrWalletConnect extends MobileQrScanResult {
  /// Creates a [MobileQrWalletConnect] result.
  const MobileQrWalletConnect(this.uri);

  /// Normalized WalletConnect pairing URI.
  final String uri;
}

/// A Zenon recipient address or payment request URI (`znn:<addr>?zts=...`).
final class MobileQrPayment extends MobileQrScanResult {
  /// Creates a [MobileQrPayment] result.
  const MobileQrPayment({
    required this.address,
    this.tokenStandard,
    this.amount,
  });

  /// Validated Zenon Bech32 recipient address.
  final String address;

  /// Optional requested token standard (for example ZNN or QSR).
  final String? tokenStandard;

  /// Optional requested atomic amount in smallest units.
  final BigInt? amount;
}

/// Parses a raw QR code payload into a [MobileQrScanResult], or returns `null`
/// if [rawValue] is neither a valid WalletConnect URI nor a Zenon address /
/// payment request.
MobileQrScanResult? parseMobileQrPayload(String? rawValue) {
  if (rawValue == null) {
    return null;
  }
  final String trimmed = rawValue.trim();
  if (trimmed.isEmpty) {
    return null;
  }

  final String? wcUri = extractWalletConnectUri(trimmed);
  if (wcUri != null) {
    return MobileQrWalletConnect(wcUri);
  }

  if (Address.isValid(trimmed)) {
    return MobileQrPayment(address: trimmed);
  }

  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.isEmpty) {
    return null;
  }

  final String candidateAddress = uri.path.isNotEmpty ? uri.path : uri.host;
  if (!Address.isValid(candidateAddress)) {
    return null;
  }

  final String? rawZts = uri.queryParameters['zts'];
  String? validTokenStandard;
  if (rawZts != null && rawZts.isNotEmpty) {
    try {
      TokenStandard.parse(rawZts);
      validTokenStandard = rawZts;
    } on Object {
      validTokenStandard = null;
    }
  }

  final String? rawAmount = uri.queryParameters['amount'];
  final BigInt? parsedAmount = rawAmount != null && rawAmount.isNotEmpty
      ? BigInt.tryParse(rawAmount)
      : null;

  return MobileQrPayment(
    address: candidateAddress,
    tokenStandard: validTokenStandard,
    amount: parsedAmount != null && parsedAmount > BigInt.zero
        ? parsedAmount
        : null,
  );
}
