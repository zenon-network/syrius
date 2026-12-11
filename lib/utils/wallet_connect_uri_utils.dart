/// Extracts and validates a WalletConnect v2 URI (`wc:<topic>@2?...`) from
/// direct links, percent-encoded strings, or wrapper deep links such as
/// `syrius://wc?uri=...`.
String? extractWalletConnectUri(String rawLink, {bool isWindows = false}) {
  String normalized = rawLink.trim();

  if (normalized.isEmpty) {
    return null;
  }

  if (isWindows) {
    normalized = normalized.replaceAll('/?', '?');
  }

  final String lower = normalized.toLowerCase();

  if (lower.startsWith('wc:') && _isValidWalletConnectUri(normalized)) {
    return normalized;
  }

  if (lower.startsWith('wc%3a')) {
    final String? decoded = _decodeUriValue(normalized);
    if (decoded != null && _isValidWalletConnectUri(decoded)) {
      return decoded;
    }
  }

  final Uri? parsed = Uri.tryParse(normalized);
  final String? uriParam = _extractQueryUriParam(parsed);
  if (uriParam != null && uriParam.isNotEmpty) {
    final String? decoded = _decodeUriValue(uriParam);
    if (decoded != null && _isValidWalletConnectUri(decoded)) {
      return decoded;
    }
  }

  final RegExp regex = RegExp('uri=([^&]+)', caseSensitive: false);
  final RegExpMatch? match = regex.firstMatch(normalized);
  if (match != null) {
    final String? encoded = match.group(1);
    if (encoded != null && encoded.isNotEmpty) {
      final String? decoded = _decodeUriValue(encoded);
      if (decoded != null && _isValidWalletConnectUri(decoded)) {
        return decoded;
      }
    }
  }

  return null;
}

/// Returns whether [rawLink] contains a valid WalletConnect v2 URI.
bool isWalletConnectUri(String rawLink, {bool isWindows = false}) {
  return extractWalletConnectUri(rawLink, isWindows: isWindows) != null;
}

/// Returns the first valid WalletConnect v2 URI found in [barcodeValues], or
/// `null` if none of the scanned payloads contain a valid URI.
String? extractWalletConnectUriFromBarcodes(
  Iterable<String?> barcodeValues, {
  bool isWindows = false,
}) {
  for (final String? rawValue in barcodeValues) {
    if (rawValue == null) {
      continue;
    }
    final String? extracted = extractWalletConnectUri(
      rawValue,
      isWindows: isWindows,
    );
    if (extracted != null) {
      return extracted;
    }
  }
  return null;
}

bool _isValidWalletConnectUri(String value) {
  final String normalized = value.trim();
  final RegExpMatch? match = RegExp(
    r'^wc:([^@?\s]+)@(\d+)\?(.+)$',
    caseSensitive: false,
  ).firstMatch(normalized);

  if (match == null) {
    return false;
  }

  if (match.group(2) != '2') {
    return false;
  }

  final String? query = match.group(3);
  if (query == null || query.isEmpty) {
    return false;
  }

  try {
    final Map<String, String> queryParameters = Uri.splitQueryString(query);
    return (queryParameters['relay-protocol']?.isNotEmpty ?? false) &&
        (queryParameters['symKey']?.isNotEmpty ?? false);
  } on Object {
    return false;
  }
}

String? _extractQueryUriParam(Uri? parsed) {
  if (parsed == null) {
    return null;
  }
  try {
    return parsed.queryParameters['uri'];
  } on Object {
    return null;
  }
}

String? _decodeUriValue(String value) {
  try {
    String decoded = value;
    for (int i = 0; i < 2; i++) {
      final String next = Uri.decodeComponent(decoded);
      if (next == decoded) {
        break;
      }
      decoded = next;
    }
    return decoded;
  } on Object {
    return null;
  }
}
