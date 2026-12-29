// Async dart:io operations keep wallet unlock, lock, rekey, and store writes
// non-blocking on the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as p;
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

typedef _PosixOpenNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Int32, ffi.VarArgs<()>);
typedef _PosixOpenDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _PosixFsyncNative = ffi.Int32 Function(ffi.Int32);
typedef _PosixFsyncDart = int Function(int);
typedef _PosixCloseNative = ffi.Int32 Function(ffi.Int32);
typedef _PosixCloseDart = int Function(int);
typedef _PosixErrnoLocationNative = ffi.Pointer<ffi.Int32> Function();
typedef _PosixErrnoLocationDart = ffi.Pointer<ffi.Int32> Function();

/// Returns the POSIX C library symbol that exposes the thread-local `errno`
/// pointer on the active platform (`__error` on Darwin, `__errno` on Android
/// Bionic, and `__errno_location` on glibc/Linux).
@visibleForTesting
String posixErrnoSymbolForPlatform({
  required bool isMacOS,
  required bool isIOS,
  required bool isAndroid,
}) {
  if (isMacOS || isIOS) {
    return '__error';
  }
  if (isAndroid) {
    return '__errno';
  }
  return '__errno_location';
}

final class _PosixDirSyncBindings {
  _PosixDirSyncBindings._()
    : _open = _lib.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open'),
      _fsync = _lib.lookupFunction<_PosixFsyncNative, _PosixFsyncDart>('fsync'),
      _close = _lib.lookupFunction<_PosixCloseNative, _PosixCloseDart>('close'),
      _errnoLocation = _lib
          .lookupFunction<_PosixErrnoLocationNative, _PosixErrnoLocationDart>(
            posixErrnoSymbolForPlatform(
              isMacOS: Platform.isMacOS,
              isIOS: Platform.isIOS,
              isAndroid: Platform.isAndroid,
            ),
          );

  static final ffi.DynamicLibrary _lib = ffi.DynamicLibrary.process();
  static final _PosixDirSyncBindings instance = _PosixDirSyncBindings._();

  static const int _oRdonly = 0;
  static const int _eintr = 4;

  final _PosixOpenDart _open;
  final _PosixFsyncDart _fsync;
  final _PosixCloseDart _close;
  final _PosixErrnoLocationDart _errnoLocation;

  bool syncDirectory(String dirPath) {
    final ffi.Pointer<pkg_ffi.Utf8> cPath = dirPath.toNativeUtf8();
    int fd = -1;
    try {
      do {
        fd = _open(cPath, _oRdonly);
      } while (fd < 0 && _errnoLocation().value == _eintr);
      if (fd < 0) {
        return false;
      }
      int rc;
      do {
        rc = _fsync(fd);
      } while (rc < 0 && _errnoLocation().value == _eintr);
      return rc == 0;
    } finally {
      if (fd >= 0) {
        _close(fd);
      }
      pkg_ffi.calloc.free(cPath);
    }
  }
}

enum _StoreLoadOutcome {
  loadedExisting,
  recoveredFromSibling,
  quarantinedToEmpty,
  freshEmpty,
}

class _DecodedEnvelope {
  const _DecodedEnvelope({
    required this.entries,
    required this.legacyPrefsMigrated,
    this.pendingLegacyLoginKeychainMigration,
    this.clearedBeforeLegacyMigration = false,
    this.deletedLegacyBuckets = const <String>{},
    this.deletedLegacySubKeys = const <String, Set<String>>{},
  });

  final Map<String, Map<String, dynamic>> entries;
  final bool legacyPrefsMigrated;
  final bool? pendingLegacyLoginKeychainMigration;
  final bool clearedBeforeLegacyMigration;
  final Set<String> deletedLegacyBuckets;
  final Map<String, Set<String>> deletedLegacySubKeys;
}

/// Exception thrown when an [EncryptedWalletConnectStore] file fails header
/// validation, Encrypt-then-MAC authentication, or JSON envelope decoding.
class EncryptedWalletConnectStoreCorruptException implements Exception {
  /// Creates an [EncryptedWalletConnectStoreCorruptException].
  const EncryptedWalletConnectStoreCorruptException(this.message);

  /// Human-readable reason (never includes secret material).
  final String message;

  @override
  String toString() => 'EncryptedWalletConnectStoreCorruptException: $message';
}

class _DerivedStoreKeys {
  _DerivedStoreKeys({required this.encKey, required this.macKey});

  factory _DerivedStoreKeys.derive({
    required List<int> masterKey,
    required String normalizedWalletId,
  }) {
    EncryptedWalletConnectStore.validateMasterKey(masterKey);
    final List<int> encContext = utf8.encode(
      'syrius-wc-store-enc-v1|$normalizedWalletId',
    );
    final List<int> macContext = utf8.encode(
      'syrius-wc-store-mac-v1|$normalizedWalletId',
    );
    final Uint8List enc = Uint8List.fromList(
      Hmac(sha256, masterKey).convert(encContext).bytes,
    );
    final Uint8List mac = Uint8List.fromList(
      Hmac(sha256, masterKey).convert(macContext).bytes,
    );
    return _DerivedStoreKeys(encKey: enc, macKey: mac);
  }

  final Uint8List encKey;
  final Uint8List macKey;

  void zeroize() {
    encKey.fillRange(0, encKey.length, 0);
    macKey.fillRange(0, macKey.length, 0);
  }
}

/// Per-wallet encrypted-at-rest [IStore] implementation for WalletConnect
/// metadata and transport keys.
///
/// Encrypts the entire store snapshot into `wc_store_<walletId>.enc` using
/// domain-separated keys derived via `HMAC-SHA256` from the wallet's
/// password-unwrapped 32-byte key (`WalletFile.htlcDbKey` or legacy cipher key)
/// with AES-256-CBC (`HiveAesCipher`, random 128-bit IV) and Encrypt-then-MAC
/// `HMAC-SHA256` authentication bound to the normalized wallet identifier.
class EncryptedWalletConnectStore implements IStore<Map<String, dynamic>> {
  /// Creates an [EncryptedWalletConnectStore] scoped to [walletId] and
  /// encrypted with [encryptionKey].
  EncryptedWalletConnectStore({
    required String walletId,
    required List<int> encryptionKey,
    Directory? cacheDirectory,
    this.allowLegacyPlaintextMigration = false,
    this.quarantineOnCorruptOrWrongKey = true,
    SharedPrefsStores? legacyPrefsStoreOverride,
    Future<bool> Function({required bool reloadPrefs})? legacyScrubberOverride,
    @visibleForTesting this.dirSyncOverride,
  }) : normalizedWalletId = normalizeWalletId(walletId),
       // Public parameter names are intentionally non-underscored.
       // ignore: prefer_initializing_formals
       _cacheDirectory = cacheDirectory,
       // Public parameter names are intentionally non-underscored.
       // ignore: prefer_initializing_formals
       _legacyPrefsStoreOverride = legacyPrefsStoreOverride,
       // Public parameter names are intentionally non-underscored.
       // ignore: prefer_initializing_formals
       _legacyScrubberOverride = legacyScrubberOverride,
       _keys = _DerivedStoreKeys.derive(
         masterKey: encryptionKey,
         normalizedWalletId: normalizeWalletId(walletId),
       );

  static final List<int> _magicBytes = ascii.encode('SYRWC01\x00');
  static const int _envelopeVersion = 1;
  static const int _hmacLength = 32;
  static const int _minCiphertextWithIvLength = 32; // 16-byte IV + 1 AES block
  static const int _maxQuarantineRecoveryCandidates = 10;
  static int _tmpCounter = 0;

  static const String _fallbackFlagUnprefixedKey = 'secure_store_fallback_mode';
  static const String _pendingCleanupUnprefixedKey =
      'secure_store_pending_fallback_cleanup';

  /// Normalized filesystem-safe wallet identifier for this store.
  final String normalizedWalletId;

  /// Whether [init] may import and scrub pre-upgrade plaintext `wc@2:core:*`
  /// entries from `SharedPreferences` into this wallet's encrypted store.
  final bool allowLegacyPlaintextMigration;

  /// Whether an unreadable or wrong-key `.enc` file should be quarantined to
  /// `.corrupt.<timestamp>` (after probing existing `.corrupt.*` siblings for
  /// a matching key) instead of failing open/init permanently.
  final bool quarantineOnCorruptOrWrongKey;

  final Directory? _cacheDirectory;
  final SharedPrefsStores? _legacyPrefsStoreOverride;
  final Future<bool> Function({required bool reloadPrefs})?
  _legacyScrubberOverride;

  /// Test hook overriding parent-directory durability `fsync`.
  @visibleForTesting
  final bool Function(Directory dir)? dirSyncOverride;
  final Logger _logger = Logger('EncryptedWalletConnectStore');
  final Mutex _mutex = Mutex();
  final Map<String, Map<String, dynamic>> _map =
      <String, Map<String, dynamic>>{};
  final ValueNotifier<bool> _hasPendingLegacyPlaintextCleanup =
      ValueNotifier<bool>(false);

  _DerivedStoreKeys? _keys;
  bool _initialized = false;
  bool _closed = false;
  bool _legacyPrefsMigrated = false;
  bool? _pendingLegacyLoginKeychainMigration = false;
  bool _clearedBeforeLegacyMigration = false;
  final Set<String> _deletedLegacyBuckets = <String>{};
  final Map<String, Set<String>> _deletedLegacySubKeys =
      <String, Set<String>>{};
  bool _rekeyInProgress = false;
  Completer<void>? _rekeyGate;

  /// Validates that [masterKey] is a 32-byte array of unsigned byte values.
  static void validateMasterKey(List<int> masterKey) {
    if (masterKey.length != 32 || masterKey.any((int b) => b < 0 || b > 255)) {
      throw ArgumentError.value(
        masterKey,
        'masterKey',
        'WalletConnect store master key must contain exactly 32 bytes',
      );
    }
  }

  /// Normalizes [walletId] (typically the wallet base address) into a safe
  /// lowercase filename token matching `HtlcSwapLocalStorageApi`.
  static String normalizeWalletId(String walletId) {
    final String safe = walletId.trim().toLowerCase().replaceAll(
      RegExp('[^a-z0-9_-]'),
      '_',
    );
    if (safe.isEmpty) {
      throw ArgumentError.value(
        walletId,
        'walletId',
        'Wallet identifier must not be empty',
      );
    }
    return safe;
  }

  static Directory? _tryResolveCacheDirectory(Directory? cacheDirectory) {
    if (cacheDirectory != null) {
      return cacheDirectory;
    }
    try {
      return znnDefaultPaths.cache;
    } on Object {
      return null;
    }
  }

  /// Computes the encrypted WalletConnect store file path for [walletId].
  static File storeFileForWallet(String walletId, {Directory? cacheDirectory}) {
    final String safeId = normalizeWalletId(walletId);
    final Directory dir = cacheDirectory ?? znnDefaultPaths.cache;
    return File(p.join(dir.path, 'wc_store_$safeId.enc'));
  }

  /// Deletes the encrypted WalletConnect store file (plus any `.rekey-backup`
  /// and `.corrupt.*` siblings) for [walletId].
  ///
  /// When [throwOnDeleteFailure] is `true`, propagates any
  /// [FileSystemException] that leaves an existing file behind instead of
  /// suppressing it (already-absent files still succeed).
  static Future<void> deleteStoreForWallet(
    String walletId, {
    Directory? cacheDirectory,
    bool throwOnDeleteFailure = false,
    Future<void> Function(File file)? deleteFileOverride,
  }) async {
    final Directory? resolvedDir = _tryResolveCacheDirectory(cacheDirectory);
    if (resolvedDir == null) {
      return;
    }
    final File primary = storeFileForWallet(
      walletId,
      cacheDirectory: resolvedDir,
    );
    await _deleteFileIfExists(
      primary,
      throwOnError: throwOnDeleteFailure,
      deleteFileOverride: deleteFileOverride,
    );
    await _deleteFileIfExists(
      File('${primary.path}.rekey-backup'),
      throwOnError: throwOnDeleteFailure,
      deleteFileOverride: deleteFileOverride,
    );

    final Directory parent = primary.parent;
    if (!throwOnDeleteFailure && !await parent.exists()) {
      return;
    }
    final String baseName = p.basename(primary.path);
    final String corruptPrefix = '$baseName.corrupt.';
    final String tmpPrefix = '$baseName.tmp.';
    try {
      await for (final FileSystemEntity entity in parent.list()) {
        if (entity is! File) {
          continue;
        }
        final String name = p.basename(entity.path);
        if (name.startsWith(corruptPrefix) || name.startsWith(tmpPrefix)) {
          await _deleteFileIfExists(
            entity,
            throwOnError: throwOnDeleteFailure,
            deleteFileOverride: deleteFileOverride,
          );
        }
      }
    } on FileSystemException catch (error) {
      if (throwOnDeleteFailure && !_isPathAbsentError(error)) {
        rethrow;
      }
    }
  }

  /// Deletes all per-wallet encrypted WalletConnect store files in
  /// [cacheDirectory] (used during full wallet/cache resets when no wallets
  /// remain) and scrubs any leftover legacy `wc@2:core:*` keys from
  /// `SharedPreferences`.
  ///
  /// When [throwOnDeleteFailure] is `true`, propagates unexpected
  /// [FileSystemException]s from directory enumeration or file deletion while
  /// treating already-absent directories and files as successful cleanup.
  ///
  /// Returns `true` only when legacy plaintext `SharedPreferences` cleanup also
  /// succeeded (retrying once with refreshed preferences if needed).
  static Future<bool> deleteAllWalletStores({
    Directory? cacheDirectory,
    bool throwOnDeleteFailure = false,
    SharedPrefsStores? legacyPrefsStoreOverride,
    Future<bool> Function({required bool reloadPrefs})? legacyScrubberOverride,
    Future<void> Function(File file)? deleteFileOverride,
  }) async {
    final Directory? dir = _tryResolveCacheDirectory(cacheDirectory);
    if (dir != null && (throwOnDeleteFailure || await dir.exists())) {
      try {
        await for (final FileSystemEntity entity in dir.list()) {
          if (entity is! File) {
            continue;
          }
          final String name = p.basename(entity.path);
          if (name.startsWith('wc_store_') &&
              (name.endsWith('.enc') ||
                  name.contains('.enc.rekey-backup') ||
                  name.contains('.enc.corrupt.') ||
                  name.contains('.enc.tmp.'))) {
            await _deleteFileIfExists(
              entity,
              throwOnError: throwOnDeleteFailure,
              deleteFileOverride: deleteFileOverride,
            );
          }
        }
        _syncContainingDirectory(dir);
      } on FileSystemException catch (error) {
        if (throwOnDeleteFailure && !_isPathAbsentError(error)) {
          rethrow;
        }
      }
    }
    Future<bool> runScrub({required bool reloadPrefs}) =>
        legacyScrubberOverride != null
        ? legacyScrubberOverride(reloadPrefs: reloadPrefs)
        : scrubLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefsStoreOverride,
            reloadPrefs: reloadPrefs,
          );
    bool scrubbed = await runScrub(reloadPrefs: false);
    if (!scrubbed) {
      scrubbed = await runScrub(reloadPrefs: true);
    }
    if (!scrubbed) {
      Logger('EncryptedWalletConnectStore').warning(
        'Legacy plaintext WalletConnect SharedPreferences cleanup failed '
        'during full store wipe; cleanup remains pending',
      );
    }
    return scrubbed;
  }

  static Future<bool?> _tryHasLegacyPlaintextSharedPreferences({
    SharedPrefsStores? legacyPrefsStoreOverride,
    bool reloadPrefs = false,
  }) async {
    try {
      final SharedPrefsStores store =
          legacyPrefsStoreOverride ?? SharedPrefsStores();
      await store.init();
      if (store.memoryStore) {
        return store.map.keys.any(
          (String k) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
        );
      }
      if (reloadPrefs) {
        await store.prefs.reload();
      }
      return store.prefs.getKeys().any(
        (String k) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
      );
    } on Object {
      return null;
    }
  }

  /// Returns whether `SharedPreferences` currently contains any legacy
  /// `wc@2:core:*` WalletConnect entries.
  static Future<bool> hasLegacyPlaintextSharedPreferences({
    SharedPrefsStores? legacyPrefsStoreOverride,
    bool reloadPrefs = false,
  }) async =>
      await _tryHasLegacyPlaintextSharedPreferences(
        legacyPrefsStoreOverride: legacyPrefsStoreOverride,
        reloadPrefs: reloadPrefs,
      ) ??
      false;

  /// Removes all legacy `wc@2:core:*` plaintext keys from `SharedPreferences`.
  ///
  /// When [reloadPrefs] is `true`, reloads the underlying `SharedPreferences`
  /// cache before enumerating and removing keys.
  static Future<bool> scrubLegacyPlaintextSharedPreferences({
    SharedPrefsStores? legacyPrefsStoreOverride,
    bool reloadPrefs = false,
  }) async {
    try {
      final SharedPrefsStores store =
          legacyPrefsStoreOverride ?? SharedPrefsStores();
      await store.init();
      if (store.memoryStore) {
        store.map.removeWhere(
          (String k, _) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
        );
        return true;
      }
      if (reloadPrefs) {
        await store.prefs.reload();
      }
      final List<String> wcKeys = store.prefs
          .getKeys()
          .where((String k) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX))
          .toList();
      bool allRemoved = true;
      for (final String key in wcKeys) {
        final bool removed = await store.prefs.remove(key);
        if (!removed) {
          allRemoved = false;
        }
        store.map.remove(key);
      }
      return allRemoved;
    } on Object {
      return false;
    }
  }

  static bool _isPathAbsentError(FileSystemException error) {
    final int? code = error.osError?.errorCode;
    // POSIX ENOENT (2) and Windows ERROR_FILE_NOT_FOUND (2) /
    // ERROR_PATH_NOT_FOUND (3).
    return code == 2 || (Platform.isWindows && code == 3);
  }

  static Future<void> _deleteFileIfExists(
    File file, {
    bool throwOnError = false,
    Future<void> Function(File file)? deleteFileOverride,
  }) async {
    try {
      if (deleteFileOverride != null) {
        await deleteFileOverride(file);
        return;
      }
      if (throwOnError) {
        // Attempt deletion directly instead of pre-checking `file.exists()`,
        // which maps permission/lookup errors (e.g. EACCES on mode 0400 dirs)
        // to `false` on POSIX platforms.
        await file.delete();
        return;
      }
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException catch (error) {
      if (_isPathAbsentError(error)) {
        return;
      }
      if (throwOnError) {
        rethrow;
      }
    }
  }

  /// Backing encrypted file on disk for this wallet.
  File get storeFile =>
      storeFileForWallet(normalizedWalletId, cacheDirectory: _cacheDirectory);

  /// Temporary 2-phase rekey backup file (`*.enc.rekey-backup`).
  @visibleForTesting
  File get rekeyBackupFile => _rekeyBackupFile;

  File get _rekeyBackupFile => File('${storeFile.path}.rekey-backup');

  /// Whether [init] has completed and [close] has not yet been called.
  bool get isInitialized => _initialized && !_closed;

  /// Whether [close] has zeroized this store's in-memory keys and entries.
  bool get isClosed => _closed;

  /// Whether a 2-phase [beginRekey] transaction is currently open on this
  /// store.
  bool get isRekeyInProgress => _rekeyInProgress;

  /// Whether legacy plaintext `wc@2:core:*` entries in `SharedPreferences`
  /// failed to scrub after a verified encrypted migration and remain pending
  /// retry.
  bool get hasPendingLegacyPlaintextCleanup =>
      _hasPendingLegacyPlaintextCleanup.value;

  /// Reactive listenable for [hasPendingLegacyPlaintextCleanup].
  ValueListenable<bool> get hasPendingLegacyPlaintextCleanupListenable =>
      _hasPendingLegacyPlaintextCleanup;

  bool _hasSessionsOrPairingsIn(Map<String, Map<String, dynamic>> snapshot) {
    final Map<String, dynamic>? sessions =
        snapshot[_addPrefix('0.3//session')];
    final Map<String, dynamic>? pairings =
        snapshot[_addPrefix('0.3//pairing')];
    return (sessions != null && sessions.isNotEmpty) ||
        (pairings != null && pairings.isNotEmpty);
  }

  /// Whether this store still requires a one-time legacy macOS login-Keychain
  /// transport key import (for example when pre-upgrade sessions/pairings were
  /// migrated from `SharedPreferences` without `0.3//keychain`, even if Reown
  /// subsequently wrote a fresh `CLIENT_SEED` after a canceled prompt).
  bool get hasPendingLegacyLoginKeychainMigration {
    if (_closed || !_initialized || !allowLegacyPlaintextMigration) {
      return false;
    }
    if (!_hasSessionsOrPairingsIn(_map)) {
      return false;
    }
    final bool? explicit = _pendingLegacyLoginKeychainMigration;
    if (explicit != null) {
      return explicit;
    }
    // Backward-compatibility heuristic for older encrypted snapshots that
    // predate the explicit `pendingLegacyLoginKeychainMigration` envelope
    // field.
    final Map<String, dynamic>? keyChain = _map[_addPrefix('0.3//keychain')];
    return keyChain == null || keyChain.isEmpty;
  }

  /// Drops any migrated WalletConnect sessions and pairings that have no
  /// corresponding transport key in this store's `0.3//keychain` bucket and
  /// marks legacy macOS login-Keychain migration complete.
  ///
  /// Used when a user explicitly denies the one-time legacy macOS login
  /// Keychain import prompt so unusable keyless sessions/pairings are cleared
  /// cleanly and the prompt does not repeat on every subsequent unlock, while
  /// preserving any sessions/pairings that already have local transport keys.
  Future<
    ({
      bool persisted,
      Set<String> droppedSessionTopics,
      Set<String> droppedPairingTopics,
    })
  >
  discardKeylessLegacySessionsAndPairings() =>
      _protectWhenNoRekeyActive(() async {
        if (_closed || !_initialized) {
          return (
            persisted: false,
            droppedSessionTopics: const <String>{},
            droppedPairingTopics: const <String>{},
          );
        }
        final _DerivedStoreKeys activeKeys = _requireKeys();
        final Map<String, Map<String, dynamic>> next =
            <String, Map<String, dynamic>>{
              for (final MapEntry<String, Map<String, dynamic>> e
                  in _map.entries)
                e.key: _deepCloneJsonMap(e.value),
            };
        final Map<String, dynamic>? keyChain =
            next[_addPrefix('0.3//keychain')];
        final Set<String> availableKeys = keyChain != null
            ? (keyChain.keys.toSet()..remove('CLIENT_SEED'))
            : const <String>{};
        final bool trackLegacyDeletions =
            allowLegacyPlaintextMigration && !_legacyPrefsMigrated;
        final Map<String, Set<String>> nextDeletedSubKeys =
            _cloneDeletedSubKeys();

        final Set<String> droppedSessions = <String>{};
        final String sessionBucketKey = _addPrefix('0.3//session');
        final Map<String, dynamic>? sessions = next[sessionBucketKey];
        if (sessions != null) {
          for (final String topic in sessions.keys.toList()) {
            if (!availableKeys.contains(topic)) {
              sessions.remove(topic);
              droppedSessions.add(topic);
            }
          }
          if (sessions.isEmpty) {
            next.remove(sessionBucketKey);
          }
          if (trackLegacyDeletions && droppedSessions.isNotEmpty) {
            nextDeletedSubKeys
                .putIfAbsent(sessionBucketKey, () => <String>{})
                .addAll(droppedSessions);
          }
        }

        final Set<String> droppedPairings = <String>{};
        final String pairingBucketKey = _addPrefix('0.3//pairing');
        final Map<String, dynamic>? pairings = next[pairingBucketKey];
        if (pairings != null) {
          for (final String topic in pairings.keys.toList()) {
            if (!availableKeys.contains(topic)) {
              pairings.remove(topic);
              droppedPairings.add(topic);
            }
          }
          if (pairings.isEmpty) {
            next.remove(pairingBucketKey);
          }
          if (trackLegacyDeletions && droppedPairings.isNotEmpty) {
            nextDeletedSubKeys
                .putIfAbsent(pairingBucketKey, () => <String>{})
                .addAll(droppedPairings);
          }
        }

        bool renamed = false;
        try {
          await _writeEncryptedSnapshotAtomically(
            storeFile,
            next,
            activeKeys,
            legacyPrefsMigrated: _legacyPrefsMigrated,
            pendingLegacyLoginKeychainMigration: false,
            clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
            deletedLegacyBuckets: _deletedLegacyBuckets,
            deletedLegacySubKeys: nextDeletedSubKeys,
            requireDirectorySync: true,
            onRenamed: () => renamed = true,
          );
          final _DecodedEnvelope verified = await _readAndDecryptFile(
            storeFile,
            activeKeys,
          );
          _applyDecodedEnvelopeLocked(verified);
          return (
            persisted: true,
            droppedSessionTopics: droppedSessions,
            droppedPairingTopics: droppedPairings,
          );
        } on Object catch (error) {
          if (renamed) {
            // The replacement snapshot without keyless topics is already on
            // disk; fail closed so neither `_map` nor cached Reown stores can
            // resurrect dropped topics via a subsequent write before reopen.
            _closeLocked();
          }
          _logger.warning(
            renamed
                ? 'Post-rename verification/sync failed during keyless legacy '
                      'session/pairing cleanup (${error.runtimeType}); closed '
                      'store to recover cleanly on next unlock'
                : 'Failed persisting keyless legacy session/pairing cleanup '
                      'after user declined legacy login Keychain import '
                      '(${error.runtimeType})',
          );
          return (
            persisted: false,
            droppedSessionTopics: const <String>{},
            droppedPairingTopics: const <String>{},
          );
        }
      });

  /// Marks the one-time legacy macOS login-Keychain migration complete once
  /// confirmed unneeded (for example when the legacy login Keychain holds no
  /// WalletConnect buckets or Data Protection Keychain is entitled).
  Future<void> markLegacyLoginKeychainMigrationComplete() =>
      _protectWhenNoRekeyActive(() async {
        if (_closed ||
            !_initialized ||
            _pendingLegacyLoginKeychainMigration == false) {
          return;
        }
        _pendingLegacyLoginKeychainMigration = false;
        if (await storeFile.exists()) {
          try {
            await _writeEncryptedSnapshotAtomically(
              storeFile,
              _map,
              _requireKeys(),
              legacyPrefsMigrated: _legacyPrefsMigrated,
              pendingLegacyLoginKeychainMigration: false,
              clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
              deletedLegacyBuckets: _deletedLegacyBuckets,
              deletedLegacySubKeys: _deletedLegacySubKeys,
            );
          } on Object {
            // Best-effort flag clear; next snapshot persists false.
          }
        }
      });

  /// Durably imports legacy OS keychain buckets (such as `0.3//keychain` and
  /// `keychain` from an upgraded unsigned macOS install's legacy login
  /// Keychain) into this encrypted store with directory `fsync` and read-back
  /// verification before callers remove legacy copies.
  ///
  /// Any sub-keys listed in [excludedKeyChainSubKeys] or already recorded as
  /// deleted in the persisted fallback flag (`deletedSubKeys`, `deletedKeys`,
  /// `clearedAll`) are omitted from incoming buckets unless explicitly
  /// recreated in the current store.
  Future<bool> importLegacyOsKeychainBuckets(
    Map<String, Map<String, dynamic>> buckets, {
    Set<String> excludedKeyChainSubKeys = const <String>{},
    bool markMigrationComplete = true,
  }) => _protectWhenNoRekeyActive(() async {
    if (_closed || !_initialized || buckets.isEmpty) {
      return false;
    }
    final _DerivedStoreKeys activeKeys = _requireKeys();
    final Map<String, Map<String, dynamic>> next =
        <String, Map<String, dynamic>>{
          for (final MapEntry<String, Map<String, dynamic>> e in _map.entries)
            e.key: _deepCloneJsonMap(e.value),
        };
    final String prefixedFlagKey = _addPrefix(_fallbackFlagUnprefixedKey);
    final Map<String, dynamic>? existingFlag = next[prefixedFlagKey];
    final bool fallbackClearedAll = existingFlag?['clearedAll'] == true;
    final Set<String> fallbackDeletedKeys = <String>{};
    final Object? rawDeletedKeys = existingFlag?['deletedKeys'];
    if (rawDeletedKeys is List<dynamic>) {
      for (final Object? item in rawDeletedKeys) {
        if (item is String && item.isNotEmpty) {
          fallbackDeletedKeys.add(item);
        }
      }
    }
    final Map<String, Set<String>> fallbackDeletedSubKeys =
        <String, Set<String>>{};
    final Object? rawDeletedSubKeys = existingFlag?['deletedSubKeys'];
    if (rawDeletedSubKeys is Map<String, dynamic>) {
      for (final MapEntry<String, dynamic> e in rawDeletedSubKeys.entries) {
        final Object? rawList = e.value;
        if (rawList is List<dynamic>) {
          final Set<String> keys = <String>{};
          for (final Object? item in rawList) {
            if (item is String && item.isNotEmpty) {
              keys.add(item);
            }
          }
          if (keys.isNotEmpty) {
            fallbackDeletedSubKeys[e.key] = keys;
          }
        }
      }
    }

    const String keyChainBucketKey =
        '${StoreVersions.VERSION_KEYCHAIN}//'
        '${StoreVersions.CONTEXT_KEYCHAIN}';
    final Set<String> importedUnprefixedKeys = <String>{};
    for (final MapEntry<String, Map<String, dynamic>> entry
        in buckets.entries) {
      final String unprefixed = entry.key.startsWith(storagePrefix)
          ? entry.key.substring(storagePrefix.length)
          : entry.key;
      final String prefixed = _addPrefix(unprefixed);
      final Map<String, dynamic>? existing = next[prefixed];
      if ((fallbackClearedAll || fallbackDeletedKeys.contains(unprefixed)) &&
          unprefixed != StoreVersions.CONTEXT_KEYCHAIN) {
        if (existing != null) {
          importedUnprefixedKeys.add(unprefixed);
        }
        continue;
      }
      final Map<String, dynamic> incoming = _deepCloneJsonMap(entry.value);
      final Set<String>? flagDeletedForBucket =
          fallbackDeletedSubKeys[unprefixed];
      if (flagDeletedForBucket != null && flagDeletedForBucket.isNotEmpty) {
        incoming.removeWhere(
          (String k, _) => flagDeletedForBucket.contains(k),
        );
      }
      if (unprefixed == keyChainBucketKey &&
          excludedKeyChainSubKeys.isNotEmpty) {
        incoming.removeWhere(
          (String k, _) => excludedKeyChainSubKeys.contains(k),
        );
      }
      if (existing != null) {
        // Restore legacy transport keys (and original CLIENT_SEED if present
        // in the legacy keychain) while retaining any newly created topics.
        final Map<String, dynamic> merged = <String, dynamic>{
          ...incoming,
          ...existing,
        };
        if (unprefixed == keyChainBucketKey &&
            incoming.containsKey('CLIENT_SEED')) {
          merged['CLIENT_SEED'] = incoming['CLIENT_SEED'];
        }
        next[prefixed] = merged;
        importedUnprefixedKeys.add(unprefixed);
      } else if (incoming.isNotEmpty) {
        next[prefixed] = incoming;
        importedUnprefixedKeys.add(unprefixed);
      }
    }
    if (importedUnprefixedKeys.contains(keyChainBucketKey) &&
        !next.containsKey(_addPrefix(StoreVersions.CONTEXT_KEYCHAIN))) {
      next[_addPrefix(StoreVersions.CONTEXT_KEYCHAIN)] = <String, dynamic>{
        'version': StoreVersions.VERSION_KEYCHAIN,
      };
      importedUnprefixedKeys.add(StoreVersions.CONTEXT_KEYCHAIN);
    }
    final Set<String> mergedKeys = <String>{...importedUnprefixedKeys};
    final Object? rawKeys = existingFlag?['keys'];
    if (rawKeys is List<dynamic>) {
      for (final Object? item in rawKeys) {
        if (item is String &&
            item.isNotEmpty &&
            item != _fallbackFlagUnprefixedKey &&
            item != _pendingCleanupUnprefixedKey) {
          mergedKeys.add(item);
        }
      }
    }
    final List<String> sortedKeys = mergedKeys.toList()..sort();
    next[prefixedFlagKey] = <String, dynamic>{
      ...?existingFlag,
      'enabled': true,
      'authoritative': false,
      'keys': sortedKeys,
    };
    try {
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        next,
        activeKeys,
        legacyPrefsMigrated: _legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration: !markMigrationComplete,
        clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
        deletedLegacyBuckets: _deletedLegacyBuckets,
        deletedLegacySubKeys: _deletedLegacySubKeys,
        requireDirectorySync: true,
      );
      final _DecodedEnvelope verified = await _readAndDecryptFile(
        storeFile,
        activeKeys,
      );
      _applyDecodedEnvelopeLocked(verified);
      return true;
    } on Object catch (error) {
      _logger.warning(
        'Failed durable import of legacy macOS login Keychain buckets '
        '(${error.runtimeType})',
      );
      return false;
    }
  });

  /// Retries legacy `SharedPreferences` migration (if previously blocked by a
  /// preferences read/durability failure) and scrubs plaintext `wc@2:core:*`
  /// entries from refreshed `SharedPreferences` only after parent-directory
  /// durability is confirmed.
  ///
  /// Waits for any active 2-phase [beginRekey] transaction to commit or roll
  /// back before importing preferences so plaintext originals are never
  /// migrated under an uncommitted key and lost on rollback.
  Future<bool> retryLegacyPlaintextCleanup() =>
      _protectWhenNoRekeyActive(() async {
        if (_closed || !_initialized) {
          return !_hasPendingLegacyPlaintextCleanup.value &&
              (!allowLegacyPlaintextMigration || _legacyPrefsMigrated);
        }
        if (allowLegacyPlaintextMigration && !_legacyPrefsMigrated) {
          await _migrateFromLegacyPlaintextPrefsLocked(
            _requireKeys(),
            mergeIntoExisting: _map.isNotEmpty || await storeFile.exists(),
            reloadPrefs: true,
          );
          return _legacyPrefsMigrated &&
              !_hasPendingLegacyPlaintextCleanup.value;
        }
        if (!_legacyPrefsMigrated && !_hasPendingLegacyPlaintextCleanup.value) {
          return true;
        }
        if (!await _ensureEncryptedStoreDirectoryDurableLocked()) {
          _hasPendingLegacyPlaintextCleanup.value = true;
          return false;
        }
        final bool scrubbed = await _scrubLegacyPrefsWithRetryLocked(
          prefsStore: _legacyPrefsStoreOverride,
          forceReloadFirst: true,
        );
        _hasPendingLegacyPlaintextCleanup.value = !scrubbed;
        if (scrubbed) {
          _logger.info(
            'Completed pending legacy plaintext WalletConnect '
            'SharedPreferences cleanup',
          );
        } else {
          _logger.warning(
            'Retry of legacy plaintext WalletConnect SharedPreferences cleanup '
            'failed; cleanup remains pending',
          );
        }
        return scrubbed;
      });

  @override
  Map<String, Map<String, dynamic>> get map => _map;

  @override
  List<String> get keys => _map.keys.toList();

  @override
  List<Map<String, dynamic>> get values => _map.values.toList();

  @override
  String get storagePrefix => ReownConstants.CORE_STORAGE_PREFIX;

  @override
  Future<void> init() => _mutex.protect(_initLocked);

  Future<void> _initLocked() async {
    if (_closed) {
      throw StateError('EncryptedWalletConnectStore has been closed');
    }
    if (_initialized) {
      return;
    }

    final _DerivedStoreKeys activeKeys = _requireKeys();
    final File primary = storeFile;
    final File backup = _rekeyBackupFile;
    await primary.parent.create(recursive: true);

    final bool primaryExists = await primary.exists();
    final bool backupExists = await backup.exists();

    final _StoreLoadOutcome outcome;
    if (primaryExists || backupExists) {
      outcome = await _loadExistingFilesLocked(
        primary: primary,
        backup: backup,
        primaryExists: primaryExists,
        backupExists: backupExists,
        activeKeys: activeKeys,
      );
    } else if (await _probeAndRecoverCorruptSiblingLocked(
      primary,
      activeKeys,
    )) {
      outcome = _StoreLoadOutcome.recoveredFromSibling;
    } else {
      outcome = _StoreLoadOutcome.freshEmpty;
    }

    if (allowLegacyPlaintextMigration) {
      switch (outcome) {
        case _StoreLoadOutcome.freshEmpty:
        case _StoreLoadOutcome.quarantinedToEmpty:
          await _migrateFromLegacyPlaintextPrefsLocked(activeKeys);
        case _StoreLoadOutcome.loadedExisting:
        case _StoreLoadOutcome.recoveredFromSibling:
          if (_legacyPrefsMigrated) {
            await _finishPendingLegacyScrubIfPresentLocked();
          } else {
            await _migrateFromLegacyPlaintextPrefsLocked(
              activeKeys,
              mergeIntoExisting: true,
            );
          }
      }
    }

    _initialized = true;
  }

  Future<bool> _ensureEncryptedStoreDirectoryDurableLocked() async {
    if (!await storeFile.exists()) {
      return true;
    }
    try {
      syncContainingDirectory(
        storeFile.parent,
        throwOnError: true,
        dirSyncOverride: dirSyncOverride,
      );
      return true;
    } on Object catch (error) {
      _logger.warning(
        'Parent directory fsync failed before resuming legacy WalletConnect '
        'SharedPreferences scrub (${error.runtimeType}); deferring scrub',
      );
      return false;
    }
  }

  Future<void> _finishPendingLegacyScrubIfPresentLocked() async {
    final bool? hasRemaining = await _tryHasLegacyPlaintextSharedPreferences(
      legacyPrefsStoreOverride: _legacyPrefsStoreOverride,
      reloadPrefs: true,
    );
    if (hasRemaining == false && _legacyScrubberOverride == null) {
      _hasPendingLegacyPlaintextCleanup.value = false;
      return;
    }
    if (!await _ensureEncryptedStoreDirectoryDurableLocked()) {
      _hasPendingLegacyPlaintextCleanup.value = true;
      return;
    }
    final bool scrubbed = await _scrubLegacyPrefsWithRetryLocked(
      prefsStore: _legacyPrefsStoreOverride,
    );
    _hasPendingLegacyPlaintextCleanup.value = !scrubbed;
    if (scrubbed) {
      _logger.info(
        'Finished scrubbing remaining legacy plaintext WalletConnect '
        'SharedPreferences entries',
      );
    } else {
      _logger.warning(
        'Failed to scrub remaining legacy plaintext WalletConnect '
        'SharedPreferences entries; cleanup remains pending',
      );
    }
  }

  Future<bool> _scrubLegacyPrefsWithRetryLocked({
    SharedPrefsStores? prefsStore,
    bool forceReloadFirst = false,
  }) async {
    Future<bool> attempt({required bool reloadPrefs}) =>
        _legacyScrubberOverride != null
        ? _legacyScrubberOverride(reloadPrefs: reloadPrefs)
        : scrubLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: prefsStore ?? _legacyPrefsStoreOverride,
            reloadPrefs: reloadPrefs,
          );
    bool scrubbed = await attempt(reloadPrefs: forceReloadFirst);
    if (!scrubbed && !forceReloadFirst) {
      scrubbed = await attempt(reloadPrefs: true);
    }
    return scrubbed;
  }

  void _applyDecodedEnvelopeLocked(_DecodedEnvelope decoded) {
    _map
      ..clear()
      ..addAll(decoded.entries);
    _legacyPrefsMigrated = decoded.legacyPrefsMigrated;
    _pendingLegacyLoginKeychainMigration =
        decoded.pendingLegacyLoginKeychainMigration;
    _clearedBeforeLegacyMigration = decoded.clearedBeforeLegacyMigration;
    _deletedLegacyBuckets
      ..clear()
      ..addAll(decoded.deletedLegacyBuckets);
    _deletedLegacySubKeys
      ..clear()
      ..addAll(<String, Set<String>>{
        for (final MapEntry<String, Set<String>> e
            in decoded.deletedLegacySubKeys.entries)
          e.key: Set<String>.from(e.value),
      });
  }

  void _clearInMemoryEnvelopeStateLocked() {
    _map.clear();
    _legacyPrefsMigrated = false;
    _pendingLegacyLoginKeychainMigration = false;
    _clearedBeforeLegacyMigration = false;
    _deletedLegacyBuckets.clear();
    _deletedLegacySubKeys.clear();
  }

  Future<_StoreLoadOutcome> _loadExistingFilesLocked({
    required File primary,
    required File backup,
    required bool primaryExists,
    required bool backupExists,
    required _DerivedStoreKeys activeKeys,
  }) async {
    if (primaryExists) {
      try {
        final _DecodedEnvelope decoded = await _readAndDecryptFile(
          primary,
          activeKeys,
        );
        _applyDecodedEnvelopeLocked(decoded);
        if (backupExists) {
          // Primary decrypted under current key; retire leftover rekey backup.
          await _deleteFileIfExists(backup);
        }
        return _StoreLoadOutcome.loadedExisting;
      } on EncryptedWalletConnectStoreCorruptException catch (primaryError) {
        if (backupExists) {
          try {
            final _DecodedEnvelope fromBackup = await _readAndDecryptFile(
              backup,
              activeKeys,
            );
            await _writeEncryptedSnapshotAtomically(
              primary,
              fromBackup.entries,
              activeKeys,
              legacyPrefsMigrated: fromBackup.legacyPrefsMigrated,
              pendingLegacyLoginKeychainMigration:
                  fromBackup.pendingLegacyLoginKeychainMigration,
              clearedBeforeLegacyMigration:
                  fromBackup.clearedBeforeLegacyMigration,
              deletedLegacyBuckets: fromBackup.deletedLegacyBuckets,
              deletedLegacySubKeys: fromBackup.deletedLegacySubKeys,
            );
            await _deleteFileIfExists(backup);
            _applyDecodedEnvelopeLocked(fromBackup);
            return _StoreLoadOutcome.loadedExisting;
          } on EncryptedWalletConnectStoreCorruptException {
            // Fall through to quarantine handling below while leaving backup
            // untouched.
          }
        }
        if (!quarantineOnCorruptOrWrongKey) {
          rethrow;
        }
        return await _quarantineAndRecoverOrResetLocked(
          primary,
          activeKeys,
          primaryError,
        );
      }
    }

    // Only backupExists is true (interrupted rekey rollback).
    try {
      final _DecodedEnvelope fromBackup = await _readAndDecryptFile(
        backup,
        activeKeys,
      );
      await _writeEncryptedSnapshotAtomically(
        primary,
        fromBackup.entries,
        activeKeys,
        legacyPrefsMigrated: fromBackup.legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration:
            fromBackup.pendingLegacyLoginKeychainMigration,
        clearedBeforeLegacyMigration: fromBackup.clearedBeforeLegacyMigration,
        deletedLegacyBuckets: fromBackup.deletedLegacyBuckets,
        deletedLegacySubKeys: fromBackup.deletedLegacySubKeys,
      );
      await _deleteFileIfExists(backup);
      _applyDecodedEnvelopeLocked(fromBackup);
      return _StoreLoadOutcome.loadedExisting;
    } on EncryptedWalletConnectStoreCorruptException {
      if (!quarantineOnCorruptOrWrongKey) {
        rethrow;
      }
      if (await _probeAndRecoverCorruptSiblingLocked(primary, activeKeys)) {
        return _StoreLoadOutcome.recoveredFromSibling;
      }
      _logger.warning(
        'Encrypted WalletConnect rekey backup could not be opened with active '
        'wallet key; preserving backup and starting fresh store',
      );
      _clearInMemoryEnvelopeStateLocked();
      return _StoreLoadOutcome.quarantinedToEmpty;
    }
  }

  Future<_StoreLoadOutcome> _quarantineAndRecoverOrResetLocked(
    File primary,
    _DerivedStoreKeys activeKeys,
    EncryptedWalletConnectStoreCorruptException reason,
  ) async {
    final int micros = DateTime.now().microsecondsSinceEpoch;
    final File quarantined = File(
      '${primary.path}.corrupt.$micros.${_tmpCounter++}',
    );
    await primary.rename(quarantined.path);
    _syncContainingDirectory(primary.parent);

    if (await _probeAndRecoverCorruptSiblingLocked(
      primary,
      activeKeys,
      excludeFile: quarantined,
    )) {
      return _StoreLoadOutcome.recoveredFromSibling;
    }

    _logger.warning(
      'Quarantined unreadable encrypted WalletConnect store to '
      '${p.basename(quarantined.path)} (${reason.message}); starting fresh',
    );
    _clearInMemoryEnvelopeStateLocked();
    return _StoreLoadOutcome.quarantinedToEmpty;
  }

  Future<bool> _probeAndRecoverCorruptSiblingLocked(
    File primary,
    _DerivedStoreKeys activeKeys, {
    File? excludeFile,
  }) async {
    // Probe newest `.corrupt.*` siblings (supporting duplicate keystores that
    // share a base address under distinct passwords, matching HTLC swap DBs).
    final String baseName = p.basename(primary.path);
    final String corruptPrefix = '$baseName.corrupt.';
    final String? normalizedExclude = excludeFile == null
        ? null
        : p.normalize(excludeFile.path);
    final List<File> candidates = <File>[];
    try {
      await for (final FileSystemEntity entity in primary.parent.list()) {
        if (entity is File &&
            p.basename(entity.path).startsWith(corruptPrefix)) {
          if (normalizedExclude == null ||
              p.normalize(entity.path) != normalizedExclude) {
            candidates.add(entity);
          }
        }
      }
    } on FileSystemException {
      return false;
    }

    candidates.sort(
      (File a, File b) => p.basename(b.path).compareTo(p.basename(a.path)),
    );
    for (final File candidate in candidates.take(
      _maxQuarantineRecoveryCandidates,
    )) {
      try {
        final _DecodedEnvelope recovered = await _readAndDecryptFile(
          candidate,
          activeKeys,
        );
        await candidate.rename(primary.path);
        _syncContainingDirectory(primary.parent);
        _applyDecodedEnvelopeLocked(recovered);
        return true;
      } on Object {
        continue;
      }
    }
    return false;
  }

  Future<void> _migrateFromLegacyPlaintextPrefsLocked(
    _DerivedStoreKeys activeKeys, {
    bool mergeIntoExisting = false,
    bool reloadPrefs = false,
  }) async {
    final SharedPrefsStores prefsStore =
        _legacyPrefsStoreOverride ?? SharedPrefsStores();
    try {
      await prefsStore.init();
      if (!prefsStore.memoryStore && reloadPrefs) {
        await prefsStore.prefs.reload();
      }
    } on Object catch (e) {
      _hasPendingLegacyPlaintextCleanup.value = true;
      _logger.warning(
        'Could not open SharedPreferences for legacy WalletConnect migration '
        '(${e.runtimeType}); migration remains pending',
      );
      return;
    }

    final Map<String, Map<String, dynamic>> imported =
        <String, Map<String, dynamic>>{};
    bool sawSkippedLegacyKey = false;
    if (prefsStore.memoryStore) {
      for (final MapEntry<String, Map<String, dynamic>> entry
          in prefsStore.map.entries) {
        if (entry.key.startsWith(storagePrefix)) {
          imported[entry.key] = _deepCloneJsonMap(entry.value);
        }
      }
    } else {
      for (final String key in prefsStore.prefs.getKeys()) {
        if (!key.startsWith(storagePrefix)) {
          continue;
        }
        final Object? raw = prefsStore.prefs.get(key);
        if (raw is! String) {
          sawSkippedLegacyKey = true;
          _logger.warning(
            'Skipping non-string legacy WalletConnect preference entry $key',
          );
          continue;
        }
        try {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            imported[key] = _deepCloneJsonMap(decoded);
          } else {
            sawSkippedLegacyKey = true;
            _logger.warning(
              'Skipping non-map legacy WalletConnect preference entry $key',
            );
          }
        } on Object {
          sawSkippedLegacyKey = true;
          // Omit raw decode errors so plaintext secrets are never logged.
          _logger.warning(
            'Skipping malformed legacy WalletConnect preference entry $key',
          );
        }
      }
    }

    if (imported.isEmpty) {
      if (sawSkippedLegacyKey) {
        // Malformed legacy preference keys exist even though none could be
        // decoded as valid maps: explicitly scrub them and keep cleanup
        // pending if removal fails.
        final bool scrubbed = await _scrubLegacyPrefsWithRetryLocked(
          prefsStore: prefsStore,
        );
        if (!scrubbed) {
          _hasPendingLegacyPlaintextCleanup.value = true;
          _logger.warning(
            'Failed scrubbing skipped malformed legacy WalletConnect '
            'SharedPreferences entries; cleanup remains pending',
          );
          return;
        }
        _logger.info(
          'Scrubbed skipped malformed legacy WalletConnect SharedPreferences '
          'entries',
        );
      }
      _legacyPrefsMigrated = true;
      if (mergeIntoExisting && _hasSessionsOrPairingsIn(_map)) {
        final Map<String, dynamic>? existingKeyChain =
            _map[_addPrefix('0.3//keychain')];
        _pendingLegacyLoginKeychainMigration ??=
            existingKeyChain == null || existingKeyChain.isEmpty;
      } else {
        _pendingLegacyLoginKeychainMigration ??= false;
      }
      _clearedBeforeLegacyMigration = false;
      _deletedLegacyBuckets.clear();
      _deletedLegacySubKeys.clear();
      _hasPendingLegacyPlaintextCleanup.value = false;
      if (mergeIntoExisting && await storeFile.exists()) {
        try {
          await _writeEncryptedSnapshotAtomically(
            storeFile,
            _map,
            activeKeys,
            legacyPrefsMigrated: true,
            pendingLegacyLoginKeychainMigration:
                _pendingLegacyLoginKeychainMigration,
          );
        } on Object {
          // Best-effort marker upgrade; next write persists the flag.
        }
      }
      return;
    }

    // Normalize any imported fallback flag to non-authoritative (`false`) so
    // unsigned macOS / Linux-without-libsecret loads the migrated transport
    // keys directly from this encrypted store without warning, while a future
    // signed+entitled macOS upgrade can seamlessly migrate them into Apple's
    // Data Protection Keychain.
    final String prefixedFlagKey = _addPrefix(_fallbackFlagUnprefixedKey);
    final String prefixedPendingCleanupKey = _addPrefix(
      _pendingCleanupUnprefixedKey,
    );
    imported.remove(prefixedPendingCleanupKey);

    final Set<String> secureKeyBuckets = <String>{
      if (imported.containsKey(_addPrefix('0.3//keychain'))) '0.3//keychain',
      if (imported.containsKey(_addPrefix('keychain'))) 'keychain',
    };
    final Map<String, dynamic>? existingFlag = imported[prefixedFlagKey];
    if (existingFlag != null || secureKeyBuckets.isNotEmpty) {
      final Set<String> mergedOwnedKeys = <String>{...secureKeyBuckets};
      final Object? rawKeys = existingFlag?['keys'];
      if (rawKeys is List<dynamic>) {
        for (final Object? item in rawKeys) {
          if (item is String &&
              item.isNotEmpty &&
              item != _fallbackFlagUnprefixedKey &&
              item != _pendingCleanupUnprefixedKey) {
            mergedOwnedKeys.add(item);
          }
        }
      }
      final List<String> sortedKeys = mergedOwnedKeys.toList()..sort();
      imported[prefixedFlagKey] = <String, dynamic>{
        ...?existingFlag,
        'enabled': true,
        'authoritative': false,
        'keys': sortedKeys,
      };
    }

    final Map<String, Map<String, dynamic>> toPersist;
    final bool hasImportedSessionsOrPairings =
        (imported[_addPrefix('0.3//session')]?.isNotEmpty ?? false) ||
        (imported[_addPrefix('0.3//pairing')]?.isNotEmpty ?? false);
    final bool hasImportedKeyChain =
        imported[_addPrefix('0.3//keychain')]?.isNotEmpty ?? false;
    bool nextPendingLoginKeychainMigration =
        (_pendingLegacyLoginKeychainMigration ?? false) ||
        (hasImportedSessionsOrPairings && !hasImportedKeyChain);

    if (mergeIntoExisting &&
        (_map.isNotEmpty ||
            _clearedBeforeLegacyMigration ||
            _deletedLegacyBuckets.isNotEmpty ||
            _deletedLegacySubKeys.isNotEmpty)) {
      if (_clearedBeforeLegacyMigration) {
        toPersist = <String, Map<String, dynamic>>{
          for (final MapEntry<String, Map<String, dynamic>> e in _map.entries)
            e.key: _deepCloneJsonMap(e.value),
        };
        nextPendingLoginKeychainMigration = false;
      } else {
        toPersist = <String, Map<String, dynamic>>{};
        for (final MapEntry<String, Map<String, dynamic>> legacyEntry
            in imported.entries) {
          final String bucketKey = legacyEntry.key;
          if (_deletedLegacyBuckets.contains(bucketKey)) {
            continue;
          }
          final Map<String, dynamic> filteredLegacy = _deepCloneJsonMap(
            legacyEntry.value,
          );
          final Set<String>? deletedSubKeys = _deletedLegacySubKeys[bucketKey];
          if (deletedSubKeys != null && deletedSubKeys.isNotEmpty) {
            filteredLegacy.removeWhere(
              (String k, _) => deletedSubKeys.contains(k),
            );
          }
          if (filteredLegacy.isNotEmpty) {
            toPersist[bucketKey] = filteredLegacy;
          }
        }
        for (final MapEntry<String, Map<String, dynamic>> existing
            in _map.entries) {
          final String bucketKey = existing.key;
          if (bucketKey == prefixedFlagKey &&
              toPersist.containsKey(prefixedFlagKey)) {
            final Set<String> mergedKeys = <String>{};
            for (final Map<String, dynamic> flag in <Map<String, dynamic>>[
              toPersist[prefixedFlagKey]!,
              existing.value,
            ]) {
              final Object? raw = flag['keys'];
              if (raw is List<dynamic>) {
                for (final Object? item in raw) {
                  if (item is String &&
                      item.isNotEmpty &&
                      item != _fallbackFlagUnprefixedKey &&
                      item != _pendingCleanupUnprefixedKey) {
                    mergedKeys.add(item);
                  }
                }
              }
            }
            final List<String> sorted = mergedKeys.toList()..sort();
            toPersist[prefixedFlagKey] = <String, dynamic>{
              ...toPersist[prefixedFlagKey]!,
              ..._deepCloneJsonMap(existing.value),
              'enabled': true,
              'authoritative': false,
              'keys': sorted,
            };
          } else if (bucketKey.contains('//') &&
              toPersist.containsKey(bucketKey)) {
            // Merge topic-keyed versioned buckets (0.3//session, 0.3//pairing,
            // 0.3//keychain, 0.3//expirer, etc.) so distinct legacy topics are
            // preserved while newer encrypted records win on key collisions.
            toPersist[bucketKey] = <String, dynamic>{
              ...toPersist[bucketKey]!,
              ..._deepCloneJsonMap(existing.value),
            };
          } else {
            // Preserve newer encrypted metadata/entries without overwriting.
            toPersist[bucketKey] = _deepCloneJsonMap(existing.value);
          }
        }
        final bool hasSurvivingLegacySessionsOrPairings =
            (toPersist[_addPrefix('0.3//session')]?.isNotEmpty ?? false) ||
            (toPersist[_addPrefix('0.3//pairing')]?.isNotEmpty ?? false);
        if (!hasSurvivingLegacySessionsOrPairings) {
          nextPendingLoginKeychainMigration = false;
        }
      }
    } else {
      toPersist = imported;
    }

    // Persist, require durable parent-directory fsync, and read-back verify the
    // encrypted store file BEFORE scrubbing any legacy entries from
    // SharedPreferences so power loss or I/O failure never loses sessions.
    try {
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        toPersist,
        activeKeys,
        legacyPrefsMigrated: true,
        pendingLegacyLoginKeychainMigration: nextPendingLoginKeychainMigration,
        requireDirectorySync: true,
      );
      final _DecodedEnvelope verified = await _readAndDecryptFile(
        storeFile,
        activeKeys,
      );
      _applyDecodedEnvelopeLocked(verified);
    } on Object catch (error) {
      _hasPendingLegacyPlaintextCleanup.value = true;
      _logger.warning(
        'Failed durable encrypted snapshot persistence during legacy '
        'WalletConnect migration (${error.runtimeType}); retaining '
        'SharedPreferences entries for retry',
      );
      return;
    }

    final bool scrubbed = await _scrubLegacyPrefsWithRetryLocked(
      prefsStore: prefsStore,
    );
    _hasPendingLegacyPlaintextCleanup.value = !scrubbed;
    if (scrubbed) {
      _logger.info(
        'Migrated legacy WalletConnect entries into encrypted per-wallet store '
        'and scrubbed plaintext SharedPreferences copies',
      );
    } else {
      _logger.warning(
        'Migrated legacy WalletConnect entries into encrypted per-wallet '
        'store, but plaintext SharedPreferences cleanup failed and remains '
        'pending retry',
      );
    }
  }

  void _releaseRekeyGateLocked() {
    _rekeyInProgress = false;
    final Completer<void>? gate = _rekeyGate;
    _rekeyGate = null;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  /// Phase 1 of crash-safe 2-phase password rotation: pauses concurrent store
  /// mutations until [commitRekey] or [rollbackRekey] finishes, backs up the
  /// current encrypted store file, verifies [oldEncryptionKey] when an
  /// encrypted file exists on disk, and re-encrypts the store under
  /// [newEncryptionKey].
  Future<void> beginRekey({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
  }) => _mutex.protect(() async {
    if (_closed) {
      throw StateError('EncryptedWalletConnectStore has been closed');
    }
    if (_rekeyInProgress) {
      throw StateError('EncryptedWalletConnectStore rekey already in progress');
    }
    final _DerivedStoreKeys oldDerived = _DerivedStoreKeys.derive(
      masterKey: oldEncryptionKey,
      normalizedWalletId: normalizedWalletId,
    );
    final _DerivedStoreKeys newDerived = _DerivedStoreKeys.derive(
      masterKey: newEncryptionKey,
      normalizedWalletId: normalizedWalletId,
    );
    try {
      final File primary = storeFile;
      final File backup = _rekeyBackupFile;
      Map<String, Map<String, dynamic>> snapshot =
          <String, Map<String, dynamic>>{
            for (final MapEntry<String, Map<String, dynamic>> e in _map.entries)
              e.key: _deepCloneJsonMap(e.value),
          };
      bool migratedFlag = _legacyPrefsMigrated;
      bool? pendingLoginMigrationFlag = _pendingLegacyLoginKeychainMigration;
      bool clearedBeforeMigrationFlag = _clearedBeforeLegacyMigration;
      Set<String> deletedBuckets = Set<String>.from(_deletedLegacyBuckets);
      Map<String, Set<String>> deletedSubKeys = <String, Set<String>>{
        for (final MapEntry<String, Set<String>> e
            in _deletedLegacySubKeys.entries)
          e.key: Set<String>.from(e.value),
      };
      if (await primary.exists()) {
        final Uint8List rawBytes = await primary.readAsBytes();
        final _DecodedEnvelope verifiedOld = _decryptBytes(
          rawBytes,
          oldDerived,
        );
        if (!_initialized) {
          snapshot = verifiedOld.entries;
          migratedFlag = verifiedOld.legacyPrefsMigrated;
          pendingLoginMigrationFlag =
              verifiedOld.pendingLegacyLoginKeychainMigration;
          clearedBeforeMigrationFlag = verifiedOld.clearedBeforeLegacyMigration;
          deletedBuckets = Set<String>.from(verifiedOld.deletedLegacyBuckets);
          deletedSubKeys = <String, Set<String>>{
            for (final MapEntry<String, Set<String>> e
                in verifiedOld.deletedLegacySubKeys.entries)
              e.key: Set<String>.from(e.value),
          };
        }
        await _writeRawBytesAtomically(backup, rawBytes);
      }
      await _writeEncryptedSnapshotAtomically(
        primary,
        snapshot,
        newDerived,
        legacyPrefsMigrated: migratedFlag,
        pendingLegacyLoginKeychainMigration: pendingLoginMigrationFlag,
        clearedBeforeLegacyMigration: clearedBeforeMigrationFlag,
        deletedLegacyBuckets: deletedBuckets,
        deletedLegacySubKeys: deletedSubKeys,
      );
      _keys?.zeroize();
      _keys = newDerived;
      _rekeyInProgress = true;
      _rekeyGate = Completer<void>();
    } on Object {
      newDerived.zeroize();
      rethrow;
    } finally {
      oldDerived.zeroize();
    }
  });

  /// Rolls back an uncommitted [beginRekey] after a failed keystore write and
  /// resumes any queued store mutations under [oldEncryptionKey].
  ///
  /// If rollback itself fails (for example due to a disk error restoring the
  /// backup), closes and zeroizes this store before releasing waiters so
  /// queued writes fail closed instead of persisting under the uncommitted new
  /// key.
  Future<void> rollbackRekey(List<int> oldEncryptionKey) =>
      _mutex.protect(() async {
        if (_closed) {
          _releaseRekeyGateLocked();
          return;
        }
        final _DerivedStoreKeys oldDerived = _DerivedStoreKeys.derive(
          masterKey: oldEncryptionKey,
          normalizedWalletId: normalizedWalletId,
        );
        try {
          final File primary = storeFile;
          final File backup = _rekeyBackupFile;
          if (await backup.exists()) {
            final Uint8List rawBackup = await backup.readAsBytes();
            final _DecodedEnvelope restored = _decryptBytes(
              rawBackup,
              oldDerived,
            );
            await _writeRawBytesAtomically(primary, rawBackup);
            await _deleteFileIfExists(backup);
            _applyDecodedEnvelopeLocked(restored);
          } else if (_map.isNotEmpty) {
            await _writeEncryptedSnapshotAtomically(
              primary,
              _map,
              oldDerived,
              legacyPrefsMigrated: _legacyPrefsMigrated,
              pendingLegacyLoginKeychainMigration:
                  _pendingLegacyLoginKeychainMigration,
              clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
              deletedLegacyBuckets: _deletedLegacyBuckets,
              deletedLegacySubKeys: _deletedLegacySubKeys,
            );
          } else {
            await _deleteFileIfExists(primary);
          }
          _keys?.zeroize();
          _keys = oldDerived;
          _releaseRekeyGateLocked();
        } on Object {
          oldDerived.zeroize();
          // Fail closed: keep the store unavailable for writes so queued
          // mutations cannot succeed under the uncommitted new key.
          _closeLocked();
          rethrow;
        }
      });

  /// Commits a [beginRekey] once the updated keystore metadata has been
  /// persisted on disk and resumes any queued store mutations under the new
  /// key.
  Future<void> commitRekey() => _mutex.protect(() async {
    try {
      await _deleteFileIfExists(_rekeyBackupFile);
      _syncContainingDirectory(storeFile.parent);
    } finally {
      _releaseRekeyGateLocked();
    }
  });

  void _closeLocked() {
    _closed = true;
    _initialized = false;
    _map.clear();
    _keys?.zeroize();
    _keys = null;
    _releaseRekeyGateLocked();
  }

  /// Locks this store in memory, zeroizing derived encryption/MAC keys and
  /// clearing decrypted entries without modifying the encrypted file on disk.
  Future<void> close() => _mutex.protect(() async {
    if (_closed) {
      return;
    }
    _closeLocked();
  });

  @override
  Map<String, dynamic>? get(String key) {
    _checkInitialized();
    final String prefixed = _addPrefix(key);
    if (!_map.containsKey(prefixed)) {
      // Match SharedPrefsStores.get() contract expected by ReownCore stores.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
    }
    final Map<String, dynamic>? stored = _map[prefixed];
    return stored == null ? null : _deepCloneJsonMap(stored);
  }

  @override
  bool has(String key) {
    if (_closed || !_initialized) {
      return false;
    }
    return _map.containsKey(_addPrefix(key));
  }

  @override
  List<Map<String, dynamic>> getAll() {
    _checkInitialized();
    return values;
  }

  Future<T> _protectWhenNoRekeyActive<T>(Future<T> Function() action) async {
    while (true) {
      while (_rekeyGate != null) {
        await _rekeyGate!.future;
      }
      bool retried = false;
      late T result;
      await _mutex.protect(() async {
        if (_rekeyGate != null) {
          retried = true;
          return;
        }
        result = await action();
      });
      if (!retried) {
        return result;
      }
    }
  }

  Future<void> _protectMutation(Future<void> Function() action) =>
      _protectWhenNoRekeyActive(() async {
        _checkInitialized();
        await action();
      });

  Map<String, Set<String>> _cloneDeletedSubKeys() => <String, Set<String>>{
    for (final MapEntry<String, Set<String>> e in _deletedLegacySubKeys.entries)
      e.key: Set<String>.from(e.value),
  };

  Map<String, Set<String>> _updatedDeletedSubKeysForWrite(
    String prefixed,
    Map<String, dynamic> nextValue,
  ) {
    final Map<String, Set<String>> updated = _cloneDeletedSubKeys();
    if (!allowLegacyPlaintextMigration ||
        _legacyPrefsMigrated ||
        !prefixed.contains('//')) {
      return updated;
    }
    final Map<String, dynamic>? previous = _map[prefixed];
    final Set<String> bucketDeleted = updated.putIfAbsent(
      prefixed,
      () => <String>{},
    );
    if (previous != null) {
      for (final String oldKey in previous.keys) {
        if (!nextValue.containsKey(oldKey)) {
          bucketDeleted.add(oldKey);
        }
      }
    }
    nextValue.keys.forEach(bucketDeleted.remove);
    if (bucketDeleted.isEmpty) {
      updated.remove(prefixed);
    }
    return updated;
  }

  @override
  Future<void> set(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _protectMutation(() async {
      final String prefixed = _addPrefix(key);
      final Map<String, dynamic> copy = _deepCloneJsonMap(value);
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..[prefixed] = copy;
      final Map<String, Set<String>> nextDeletedSubKeys =
          _updatedDeletedSubKeysForWrite(prefixed, copy);
      final bool? nextPendingLoginMigration =
          (_pendingLegacyLoginKeychainMigration != false &&
              !_hasSessionsOrPairingsIn(next))
          ? false
          : _pendingLegacyLoginKeychainMigration;
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        next,
        _requireKeys(),
        legacyPrefsMigrated: _legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration: nextPendingLoginMigration,
        clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
        deletedLegacyBuckets: _deletedLegacyBuckets,
        deletedLegacySubKeys: nextDeletedSubKeys,
      );
      _map[prefixed] = copy;
      _pendingLegacyLoginKeychainMigration = nextPendingLoginMigration;
      _deletedLegacySubKeys
        ..clear()
        ..addAll(nextDeletedSubKeys);
    });
  }

  @override
  Future<void> update(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _protectMutation(() async {
      final String prefixed = _addPrefix(key);
      if (!_map.containsKey(prefixed)) {
        // ReownCoreError does not implement Error/Exception upstream.
        // ignore: only_throw_errors
        throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
      }
      final Map<String, dynamic> copy = _deepCloneJsonMap(value);
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..[prefixed] = copy;
      final Map<String, Set<String>> nextDeletedSubKeys =
          _updatedDeletedSubKeysForWrite(prefixed, copy);
      final bool? nextPendingLoginMigration =
          (_pendingLegacyLoginKeychainMigration != false &&
              !_hasSessionsOrPairingsIn(next))
          ? false
          : _pendingLegacyLoginKeychainMigration;
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        next,
        _requireKeys(),
        legacyPrefsMigrated: _legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration: nextPendingLoginMigration,
        clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
        deletedLegacyBuckets: _deletedLegacyBuckets,
        deletedLegacySubKeys: nextDeletedSubKeys,
      );
      _map[prefixed] = copy;
      _pendingLegacyLoginKeychainMigration = nextPendingLoginMigration;
      _deletedLegacySubKeys
        ..clear()
        ..addAll(nextDeletedSubKeys);
    });
  }

  @override
  Future<void> delete(String key) {
    _checkInitialized();
    return _protectMutation(() async {
      final String prefixed = _addPrefix(key);
      final bool trackDeletion =
          allowLegacyPlaintextMigration && !_legacyPrefsMigrated;
      if (!_map.containsKey(prefixed) && !trackDeletion) {
        return;
      }
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..remove(prefixed);
      final Set<String> nextDeletedBuckets = Set<String>.from(
        _deletedLegacyBuckets,
      );
      final Map<String, Set<String>> nextDeletedSubKeys =
          _cloneDeletedSubKeys();
      if (trackDeletion) {
        nextDeletedBuckets.add(prefixed);
        nextDeletedSubKeys.remove(prefixed);
      }
      final bool? nextPendingLoginMigration =
          (_pendingLegacyLoginKeychainMigration != false &&
              !_hasSessionsOrPairingsIn(next))
          ? false
          : _pendingLegacyLoginKeychainMigration;
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        next,
        _requireKeys(),
        legacyPrefsMigrated: _legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration: nextPendingLoginMigration,
        clearedBeforeLegacyMigration: _clearedBeforeLegacyMigration,
        deletedLegacyBuckets: nextDeletedBuckets,
        deletedLegacySubKeys: nextDeletedSubKeys,
      );
      _map.remove(prefixed);
      _pendingLegacyLoginKeychainMigration = nextPendingLoginMigration;
      _deletedLegacyBuckets
        ..clear()
        ..addAll(nextDeletedBuckets);
      _deletedLegacySubKeys
        ..clear()
        ..addAll(nextDeletedSubKeys);
    });
  }

  @override
  Future<void> deleteAll() {
    _checkInitialized();
    return _protectMutation(() async {
      final Map<String, Map<String, dynamic>> next =
          <String, Map<String, dynamic>>{
            for (final MapEntry<String, Map<String, dynamic>> e in _map.entries)
              if (!e.key.startsWith(storagePrefix)) e.key: e.value,
          };
      final bool nextCleared =
          _clearedBeforeLegacyMigration ||
          (allowLegacyPlaintextMigration && !_legacyPrefsMigrated);
      await _writeEncryptedSnapshotAtomically(
        storeFile,
        next,
        _requireKeys(),
        legacyPrefsMigrated: _legacyPrefsMigrated,
        pendingLegacyLoginKeychainMigration: false,
        clearedBeforeLegacyMigration: nextCleared,
      );
      _map
        ..clear()
        ..addAll(next);
      _pendingLegacyLoginKeychainMigration = false;
      _clearedBeforeLegacyMigration = nextCleared;
      _deletedLegacyBuckets.clear();
      _deletedLegacySubKeys.clear();
    });
  }

  _DerivedStoreKeys _requireKeys() {
    final _DerivedStoreKeys? current = _keys;
    if (_closed || current == null) {
      throw StateError('EncryptedWalletConnectStore has been closed');
    }
    return current;
  }

  Future<_DecodedEnvelope> _readAndDecryptFile(
    File file,
    _DerivedStoreKeys derivedKeys,
  ) async {
    final Uint8List rawBytes = await file.readAsBytes();
    return _decryptBytes(rawBytes, derivedKeys);
  }

  _DecodedEnvelope _decryptBytes(
    Uint8List rawBytes,
    _DerivedStoreKeys derivedKeys,
  ) {
    final int minLen =
        _magicBytes.length + _minCiphertextWithIvLength + _hmacLength;
    if (rawBytes.length < minLen) {
      throw const EncryptedWalletConnectStoreCorruptException(
        'File shorter than minimum authenticated envelope length',
      );
    }
    for (int i = 0; i < _magicBytes.length; i++) {
      if (rawBytes[i] != _magicBytes[i]) {
        throw const EncryptedWalletConnectStoreCorruptException(
          'Invalid envelope magic header',
        );
      }
    }

    final int cipherStart = _magicBytes.length;
    final int cipherEnd = rawBytes.length - _hmacLength;
    final Uint8List ciphertextWithIv = Uint8List.sublistView(
      rawBytes,
      cipherStart,
      cipherEnd,
    );
    final Uint8List storedTag = Uint8List.sublistView(rawBytes, cipherEnd);
    final List<int> expectedTag = _computeMac(
      macKey: derivedKeys.macKey,
      ciphertextWithIv: ciphertextWithIv,
    );

    int diff = 0;
    for (int i = 0; i < _hmacLength; i++) {
      diff |= storedTag[i] ^ expectedTag[i];
    }
    if (diff != 0) {
      throw const EncryptedWalletConnectStoreCorruptException(
        'Envelope HMAC authentication failed',
      );
    }

    final Uint8List plainOut;
    final int plainLen;
    try {
      final HiveAesCipher cipher = HiveAesCipher(derivedKeys.encKey);
      plainOut = Uint8List(ciphertextWithIv.length);
      plainLen = cipher.decrypt(
        ciphertextWithIv,
        0,
        ciphertextWithIv.length,
        plainOut,
        0,
      );
    } on Object {
      throw const EncryptedWalletConnectStoreCorruptException(
        'AES payload decryption failed',
      );
    }

    final Object? decoded;
    try {
      final String jsonText = utf8.decode(
        Uint8List.sublistView(plainOut, 0, plainLen),
      );
      decoded = jsonDecode(jsonText);
    } on Object {
      throw const EncryptedWalletConnectStoreCorruptException(
        'Decrypted payload is not valid UTF-8 JSON',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const EncryptedWalletConnectStoreCorruptException(
        'Decrypted root JSON must be an object',
      );
    }
    final Object? rawEntries = decoded['entries'];
    if (rawEntries is! Map<String, dynamic>) {
      throw const EncryptedWalletConnectStoreCorruptException(
        'Decrypted envelope missing entries map',
      );
    }

    final Map<String, Map<String, dynamic>> result =
        <String, Map<String, dynamic>>{};
    for (final MapEntry<String, dynamic> entry in rawEntries.entries) {
      final Object? val = entry.value;
      if (val is! Map<String, dynamic>) {
        throw const EncryptedWalletConnectStoreCorruptException(
          'Decrypted store entry value is not a JSON object',
        );
      }
      result[entry.key] = _deepCloneJsonMap(val);
    }
    final Set<String> deletedBuckets = <String>{};
    final Object? rawDeletedBuckets = decoded['deletedLegacyBuckets'];
    if (rawDeletedBuckets is List<dynamic>) {
      for (final Object? item in rawDeletedBuckets) {
        if (item is String && item.isNotEmpty) {
          deletedBuckets.add(item);
        }
      }
    }
    final Map<String, Set<String>> deletedSubKeys = <String, Set<String>>{};
    final Object? rawDeletedSubKeys = decoded['deletedLegacySubKeys'];
    if (rawDeletedSubKeys is Map<String, dynamic>) {
      for (final MapEntry<String, dynamic> entry in rawDeletedSubKeys.entries) {
        final Object? rawList = entry.value;
        if (rawList is List<dynamic>) {
          final Set<String> keys = <String>{};
          for (final Object? item in rawList) {
            if (item is String && item.isNotEmpty) {
              keys.add(item);
            }
          }
          if (keys.isNotEmpty) {
            deletedSubKeys[entry.key] = keys;
          }
        }
      }
    }
    final Object? rawPendingLogin =
        decoded['pendingLegacyLoginKeychainMigration'];
    final bool? pendingLegacyLoginKeychainMigration =
        rawPendingLogin is bool ? rawPendingLogin : null;
    return _DecodedEnvelope(
      entries: result,
      legacyPrefsMigrated: decoded['legacyPrefsMigrated'] == true,
      pendingLegacyLoginKeychainMigration: pendingLegacyLoginKeychainMigration,
      clearedBeforeLegacyMigration:
          decoded['clearedBeforeLegacyMigration'] == true,
      deletedLegacyBuckets: deletedBuckets,
      deletedLegacySubKeys: deletedSubKeys,
    );
  }

  Uint8List _encryptSnapshotBytes(
    Map<String, Map<String, dynamic>> snapshot,
    _DerivedStoreKeys derivedKeys, {
    required bool legacyPrefsMigrated,
    bool? pendingLegacyLoginKeychainMigration,
    bool clearedBeforeLegacyMigration = false,
    Set<String> deletedLegacyBuckets = const <String>{},
    Map<String, Set<String>> deletedLegacySubKeys =
        const <String, Set<String>>{},
  }) {
    final Map<String, List<String>> encodedDeletedSubKeys =
        <String, List<String>>{
          for (final MapEntry<String, Set<String>> e
              in deletedLegacySubKeys.entries)
            if (e.value.isNotEmpty) e.key: (e.value.toList()..sort()),
        };
    final Uint8List plainBytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'version': _envelopeVersion,
          if (legacyPrefsMigrated) 'legacyPrefsMigrated': true,
          'pendingLegacyLoginKeychainMigration':
              ?pendingLegacyLoginKeychainMigration,
          if (clearedBeforeLegacyMigration)
            'clearedBeforeLegacyMigration': true,
          if (deletedLegacyBuckets.isNotEmpty)
            'deletedLegacyBuckets': (deletedLegacyBuckets.toList()..sort()),
          if (encodedDeletedSubKeys.isNotEmpty)
            'deletedLegacySubKeys': encodedDeletedSubKeys,
          'entries': snapshot,
        }),
      ),
    );
    final HiveAesCipher cipher = HiveAesCipher(derivedKeys.encKey);
    final Uint8List cipherBuffer = Uint8List(
      cipher.maxEncryptedSize(plainBytes),
    );
    final int cipherLen = cipher.encrypt(
      plainBytes,
      0,
      plainBytes.length,
      cipherBuffer,
      0,
    );
    final Uint8List ciphertextWithIv = Uint8List.sublistView(
      cipherBuffer,
      0,
      cipherLen,
    );
    final List<int> macTag = _computeMac(
      macKey: derivedKeys.macKey,
      ciphertextWithIv: ciphertextWithIv,
    );

    final BytesBuilder builder = BytesBuilder(copy: false)
      ..add(_magicBytes)
      ..add(ciphertextWithIv)
      ..add(macTag);
    return builder.toBytes();
  }

  List<int> _computeMac({
    required Uint8List macKey,
    required Uint8List ciphertextWithIv,
  }) {
    final List<int> aad = utf8.encode(normalizedWalletId);
    final ByteData aadLen = ByteData(4)..setUint32(0, aad.length);
    final BytesBuilder macData = BytesBuilder(copy: false)
      ..add(_magicBytes)
      ..add(aadLen.buffer.asUint8List())
      ..add(aad)
      ..add(ciphertextWithIv);
    return Hmac(sha256, macKey).convert(macData.toBytes()).bytes;
  }

  Future<void> _writeEncryptedSnapshotAtomically(
    File targetFile,
    Map<String, Map<String, dynamic>> snapshot,
    _DerivedStoreKeys derivedKeys, {
    required bool legacyPrefsMigrated,
    bool? pendingLegacyLoginKeychainMigration,
    bool clearedBeforeLegacyMigration = false,
    Set<String> deletedLegacyBuckets = const <String>{},
    Map<String, Set<String>> deletedLegacySubKeys =
        const <String, Set<String>>{},
    bool requireDirectorySync = false,
    void Function()? onRenamed,
  }) async {
    final Uint8List encoded = _encryptSnapshotBytes(
      snapshot,
      derivedKeys,
      legacyPrefsMigrated: legacyPrefsMigrated,
      pendingLegacyLoginKeychainMigration: pendingLegacyLoginKeychainMigration,
      clearedBeforeLegacyMigration: clearedBeforeLegacyMigration,
      deletedLegacyBuckets: deletedLegacyBuckets,
      deletedLegacySubKeys: deletedLegacySubKeys,
    );
    await _writeRawBytesAtomically(
      targetFile,
      encoded,
      requireDirectorySync: requireDirectorySync,
      onRenamed: onRenamed,
    );
  }

  Future<void> _writeRawBytesAtomically(
    File targetFile,
    Uint8List bytes, {
    bool requireDirectorySync = false,
    void Function()? onRenamed,
  }) async {
    await targetFile.parent.create(recursive: true);
    final int micros = DateTime.now().microsecondsSinceEpoch;
    final File tmpFile = File(
      '${targetFile.path}.tmp.$pid.$micros.${_tmpCounter++}',
    );
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(targetFile.path);
    } on Object {
      await _deleteFileIfExists(tmpFile);
      rethrow;
    }
    onRenamed?.call();
    syncContainingDirectory(
      targetFile.parent,
      throwOnError: requireDirectorySync,
      dirSyncOverride: dirSyncOverride,
    );
  }

  /// Synchronizes POSIX parent-directory metadata (`fsync`) after atomic file
  /// renames or deletions.
  ///
  /// When [throwOnError] is `true`, throws [FileSystemException] if directory
  /// synchronization fails so destructive follow-up operations (such as
  /// scrubbing legacy plaintext preferences) can fail closed.
  static bool syncContainingDirectory(
    Directory dir, {
    bool throwOnError = false,
    bool Function(Directory dir)? dirSyncOverride,
  }) {
    if (dirSyncOverride != null) {
      final bool ok = dirSyncOverride(dir);
      if (!ok && throwOnError) {
        throw FileSystemException(
          'Failed to sync containing directory',
          dir.path,
        );
      }
      return ok;
    }
    if (!(Platform.isMacOS ||
        Platform.isLinux ||
        Platform.isIOS ||
        Platform.isAndroid)) {
      return true;
    }
    bool synced = false;
    try {
      synced = _PosixDirSyncBindings.instance.syncDirectory(dir.path);
    } on Object {
      synced = false;
    }
    if (!synced && throwOnError) {
      throw FileSystemException(
        'Failed to fsync containing directory',
        dir.path,
      );
    }
    return synced;
  }

  static void _syncContainingDirectory(Directory dir) {
    syncContainingDirectory(dir);
  }

  static Map<String, dynamic> _deepCloneJsonMap(Map<String, dynamic> source) {
    return jsonDecode(jsonEncode(source)) as Map<String, dynamic>;
  }

  String _addPrefix(String key) =>
      key.startsWith(storagePrefix) ? key : '$storagePrefix$key';

  void _checkInitialized() {
    if (_closed || !_initialized) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NOT_INITIALIZED);
    }
  }
}
