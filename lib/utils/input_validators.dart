import 'package:hex/hex.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/l10n/app_localizations_resolver.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Form field validators returning localized error messages or `null` when
/// valid.
class InputValidators {
  /// Regular expression matching a `0x`-prefixed 40-character hexadecimal EVM
  /// address.
  static String kEVMAddressRegex = r'^(0x)([a-fA-F0-9]){40}$';

  /// Validates that [address] is a well-formed EVM address.
  static String? evmAddress(String? address, {AppLocalizations? l10n}) {
    if (address != null && RegExp(kEVMAddressRegex).hasMatch(address)) {
      return null;
    }
    return (l10n ?? resolveAppLocalizations()).invalidAddress;
  }

  static final RegExp _hostnamePattern = RegExp(
    r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$',
  );

  static final RegExp _unsafeDisplayChars = RegExp(r'[\x00-\x1F\x7F\s]');

  static final RegExp _safeFallbackScheme = RegExp(r'^[a-z][a-z0-9+.-]*$');

  static final RegExp _safeFallbackHostPort = RegExp(
    r'^(?:\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)(?::\d+)?$',
  );

  /// Returns a log- and UI-safe representation of a node URL [rawUrl] keeping
  /// only scheme, host, and optional port.
  ///
  /// Strips any embedded userinfo (`user:token@`), path, query, and fragment
  /// so credentials from legacy saved entries are never written to logs or
  /// notification history. Returns `'[invalid node URL]'` when [rawUrl] cannot
  /// be safely reduced to a credential-free scheme/host/port.
  static String redactNodeUrlForDisplay(String rawUrl) {
    final String trimmed = rawUrl.trim();
    if (trimmed.isEmpty || _unsafeDisplayChars.hasMatch(trimmed)) {
      return '[invalid node URL]';
    }
    final Uri? parsed = Uri.tryParse(trimmed);
    if (parsed != null) {
      final bool hasPostAuthorityAt =
          parsed.path.contains('@') ||
          parsed.query.contains('@') ||
          parsed.fragment.contains('@');
      // Fail closed when `@` appears outside parsed userinfo (e.g. an unescaped
      // `/`, `?`, or `#` inside a password truncated the authority early).
      if (hasPostAuthorityAt ||
          (parsed.userInfo.isEmpty && trimmed.contains('@'))) {
        return '[invalid node URL]';
      }
      if (parsed.scheme.isNotEmpty &&
          parsed.hasAuthority &&
          parsed.host.isNotEmpty &&
          !_unsafeDisplayChars.hasMatch(parsed.scheme) &&
          !_unsafeDisplayChars.hasMatch(parsed.host)) {
        final String host = parsed.host.contains(':')
            ? '[${parsed.host}]'
            : parsed.host;
        final String portSuffix = parsed.hasPort ? ':${parsed.port}' : '';
        return '${parsed.scheme}://$host$portSuffix';
      }
    }
    // Fallback for malformed URLs that still contain `scheme://user:pass@host`
    // (for example, an unescaped `@` in credentials or an out-of-range port).
    final int schemeEnd = trimmed.indexOf('://');
    if (schemeEnd > 0) {
      final String scheme = trimmed.substring(0, schemeEnd).toLowerCase();
      if (_safeFallbackScheme.hasMatch(scheme)) {
        final String rest = trimmed.substring(schemeEnd + 3);
        final int authorityEnd = rest.indexOf(RegExp('[/?#]'));
        final String rawAuthority = authorityEnd == -1
            ? rest
            : rest.substring(0, authorityEnd);
        final String afterAuthority = authorityEnd == -1
            ? ''
            : rest.substring(authorityEnd);
        final int atIndex = rawAuthority.lastIndexOf('@');
        if (!afterAuthority.contains('@') &&
            (atIndex != -1 || !trimmed.contains('@'))) {
          final String hostPort = atIndex == -1
              ? rawAuthority
              : rawAuthority.substring(atIndex + 1);
          if (hostPort.isNotEmpty && _safeFallbackHostPort.hasMatch(hostPort)) {
            return '$scheme://$hostPort';
          }
        }
      }
    }
    return '[invalid node URL]';
  }

  static bool _isValidIpv4(String host) {
    final List<String> parts = host.split('.');
    if (parts.length != 4) {
      return false;
    }
    for (final String part in parts) {
      if (part.isEmpty || part.length > 3) {
        return false;
      }
      final int? octet = int.tryParse(part);
      if (octet == null || octet < 0 || octet > 255) {
        return false;
      }
    }
    return true;
  }

  static bool _isValidIpv6(String host) {
    if (!host.contains(':')) {
      return false;
    }
    try {
      Uri.parseIPv6Address(host);
      return true;
    } on FormatException {
      return false;
    }
  }

  static bool _isLoopbackHost(String host) {
    final String lower = host.toLowerCase();
    return lower == 'localhost' || lower == '127.0.0.1' || lower == '::1';
  }

  /// Returns `true` when [node] is a well-formed WebSocket node URL with an
  /// explicit port in `1..65535`.
  ///
  /// Encrypted `wss://` is required for all remote hosts; plaintext `ws://` is
  /// permitted only for loopback hosts (`127.0.0.1`, `localhost`, `[::1]`) when
  /// [allowLoopbackWs] is `true`.
  static bool isValidNodeUrl(String? node, {bool allowLoopbackWs = true}) {
    if (node == null || node.isEmpty || node != node.trim()) {
      return false;
    }
    try {
      final Uri? uri = Uri.tryParse(node);
      if (uri == null || !uri.hasAuthority || !uri.hasPort) {
        return false;
      }
      if (uri.userInfo.isNotEmpty ||
          uri.path.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        return false;
      }
      final String scheme = uri.scheme.toLowerCase();
      if (scheme != 'wss' && scheme != 'ws') {
        return false;
      }
      final int port = uri.port;
      if (port < 1 || port > 65535) {
        return false;
      }
      final String host = uri.host;
      if (host.isEmpty) {
        return false;
      }
      final bool validHost;
      if (host.contains(':')) {
        validHost = _isValidIpv6(host);
      } else {
        final bool isAllNumericLabels = host
            .split('.')
            .every((String label) => RegExp(r'^\d+$').hasMatch(label));
        validHost = isAllNumericLabels
            ? _isValidIpv4(host)
            : _hostnamePattern.hasMatch(host);
      }
      if (!validHost) {
        return false;
      }
      if (scheme == 'ws') {
        return allowLoopbackWs && _isLoopbackHost(host);
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Validates that [node] is a secure `wss://` node URL (or loopback `ws://`)
  /// with an explicit port in `1..65535`.
  static String? node(String? node, {AppLocalizations? l10n}) {
    if (isValidNodeUrl(node)) {
      return null;
    }
    return (l10n ?? resolveAppLocalizations()).invalidNode;
  }

  /// Validates that [recipientAddress] belongs to the active wallet's derived
  /// address list.
  static String? recipientAddress(
    String recipientAddress, {
    AppLocalizations? l10n,
  }) {
    if (!kDefaultAddressList.contains(recipientAddress)) {
      return (l10n ?? resolveAppLocalizations()).mustBeAddressFromWallet;
    }
    return null;
  }

  /// Validates that [value] is non-null and non-empty for [fieldName].
  static String? notEmpty(
    String fieldName,
    String? value, {
    AppLocalizations? l10n,
  }) {
    return (value ?? '').isEmpty
        ? (l10n ?? resolveAppLocalizations()).fieldMustNotBeEmpty(fieldName)
        : null;
  }

  /// Validates that [number] parses as a base-10 integer.
  static String? validateNumber(String? number, {AppLocalizations? l10n}) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    try {
      if (number == null || number.isEmpty) {
        return resolvedL10n.numberRequired;
      }
      int.parse(number);
      return null;
    } on Object catch (e, stackTrace) {
      Logger(
        'InputValidators',
      ).log(Level.SEVERE, 'validateNumber ', e, stackTrace);
      return resolvedL10n.inputNotValidNumber;
    }
  }

  /// Validates that [value] is a non-empty [BigInt] amount string.
  static String? validateAmount(String? value, {AppLocalizations? l10n}) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      try {
        if (value.isEmpty) {
          return resolvedL10n.invalidAmount;
        }
        BigInt.parse(value);
        return null;
      } on Object catch (e, stackTrace) {
        Logger(
          'InputValidators',
        ).log(Level.SEVERE, 'validateAmount', e, stackTrace);
        return resolvedL10n.error;
      }
    } else {
      return resolvedL10n.valueIsNull;
    }
  }

  /// Validates that decimal input [value] has at most [decimals] fractional
  /// digits and falls within `[minValue, maxValue]`.
  static String? correctValue(
    String? value,
    BigInt maxValue,
    int decimals,
    BigInt minValue, {
    bool canBeEqualToMin = false,
    bool canBeBlank = false,
    AppLocalizations? l10n,
  }) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      try {
        if (maxValue == BigInt.zero &&
            (!canBeEqualToMin || minValue > BigInt.zero)) {
          return resolvedL10n.emptyBalance;
        }
        if (value.isEmpty) {
          if (canBeBlank) {
            return null;
          } else {
            return resolvedL10n.enterValidAmount;
          }
        }
        if (value.split('.').length > 2) {
          return resolvedL10n.enterValidAmount;
        }

        final BigInt inputNum = value.extractDecimals(decimals);

        if (value.contains('.') && value.split('.')[1].length > decimals) {
          return resolvedL10n.inputtedNumberHasTooManyDecimals;
        }
        if (maxValue < minValue) {
          return resolvedL10n.availableBalanceMustBeAtLeast(
            minValue.addDecimals(decimals),
          );
        }
        if (canBeEqualToMin) {
          return minValue <= inputNum && inputNum <= maxValue
              ? null
              : maxValue == minValue
              ? resolvedL10n.valueMustBe(minValue.addDecimals(decimals))
              : resolvedL10n.valueMustBeBetween(
                  minValue.addDecimals(decimals),
                  maxValue.addDecimals(decimals),
                );
        }
        return minValue < inputNum && inputNum <= maxValue
            ? null
            : maxValue == minValue
            ? resolvedL10n.valueMustBe(minValue.addDecimals(decimals))
            : resolvedL10n.valueMustBeBetween(
                minValue.addDecimals(decimals),
                maxValue.addDecimals(decimals),
              );
      } on Object catch (e, stackTrace) {
        Logger(
          'InputValidators',
        ).log(Level.SEVERE, 'correctValue', e, stackTrace);
        return resolvedL10n.error;
      }
    }
    return resolvedL10n.valueCannotBeEmpty;
  }

  /// Validates that [value] is a non-empty, syntactically valid Zenon address.
  static String? checkAddress(String? value, {AppLocalizations? l10n}) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      if (value.isEmpty) {
        return resolvedL10n.enterAddress;
      }
      return Address.isValid(value) ? null : resolvedL10n.invalidAddress;
    } else {
      return resolvedL10n.valueIsNull;
    }
  }

  /// Validates that [secondPass] matches [firstPass].
  static String? checkPasswordMatch(
    String firstPass,
    String? secondPass, {
    AppLocalizations? l10n,
  }) {
    if (firstPass != secondPass) {
      return (l10n ?? resolveAppLocalizations()).passwordsDoNotMatch;
    }
    return null;
  }

  /// Validates that [value] satisfies Syrius password length and character
  /// complexity rules.
  static String? validatePassword(String? value, {AppLocalizations? l10n}) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      if (value.length < 8) {
        return resolvedL10n.passwordNotStrongEnough;
      }
      const String pattern =
          r'''^(?=.*?[A-Z])(?=.*?[a-z])(?=.*?[0-9])(?=.*?[`~!@#$%^&*()\-_=+\[\]\{\}\\|;:",<.>\/\?']).{8,}$''';
      final RegExp regExp = RegExp(pattern);
      if (regExp.hasMatch(value)) {
        return null;
      }
      return resolvedL10n.invalidPassword;
    } else {
      return resolvedL10n.valueIsNull;
    }
  }

  /// Validates that [value] is a valid Zenon address not belonging to the
  /// current wallet seed, as required for Pillar producer addresses.
  static String? validatePillarMomentumAddress(
    String? value, {
    AppLocalizations? l10n,
  }) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      final String? addressError = checkAddress(value, l10n: resolvedL10n);
      if (addressError == null) {
        if (kDefaultAddressList.contains(value)) {
          return resolvedL10n.pillarProducerAddressDifferentSeed;
        }
      } else {
        return addressError;
      }
      return null;
    } else {
      return resolvedL10n.valueIsNull;
    }
  }

  /// Validates that [value] parses to `0`, required for non-mintable tokens.
  static String? isMaxSupplyZero(String? value, {AppLocalizations? l10n}) {
    final AppLocalizations resolvedL10n = l10n ?? resolveAppLocalizations();
    if (value != null) {
      try {
        if (BigInt.parse(value) != BigInt.zero) {
          return resolvedL10n.maxSupplyZeroForNonMintableTokens;
        }
        return null;
      } on Object catch (e, stackTrace) {
        Logger(
          'InputValidators',
        ).log(Level.SEVERE, 'isMaxSupplyZero', e, stackTrace);
        return resolvedL10n.error;
      }
    } else {
      return resolvedL10n.valueIsNull;
    }
  }

  static final RegExp _urlTldPattern = RegExp(
    r'^(?:[A-Za-z]{2,63}|xn--[A-Za-z0-9-]{1,59})$',
  );

  static final RegExp _printableAsciiUrlChars = RegExp(r'^[\x21-\x7E]+$');

  static final RegExp _digitsOnlyPattern = RegExp(r'^\d+$');

  static final RegExp _schemeWithoutSlashesPattern = RegExp(
    '^[A-Za-z][A-Za-z0-9+.-]*:',
  );

  static const int _kMaxUrlLength = 2083;

  static bool _isValidPortString(String rawPort) {
    if (rawPort.isEmpty || !_digitsOnlyPattern.hasMatch(rawPort)) {
      return false;
    }
    final int? port = int.tryParse(rawPort);
    return port != null && port >= 1 && port <= 65535;
  }

  static bool _isValidHttpsUrl(String? value) {
    if (value == null ||
        value.isEmpty ||
        value.length > _kMaxUrlLength ||
        !_printableAsciiUrlChars.hasMatch(value) ||
        value.contains(r'\') ||
        value.startsWith('//')) {
      return false;
    }
    final String candidate;
    if (value.contains('://')) {
      candidate = value;
    } else {
      final Match? schemePrefix = _schemeWithoutSlashesPattern.firstMatch(
        value,
      );
      if (schemePrefix != null) {
        final String beforeColon = value.substring(0, schemePrefix.end - 1);
        // Reject scheme-without-slashes (e.g. `https:example.com`,
        // `javascript:alert(1)`, `mailto:a@b.com`) while still allowing
        // protocol-less `host.tld:port` URLs.
        if (!beforeColon.contains('.')) {
          return false;
        }
      }
      candidate = 'https://$value';
    }

    final int schemeEnd = candidate.indexOf('://');
    final String rawScheme = candidate.substring(0, schemeEnd).toLowerCase();
    if (rawScheme != 'https') {
      return false;
    }
    final String rest = candidate.substring(schemeEnd + 3);
    final int authorityEnd = rest.indexOf(RegExp('[/?#]'));
    final String rawAuthority = authorityEnd == -1
        ? rest
        : rest.substring(0, authorityEnd);
    if (rawAuthority.isEmpty || rawAuthority.contains('@')) {
      return false;
    }
    if (rawAuthority.startsWith('[')) {
      final int closeBracket = rawAuthority.indexOf(']');
      if (closeBracket == -1) {
        return false;
      }
      final String afterBracket = rawAuthority.substring(closeBracket + 1);
      if (afterBracket.isNotEmpty) {
        if (!afterBracket.startsWith(':') ||
            !_isValidPortString(afterBracket.substring(1))) {
          return false;
        }
      }
    } else {
      final int colonIndex = rawAuthority.indexOf(':');
      if (colonIndex != -1) {
        if (rawAuthority.indexOf(':', colonIndex + 1) != -1 ||
            !_isValidPortString(rawAuthority.substring(colonIndex + 1))) {
          return false;
        }
      }
    }

    try {
      final Uri? uri = Uri.tryParse(candidate);
      if (uri == null ||
          uri.scheme.toLowerCase() != 'https' ||
          !uri.hasAuthority ||
          uri.userInfo.isNotEmpty) {
        return false;
      }
      if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
        return false;
      }
      final String host = uri.host;
      if (host.isEmpty || host.length > 253) {
        return false;
      }
      if (host.contains(':')) {
        return _isValidIpv6(host);
      }
      final List<String> labels = host.split('.');
      final bool isAllNumericLabels = labels.every(_digitsOnlyPattern.hasMatch);
      if (isAllNumericLabels) {
        return _isValidIpv4(host);
      }
      if (labels.length < 2 || !_hostnamePattern.hasMatch(host)) {
        return false;
      }
      final String tld = labels.last;
      if (!_urlTldPattern.hasMatch(tld) || tld.endsWith('-')) {
        return false;
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Validates that [value] is a valid HTTPS URL.
  static String? checkUrl(String? value, {AppLocalizations? l10n}) {
    if (_isValidHttpsUrl(value)) {
      return null;
    }
    return (l10n ?? resolveAppLocalizations()).invalidUrl;
  }

  /// Validates that [value] parses as a Zenon [Hash].
  static String? checkHash(String? value, {AppLocalizations? l10n}) {
    try {
      if (Hash.parse(value!).runtimeType == Hash) {
        return null;
      }
    } on Object {
      return (l10n ?? resolveAppLocalizations()).invalidHash;
    }
    return (l10n ?? resolveAppLocalizations()).invalidHash;
  }

  /// Validates that hex-encoded preimage [value] hashes to [htlc]'s hash lock.
  static Future<String?> checkSecret(
    HtlcInfo htlc,
    String? value, {
    AppLocalizations? l10n,
  }) async {
    if (value != null) {
      try {
        final Hash preimageCheck = htlc.hashType == htlcHashTypeSha3
            ? Hash.digest(HEX.decode(value))
            : Hash.fromBytes(await Crypto.sha256Bytes(HEX.decode(value)));

        if (preimageCheck == Hash.fromBytes(htlc.hashLock)) {
          return null;
        }
      } on Object {
        return (l10n ?? resolveAppLocalizations()).invalidSecret;
      }
    }
    return (l10n ?? resolveAppLocalizations()).invalidSecret;
  }
}
