// Async dart:io operations keep wallet unlock, lock, rekey, and store writes
// non-blocking on the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as p;
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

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
  }) : normalizedWalletId = normalizeWalletId(walletId),
       // Public parameter names are intentionally non-underscored.
       // ignore: prefer_initializing_formals
       _cacheDirectory = cacheDirectory,
       // Public parameter names are intentionally non-underscored.
       // ignore: prefer_initializing_formals
       _legacyPrefsStoreOverride = legacyPrefsStoreOverride,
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
  final Logger _logger = Logger('EncryptedWalletConnectStore');
  final Mutex _mutex = Mutex();
  final Map<String, Map<String, dynamic>> _map =
      <String, Map<String, dynamic>>{};

  _DerivedStoreKeys? _keys;
  bool _initialized = false;
  bool _closed = false;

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
  static Future<void> deleteStoreForWallet(
    String walletId, {
    Directory? cacheDirectory,
  }) async {
    final Directory? resolvedDir = _tryResolveCacheDirectory(cacheDirectory);
    if (resolvedDir == null) {
      return;
    }
    final File primary = storeFileForWallet(
      walletId,
      cacheDirectory: resolvedDir,
    );
    await _deleteFileIfExists(primary);
    await _deleteFileIfExists(File('${primary.path}.rekey-backup'));

    final Directory parent = primary.parent;
    if (!await parent.exists()) {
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
          await _deleteFileIfExists(entity);
        }
      }
    } on FileSystemException {
      // Best-effort sibling cleanup.
    }
  }

  /// Deletes all per-wallet encrypted WalletConnect store files in
  /// [cacheDirectory] (used during full wallet/cache resets when no wallets
  /// remain) and scrubs any leftover legacy `wc@2:core:*` keys from
  /// `SharedPreferences`.
  static Future<void> deleteAllWalletStores({
    Directory? cacheDirectory,
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
  }) async {
    final Directory? dir = _tryResolveCacheDirectory(cacheDirectory);
    if (dir != null && await dir.exists()) {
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
            await _deleteFileIfExists(entity);
          }
        }
      } on FileSystemException {
        // Best-effort directory sweep.
      }
    }
    await scrubLegacyPlaintextSharedPreferences(
      legacyPrefsStoreOverride: legacyPrefsStoreOverride,
    );
  }

  /// Returns whether `SharedPreferences` currently contains any legacy
  /// `wc@2:core:*` WalletConnect entries.
  static Future<bool> hasLegacyPlaintextSharedPreferences({
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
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
      return store.prefs.getKeys().any(
        (String k) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
      );
    } on Object {
      return false;
    }
  }

  /// Removes all legacy `wc@2:core:*` plaintext keys from `SharedPreferences`.
  static Future<bool> scrubLegacyPlaintextSharedPreferences({
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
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

  static Future<void> _deleteFileIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best-effort deletion.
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

    if (primaryExists || backupExists) {
      await _loadExistingFilesLocked(
        primary: primary,
        backup: backup,
        primaryExists: primaryExists,
        backupExists: backupExists,
        activeKeys: activeKeys,
      );
      if (allowLegacyPlaintextMigration) {
        // If a previous run migrated into this encrypted file and crashed
        // before scrubbing SharedPreferences, finish scrubbing now.
        await scrubLegacyPlaintextSharedPreferences(
          legacyPrefsStoreOverride: _legacyPrefsStoreOverride,
        );
      }
      _initialized = true;
      return;
    }

    if (allowLegacyPlaintextMigration) {
      await _migrateFromLegacyPlaintextPrefsLocked(activeKeys);
    }

    _initialized = true;
  }

  Future<void> _loadExistingFilesLocked({
    required File primary,
    required File backup,
    required bool primaryExists,
    required bool backupExists,
    required _DerivedStoreKeys activeKeys,
  }) async {
    if (primaryExists) {
      try {
        final Map<String, Map<String, dynamic>> decoded =
            await _readAndDecryptFile(primary, activeKeys);
        _map
          ..clear()
          ..addAll(decoded);
        if (backupExists) {
          // Primary decrypted under current key; retire leftover rekey backup.
          await _deleteFileIfExists(backup);
        }
        return;
      } on EncryptedWalletConnectStoreCorruptException catch (primaryError) {
        if (backupExists) {
          try {
            final Map<String, Map<String, dynamic>> fromBackup =
                await _readAndDecryptFile(backup, activeKeys);
            await _writeEncryptedSnapshotAtomically(
              primary,
              fromBackup,
              activeKeys,
            );
            await _deleteFileIfExists(backup);
            _map
              ..clear()
              ..addAll(fromBackup);
            return;
          } on EncryptedWalletConnectStoreCorruptException {
            // Fall through to quarantine handling below while leaving backup
            // untouched.
          }
        }
        if (!quarantineOnCorruptOrWrongKey) {
          rethrow;
        }
        await _quarantineAndRecoverOrResetLocked(
          primary,
          activeKeys,
          primaryError,
        );
        return;
      }
    }

    // Only backupExists is true (interrupted rekey rollback).
    try {
      final Map<String, Map<String, dynamic>> fromBackup =
          await _readAndDecryptFile(backup, activeKeys);
      await _writeEncryptedSnapshotAtomically(primary, fromBackup, activeKeys);
      await _deleteFileIfExists(backup);
      _map
        ..clear()
        ..addAll(fromBackup);
    } on EncryptedWalletConnectStoreCorruptException {
      if (!quarantineOnCorruptOrWrongKey) {
        rethrow;
      }
      _logger.warning(
        'Encrypted WalletConnect rekey backup could not be opened with active '
        'wallet key; preserving backup and starting fresh store',
      );
      _map.clear();
    }
  }

  Future<void> _quarantineAndRecoverOrResetLocked(
    File primary,
    _DerivedStoreKeys activeKeys,
    EncryptedWalletConnectStoreCorruptException reason,
  ) async {
    final int micros = DateTime.now().microsecondsSinceEpoch;
    final File quarantined = File(
      '${primary.path}.corrupt.$micros.${_tmpCounter++}',
    );
    await primary.rename(quarantined.path);

    // Probe newest `.corrupt.*` siblings (supporting duplicate keystores that
    // share a base address under distinct passwords, matching HTLC swap DBs).
    final String baseName = p.basename(primary.path);
    final String corruptPrefix = '$baseName.corrupt.';
    final List<File> candidates = <File>[];
    try {
      await for (final FileSystemEntity entity in primary.parent.list()) {
        if (entity is File &&
            p.basename(entity.path).startsWith(corruptPrefix)) {
          if (p.normalize(entity.path) != p.normalize(quarantined.path)) {
            candidates.add(entity);
          }
        }
      }
    } on FileSystemException {
      // Ignore listing failure and start fresh.
    }

    candidates.sort(
      (File a, File b) => p.basename(b.path).compareTo(p.basename(a.path)),
    );
    for (final File candidate in candidates.take(
      _maxQuarantineRecoveryCandidates,
    )) {
      try {
        final Map<String, Map<String, dynamic>> recovered =
            await _readAndDecryptFile(candidate, activeKeys);
        await candidate.rename(primary.path);
        _map
          ..clear()
          ..addAll(recovered);
        return;
      } on Object {
        continue;
      }
    }

    _logger.warning(
      'Quarantined unreadable encrypted WalletConnect store to '
      '${p.basename(quarantined.path)} (${reason.message}); starting fresh',
    );
    _map.clear();
  }

  Future<void> _migrateFromLegacyPlaintextPrefsLocked(
    _DerivedStoreKeys activeKeys,
  ) async {
    final SharedPrefsStores prefsStore =
        _legacyPrefsStoreOverride ?? SharedPrefsStores();
    try {
      await prefsStore.init();
    } on Object catch (e) {
      _logger.warning(
        'Could not open SharedPreferences for legacy WalletConnect migration '
        '(${e.runtimeType})',
      );
      return;
    }

    final Map<String, Map<String, dynamic>> imported =
        <String, Map<String, dynamic>>{};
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
          continue;
        }
        try {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            imported[key] = _deepCloneJsonMap(decoded);
          }
        } on Object {
          // Omit raw decode errors so plaintext secrets are never logged.
          _logger.warning(
            'Skipping malformed legacy WalletConnect preference entry $key',
          );
        }
      }
    }

    if (imported.isEmpty) {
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

    // Persist and read-back verify the encrypted store file BEFORE scrubbing
    // any legacy entries from SharedPreferences so an interrupted migration
    // never loses existing sessions.
    await _writeEncryptedSnapshotAtomically(storeFile, imported, activeKeys);
    final Map<String, Map<String, dynamic>> verified =
        await _readAndDecryptFile(storeFile, activeKeys);
    _map
      ..clear()
      ..addAll(verified);

    await scrubLegacyPlaintextSharedPreferences(
      legacyPrefsStoreOverride: prefsStore,
    );
    _logger.info(
      'Migrated legacy WalletConnect entries into encrypted per-wallet store '
      'and scrubbed plaintext SharedPreferences copies',
    );
  }

  /// Phase 1 of crash-safe 2-phase password rotation: backs up the current
  /// encrypted store file, verifies [oldEncryptionKey] when an encrypted file
  /// exists on disk, and re-encrypts the store under [newEncryptionKey].
  Future<void> beginRekey({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
  }) => _mutex.protect(() async {
    if (_closed) {
      throw StateError('EncryptedWalletConnectStore has been closed');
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
      if (await primary.exists()) {
        final Uint8List rawBytes = await primary.readAsBytes();
        if (!_initialized) {
          snapshot = _decryptBytes(rawBytes, oldDerived);
        }
        await _writeRawBytesAtomically(backup, rawBytes);
      }
      await _writeEncryptedSnapshotAtomically(primary, snapshot, newDerived);
      _keys?.zeroize();
      _keys = newDerived;
    } on Object {
      newDerived.zeroize();
      rethrow;
    } finally {
      oldDerived.zeroize();
    }
  });

  /// Rolls back an uncommitted [beginRekey] after a failed keystore write.
  Future<void> rollbackRekey(List<int> oldEncryptionKey) =>
      _mutex.protect(() async {
        if (_closed) {
          return;
        }
        final _DerivedStoreKeys oldDerived = _DerivedStoreKeys.derive(
          masterKey: oldEncryptionKey,
          normalizedWalletId: normalizedWalletId,
        );
        final File primary = storeFile;
        final File backup = _rekeyBackupFile;
        if (await backup.exists()) {
          final Uint8List rawBackup = await backup.readAsBytes();
          await _writeRawBytesAtomically(primary, rawBackup);
          await _deleteFileIfExists(backup);
        } else if (_map.isNotEmpty) {
          await _writeEncryptedSnapshotAtomically(primary, _map, oldDerived);
        }
        _keys?.zeroize();
        _keys = oldDerived;
      });

  /// Commits a [beginRekey] once the updated keystore metadata has been
  /// persisted on disk.
  Future<void> commitRekey() => _mutex.protect(() async {
    await _deleteFileIfExists(_rekeyBackupFile);
  });

  /// Locks this store in memory, zeroizing derived encryption/MAC keys and
  /// clearing decrypted entries without modifying the encrypted file on disk.
  Future<void> close() => _mutex.protect(() async {
    if (_closed) {
      return;
    }
    _closed = true;
    _initialized = false;
    _map.clear();
    _keys?.zeroize();
    _keys = null;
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

  @override
  Future<void> set(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _mutex.protect(() async {
      _checkInitialized();
      final String prefixed = _addPrefix(key);
      final Map<String, dynamic> copy = _deepCloneJsonMap(value);
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..[prefixed] = copy;
      await _writeEncryptedSnapshotAtomically(storeFile, next, _requireKeys());
      _map[prefixed] = copy;
    });
  }

  @override
  Future<void> update(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _mutex.protect(() async {
      _checkInitialized();
      final String prefixed = _addPrefix(key);
      if (!_map.containsKey(prefixed)) {
        // ReownCoreError does not implement Error/Exception upstream.
        // ignore: only_throw_errors
        throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
      }
      final Map<String, dynamic> copy = _deepCloneJsonMap(value);
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..[prefixed] = copy;
      await _writeEncryptedSnapshotAtomically(storeFile, next, _requireKeys());
      _map[prefixed] = copy;
    });
  }

  @override
  Future<void> delete(String key) {
    _checkInitialized();
    return _mutex.protect(() async {
      _checkInitialized();
      final String prefixed = _addPrefix(key);
      if (!_map.containsKey(prefixed)) {
        return;
      }
      final Map<String, Map<String, dynamic>> next =
          Map<String, Map<String, dynamic>>.from(_map)..remove(prefixed);
      await _writeEncryptedSnapshotAtomically(storeFile, next, _requireKeys());
      _map.remove(prefixed);
    });
  }

  @override
  Future<void> deleteAll() {
    _checkInitialized();
    return _mutex.protect(() async {
      _checkInitialized();
      final Map<String, Map<String, dynamic>> next =
          <String, Map<String, dynamic>>{
            for (final MapEntry<String, Map<String, dynamic>> e in _map.entries)
              if (!e.key.startsWith(storagePrefix)) e.key: e.value,
          };
      await _writeEncryptedSnapshotAtomically(storeFile, next, _requireKeys());
      _map
        ..clear()
        ..addAll(next);
    });
  }

  _DerivedStoreKeys _requireKeys() {
    final _DerivedStoreKeys? current = _keys;
    if (_closed || current == null) {
      throw StateError('EncryptedWalletConnectStore has been closed');
    }
    return current;
  }

  Future<Map<String, Map<String, dynamic>>> _readAndDecryptFile(
    File file,
    _DerivedStoreKeys derivedKeys,
  ) async {
    final Uint8List rawBytes = await file.readAsBytes();
    return _decryptBytes(rawBytes, derivedKeys);
  }

  Map<String, Map<String, dynamic>> _decryptBytes(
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
    return result;
  }

  Uint8List _encryptSnapshotBytes(
    Map<String, Map<String, dynamic>> snapshot,
    _DerivedStoreKeys derivedKeys,
  ) {
    final Uint8List plainBytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'version': _envelopeVersion,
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
    _DerivedStoreKeys derivedKeys,
  ) async {
    final Uint8List encoded = _encryptSnapshotBytes(snapshot, derivedKeys);
    await _writeRawBytesAtomically(targetFile, encoded);
  }

  Future<void> _writeRawBytesAtomically(
    File targetFile,
    Uint8List bytes,
  ) async {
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
