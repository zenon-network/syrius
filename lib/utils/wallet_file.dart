// Async dart:io checks are used intentionally so wallet reads and discovery
// never block the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show protected, visibleForTesting;
import 'package:hex/hex.dart';
import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/utils/perf_trace.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Unencrypted keystore metadata key indicating the wallet was created with
/// streamlined mobile deferred backup (recovery phrase not shown upfront).
///
/// Stored alongside [baseAddressKey] and [walletTypeKey] inside
/// `EncryptedFile.metadata` (ignored by Desktop Syrius). Used as a fail-closed
/// fallback when SharedPrefs backup status records are missing or cleared.
const String mobileDeferredBackupKey = 'mobileDeferredBackup';

/// Keystore metadata key storing an Argon2id + AES-256-GCM [EncryptedFile]
/// envelope wrapping a cryptographically random 32-byte SQLCipher key for the
/// wallet's P2P HTLC swap database.
///
/// Decoupling the SQLCipher key from unsalted `SHA3(password)` prevents a
/// stolen swap database from acting as a fast offline password oracle while
/// preserving full backwards compatibility with `znn_sdk_dart` keystores.
const String htlcDbKeyMetadataKey = 'htlcDbKey';

/// Classifies failures raised while reading or validating a wallet file.
enum WalletFileReadFailureReason {
  /// The requested wallet path does not exist on disk.
  notFound,

  /// The requested wallet path points to a directory, FIFO, or other non-file.
  notRegularFile,

  /// The wallet file exceeds [WalletFile.maxWalletFileSizeBytes].
  fileTooLarge,

  /// The encrypted file's wallet type metadata is unsupported.
  unsupportedWalletType,

  /// A hardware wallet file (e.g. Ledger) was opened on a mobile platform
  /// where USB-HID hardware wallets are not yet supported.
  hardwareWalletNotSupportedOnMobile,
}

/// A typed [WalletException] thrown by [WalletFile.read] and wallet decryptors
/// so callers can classify and localize file errors cleanly.
class WalletFileReadException extends WalletException {
  /// Creates a [WalletFileReadException] with a structured [reason] and
  /// diagnostic [message].
  WalletFileReadException(
    this.reason,
    super.message, {
    this.walletPath,
    this.maxSizeBytes,
    this.walletType,
  });

  /// Machine-readable reason describing why reading the wallet file failed.
  final WalletFileReadFailureReason reason;

  /// The filesystem path that triggered this failure, if available.
  final String? walletPath;

  /// Maximum allowed file size in bytes when [reason] is
  /// [WalletFileReadFailureReason.fileTooLarge].
  final int? maxSizeBytes;

  /// Unsupported wallet type metadata value when [reason] is
  /// [WalletFileReadFailureReason.unsupportedWalletType].
  final Object? walletType;
}

/// Thrown when the wallet's outer payload decrypts with the supplied password
/// but its wrapped HTLC database key does not (for example, when an older
/// Syrius build changed the outer password without re-wrapping
/// `metadata['htlcDbKey']`).
///
/// Distinct from [IncorrectPasswordException] so unlock flows never count the
/// verified wallet password toward auto-erase.
class HtlcDbKeyRekeyRequiredException extends WalletException {
  /// Creates a [HtlcDbKeyRekeyRequiredException] for [walletPath].
  HtlcDbKeyRekeyRequiredException({this.walletPath})
    : super('HTLC database key was wrapped with a different password');

  /// Filesystem path of the keystore whose wrapped HTLC key needs re-wrapping.
  final String? walletPath;
}

/// Reasons why a proposed wallet filename is rejected before creation.
enum WalletNameValidationError {
  /// The name contains disallowed characters, is `.` / `..`, starts with `.`,
  /// or contains `.tmp.`.
  invalidCharacters,

  /// A file with the same name (case-insensitive) already exists in the wallet
  /// directory.
  alreadyExists,
}

/// Unencrypted metadata peeked from a wallet file on disk without decrypting.
class WalletFileMetadata {
  /// Creates a [WalletFileMetadata] entry.
  const WalletFileMetadata({
    required this.walletPath,
    required this.displayName,
    required this.walletType,
    this.baseAddress,
    this.mobileDeferredBackup = false,
  });

  /// Formats a raw wallet filename for display, shortening raw `z1…` address
  /// filenames to `z1qq9n…g0mq`.
  static String formatDisplayName(String rawName) {
    final String trimmed = rawName.trim();
    if (trimmed.startsWith('z1') && trimmed.length >= 30) {
      final String prefix = trimmed.substring(0, 6);
      final String suffix = trimmed.substring(trimmed.length - 4);
      return '$prefix…$suffix';
    }
    return trimmed;
  }

  /// Absolute filesystem path to the wallet file.
  final String walletPath;

  /// Human-readable wallet label derived from the file name.
  final String displayName;

  /// Wallet type metadata (`keyStore` or `ledger`).
  final String walletType;

  /// Base address stored in unencrypted wallet metadata, if present.
  final String? baseAddress;

  /// Whether the keystore file metadata marks this wallet as created with
  /// streamlined mobile deferred backup.
  final bool mobileDeferredBackup;

  /// Whether this wallet file represents a hardware device wallet.
  bool get isHardwareWallet => walletType == ledgerWalletType;

  /// Shortened `z1qq9n…g0mq` representation of [baseAddress], or empty string.
  String get shortBaseAddress {
    final String? addr = baseAddress;
    if (addr == null || addr.length < 14) {
      return '';
    }
    return '${addr.substring(0, 6)}…${addr.substring(addr.length - 4)}';
  }
}

/// Abstract handle for an encrypted software or hardware wallet file.
abstract class WalletFile {
  /// Creates a [WalletFile] bound to filesystem path [_path].
  WalletFile(this._path);
  final String _path;
  static int _tmpFileCounter = 0;

  /// Keystore files are a few KB; anything far larger is a mistaken
  /// drop/pick and would freeze the UI thread in readAsStringSync.
  static const int maxWalletFileSizeBytes = 1024 * 1024;

  /// Bounded upper limit for asynchronous metadata peeking during wallet
  /// discovery so unrelated large files never stall the UI isolate.
  static const int maxMetadataPeekBytes = 64 * 1024;

  /// Maximum allowed UTF-8 byte length for a wallet filename, leaving safe
  /// headroom under the 255-byte filesystem component limit for atomic `.tmp.`
  /// suffixes.
  static const int maxWalletNameUtf8Bytes = 200;

  static final RegExp _invalidWalletNameChars = RegExp(
    r'[/\\:*?"<>|\x00-\x1F]',
  );

  static final RegExp _windowsReservedDeviceName = RegExp(
    '^(CON|PRN|AUX|NUL|COM[1-9\u00B9\u00B2\u00B3]|'
    'LPT[1-9\u00B9\u00B2\u00B3])\$',
    caseSensitive: false,
  );

  /// Validates the syntax of a user-entered wallet filename.
  ///
  /// Returns `null` when [name] is empty (caller handles optional vs required)
  /// or syntactically safe; returns
  /// [WalletNameValidationError.invalidCharacters] for `.`, `..`, leading-dot
  /// hidden names, names containing `.tmp.` or ending in `.tmp`, trailing dots,
  /// names exceeding [maxWalletNameUtf8Bytes] UTF-8 bytes, Windows reserved
  /// device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `COM¹`–`COM³`,
  /// `LPT1`–`LPT9`, `LPT¹`–`LPT³`), or OS-disallowed filename characters.
  static WalletNameValidationError? validateWalletNameSyntax(String name) {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final String stem = trimmed.split('.').first;
    final String lower = trimmed.toLowerCase();
    if (trimmed == '.' ||
        trimmed == '..' ||
        trimmed.startsWith('.') ||
        trimmed.endsWith('.') ||
        lower.contains('.tmp.') ||
        lower.endsWith('.tmp') ||
        utf8.encode(trimmed).length > maxWalletNameUtf8Bytes ||
        _invalidWalletNameChars.hasMatch(trimmed) ||
        _windowsReservedDeviceName.hasMatch(stem) ||
        path.basename(trimmed) != trimmed) {
      return WalletNameValidationError.invalidCharacters;
    }
    return null;
  }

  /// Scans [walletDirectory] (defaulting to [znnDefaultWalletDirectory]) for
  /// an existing wallet file whose unencrypted metadata matches [baseAddress]
  /// (case-insensitive).
  static Future<WalletFileMetadata?> findExistingWalletWithBaseAddress(
    String baseAddress, {
    Directory? walletDirectory,
  }) async {
    final String normalizedTarget = baseAddress.trim().toLowerCase();
    if (normalizedTarget.isEmpty) {
      return null;
    }
    final Directory dir = walletDirectory ?? znnDefaultWalletDirectory;
    if (!await dir.exists()) {
      return null;
    }
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is! File) {
          continue;
        }
        final String fileName = path.basename(entity.path);
        if (fileName.startsWith('.') || fileName.contains('.tmp.')) {
          continue;
        }
        final WalletFileMetadata? meta = await peekMetadata(entity.path);
        final String? existingAddress = meta?.baseAddress;
        if (meta != null &&
            existingAddress != null &&
            existingAddress.trim().toLowerCase() == normalizedTarget) {
          return meta;
        }
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  /// Returns whether any entry in [walletDirectory] (defaulting to
  /// [znnDefaultWalletDirectory]) matches [name] case-insensitively.
  static Future<bool> walletNameExistsCaseInsensitive(
    String name, {
    Directory? walletDirectory,
  }) async {
    final String targetLower = name.trim().toLowerCase();
    if (targetLower.isEmpty) {
      return false;
    }
    final Directory dir = walletDirectory ?? znnDefaultWalletDirectory;
    if (!await dir.exists()) {
      return false;
    }
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        if (path.basename(entity.path).toLowerCase() == targetLower) {
          return true;
        }
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }

  /// Validates a proposed new wallet filename for both syntax safety and
  /// case-insensitive uniqueness inside [walletDirectory].
  static Future<WalletNameValidationError?> validateNewWalletName(
    String? rawName, {
    Directory? walletDirectory,
    String? fallbackFileName,
  }) async {
    final String? trimmed = rawName?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      final WalletNameValidationError? syntaxError = validateWalletNameSyntax(
        trimmed,
      );
      if (syntaxError != null) {
        return syntaxError;
      }
      if (await walletNameExistsCaseInsensitive(
        trimmed,
        walletDirectory: walletDirectory,
      )) {
        return WalletNameValidationError.alreadyExists;
      }
      return null;
    }

    final String? fallback = fallbackFileName?.trim();
    if (fallback != null && fallback.isNotEmpty) {
      if (await walletNameExistsCaseInsensitive(
        fallback,
        walletDirectory: walletDirectory,
      )) {
        return WalletNameValidationError.alreadyExists;
      }
    }
    return null;
  }

  /// Reads unencrypted wallet metadata (`baseAddress`, `walletType`, name)
  /// from [walletPath] asynchronously with a bounded read, without decrypting
  /// the payload.
  ///
  /// Returns `null` if [walletPath] is missing, unreadable, exceeds
  /// [maxMetadataPeekBytes], or is not a valid Syrius wallet file.
  static Future<WalletFileMetadata?> peekMetadata(
    String walletPath, {
    bool throwOnIoError = false,
    @visibleForTesting
    Future<RandomAccessFile> Function(File file)? openFileOverride,
  }) async {
    try {
      final FileSystemEntityType entityType = await FileSystemEntity.type(
        walletPath,
      );
      if (entityType != FileSystemEntityType.file) {
        return null;
      }
      final File file = File(walletPath);
      final RandomAccessFile reader = openFileOverride != null
          ? await openFileOverride(file)
          : await file.open();
      final Uint8List bytes;
      try {
        final BytesBuilder builder = BytesBuilder();
        int total = 0;
        while (total <= maxMetadataPeekBytes) {
          final Uint8List chunk = await reader.read(
            maxMetadataPeekBytes + 1 - total,
          );
          if (chunk.isEmpty) {
            break;
          }
          builder.add(chunk);
          total += chunk.length;
        }
        bytes = builder.toBytes();
      } finally {
        await reader.close();
      }
      if (bytes.length > maxMetadataPeekBytes) {
        return null;
      }
      final Object? decoded = json.decode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      _validateEncryptedFileJson(decoded);
      final EncryptedFile encrypted = EncryptedFile.fromJson(decoded);
      final Map<String, dynamic>? meta = encrypted.metadata;
      final Object? rawType = meta?[walletTypeKey];
      final String walletType = rawType is String && rawType.isNotEmpty
          ? rawType
          : keyStoreWalletType;
      if (walletType != keyStoreWalletType && walletType != ledgerWalletType) {
        return null;
      }
      final Object? rawBaseAddress = meta?[baseAddressKey];
      final String? baseAddress =
          rawBaseAddress is String && rawBaseAddress.isNotEmpty
          ? rawBaseAddress
          : null;
      final bool mobileDeferredBackup = meta?[mobileDeferredBackupKey] == true;
      final String baseName = path.basenameWithoutExtension(walletPath);
      final String rawName = baseName.isNotEmpty
          ? baseName
          : path.basename(walletPath);
      return WalletFileMetadata(
        walletPath: walletPath,
        displayName: WalletFileMetadata.formatDisplayName(rawName),
        walletType: walletType,
        baseAddress: baseAddress,
        mobileDeferredBackup: mobileDeferredBackup,
      );
    } on FileSystemException catch (error) {
      final int? code = error.osError?.errorCode;
      final bool pathAbsent = code == 2 || (Platform.isWindows && code == 3);
      if (throwOnIoError && !pathAbsent) {
        rethrow;
      }
      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Synchronously reads whether the unencrypted keystore metadata at
  /// [walletPath] carries `mobileDeferredBackup: true`, using a bounded read
  /// without decrypting the payload.
  ///
  /// Returns `false` if the file is missing, unreadable, oversized, invalid, or
  /// does not declare the marker.
  static bool peekMobileDeferredBackupSync(String walletPath) {
    try {
      final FileSystemEntityType entityType = FileSystemEntity.typeSync(
        walletPath,
      );
      if (entityType != FileSystemEntityType.file) {
        return false;
      }
      final RandomAccessFile reader = File(walletPath).openSync();
      final Uint8List bytes;
      try {
        final BytesBuilder builder = BytesBuilder();
        int total = 0;
        while (total <= maxMetadataPeekBytes) {
          final Uint8List chunk = reader.readSync(
            maxMetadataPeekBytes + 1 - total,
          );
          if (chunk.isEmpty) {
            break;
          }
          builder.add(chunk);
          total += chunk.length;
        }
        bytes = builder.toBytes();
      } finally {
        reader.closeSync();
      }
      if (bytes.length > maxMetadataPeekBytes) {
        return false;
      }
      final Object? decoded = json.decode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        return false;
      }
      _validateEncryptedFileJson(decoded);
      final EncryptedFile encrypted = EncryptedFile.fromJson(decoded);
      return encrypted.metadata?[mobileDeferredBackupKey] == true;
    } on Object {
      return false;
    }
  }

  /// Reads and decrypts the wallet file at [walletPath] using [password].
  static Future<WalletFile> decrypt(
    String walletPath,
    String password, {
    PlatformCapabilities? capabilities,
  }) async {
    final EncryptedFile encrypted = await WalletFile.read(walletPath);
    final Object? walletType = encrypted.metadata != null
        ? encrypted.metadata![walletTypeKey]
        : null;
    if (walletType == null || walletType == keyStoreWalletType) {
      return await KeyStoreWalletFile._decryptFromEncryptedFile(
        walletPath,
        encrypted,
        password,
        capabilities: capabilities,
      );
    } else if (walletType == ledgerWalletType) {
      final PlatformCapabilities caps = capabilities ?? platformCapabilities;
      if (!caps.supportsUsbHardwareWallet) {
        throw WalletFileReadException(
          WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
          'Hardware wallets are not yet supported on mobile.',
          walletPath: walletPath,
          walletType: ledgerWalletType,
        );
      }
      return await LedgerWalletFile._decryptFromEncryptedFile(
        walletPath,
        encrypted,
        password,
        capabilities: caps,
      );
    } else {
      throw WalletFileReadException(
        WalletFileReadFailureReason.unsupportedWalletType,
        'Wallet type (${encrypted.metadata![walletTypeKey]}) is not supported',
        walletPath: walletPath,
        walletType: encrypted.metadata![walletTypeKey],
      );
    }
  }

  /// Reads and validates the encrypted wallet file JSON from [walletPath].
  static Future<EncryptedFile> read(String walletPath) async {
    final FileSystemEntityType entityType = await FileSystemEntity.type(
      walletPath,
    );
    if (entityType == FileSystemEntityType.notFound) {
      throw WalletFileReadException(
        WalletFileReadFailureReason.notFound,
        'Given wallet path does not exist ($walletPath)',
        walletPath: walletPath,
      );
    }
    if (entityType != FileSystemEntityType.file) {
      throw WalletFileReadException(
        WalletFileReadFailureReason.notRegularFile,
        'Given wallet path is not a regular file ($walletPath)',
        walletPath: walletPath,
      );
    }
    final File file = File(walletPath);
    // Bound the read through a single open handle: a file swapped for a
    // larger one between a length check and the read must still be
    // caught before decoding, and the allocation is capped at
    // maxWalletFileSizeBytes + 1.
    final RandomAccessFile reader = await file.open();
    final Uint8List bytes;
    try {
      // read may return fewer bytes than requested without being at
      // EOF, so accumulate from the same handle until EOF or until the
      // bound is exceeded.
      final BytesBuilder builder = BytesBuilder();
      int total = 0;
      while (total <= maxWalletFileSizeBytes) {
        final Uint8List chunk = await reader.read(
          maxWalletFileSizeBytes + 1 - total,
        );
        if (chunk.isEmpty) {
          break;
        }
        builder.add(chunk);
        total += chunk.length;
      }
      bytes = builder.toBytes();
    } finally {
      await reader.close();
    }
    if (bytes.length > maxWalletFileSizeBytes) {
      throw WalletFileReadException(
        WalletFileReadFailureReason.fileTooLarge,
        'Wallet file is too large (over $maxWalletFileSizeBytes bytes) — '
        'is this a keystore file?',
        walletPath: walletPath,
        maxSizeBytes: maxWalletFileSizeBytes,
      );
    }
    final Object? decoded = json.decode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid keystore file format');
    }
    _validateEncryptedFileJson(decoded);
    try {
      return EncryptedFile.fromJson(decoded);
    } on FormatException {
      throw const FormatException('Invalid keystore file format');
    }
  }

  static void _validateEncryptedFileJson(Map<String, dynamic> jsonMap) {
    if (jsonMap['timestamp'] is! int? || jsonMap['version'] is! int?) {
      throw const FormatException('Invalid keystore file format');
    }
    final Object? crypto = jsonMap['crypto'];
    if (crypto is! Map<String, dynamic>) {
      throw const FormatException('Invalid keystore file format');
    }
    final Object? argon2Params = crypto['argon2Params'];
    if (argon2Params is! Map<String, dynamic>) {
      throw const FormatException('Invalid keystore file format');
    }
    final Object? cipherName = crypto['cipherName'];
    final Object? kdf = crypto['kdf'];
    if (!_isValidPrefixedHex(argon2Params['salt'], minBytes: 8) ||
        !_isValidPrefixedHex(crypto['cipherData'], minBytes: 16) ||
        !_isValidPrefixedHex(crypto['nonce'], minBytes: 12) ||
        cipherName is! String ||
        cipherName.isEmpty ||
        kdf is! String ||
        kdf.isEmpty) {
      throw const FormatException('Invalid keystore file format');
    }
  }

  static bool _isValidPrefixedHex(Object? value, {required int minBytes}) {
    if (value is! String || value.length < 2 + minBytes * 2) {
      return false;
    }
    if (!value.startsWith('0x') && !value.startsWith('0X')) {
      return false;
    }
    final String hexBody = value.substring(2);
    if (hexBody.length.isOdd) {
      return false;
    }
    try {
      return HEX.decode(hexBody).length >= minBytes;
    } on FormatException {
      return false;
    }
  }

  /// Encrypts [data] with [password] in a background isolate and atomically
  /// writes it to [walletPath].
  static Future<void> write(
    String walletPath,
    String password,
    List<int> data, {
    Map<String, dynamic>? metadata,
  }) async {
    final List<int> payload = List<int>.of(data);
    final Map<String, dynamic>? copiedMetadata = metadata != null
        ? Map<String, dynamic>.of(metadata)
        : null;
    final EncryptedFile encrypted = await Isolate.run<EncryptedFile>(
      () => EncryptedFile.encrypt(payload, password, metadata: copiedMetadata),
    );
    final int timestamp = DateTime.now().microsecondsSinceEpoch;
    final File tmpFile = File(
      '$walletPath.tmp.$pid.$timestamp.${_tmpFileCounter++}',
    );
    try {
      await tmpFile.writeAsString(json.encode(encrypted), flush: true);
      await tmpFile.rename(walletPath);
    } on Object catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } on FileSystemException catch (_) {
        // Ignore cleanup errors so the original error propagates.
      }
      rethrow;
    }
  }

  /// Generates a cryptographically random 32-byte SQLCipher key for HTLC swap
  /// storage.
  static List<int> generateRandomHtlcDbKey() {
    final Random rng = Random.secure();
    return List<int>.generate(32, (_) => rng.nextInt(256), growable: false);
  }

  static void _validateHtlcDbKey(List<int> dbKey) {
    if (dbKey.length != 32 || dbKey.any((int byte) => byte < 0 || byte > 255)) {
      throw ArgumentError.value(
        dbKey,
        'dbKey',
        'HTLC database key must contain exactly 32 bytes',
      );
    }
  }

  /// Wraps a 32-byte [dbKey] with [password] using Argon2id + AES-256-GCM
  /// (`EncryptedFile.encrypt`) in a background isolate for storage inside
  /// `EncryptedFile.metadata[htlcDbKeyMetadataKey]`.
  static Future<Map<String, dynamic>> wrapHtlcDbKey(
    List<int> dbKey,
    String password,
  ) async {
    _validateHtlcDbKey(dbKey);
    final List<int> keyCopy = List<int>.of(dbKey);
    final EncryptedFile wrapped = await Isolate.run<EncryptedFile>(
      () => EncryptedFile.encrypt(keyCopy, password),
    );
    return wrapped.toJson();
  }

  /// Decrypts [encrypted] with [password] on a background isolate via
  /// [Isolate.run], preserving exact [IncorrectPasswordException] typing
  /// across the isolate boundary.
  static Future<List<int>> _decryptInIsolate(
    EncryptedFile encrypted,
    String password,
  ) async {
    final Map<String, dynamic> serialized = encrypted.toJson();
    final _IsolateDecryptResult result =
        await Isolate.run<_IsolateDecryptResult>(() async {
          final EncryptedFile file = EncryptedFile.fromJson(serialized);
          try {
            return _IsolateDecryptSuccess(await file.decrypt(password));
          } on IncorrectPasswordException {
            return const _IsolateDecryptWrongPassword();
          }
        });
    return switch (result) {
      _IsolateDecryptSuccess(:final List<int> bytes) => bytes,
      _IsolateDecryptWrongPassword() => throw IncorrectPasswordException(),
    };
  }

  /// Unwraps the 32-byte HTLC database key from [metadata] using [password],
  /// returning `null` for legacy keystores that do not carry a wrapped key yet.
  static Future<List<int>?> unwrapHtlcDbKeyFromMetadata(
    Map<String, dynamic>? metadata,
    String password,
  ) async {
    final Object? raw = metadata?[htlcDbKeyMetadataKey];
    if (raw == null) {
      return null;
    }
    if (raw is! Map<dynamic, dynamic>) {
      throw const FormatException('Invalid wrapped HTLC database key format');
    }
    final Map<String, dynamic> wrappedJson = Map<String, dynamic>.from(raw);
    _validateEncryptedFileJson(wrappedJson);
    final EncryptedFile wrappedFile = EncryptedFile.fromJson(wrappedJson);
    final List<int> unwrapped = await _decryptInIsolate(wrappedFile, password);
    _validateHtlcDbKey(unwrapped);
    return List<int>.unmodifiable(unwrapped);
  }

  /// Decrypts [encrypted] and unwraps its optional HTLC database key, running
  /// both Argon2id KDFs concurrently across background isolates on desktop
  /// (~128 MiB transient peak RAM for 2 × 64 MiB Argon2id memory lanes) while
  /// keeping sequential 64 MiB peak memory on mobile.
  static Future<({List<int> payload, List<int>? htlcDbKey})>
  _decryptPayloadAndHtlcKey(
    EncryptedFile encrypted,
    String password, {
    PlatformCapabilities? capabilities,
    String? walletPath,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final bool canParallelize =
        !caps.isMobile && encrypted.metadata?[htlcDbKeyMetadataKey] != null;
    if (canParallelize) {
      final Future<List<int>> decryptFuture = _decryptInIsolate(
        encrypted,
        password,
      );
      final Future<List<int>?> htlcFuture = unwrapHtlcDbKeyFromMetadata(
        encrypted.metadata,
        password,
      );
      // Prevent unhandled async errors if decryptFuture throws before
      // htlcFuture is awaited; awaiting htlcFuture below still rethrows its
      // original error when decryptFuture succeeds.
      unawaited(htlcFuture.catchError((Object _) => null));
      final List<int> decrypted = await decryptFuture;
      try {
        final List<int>? htlcDbKey = await htlcFuture;
        return (payload: decrypted, htlcDbKey: htlcDbKey);
      } on IncorrectPasswordException {
        // The outer payload decrypted with [password], so the wallet password
        // is verified; only the wrapped HTLC key is stale or unreadable.
        throw HtlcDbKeyRekeyRequiredException(walletPath: walletPath);
      }
    }
    final List<int> decrypted = await _decryptInIsolate(encrypted, password);
    try {
      final List<int>? htlcDbKey = await unwrapHtlcDbKeyFromMetadata(
        encrypted.metadata,
        password,
      );
      return (payload: decrypted, htlcDbKey: htlcDbKey);
    } on IncorrectPasswordException {
      throw HtlcDbKeyRekeyRequiredException(walletPath: walletPath);
    }
  }

  /// Re-wraps a stale `metadata['htlcDbKey']` from [previousPassword] to
  /// [currentPassword] after verifying [currentPassword] against the outer
  /// wallet payload.
  ///
  /// Used to recover keystores whose password was changed on an older build
  /// that copied `metadata['htlcDbKey']` without re-wrapping it. A wrong
  /// [previousPassword] (or tampered envelope) throws before any write, so
  /// the original wrapped key is never overwritten.
  static Future<List<int>> recoverAndRewrapHtlcDbKey(
    String walletPath,
    String currentPassword,
    String previousPassword,
  ) async {
    final EncryptedFile file = await WalletFile.read(walletPath);
    final List<int> decrypted = await _decryptInIsolate(file, currentPassword);
    final List<int>? recovered = await unwrapHtlcDbKeyFromMetadata(
      file.metadata,
      previousPassword,
    );
    if (recovered == null) {
      throw StateError('Wallet has no wrapped HTLC database key to recover');
    }
    final Map<String, dynamic> updatedMetadata = <String, dynamic>{
      ...?file.metadata,
      htlcDbKeyMetadataKey: await wrapHtlcDbKey(recovered, currentPassword),
    };
    await WalletFile.write(
      walletPath,
      currentPassword,
      decrypted,
      metadata: updatedMetadata,
    );
    return recovered;
  }

  /// Filesystem path of this wallet file.
  String get walletPath => _path;

  /// Metadata type identifier of this wallet (e.g. keystore or Ledger).
  String get walletType;

  /// Whether an active wallet access session is currently open.
  bool get isOpen;

  /// Whether this wallet file has been permanently closed.
  bool get isClosed => false;

  /// Whether this wallet is backed by a hardware device.
  bool get isHardwareWallet;

  /// The unwrapped 32-byte random HTLC swap database key stored in this
  /// keystore's encrypted metadata envelope, or `null` if this is a legacy
  /// keystore awaiting upgrade or the handle has been closed.
  List<int>? get htlcDbKey => null;

  /// Updates the in-memory cached HTLC database key after key creation,
  /// migration, or password rotation.
  @protected
  void updateCachedHtlcDbKey(List<int>? key) {}

  /// Runs [accessSection] while holding exclusive access to this wallet.
  Future<T> access<T>(Future<T> Function(Wallet) accessSection);

  /// Permanently closes this wallet file without releasing another operation's
  /// active access lock.
  Future<void> close();

  /// Atomically wraps and persists [dbKey] into this keystore's metadata under
  /// [password], preserving the encrypted wallet payload and existing metadata.
  Future<void> persistHtlcDbKey(String password, List<int> dbKey) async {
    _validateHtlcDbKey(dbKey);
    final EncryptedFile file = await WalletFile.read(walletPath);
    final List<int> decrypted = await WalletFile._decryptInIsolate(
      file,
      password,
    );
    final Map<String, dynamic> updatedMetadata = <String, dynamic>{
      ...?file.metadata,
      htlcDbKeyMetadataKey: await WalletFile.wrapHtlcDbKey(dbKey, password),
    };
    await WalletFile.write(
      walletPath,
      password,
      decrypted,
      metadata: updatedMetadata,
    );
    updateCachedHtlcDbKey(List<int>.unmodifiable(dbKey));
  }

  /// Re-encrypts this wallet file from [currentPassword] to [newPassword],
  /// rotating or re-wrapping the keystore-wrapped HTLC database key atomically
  /// in the same write.
  Future<void> changePassword(
    String currentPassword,
    String newPassword, {
    List<int>? newHtlcDbKey,
  }) async {
    final EncryptedFile file = await WalletFile.read(walletPath);
    final List<int> decrypted = await WalletFile._decryptInIsolate(
      file,
      currentPassword,
    );
    final Map<String, dynamic>? updatedMetadata = file.metadata != null
        ? Map<String, dynamic>.of(file.metadata!)
        : (newHtlcDbKey != null ? <String, dynamic>{} : null);
    List<int>? effectiveDbKey = newHtlcDbKey;
    if (effectiveDbKey == null &&
        updatedMetadata != null &&
        updatedMetadata.containsKey(htlcDbKeyMetadataKey)) {
      effectiveDbKey = await WalletFile.unwrapHtlcDbKeyFromMetadata(
        updatedMetadata,
        currentPassword,
      );
    }
    if (effectiveDbKey != null) {
      updatedMetadata![htlcDbKeyMetadataKey] = await WalletFile.wrapHtlcDbKey(
        effectiveDbKey,
        newPassword,
      );
    }
    await WalletFile.write(
      walletPath,
      newPassword,
      decrypted,
      metadata: updatedMetadata,
    );
    if (effectiveDbKey != null) {
      updateCachedHtlcDbKey(List<int>.unmodifiable(effectiveDbKey));
    }
  }
}

class _WalletFileLifecycle {
  final Mutex _lock = Mutex();
  bool _isClosed = false;
  bool _isSessionActive = false;
  Future<void>? _closeFuture;

  bool get isOpen => _isSessionActive;

  bool get isClosed => _isClosed;

  Future<T> access<T>({
    required Future<Wallet> Function() openSession,
    required Future<void> Function({required bool isClosing}) closeSession,
    required Future<T> Function(Wallet) accessSection,
  }) async {
    if (_isClosed) {
      throw WalletException('Wallet file is closed');
    }
    return await _lock.protect<T>(() async {
      if (_isClosed) {
        throw WalletException('Wallet file is closed');
      }
      _isSessionActive = true;
      try {
        final Wallet wallet = await openSession();
        try {
          if (_isClosed) {
            throw WalletException('Wallet file is closed');
          }
          return await accessSection(wallet);
        } finally {
          await closeSession(isClosing: _isClosed);
        }
      } finally {
        _isSessionActive = false;
      }
    });
  }

  Future<void> close({required Future<void> Function() dispose}) {
    _isClosed = true;
    return _closeFuture ??= _lock.protect<void>(dispose);
  }
}

/// Software keystore-backed [WalletFile] implementation.
class KeyStoreWalletFile extends WalletFile {
  KeyStoreWalletFile._internal(
    super._path,
    String walletSeed, {
    List<int>? htlcDbKey,
  }) : _walletSeed = walletSeed,
       _htlcDbKey = htlcDbKey != null
           ? List<int>.unmodifiable(htlcDbKey)
           : null;
  final _WalletFileLifecycle _lifecycle = _WalletFileLifecycle();
  String? _walletSeed;
  List<int>? _htlcDbKey;
  KeyStore? _keyStore;

  /// Shared SDK manager for persisting keystore files in the currently
  /// configured [znnDefaultWalletDirectory].
  static KeyStoreManager get keyStoreWalletManager =>
      KeyStoreManager(walletPath: znnDefaultWalletDirectory);

  /// Creates and saves a new encrypted keystore wallet from [mnemonic] and
  /// [password], refusing invalid or duplicate (case-insensitive) filenames.
  static Future<KeyStoreWalletFile> create(
    String mnemonic,
    String password, {
    String? name,
    bool mobileDeferredBackup = false,
    Map<String, dynamic>? extraMetadata,
    @visibleForTesting Directory? walletDirectory,
  }) async {
    final Directory targetDir = walletDirectory ?? znnDefaultWalletDirectory;
    final KeyStore wallet = KeyStore.fromMnemonic(mnemonic);
    final Address baseAddr = await (await wallet.getAccount()).getAddress();
    final String? trimmedName = name?.trim();
    final String? effectiveName = trimmedName != null && trimmedName.isNotEmpty
        ? trimmedName
        : null;

    final WalletNameValidationError? validationError =
        await WalletFile.validateNewWalletName(
          effectiveName,
          walletDirectory: targetDir,
          fallbackFileName: baseAddr.toString(),
        );
    switch (validationError) {
      case WalletNameValidationError.invalidCharacters:
        throw WalletException('Wallet name contains invalid characters');
      case WalletNameValidationError.alreadyExists:
        throw WalletException('A wallet with that name already exists');
      case null:
        break;
    }

    final WalletFileMetadata? existingWallet =
        await WalletFile.findExistingWalletWithBaseAddress(
          baseAddr.toString(),
          walletDirectory: targetDir,
        );
    if (existingWallet != null) {
      throw WalletException(
        'This wallet is already on this computer '
        '(${existingWallet.displayName})',
      );
    }

    if (walletDirectory == null && !await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final String resolvedName = effectiveName ?? baseAddr.toString();
    final String walletPath = path.join(targetDir.path, resolvedName);
    final List<int> htlcDbKey = WalletFile.generateRandomHtlcDbKey();
    final Map<String, dynamic> wrappedHtlcDbKey =
        await WalletFile.wrapHtlcDbKey(htlcDbKey, password);
    await WalletFile.write(
      walletPath,
      password,
      HEX.decode(wallet.entropy),
      metadata: <String, dynamic>{
        ...?extraMetadata,
        baseAddressKey: baseAddr.toString(),
        walletTypeKey: keyStoreWalletType,
        htlcDbKeyMetadataKey: wrappedHtlcDbKey,
        if (mobileDeferredBackup) mobileDeferredBackupKey: true,
      },
    );
    return KeyStoreWalletFile._internal(
      walletPath,
      wallet.entropy,
      htlcDbKey: htlcDbKey,
    );
  }

  /// Decrypts an existing keystore wallet at [walletPath] using [password].
  static Future<KeyStoreWalletFile> decrypt(
    String walletPath,
    String password, {
    PlatformCapabilities? capabilities,
  }) async {
    final EncryptedFile encrypted = await WalletFile.read(walletPath);
    return await _decryptFromEncryptedFile(
      walletPath,
      encrypted,
      password,
      capabilities: capabilities,
    );
  }

  static Future<KeyStoreWalletFile> _decryptFromEncryptedFile(
    String walletPath,
    EncryptedFile encrypted,
    String password, {
    PlatformCapabilities? capabilities,
  }) async {
    final PerfSpan? decryptSpan = PerfTrace.startAsyncSpan('unlock_decrypt');
    try {
      if (encrypted.metadata != null &&
          encrypted.metadata![walletTypeKey] != null &&
          encrypted.metadata![walletTypeKey] != keyStoreWalletType) {
        throw WalletFileReadException(
          WalletFileReadFailureReason.unsupportedWalletType,
          'Wallet type (${encrypted.metadata![walletTypeKey]}) is not '
          'supported',
          walletPath: walletPath,
          walletType: encrypted.metadata![walletTypeKey],
        );
      }
      final ({List<int> payload, List<int>? htlcDbKey}) result =
          await WalletFile._decryptPayloadAndHtlcKey(
            encrypted,
            password,
            capabilities: capabilities,
            walletPath: walletPath,
          );
      return KeyStoreWalletFile._internal(
        walletPath,
        HEX.encode(result.payload),
        htlcDbKey: result.htlcDbKey,
      );
    } finally {
      decryptSpan?.finish();
    }
  }

  @override
  String get walletType => keyStoreWalletType;

  @override
  bool get isOpen => _lifecycle.isOpen;

  @override
  bool get isClosed => _lifecycle.isClosed;

  @override
  bool get isHardwareWallet => false;

  @override
  List<int>? get htlcDbKey => _htlcDbKey;

  @override
  void updateCachedHtlcDbKey(List<int>? key) {
    _htlcDbKey = key != null ? List<int>.unmodifiable(key) : null;
  }

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) {
    return _lifecycle.access<T>(
      openSession: _openSession,
      closeSession: _closeSession,
      accessSection: accessSection,
    );
  }

  Future<Wallet> _openSession() async {
    final String? seed = _walletSeed;
    if (seed == null) {
      throw WalletException('Wallet file is closed');
    }
    _keyStore ??= KeyStore.fromEntropy(seed);
    return _keyStore!;
  }

  Future<void> _closeSession({required bool isClosing}) async {
    if (isClosing) {
      _clearMemory();
    }
  }

  void _clearMemory() {
    _keyStore = null;
    _walletSeed = null;
    _htlcDbKey = null;
  }

  @override
  Future<void> close() {
    return _lifecycle.close(
      dispose: () async {
        _clearMemory();
      },
    );
  }
}

/// Ledger hardware-backed [WalletFile] implementation.
class LedgerWalletFile extends WalletFile {
  LedgerWalletFile._internal(
    super._path,
    this._walletName, {
    List<int>? htlcDbKey,
  }) : _connector = _connect,
       _htlcDbKey = htlcDbKey != null
           ? List<int>.unmodifiable(htlcDbKey)
           : null;

  /// Creates a [LedgerWalletFile] with a custom device connector for tests.
  @visibleForTesting
  LedgerWalletFile.forTesting(
    super._path,
    this._walletName,
    this._connector, {
    List<int>? htlcDbKey,
  }) : _htlcDbKey = htlcDbKey != null
           ? List<int>.unmodifiable(htlcDbKey)
           : null;

  final _WalletFileLifecycle _lifecycle = _WalletFileLifecycle();
  final String _walletName;
  final Future<LedgerWallet> Function(String walletIdOrName) _connector;
  List<int>? _htlcDbKey;
  LedgerWallet? _wallet;

  /// Shared SDK manager for discovering and opening Ledger devices.
  static final LedgerWalletManager ledgerWalletManager = LedgerWalletManager();

  static Future<LedgerWallet> _connect(String walletIdOrName) async {
    for (final WalletDefinition walletDefinition
        in await ledgerWalletManager.getWalletDefinitions()) {
      if (walletDefinition.walletId == walletIdOrName ||
          walletDefinition.walletName == walletIdOrName) {
        return await ledgerWalletManager.getWallet(walletDefinition)
            as LedgerWallet;
      }
    }
    // LedgerError is an external freezed union from znn_ledger_dart that
    // callers catch explicitly via `on LedgerError`.
    // ignore: only_throw_errors
    throw const LedgerError.connectionError(
      origMessage:
          'Cannot find the hardware device, please connect/unlock the device on which the wallet is initialized',
    );
  }

  /// Connects to the Ledger device [walletId] and writes its encrypted
  /// metadata file secured with [password], refusing invalid or duplicate
  /// (case-insensitive) filenames.
  static Future<LedgerWalletFile> create(
    String walletId,
    String password, {
    String? walletName,
    PlatformCapabilities? capabilities,
    @visibleForTesting Directory? walletDirectory,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsUsbHardwareWallet) {
      throw WalletFileReadException(
        WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
        'Hardware wallets are not yet supported on mobile.',
        walletType: ledgerWalletType,
      );
    }
    final Directory targetDir = walletDirectory ?? znnDefaultWalletDirectory;
    final LedgerWallet wallet = await _connect(walletId);
    try {
      final Address baseAddress = await (await wallet.getAccount())
          .getAddress();
      final String? trimmedName = walletName?.trim();
      final String? effectiveName =
          trimmedName != null && trimmedName.isNotEmpty ? trimmedName : null;

      final WalletNameValidationError? validationError =
          await WalletFile.validateNewWalletName(
            effectiveName,
            walletDirectory: targetDir,
            fallbackFileName: baseAddress.toString(),
          );
      switch (validationError) {
        case WalletNameValidationError.invalidCharacters:
          throw WalletException('Wallet name contains invalid characters');
        case WalletNameValidationError.alreadyExists:
          throw WalletException('A wallet with that name already exists');
        case null:
          break;
      }

      final WalletFileMetadata? existingWallet =
          await WalletFile.findExistingWalletWithBaseAddress(
            baseAddress.toString(),
            walletDirectory: targetDir,
          );
      if (existingWallet != null) {
        throw WalletException(
          'This wallet is already on this computer '
          '(${existingWallet.displayName})',
        );
      }

      final String resolvedName = effectiveName ?? baseAddress.toString();
      final String walletPath = path.join(targetDir.path, resolvedName);
      final List<int> htlcDbKey = WalletFile.generateRandomHtlcDbKey();
      final Map<String, dynamic> wrappedHtlcDbKey =
          await WalletFile.wrapHtlcDbKey(htlcDbKey, password);
      await WalletFile.write(
        walletPath,
        password,
        utf8.encode(resolvedName),
        metadata: <String, dynamic>{
          baseAddressKey: baseAddress.toString(),
          walletTypeKey: ledgerWalletType,
          htlcDbKeyMetadataKey: wrappedHtlcDbKey,
        },
      );
      return LedgerWalletFile._internal(
        walletPath,
        resolvedName,
        htlcDbKey: htlcDbKey,
      );
    } finally {
      await wallet.disconnect();
    }
  }

  /// Decrypts an existing Ledger wallet file at [walletPath] using [password].
  static Future<LedgerWalletFile> decrypt(
    String walletPath,
    String password, {
    PlatformCapabilities? capabilities,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsUsbHardwareWallet) {
      throw WalletFileReadException(
        WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
        'Hardware wallets are not yet supported on mobile.',
        walletPath: walletPath,
        walletType: ledgerWalletType,
      );
    }
    final EncryptedFile encrypted = await WalletFile.read(walletPath);
    return await _decryptFromEncryptedFile(
      walletPath,
      encrypted,
      password,
      capabilities: caps,
    );
  }

  static Future<LedgerWalletFile> _decryptFromEncryptedFile(
    String walletPath,
    EncryptedFile encrypted,
    String password, {
    PlatformCapabilities? capabilities,
  }) async {
    final PerfSpan? decryptSpan = PerfTrace.startAsyncSpan('unlock_decrypt');
    try {
      final PlatformCapabilities caps = capabilities ?? platformCapabilities;
      if (!caps.supportsUsbHardwareWallet) {
        throw WalletFileReadException(
          WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
          'Hardware wallets are not yet supported on mobile.',
          walletPath: walletPath,
          walletType: ledgerWalletType,
        );
      }
      if (encrypted.metadata == null ||
          encrypted.metadata![walletTypeKey] != ledgerWalletType) {
        throw WalletFileReadException(
          WalletFileReadFailureReason.unsupportedWalletType,
          'Wallet type (${encrypted.metadata?[walletTypeKey]}) is not '
          'supported',
          walletPath: walletPath,
          walletType: encrypted.metadata?[walletTypeKey],
        );
      }
      final ({List<int> payload, List<int>? htlcDbKey}) result =
          await WalletFile._decryptPayloadAndHtlcKey(
            encrypted,
            password,
            capabilities: caps,
            walletPath: walletPath,
          );
      return LedgerWalletFile._internal(
        walletPath,
        utf8.decode(result.payload),
        htlcDbKey: result.htlcDbKey,
      );
    } finally {
      decryptSpan?.finish();
    }
  }

  @override
  String get walletType => ledgerWalletType;

  @override
  bool get isOpen => _lifecycle.isOpen;

  @override
  bool get isClosed => _lifecycle.isClosed;

  @override
  bool get isHardwareWallet => true;

  @override
  List<int>? get htlcDbKey => _htlcDbKey;

  @override
  void updateCachedHtlcDbKey(List<int>? key) {
    _htlcDbKey = key != null ? List<int>.unmodifiable(key) : null;
  }

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) {
    return _lifecycle.access<T>(
      openSession: _openSession,
      closeSession: ({required bool isClosing}) => _disconnectWallet(),
      accessSection: accessSection,
    );
  }

  Future<Wallet> _openSession() async {
    _wallet = await _connector(_walletName);
    return _wallet!;
  }

  Future<void> _disconnectWallet() async {
    final LedgerWallet? wallet = _wallet;
    _wallet = null;
    if (wallet != null) {
      try {
        await wallet.disconnect();
      } on Object catch (_) {}
    }
  }

  @override
  Future<void> close() {
    return _lifecycle.close(
      dispose: () async {
        _htlcDbKey = null;
        await _disconnectWallet();
      },
    );
  }
}

sealed class _IsolateDecryptResult {
  const _IsolateDecryptResult();
}

final class _IsolateDecryptSuccess extends _IsolateDecryptResult {
  const _IsolateDecryptSuccess(this.bytes);

  final List<int> bytes;
}

final class _IsolateDecryptWrongPassword extends _IsolateDecryptResult {
  const _IsolateDecryptWrongPassword();
}
