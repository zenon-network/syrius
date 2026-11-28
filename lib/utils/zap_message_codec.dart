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
    final String normalized = truncateToMaxBytes(message.trim());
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

  /// Decodes [data] as a Zap payload, returning `null` if it is empty, binary
  /// ABI call data, or invalid UTF-8.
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
      if (payload.length > kZapMaxMessageBytes * 2) {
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

    if (!allowLegacyUtf8 || data.length > 200) {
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
      return ZapDecodeResult(
        message: _sanitizePlainText(decoded),
        hasMagicPrefix: false,
      );
    } on Object {
      return null;
    }
  }

  static String _sanitizePlainText(String raw) {
    final StringBuffer out = StringBuffer();
    for (final int rune in raw.runes) {
      if (rune == 10 || rune == 13 || rune == 9) {
        out.write(' ');
      } else if (rune >= 32 && rune != 127) {
        out.writeCharCode(rune);
      }
    }
    return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
