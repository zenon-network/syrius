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

  /// Optional requested token standard (for example ZNN, QSR, or custom ZTS).
  final String? tokenStandard;

  /// Optional requested atomic amount in smallest units.
  final BigInt? amount;
}

/// Result of resolving a QR payment's requested token standard against the
/// tokens available in the active account.
sealed class MobileQrTokenResolution {
  const MobileQrTokenResolution();
}

/// The requested token standard matched a held/known [token], or no token
/// standard was requested and the caller's fallback token was preserved.
final class MobileQrTokenMatched extends MobileQrTokenResolution {
  /// Creates a [MobileQrTokenMatched] result.
  const MobileQrTokenMatched(this.token);

  /// Resolved token matching the QR payment request.
  final Token token;
}

/// The QR payment specified a [tokenStandard] that is unknown or not held by
/// the active account.
final class MobileQrTokenUnknown extends MobileQrTokenResolution {
  /// Creates a [MobileQrTokenUnknown] result.
  const MobileQrTokenUnknown(this.tokenStandard);

  /// Unrecognized or unheld token standard string from the QR URI.
  final String tokenStandard;
}

/// Resolves [requestedTokenStandard] against [availableTokens].
///
/// Only falls back to [fallbackToken] when [requestedTokenStandard] is null or
/// empty. Any non-empty [requestedTokenStandard] that is not present in
/// [availableTokens] returns [MobileQrTokenUnknown] instead of silently falling
/// back to ZNN.
MobileQrTokenResolution resolveMobileQrToken({
  required String? requestedTokenStandard,
  required Iterable<Token> availableTokens,
  required Token fallbackToken,
}) {
  final String? trimmed = requestedTokenStandard?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return MobileQrTokenMatched(fallbackToken);
  }

  final String normalized;
  try {
    normalized = TokenStandard.parse(trimmed).toString();
  } on Object {
    return MobileQrTokenUnknown(trimmed);
  }

  for (final Token token in availableTokens) {
    if (token.tokenStandard.toString() == normalized) {
      return MobileQrTokenMatched(token);
    }
  }
  return MobileQrTokenUnknown(normalized);
}

/// Parses a raw QR code payload into a [MobileQrScanResult], or returns `null`
/// if [rawValue] is neither a valid WalletConnect URI nor a Zenon address /
/// payment request.
///
/// If a `zts` query parameter is present but is not a syntactically valid
/// Zenon token standard, returns `null` rather than silently dropping the token
/// standard and defaulting to ZNN.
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

  final String? rawZts = uri.queryParameters['zts']?.trim();
  String? validTokenStandard;
  if (rawZts != null && rawZts.isNotEmpty) {
    try {
      validTokenStandard = TokenStandard.parse(rawZts).toString();
    } on Object {
      return null;
    }
  }

  final String? rawAmount = uri.queryParameters['amount']?.trim();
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
