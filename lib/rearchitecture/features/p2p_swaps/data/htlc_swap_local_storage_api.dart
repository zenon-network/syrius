import 'dart:io';

import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_dao.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_database.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/utils/swap_storage_error_sanitizer.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Provides encrypted local storage for HTLC swap data, isolated per wallet
/// when opened with a wallet identifier.
class HtlcSwapLocalStorageApi {
  /// Creates storage backed by a fixed [databaseFile] (used in tests) or
  /// per-wallet database files inside [cacheDirectory] (defaulting to
  /// `znnDefaultPaths.cache`).
  HtlcSwapLocalStorageApi({File? databaseFile, Directory? cacheDirectory})
    : _fixedDatabaseFile = databaseFile,
      _cacheDirectory = cacheDirectory,
      _storageFile =
          databaseFile ??
          File(
            path.join(
              (cacheDirectory ?? znnDefaultPaths.cache).path,
              kHtlcSwapsDatabase,
            ),
          );

  /// Computes the per-wallet SQLCipher database file path for [walletId]
  /// (typically the wallet's base address).
  static File databaseFileForWallet(
    String walletId, {
    Directory? cacheDirectory,
  }) {
    final String safeId = walletId.trim().toLowerCase().replaceAll(
      RegExp('[^a-z0-9_-]'),
      '_',
    );
    final Directory dir = cacheDirectory ?? znnDefaultPaths.cache;
    return File(path.join(dir.path, 'htlc_swaps_$safeId.sqlite'));
  }

  final File? _fixedDatabaseFile;
  final Directory? _cacheDirectory;
  final Mutex _mutex = Mutex();

  File _storageFile;
  HtlcSwapsDatabase? _connection;

  /// Currently targeted SQLite database file.
  File get currentStorageFile => _storageFile;

  File get _legacyDatabaseFile => File(
    path.join(
      (_cacheDirectory ?? znnDefaultPaths.cache).path,
      kHtlcSwapsDatabase,
    ),
  );

  File get _rekeyBackupFile => File('${_storageFile.path}.rekey-backup');

  /// Opens the database for [walletId] (or the fixed/legacy database when
  /// omitted) with [encryptionKey], migrating a legacy single-wallet database
  /// when [allowLegacyMigration] is true and it decrypts cleanly with
  /// [encryptionKey], and closing any previously open database for another
  /// wallet first.
  ///
  /// For per-wallet databases (or when [quarantineOnOpenFailure] is true), if
  /// the on-disk database cannot be opened with [encryptionKey] (e.g. legacy
  /// duplicate wallet encrypted under a different password or corrupt file),
  /// the unreadable file is quarantined to `<path>.corrupt.<timestamp>` and a
  /// fresh encrypted database is created so wallet unlock is never blocked.
  Future<void> open(
    List<int> encryptionKey, {
    String? walletId,
    bool allowLegacyMigration = true,
    bool? quarantineOnOpenFailure,
  }) => _mutex.protect(() async {
    final File targetFile = _resolveTargetFile(walletId);
    final bool sameTarget =
        path.normalize(_storageFile.path) == path.normalize(targetFile.path);
    if (_connection != null && sameTarget) {
      return;
    }
    if (_connection != null) {
      await _closeConnection();
    }
    _storageFile = targetFile;

    await _storageFile.parent.create(recursive: true);
    if (allowLegacyMigration &&
        _fixedDatabaseFile == null &&
        walletId != null &&
        walletId.trim().isNotEmpty) {
      await _migrateLegacySingleDatabaseIfOwned(encryptionKey);
    }

    final bool shouldQuarantine =
        quarantineOnOpenFailure ??
        (_fixedDatabaseFile == null &&
            walletId != null &&
            walletId.trim().isNotEmpty);

    try {
      _connection = await _openConnection(_storageFile, encryptionKey);
    } on Object catch (openError) {
      bool recovered = false;
      if (_rekeyBackupFile.existsSync()) {
        try {
          final HtlcSwapsDatabase backupConnection = await _openConnection(
            _rekeyBackupFile,
            encryptionKey,
          );
          await backupConnection.close();
          await _deleteSqliteFiles(_storageFile);
          await _rekeyBackupFile.rename(_storageFile.path);
          _connection = await _openConnection(_storageFile, encryptionKey);
          recovered = true;
        } on Object catch (_) {
          if (!shouldQuarantine) {
            rethrow;
          }
        }
      }
      if (!recovered) {
        if (!shouldQuarantine) {
          rethrow;
        }
        await _quarantineUnreadableDatabase(openError);
        _connection = await _openConnection(_storageFile, encryptionKey);
      }
    }

    try {
      await _deleteSqliteFiles(_rekeyBackupFile);
    } on FileSystemException {
      // A valid primary database makes a stale encrypted backup disposable.
    }
  });

  Future<void> _quarantineUnreadableDatabase(Object error) async {
    if (_storageFile.existsSync()) {
      final int timestamp = DateTime.now().millisecondsSinceEpoch;
      String quarantinePath = '${_storageFile.path}.corrupt.$timestamp';
      int suffix = 1;
      while (File(quarantinePath).existsSync()) {
        quarantinePath = '${_storageFile.path}.corrupt.$timestamp.$suffix';
        suffix += 1;
      }
      try {
        await _storageFile.rename(quarantinePath);
      } on FileSystemException {
        await _deleteSqliteFiles(_storageFile);
      }
    }
    for (final String sidecar in <String>['-wal', '-shm']) {
      final File sidecarFile = File('${_storageFile.path}$sidecar');
      if (sidecarFile.existsSync()) {
        try {
          await sidecarFile.delete();
        } on FileSystemException {
          // Best-effort cleanup of stale SQLite WAL/SHM sidecars.
        }
      }
    }
    try {
      await _deleteSqliteFiles(_rekeyBackupFile);
    } on FileSystemException {
      // Best-effort cleanup of stale rekey backup.
    }
    Logger('HtlcSwapLocalStorageApi').warning(
      'Quarantined unreadable per-wallet HTLC swaps database '
      '(${formatSafeSwapErrorSummary(error)}); creating fresh database.',
    );
  }

  /// Closes the database connection.
  Future<void> close() => _mutex.protect(_closeConnection);

  /// Closes (if active) and deletes ONLY the per-wallet swap database for
  /// [walletId] without disturbing other wallets' swap databases.
  Future<void> deleteDatabaseForWallet(String walletId) =>
      _mutex.protect(() async {
        final File targetFile =
            _fixedDatabaseFile ??
            databaseFileForWallet(walletId, cacheDirectory: _cacheDirectory);
        if (_connection != null &&
            path.normalize(_storageFile.path) ==
                path.normalize(targetFile.path)) {
          await _closeConnection();
        }
        await _deleteSqliteFiles(targetFile);
        await _deleteSqliteFiles(File('${targetFile.path}.rekey-backup'));
        final Directory parent = targetFile.parent;
        if (parent.existsSync()) {
          final String corruptPrefix =
              '${path.basename(targetFile.path).toLowerCase()}.corrupt.';
          for (final FileSystemEntity entity in parent.listSync()) {
            if (entity is! File) {
              continue;
            }
            if (path
                .basename(entity.path)
                .toLowerCase()
                .startsWith(corruptPrefix)) {
              try {
                await entity.delete();
              } on FileSystemException {
                // Best-effort cleanup of quarantined swap databases.
              }
            }
          }
        }
      });

  /// Closes and deletes the swap database(s) and any rekey backups (used for a
  /// full reset when no wallets remain on disk).
  Future<void> deleteDatabase() => _mutex.protect(() async {
    await _closeConnection();
    await _deleteSqliteFiles(_storageFile);
    await _deleteSqliteFiles(_rekeyBackupFile);
    if (_fixedDatabaseFile == null) {
      await _deleteSqliteFiles(_legacyDatabaseFile);
      await _deleteSqliteFiles(
        File('${_legacyDatabaseFile.path}.rekey-backup'),
      );
      final Directory dir = _cacheDirectory ?? znnDefaultPaths.cache;
      if (dir.existsSync()) {
        for (final FileSystemEntity entity in dir.listSync()) {
          if (entity is! File) {
            continue;
          }
          final String name = path.basename(entity.path).toLowerCase();
          if (name.startsWith('htlc_swaps_') && name.contains('.sqlite')) {
            try {
              await entity.delete();
            } on FileSystemException {
              // Best-effort cleanup of orphaned per-wallet swap databases.
            }
          }
        }
      }
    }
  });

  File _resolveTargetFile(String? walletId) {
    final File? fixed = _fixedDatabaseFile;
    if (fixed != null) {
      return fixed;
    }
    if (walletId != null && walletId.trim().isNotEmpty) {
      return databaseFileForWallet(walletId, cacheDirectory: _cacheDirectory);
    }
    return _legacyDatabaseFile;
  }

  Future<void> _migrateLegacySingleDatabaseIfOwned(
    List<int> encryptionKey,
  ) async {
    if (_storageFile.existsSync() || !_legacyDatabaseFile.existsSync()) {
      return;
    }
    if (path.normalize(_storageFile.path) ==
        path.normalize(_legacyDatabaseFile.path)) {
      return;
    }
    try {
      final HtlcSwapsDatabase legacyConnection = await _openConnection(
        _legacyDatabaseFile,
        encryptionKey,
      );
      try {
        await legacyConnection.customStatement(
          'PRAGMA wal_checkpoint(TRUNCATE);',
        );
      } finally {
        await legacyConnection.close();
      }
    } on Object catch (_) {
      // Legacy DB belongs to another wallet (different encryption key) — keep
      // it untouched for that wallet and open a clean DB for this wallet.
      return;
    }

    await _legacyDatabaseFile.rename(_storageFile.path);
    for (final String suffix in <String>['-wal', '-shm']) {
      final File sidecar = File('${_legacyDatabaseFile.path}$suffix');
      if (sidecar.existsSync()) {
        await sidecar.delete();
      }
    }
    final File legacyBackup = File('${_legacyDatabaseFile.path}.rekey-backup');
    if (legacyBackup.existsSync()) {
      await legacyBackup.rename(_rekeyBackupFile.path);
    }
  }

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
}
