import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Four-byte wire marker (`"zap\x01"`) shared with the Zenon browser
/// extension so desktop and extension zaps interoperate cleanly.
const List<int> kZapMagicPrefix = <int>[0x7a, 0x61, 0x70, 0x01];

/// Maximum UTF-8 byte length permitted for a Zap message payload (excluding
/// the 4-byte [kZapMagicPrefix] marker).
const int kZapMaxMessageBytes = 140;

/// Decoded result from [ZapMessageCodec.decode].
@immutable
class ZapDecodeResult {
  /// Creates a [ZapDecodeResult].
  const ZapDecodeResult({
    required this.message,
    required this.hasMagicPrefix,
  });

  /// Plain-text UTF-8 message content (may be empty for marker-only blocks).
  final String message;

  /// True when the payload started with the canonical `7a 61 70 01` marker.
  final bool hasMagicPrefix;

  /// Whether a non-empty displayable message is present.
  bool get hasMessage => message.isNotEmpty;
}

/// Encodes and decodes Zap account-block data payloads using the canonical
/// `7a 61 70 01` + UTF-8 format (max 140 UTF-8 bytes), with backwards-
/// compatible decoding of legacy printable UTF-8 messages.
class ZapMessageCodec {
  ZapMessageCodec._();

  /// Returns the exact UTF-8 byte length of [text].
  static int utf8ByteLength(String text) => utf8.encode(text).length;

  /// Truncates [text] cleanly on Unicode scalar (rune) boundaries so its
  /// UTF-8 encoding never exceeds [maxBytes].
  static String truncateToMaxBytes(
    String text, {
    int maxBytes = kZapMaxMessageBytes,
  }) {
    if (maxBytes <= 0 || text.isEmpty) {
      return '';
    }
    final List<int> encoded = utf8.encode(text);
    if (encoded.length <= maxBytes) {
      return text;
    }
    final StringBuffer buffer = StringBuffer();
    int usedBytes = 0;
    for (final int rune in text.runes) {
      final String ch = String.fromCharCode(rune);
      final int chLen = utf8.encode(ch).length;
      if (usedBytes + chLen > maxBytes) {
        break;
      }
      buffer.write(ch);
      usedBytes += chLen;
    }
    return buffer.toString();
  }

  /// Encodes [message] into canonical Zap block bytes:
  /// `[0x7a, 0x61, 0x70, 0x01, ...utf8(truncatedMessage)]`.
  ///
  /// Passing an empty message still returns [kZapMagicPrefix] so paired QSR
  /// blocks remain identifiable as Zap blocks on the receiving wallet.
  static List<int> encode(String message) {
    final String normalized = truncateToMaxBytes(
      _sanitizePlainText(message),
    );
    if (normalized.isEmpty) {
      return List<int>.of(kZapMagicPrefix);
    }
    return <int>[...kZapMagicPrefix, ...utf8.encode(normalized)];
  }

  /// Returns `true` when [data] starts with [kZapMagicPrefix].
  static bool hasMagicPrefix(List<int> data) {
    if (data.length < kZapMagicPrefix.length) {
      return false;
    }
    for (int i = 0; i < kZapMagicPrefix.length; i++) {
      if (data[i] != kZapMagicPrefix[i]) {
        return false;
      }
    }
    return true;
  }

  /// Returns `true` if [data] represents a valid Zap payload.
  static bool isZapData(List<int> data, {bool allowLegacyUtf8 = true}) =>
      decode(data, allowLegacyUtf8: allowLegacyUtf8) != null;

  /// Decodes [data] as a Zap payload, returning `null` if it is empty, exceeds
  /// [kZapMaxMessageBytes] UTF-8 bytes, contains binary ABI call data, or is
  /// invalid UTF-8.
  static ZapDecodeResult? decode(
    List<int> data, {
    bool allowLegacyUtf8 = true,
  }) {
    if (data.isEmpty) {
      return null;
    }

    if (hasMagicPrefix(data)) {
      final List<int> payload = data.sublist(kZapMagicPrefix.length);
      if (payload.isEmpty) {
        return const ZapDecodeResult(message: '', hasMagicPrefix: true);
      }
      if (payload.length > kZapMaxMessageBytes) {
        return null;
      }
      try {
        final String decoded = utf8.decode(payload, allowMalformed: false);
        final String sanitized = _sanitizePlainText(decoded);
        return ZapDecodeResult(message: sanitized, hasMagicPrefix: true);
      } on Object {
        return null;
      }
    }

    if (!allowLegacyUtf8 || data.length > kZapMaxMessageBytes) {
      return null;
    }

    try {
      final String decoded = utf8.decode(data, allowMalformed: false).trim();
      if (decoded.isEmpty) {
        return null;
      }
      final bool printable = decoded.runes.every(
        (int r) => r == 10 || r == 13 || r >= 32,
      );
      if (!printable) {
        return null;
      }
      final String sanitized = _sanitizePlainText(decoded);
      if (sanitized.isEmpty) {
        return null;
      }
      return ZapDecodeResult(
        message: sanitized,
        hasMagicPrefix: false,
      );
    } on Object {
      return null;
    }
  }

  static bool _isForbiddenControlOrFormatRune(int rune) {
    // C0 controls (handled separately for whitespace) & DEL.
    if (rune < 0x20 || rune == 0x7F) {
      return true;
    }
    // C1 control characters (U+0080–U+009F).
    if (rune >= 0x0080 && rune <= 0x009F) {
      return true;
    }
    // Arabic Letter Mark (U+061C).
    if (rune == 0x061C) {
      return true;
    }
    // Zero-width space (U+200B) and LRM / RLM (U+200E–U+200F).
    // Preserve U+200C (ZWNJ) and U+200D (ZWJ) so emoji ZWJ sequences and
    // Indic/Arabic scripts render properly.
    if (rune == 0x200B || rune == 0x200E || rune == 0x200F) {
      return true;
    }
    // Bidi embedding / override characters (U+202A–U+202E).
    if (rune >= 0x202A && rune <= 0x202E) {
      return true;
    }
    // Word joiner (U+2060) and bidi isolate controls (U+2066–U+2069).
    if (rune == 0x2060 || (rune >= 0x2066 && rune <= 0x2069)) {
      return true;
    }
    // Zero-width no-break space / BOM (U+FEFF).
    if (rune == 0xFEFF) {
      return true;
    }
    return false;
  }

  static String _sanitizePlainText(String raw) {
    final StringBuffer out = StringBuffer();
    for (final int rune in raw.runes) {
      if (rune == 10 || rune == 13 || rune == 9) {
        out.write(' ');
      } else if (!_isForbiddenControlOrFormatRune(rune)) {
        out.writeCharCode(rune);
      }
    }
    return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
