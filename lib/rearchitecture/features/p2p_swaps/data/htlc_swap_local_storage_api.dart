import 'dart:convert';
import 'dart:io';

import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_dao.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_database.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Provides encrypted local storage for HTLC swap data, isolated per wallet
/// when opened with a `walletBaseAddress`.
class HtlcSwapLocalStorageApi {
  /// Creates storage backed by [databaseFile] (fixed file override for tests),
  /// or per-wallet encrypted databases inside `cacheDirectory` (defaulting to
  /// `znnDefaultPaths.cache`).
  HtlcSwapLocalStorageApi({File? databaseFile, Directory? cacheDirectory})
    : _fixedStorageFile = databaseFile,
      _customCacheDirectory = cacheDirectory;

  final File? _fixedStorageFile;
  final Directory? _customCacheDirectory;
  final Mutex _mutex = Mutex();

  HtlcSwapsDatabase? _connection;
  File? _activeStorageFile;

  /// Resolves the per-wallet SQLCipher database file path for
  /// [walletBaseAddress].
  static File storageFileForWallet(
    String walletBaseAddress, {
    Directory? cacheDirectory,
  }) {
    final String sanitized = walletBaseAddress.trim().replaceAll(
      RegExp('[^a-zA-Z0-9_-]'),
      '_',
    );
    final String baseName = path.basenameWithoutExtension(kHtlcSwapsDatabase);
    final String extension = path.extension(kHtlcSwapsDatabase);
    final Directory dir = cacheDirectory ?? znnDefaultPaths.cache;
    return File(path.join(dir.path, '${baseName}_$sanitized$extension'));
  }

  File get _legacyStorageFile => File(
    path.join(
      (_customCacheDirectory ?? znnDefaultPaths.cache).path,
      kHtlcSwapsDatabase,
    ),
  );

  File get _storageFile =>
      _activeStorageFile ?? _fixedStorageFile ?? _legacyStorageFile;

  File _rekeyBackupFileFor(File storageFile) =>
      File('${storageFile.path}.rekey-backup');

  File get _rekeyBackupFile => _rekeyBackupFileFor(_storageFile);

  File _resolveTargetStorageFile(String? walletBaseAddress) {
    final File? fixed = _fixedStorageFile;
    if (fixed != null) {
      return fixed;
    }
    if (walletBaseAddress != null && walletBaseAddress.trim().isNotEmpty) {
      return storageFileForWallet(
        walletBaseAddress,
        cacheDirectory: _customCacheDirectory,
      );
    }
    return _legacyStorageFile;
  }

  /// Opens the database with [encryptionKey] (scoped to [walletBaseAddress]
  /// when provided and no fixed database file was injected), closing any
  /// previously open database belonging to a different wallet and seamlessly
  /// migrating a single-wallet legacy database when it belongs to this wallet.
  Future<void> open(
    List<int> encryptionKey, {
    String? walletBaseAddress,
    Iterable<String>? walletAddresses,
  }) => _mutex.protect(() async {
    final File targetFile = _resolveTargetStorageFile(walletBaseAddress);
    if (_connection != null) {
      if (_activeStorageFile?.path == targetFile.path) {
        return;
      }
      await _closeConnection();
    }

    await targetFile.parent.create(recursive: true);

    if (_fixedStorageFile == null &&
        targetFile.path != _legacyStorageFile.path) {
      await _migrateLegacyDatabaseIfOwned(
        targetFile: targetFile,
        encryptionKey: encryptionKey,
        walletAddresses: walletAddresses,
      );
    }

    final File backupFile = _rekeyBackupFileFor(targetFile);
    try {
      _connection = await _openConnection(targetFile, encryptionKey);
    } catch (_) {
      if (!backupFile.existsSync()) {
        rethrow;
      }

      final HtlcSwapsDatabase backupConnection = await _openConnection(
        backupFile,
        encryptionKey,
      );
      await backupConnection.close();
      await _deleteSqliteFiles(targetFile);
      await backupFile.rename(targetFile.path);
      _connection = await _openConnection(targetFile, encryptionKey);
    }
    _activeStorageFile = targetFile;

    try {
      await _deleteSqliteFiles(backupFile);
    } on FileSystemException {
      // A valid primary database makes a stale encrypted backup disposable.
    }
  });

  Future<void> _migrateLegacyDatabaseIfOwned({
    required File targetFile,
    required List<int> encryptionKey,
    required Iterable<String>? walletAddresses,
  }) async {
    if (targetFile.existsSync() ||
        _rekeyBackupFileFor(targetFile).existsSync()) {
      return;
    }
    final File legacyFile = _legacyStorageFile;
    final File legacyBackup = _rekeyBackupFileFor(legacyFile);
    if (!legacyFile.existsSync() && !legacyBackup.existsSync()) {
      return;
    }

    File? sourceFile;
    HtlcSwapsDatabase? legacyConnection;
    if (legacyFile.existsSync()) {
      try {
        legacyConnection = await _openConnection(legacyFile, encryptionKey);
        sourceFile = legacyFile;
      } on Object {
        // Legacy database may belong to another wallet or require backup
        // recovery.
      }
    }
    if (legacyConnection == null && legacyBackup.existsSync()) {
      try {
        legacyConnection = await _openConnection(legacyBackup, encryptionKey);
        sourceFile = legacyBackup;
      } on Object {
        return;
      }
    }
    if (legacyConnection == null || sourceFile == null) {
      return;
    }

    bool shouldMigrate = false;
    try {
      final List<HtlcSwapEntry> entries = await legacyConnection.htlcSwapsDao
          .readAllSwapEntries();
      final Set<String> knownAddresses =
          walletAddresses?.where((String a) => a.isNotEmpty).toSet() ??
          const <String>{};
      shouldMigrate =
          entries.isNotEmpty &&
          (knownAddresses.isEmpty ||
              entries.any((HtlcSwapEntry entry) {
                final String? selfAddress = _extractSelfAddress(
                  entry.payloadJson,
                );
                return selfAddress != null &&
                    knownAddresses.contains(selfAddress);
              }));
      if (shouldMigrate) {
        await legacyConnection.customStatement(
          'PRAGMA wal_checkpoint(TRUNCATE);',
        );
      }
    } on Object {
      shouldMigrate = false;
    } finally {
      await legacyConnection.close();
    }

    if (!shouldMigrate) {
      return;
    }

    await _deleteSidecarSqliteFiles(sourceFile);
    await sourceFile.rename(targetFile.path);
    if (sourceFile.path == legacyFile.path) {
      await _deleteSqliteFiles(legacyBackup);
    } else {
      await _deleteSqliteFiles(legacyFile);
    }
  }

  /// Closes the database connection, optionally clearing the remembered active
  /// storage file when switching away from a wallet so a subsequent
  /// unqualified [deleteDatabase] call cannot delete the previous wallet's
  /// database.
  Future<void> close({bool clearActiveFile = false}) =>
      _mutex.protect(() async {
        await _closeConnection();
        if (clearActiveFile) {
          _activeStorageFile = null;
        }
      });

  /// Closes and deletes the active (or [walletBaseAddress]-scoped) database
  /// and any rekey backup.
  Future<void> deleteDatabase({String? walletBaseAddress}) =>
      _mutex.protect(() async {
        final File targetFile =
            walletBaseAddress != null &&
                walletBaseAddress.trim().isNotEmpty &&
                _fixedStorageFile == null
            ? storageFileForWallet(
                walletBaseAddress,
                cacheDirectory: _customCacheDirectory,
              )
            : _storageFile;
        if (_activeStorageFile == null ||
            _activeStorageFile!.path == targetFile.path) {
          await _closeConnection();
          _activeStorageFile = null;
        }
        await _deleteSqliteFiles(targetFile);
        await _deleteSqliteFiles(_rekeyBackupFileFor(targetFile));
      });

  /// Deletes any stale per-wallet database (and rekey backup) for
  /// [walletBaseAddress] that cannot be opened with [encryptionKey].
  ///
  /// Used during keystore creation / re-import with a fresh password so an
  /// orphaned per-wallet swap database encrypted under an earlier password
  /// cannot block post-decryption initialization. Preserves readable databases
  /// (same password) and does not alter normal [open] failure semantics when
  /// unlocking an existing wallet with an incorrect password.
  Future<void> clearStaleUnreadableDatabase({
    required String walletBaseAddress,
    required List<int> encryptionKey,
  }) => _mutex.protect(() async {
    if (_fixedStorageFile != null || walletBaseAddress.trim().isEmpty) {
      return;
    }
    final File targetFile = storageFileForWallet(
      walletBaseAddress,
      cacheDirectory: _customCacheDirectory,
    );
    final File backupFile = _rekeyBackupFileFor(targetFile);
    if (!targetFile.existsSync() && !backupFile.existsSync()) {
      return;
    }

    if (_activeStorageFile?.path == targetFile.path) {
      await _closeConnection();
      _activeStorageFile = null;
    }

    if (targetFile.existsSync()) {
      try {
        final HtlcSwapsDatabase probe = await _openConnection(
          targetFile,
          encryptionKey,
        );
        await probe.close();
        return;
      } on Object {
        // Existing per-wallet database cannot be opened with the fresh key.
      }
    }

    if (backupFile.existsSync()) {
      try {
        final HtlcSwapsDatabase probe = await _openConnection(
          backupFile,
          encryptionKey,
        );
        await probe.close();
        return;
      } on Object {
        // Stale rekey backup also cannot be opened with the fresh key.
      }
    }

    await _deleteSqliteFiles(targetFile);
    await _deleteSqliteFiles(backupFile);
  });

  /// Re-encrypts the database while retaining a rollback backup.
  Future<void> beginRekey({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
  }) => _mutex.protect(() async {
    final HtlcSwapsDatabase connection = _requireConnection();
    await connection.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
    await _closeConnection();
    await _deleteSqliteFiles(_rekeyBackupFile);
    await _storageFile.copy(_rekeyBackupFile.path);

    try {
      _connection = await _openConnection(_storageFile, oldEncryptionKey);
      await _connection!.rekey(newEncryptionKey);
      await _closeConnection();
      _connection = await _openConnection(_storageFile, newEncryptionKey);
    } catch (_) {
      await _restoreRekeyBackup(oldEncryptionKey);
      rethrow;
    }
  });

  /// Commits a completed rekey by deleting its backup.
  Future<void> commitRekey() => _mutex.protect(() async {
    try {
      await _deleteSqliteFiles(_rekeyBackupFile);
    } on FileSystemException {
      // A stale encrypted backup is removed the next time the database opens.
    }
  });

  /// Restores the rekey backup using [oldEncryptionKey].
  Future<void> rollbackRekey(List<int> oldEncryptionKey) =>
      _mutex.protect(() => _restoreRekeyBackup(oldEncryptionKey));

  /// Returns all stored swaps ordered by descending start time.
  Future<List<HtlcSwapEntry>> readAllSwapEntries() =>
      _withDao((HtlcSwapsDao dao) => dao.readAllSwapEntries());

  /// Watches all stored swaps ordered by descending start time.
  Stream<List<HtlcSwapEntry>> watchAllSwapEntries() =>
      _requireConnection().htlcSwapsDao.watchAllSwapEntries();

  /// Returns swaps on [chainId] whose state is included in [states].
  Future<List<HtlcSwapEntry>> readSwapEntriesByState(
    int chainId,
    List<String> states,
  ) => _withDao(
    (HtlcSwapsDao dao) => dao.readSwapEntriesByState(chainId, states),
  );

  /// Returns the swap on [chainId] with [hashLock], if one exists.
  Future<HtlcSwapEntry?> readSwapEntryByHashLock(
    int chainId,
    String hashLock,
  ) => _withDao(
    (HtlcSwapsDao dao) => dao.readSwapEntryByHashLock(chainId, hashLock),
  );

  /// Returns the swap on [chainId] containing [htlcId], if one exists.
  Future<HtlcSwapEntry?> readSwapEntryByHtlcId(int chainId, String htlcId) =>
      _withDao(
        (HtlcSwapsDao dao) => dao.readSwapEntryByHtlcId(chainId, htlcId),
      );

  /// Returns the swap identified by [id], if one exists.
  Future<HtlcSwapEntry?> readSwapEntryById(String id) =>
      _withDao((HtlcSwapsDao dao) => dao.readSwapEntryById(id));

  /// Returns the last scanned HTLC block height for [chainId].
  Future<int> readLastCheckedHtlcBlockHeight(int chainId) => _withDao(
    (HtlcSwapsDao dao) => dao.readLastCheckedHtlcBlockHeight(chainId),
  );

  /// Stores [entry] and prunes eligible history beyond [maximumStoredSwaps].
  Future<void> writeSwapEntry(
    HtlcSwapEntry entry, {
    required int maximumStoredSwaps,
    required int? pruneChainId,
    required List<String> prunableStates,
  }) => _withDao(
    (HtlcSwapsDao dao) => dao.writeSwapEntry(
      entry,
      maximumStoredSwaps: maximumStoredSwaps,
      pruneChainId: pruneChainId,
      prunableStates: prunableStates,
    ),
  );

  /// Atomically stores a processed block checkpoint and optional swap update.
  Future<void> writeProcessedHtlcBlock({
    required int chainId,
    required int height,
    required HtlcSwapEntry? updatedEntry,
    required int maximumStoredSwaps,
    required List<String> prunableStates,
  }) => _withDao(
    (HtlcSwapsDao dao) => dao.writeProcessedHtlcBlock(
      chainId: chainId,
      height: height,
      updatedEntry: updatedEntry,
      maximumStoredSwaps: maximumStoredSwaps,
      prunableStates: prunableStates,
    ),
  );

  /// Stores [height] as the last scanned HTLC block for [chainId].
  Future<void> writeLastCheckedHtlcBlockHeight(int chainId, int height) =>
      _withDao(
        (HtlcSwapsDao dao) =>
            dao.writeLastCheckedHtlcBlockHeight(chainId, height),
      );

  /// Atomically inserts swap [entries] whose ids are not yet stored, without
  /// overwriting existing rows or pruning history.
  Future<void> insertMissingSwapEntries(List<HtlcSwapEntry> entries) =>
      _withDao((HtlcSwapsDao dao) => dao.insertMissingSwapEntries(entries));

  /// Deletes the swap identified by [swapId].
  Future<void> deleteSwapEntry(String swapId) =>
      _withDao((HtlcSwapsDao dao) => dao.deleteSwapEntry(swapId));

  /// Deletes swaps on [chainId] whose state is included in [states].
  Future<void> deleteSwapEntriesByState(int chainId, List<String> states) =>
      _withDao(
        (HtlcSwapsDao dao) => dao.deleteSwapEntriesByState(chainId, states),
      );

  Future<T> _withDao<T>(Future<T> Function(HtlcSwapsDao dao) operation) =>
      _mutex.protect(() => operation(_requireConnection().htlcSwapsDao));

  HtlcSwapsDatabase _requireConnection() {
    return _connection ??
        (throw StateError('The HTLC swaps database is not open'));
  }

  Future<HtlcSwapsDatabase> _openConnection(
    File file,
    List<int> encryptionKey,
  ) async {
    final HtlcSwapsDatabase connection = HtlcSwapsDatabase.encrypted(
      file,
      encryptionKey,
    );
    try {
      await connection.verifyOpen();
      return connection;
    } catch (_) {
      await connection.close();
      rethrow;
    }
  }

  Future<void> _closeConnection() async {
    final HtlcSwapsDatabase? connection = _connection;
    _connection = null;
    await connection?.close();
  }

  Future<void> _restoreRekeyBackup(List<int> oldEncryptionKey) async {
    await _closeConnection();
    if (!_rekeyBackupFile.existsSync()) {
      throw StateError('The HTLC swaps rekey backup does not exist');
    }

    await _deleteSqliteFiles(_storageFile);
    await _rekeyBackupFile.rename(_storageFile.path);
    _connection = await _openConnection(_storageFile, oldEncryptionKey);
  }

  Future<void> _deleteSqliteFiles(File storageFile) async {
    for (final String suffix in <String>['', '-wal', '-shm']) {
      final File file = File('${storageFile.path}$suffix');
      if (file.existsSync()) {
        await file.delete();
      }
    }
  }

  String? _extractSelfAddress(String payloadJson) {
    try {
      final Object? decoded = jsonDecode(payloadJson);
      if (decoded is Map<String, dynamic>) {
        final Object? value = decoded['selfAddress'];
        if (value is String && value.isNotEmpty) {
          return value;
        }
      }
    } on Object {
      // Ignore malformed payloads while checking legacy DB ownership.
    }
    return null;
  }

  Future<void> _deleteSidecarSqliteFiles(File storageFile) async {
    for (final String suffix in <String>['-wal', '-shm']) {
      final File file = File('${storageFile.path}$suffix');
      if (file.existsSync()) {
        await file.delete();
      }
    }
  }
}
