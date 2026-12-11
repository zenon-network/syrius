// Async dart:io checks are used intentionally to avoid blocking the UI isolate
// during wallet unlock and per-wallet swap database recovery.
// ignore_for_file: avoid_slow_async_io

import 'dart:io';

import 'package:drift/drift.dart'
    show CouldNotRollBackException, DriftWrappedException;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hex/hex.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart';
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
  HtlcSwapLocalStorageApi({
    File? databaseFile,
    Directory? cacheDirectory,
    this._onDatabaseQuarantined,
    @visibleForTesting
    Future<HtlcSwapsDatabase> Function(File file, List<int> encryptionKey)?
    openConnection,
    @visibleForTesting
    Future<File> Function(File file, String newPath)? renameFile,
  }) : _fixedDatabaseFile = databaseFile,
       _cacheDirectory = cacheDirectory,
       _openConnectionOverride = openConnection,
       _renameFileOverride = renameFile,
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

  static const int _kMaxQuarantineRecoveryCandidates = 20;
  static final RegExp _kQuarantinedSuffixPattern = RegExp(
    r'^(\d+)(?:\.(\d+))?$',
  );

  final File? _fixedDatabaseFile;
  final Directory? _cacheDirectory;
  final void Function(String quarantinedPath)? _onDatabaseQuarantined;
  final Future<HtlcSwapsDatabase> Function(File file, List<int> encryptionKey)?
  _openConnectionOverride;
  final Future<File> Function(File file, String newPath)? _renameFileOverride;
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
  /// opening fails with a clear SQLite corruption or wrong-key error
  /// (`SQLITE_NOTADB` / `SQLITE_CORRUPT`), the unreadable database is renamed
  /// to `<path>.corrupt.<timestamp>` without deleting any `.rekey-backup`.
  /// Before creating a fresh database, up to 20 newest `<path>.corrupt.*`
  /// files for this wallet are probed with [encryptionKey] and the newest
  /// matching one is restored in place (supporting pre-existing duplicate
  /// keystores sharing a base address under different passwords without
  /// unbounded `.corrupt.*` growth). When no matching quarantined database is
  /// found, a fresh encrypted database is created and [onDatabaseQuarantined]
  /// is invoked with the quarantined path. Transient errors (such as
  /// locked/busy or I/O failures) and failed renames always re-throw without
  /// destroying files.
  Future<void> open(
    List<int> encryptionKey, {
    String? walletId,
    bool allowLegacyMigration = true,
    bool? quarantineOnOpenFailure,
    void Function(String quarantinedPath)? onDatabaseQuarantined,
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
    bool quarantined = false;
    bool restoredFromQuarantine = false;
    String? quarantinedPath;

    if (shouldQuarantine && !await _storageFile.exists()) {
      restoredFromQuarantine = await _restoreMatchingQuarantinedDatabase(
        encryptionKey,
      );
    }

    try {
      _connection = await _openConnection(_storageFile, encryptionKey);
    } on Object catch (openError) {
      final bool isCorruptionOrWrongKey = _isQuarantinableCorruptionError(
        openError,
      );
      if (!isCorruptionOrWrongKey) {
        rethrow;
      }

      bool recovered = false;
      if (await _rekeyBackupFile.exists()) {
        try {
          final HtlcSwapsDatabase backupConnection = await _openConnection(
            _rekeyBackupFile,
            encryptionKey,
          );
          await backupConnection.close();
          await _deleteSqliteFiles(_storageFile);
          await _renameFile(_rekeyBackupFile, _storageFile.path);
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
        quarantinedPath = await _quarantineUnreadableDatabase(openError);
        restoredFromQuarantine = await _restoreMatchingQuarantinedDatabase(
          encryptionKey,
          excludePath: quarantinedPath,
        );
        _connection = await _openConnection(_storageFile, encryptionKey);
        quarantined = true;
      }
    }

    if (quarantined || restoredFromQuarantine) {
      if (quarantined && quarantinedPath != null && !restoredFromQuarantine) {
        (onDatabaseQuarantined ?? _onDatabaseQuarantined)?.call(
          quarantinedPath,
        );
      }
      return;
    }

    try {
      await _deleteSqliteFiles(_rekeyBackupFile);
    } on FileSystemException {
      // A valid primary database makes a stale encrypted backup disposable.
    }
  });

  static bool _isQuarantinableCorruptionError(Object error) {
    final SqliteException? sqliteError = _unwrapSqliteException(error);
    if (sqliteError != null) {
      final int primaryCode = sqliteError.resultCode;
      final int maskedCode = sqliteError.extendedResultCode & 0xFF;
      if (primaryCode == 26 ||
          primaryCode == 11 ||
          maskedCode == 26 ||
          maskedCode == 11) {
        return true;
      }
      final String lowerMessage = sqliteError.message.toLowerCase();
      return lowerMessage.contains('file is not a database') ||
          lowerMessage.contains('database disk image is malformed');
    }
    final String lowerText = error.toString().toLowerCase();
    return lowerText.contains('file is not a database') ||
        lowerText.contains('database disk image is malformed');
  }

  static SqliteException? _unwrapSqliteException(Object error) {
    Object? current = error;
    for (int depth = 0; depth < 5 && current != null; depth += 1) {
      if (current is SqliteException) {
        return current;
      }
      if (current is DriftWrappedException) {
        current = current.cause;
      } else if (current is CouldNotRollBackException) {
        current = current.cause;
      } else {
        return null;
      }
    }
    return null;
  }

  Future<File> _renameFile(File file, String newPath) {
    final Future<File> Function(File file, String newPath)? override =
        _renameFileOverride;
    if (override != null) {
      return override(file, newPath);
    }
    return file.rename(newPath);
  }

  Future<String?> _quarantineUnreadableDatabase(Object error) async {
    String? quarantinedPath;
    if (await _storageFile.exists()) {
      final int timestamp = DateTime.now().millisecondsSinceEpoch;
      String candidatePath = '${_storageFile.path}.corrupt.$timestamp';
      int suffix = 1;
      while (await File(candidatePath).exists()) {
        candidatePath = '${_storageFile.path}.corrupt.$timestamp.$suffix';
        suffix += 1;
      }
      // Never delete the database if renaming fails — re-throw so swap
      // preimages in the unreadable file are preserved for recovery.
      await _renameFile(_storageFile, candidatePath);
      quarantinedPath = candidatePath;
    }

    final File walFile = File('${_storageFile.path}-wal');
    if (await walFile.exists()) {
      try {
        if (quarantinedPath != null) {
          await _renameFile(walFile, '$quarantinedPath-wal');
        } else {
          await walFile.delete();
        }
      } on FileSystemException {
        try {
          await walFile.delete();
        } on FileSystemException {
          // Best-effort cleanup of stale SQLite WAL sidecar.
        }
      }
    }
    final File shmFile = File('${_storageFile.path}-shm');
    if (await shmFile.exists()) {
      try {
        await shmFile.delete();
      } on FileSystemException {
        // Best-effort cleanup of stale SQLite SHM sidecar.
      }
    }
    // Keep _rekeyBackupFile untouched during quarantine so any prior backup
    // remains recoverable on disk.
    Logger('HtlcSwapLocalStorageApi').warning(
      'Quarantined unreadable per-wallet HTLC swaps database '
      '(${formatSafeSwapErrorSummary(error)}) to '
      '${quarantinedPath ?? _storageFile.path}; creating fresh database.',
    );
    return quarantinedPath;
  }

  Future<bool> _restoreMatchingQuarantinedDatabase(
    List<int> encryptionKey, {
    String? excludePath,
  }) async {
    final Directory parent = _storageFile.parent;
    if (!await parent.exists()) {
      return false;
    }

    final String corruptPrefix =
        '${path.basename(_storageFile.path).toLowerCase()}.corrupt.';
    final String? normalizedExcluded = excludePath != null
        ? path.normalize(excludePath)
        : null;
    final List<_QuarantinedCandidate> candidates = <_QuarantinedCandidate>[];

    await for (final FileSystemEntity entity in parent.list()) {
      if (entity is! File) {
        continue;
      }
      if (normalizedExcluded != null &&
          path.normalize(entity.path) == normalizedExcluded) {
        continue;
      }
      final String baseName = path.basename(entity.path);
      if (!baseName.toLowerCase().startsWith(corruptPrefix)) {
        continue;
      }
      final String suffixPart = baseName.substring(corruptPrefix.length);
      final RegExpMatch? match = _kQuarantinedSuffixPattern.firstMatch(
        suffixPart,
      );
      if (match == null) {
        continue;
      }
      final int? timestamp = int.tryParse(match.group(1)!);
      if (timestamp == null) {
        continue;
      }
      final int collisionSuffix = match.group(2) != null
          ? int.tryParse(match.group(2)!) ?? 0
          : 0;
      DateTime lastModified;
      try {
        lastModified = await entity.lastModified();
      } on FileSystemException {
        lastModified = DateTime.fromMillisecondsSinceEpoch(0);
      }
      candidates.add(
        _QuarantinedCandidate(
          file: entity,
          timestamp: timestamp,
          collisionSuffix: collisionSuffix,
          lastModified: lastModified,
        ),
      );
    }

    if (candidates.isEmpty) {
      return false;
    }

    candidates.sort((_QuarantinedCandidate a, _QuarantinedCandidate b) {
      final int byTimestamp = b.timestamp.compareTo(a.timestamp);
      if (byTimestamp != 0) {
        return byTimestamp;
      }
      final int bySuffix = b.collisionSuffix.compareTo(a.collisionSuffix);
      if (bySuffix != 0) {
        return bySuffix;
      }
      return b.lastModified.compareTo(a.lastModified);
    });

    Object? firstTransientError;
    StackTrace? firstTransientStackTrace;

    for (final _QuarantinedCandidate candidate in candidates.take(
      _kMaxQuarantineRecoveryCandidates,
    )) {
      final bool canOpen;
      try {
        canOpen = await _canOpenQuarantinedCandidate(
          candidate.file,
          encryptionKey,
        );
      } on Object catch (error, stackTrace) {
        if (firstTransientError == null) {
          firstTransientError = error;
          firstTransientStackTrace = stackTrace;
        }
        continue;
      }
      if (!canOpen) {
        continue;
      }
      try {
        // Never delete a quarantined database if restoring it fails.
        await _renameFile(candidate.file, _storageFile.path);
      } on FileSystemException catch (error, stackTrace) {
        if (firstTransientError == null) {
          firstTransientError = error;
          firstTransientStackTrace = stackTrace;
        }
        continue;
      }

      final File candidateWal = File('${candidate.file.path}-wal');
      final File targetWal = File('${_storageFile.path}-wal');
      if (await candidateWal.exists()) {
        File? displacedTargetWal;
        if (await targetWal.exists()) {
          final String displacedPath = await _uniqueSidecarPath(
            '${targetWal.path}.displaced',
          );
          try {
            await _renameFile(targetWal, displacedPath);
            displacedTargetWal = File(displacedPath);
          } on FileSystemException {
            // Preserve existing target WAL if it cannot be moved aside.
          }
        }
        if (!await targetWal.exists()) {
          try {
            await _renameFile(candidateWal, targetWal.path);
            if (displacedTargetWal != null &&
                await displacedTargetWal.exists()) {
              try {
                await displacedTargetWal.delete();
              } on FileSystemException {
                // Best-effort cleanup of superseded WAL sidecar.
              }
            }
          } on FileSystemException {
            // Restore displaced target WAL if moving candidateWal fails.
            if (displacedTargetWal != null &&
                await displacedTargetWal.exists()) {
              try {
                await _renameFile(displacedTargetWal, targetWal.path);
              } on FileSystemException {
                // Best-effort restoration of displaced WAL sidecar.
              }
            }
          }
        }
      }
      // When candidateWal does not exist, leave any existing targetWal intact:
      // if an earlier quarantine stopped after moving the main DB file and
      // before moving its WAL, targetWal still holds committed frames for this
      // candidate (and SQLite safely ignores WAL files with mismatched salts).

      for (final File shmFile in <File>[
        File('${candidate.file.path}-shm'),
        File('${_storageFile.path}-shm'),
      ]) {
        if (await shmFile.exists()) {
          try {
            await shmFile.delete();
          } on FileSystemException {
            // Best-effort cleanup of stale SQLite SHM sidecar.
          }
        }
      }

      Logger('HtlcSwapLocalStorageApi').info(
        'Restored matching per-wallet HTLC swaps database from '
        '${candidate.file.path}.',
      );
      return true;
    }

    if (firstTransientError != null) {
      Error.throwWithStackTrace(firstTransientError, firstTransientStackTrace!);
    }

    return false;
  }

  Future<String> _uniqueSidecarPath(String prefix) async {
    final int timestamp = DateTime.now().millisecondsSinceEpoch;
    String candidatePath = '$prefix.$timestamp';
    int suffix = 1;
    while (await File(candidatePath).exists()) {
      candidatePath = '$prefix.$timestamp.$suffix';
      suffix += 1;
    }
    return candidatePath;
  }

  Future<bool> _canOpenQuarantinedCandidate(
    File candidate,
    List<int> encryptionKey,
  ) async {
    if (!await candidate.exists()) {
      return false;
    }
    try {
      if (await candidate.length() <= 0) {
        return false;
      }
    } on FileSystemException {
      if (!await candidate.exists()) {
        return false;
      }
      rethrow;
    }

    final Future<HtlcSwapsDatabase> Function(File, List<int>)? override =
        _openConnectionOverride;
    if (override != null) {
      HtlcSwapsDatabase? connection;
      try {
        connection = await override(candidate, encryptionKey);
        return true;
      } on Object catch (error) {
        if (_isQuarantinableCorruptionError(error)) {
          return false;
        }
        rethrow;
      } finally {
        try {
          await connection?.close();
        } on Object catch (_) {
          // Best-effort cleanup of test probe connection.
        }
      }
    }

    if (encryptionKey.length != 32 ||
        encryptionKey.any((int byte) => byte < 0 || byte > 255)) {
      return false;
    }

    final String keyHex = HEX.encode(encryptionKey);
    Database? database;
    try {
      database = sqlite3.open(candidate.path, mode: OpenMode.readWrite);
      if (database.select('PRAGMA cipher;').isEmpty) {
        throw UnsupportedError(
          'SQLite3MultipleCiphers is required for HTLC swap storage',
        );
      }
      database
        ..execute("PRAGMA cipher = 'sqlcipher';")
        ..execute('PRAGMA legacy = 4;')
        ..execute("PRAGMA hexkey = '$keyHex';")
        ..select('SELECT count(*) FROM sqlite_master;');
      return true;
    } on Object catch (error) {
      if (_isQuarantinableCorruptionError(error)) {
        return false;
      }
      rethrow;
    } finally {
      try {
        database?.close();
      } on Object catch (_) {
        // Best-effort cleanup of native SQLite probe handle.
      }
    }
  }

  /// Closes the database connection, optionally resetting the remembered
  /// storage file target back to the default/legacy path when switching away
  /// from a wallet so a subsequent unqualified [deleteDatabase] call cannot
  /// delete the previous wallet's database.
  Future<void> close({bool clearActiveFile = false}) =>
      _mutex.protect(() async {
        await _closeConnection();
        if (clearActiveFile) {
          _storageFile = _fixedDatabaseFile ?? _legacyDatabaseFile;
        }
      });

  /// Closes (if active) and deletes ONLY the per-wallet swap database, rekey
  /// backup, and quarantined `.corrupt.*` copies for [walletId] without
  /// disturbing other wallets' swap databases.
  Future<void> deleteDatabaseForWallet(String walletId) =>
      _mutex.protect(() => _deleteDatabaseForWalletLocked(walletId));

  Future<void> _deleteDatabaseForWalletLocked(String walletId) async {
    final File targetFile =
        _fixedDatabaseFile ??
        databaseFileForWallet(walletId, cacheDirectory: _cacheDirectory);
    if (path.normalize(_storageFile.path) == path.normalize(targetFile.path)) {
      if (_connection != null) {
        await _closeConnection();
      }
      _storageFile = _fixedDatabaseFile ?? _legacyDatabaseFile;
    }
    await _deleteSqliteFiles(targetFile);
    await _deleteSqliteFiles(File('${targetFile.path}.rekey-backup'));
    final Directory parent = targetFile.parent;
    if (await parent.exists()) {
      final String corruptPrefix =
          '${path.basename(targetFile.path).toLowerCase()}.corrupt.';
      await for (final FileSystemEntity entity in parent.list()) {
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
  }

  /// Closes and deletes the swap database(s) and any rekey backups.
  ///
  /// When [walletBaseAddress] is provided, deletes ONLY that wallet's
  /// per-wallet database, rekey backup, and quarantined `.corrupt.*` copies
  /// without disturbing other wallets (used for targeted cold resets).
  ///
  /// When [walletBaseAddress] is omitted, deletes the active/legacy database
  /// and — when [purgeOrphanedPerWalletDatabases] is `true` — also sweeps
  /// orphaned `htlc_swaps_*.sqlite*` files during a full reset when no wallets
  /// remain on disk.
  Future<void> deleteDatabase({
    String? walletBaseAddress,
    bool purgeOrphanedPerWalletDatabases = false,
  }) => _mutex.protect(() async {
    if (walletBaseAddress != null && walletBaseAddress.trim().isNotEmpty) {
      await _deleteDatabaseForWalletLocked(walletBaseAddress);
      return;
    }
    await _closeConnection();
    await _deleteSqliteFiles(_storageFile);
    await _deleteSqliteFiles(_rekeyBackupFile);
    if (_fixedDatabaseFile == null) {
      await _deleteSqliteFiles(_legacyDatabaseFile);
      await _deleteSqliteFiles(
        File('${_legacyDatabaseFile.path}.rekey-backup'),
      );
      if (purgeOrphanedPerWalletDatabases) {
        final Directory dir = _cacheDirectory ?? znnDefaultPaths.cache;
        if (await dir.exists()) {
          await for (final FileSystemEntity entity in dir.list()) {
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
    if (path.normalize(_storageFile.path) ==
        path.normalize(_legacyDatabaseFile.path)) {
      return;
    }
    final File legacyBackup = File('${_legacyDatabaseFile.path}.rekey-backup');
    if (await _storageFile.exists()) {
      // Resume an interrupted legacy migration if the primary file was already
      // moved and its legacy rekey backup was left behind.
      if (!await _legacyDatabaseFile.exists() &&
          await legacyBackup.exists() &&
          !await _rekeyBackupFile.exists()) {
        try {
          await _renameFile(legacyBackup, _rekeyBackupFile.path);
        } on FileSystemException {
          // Leave legacy backup intact if moving fails.
        }
      }
      return;
    }
    if (!await _legacyDatabaseFile.exists()) {
      if (await legacyBackup.exists() && !await _rekeyBackupFile.exists()) {
        try {
          final HtlcSwapsDatabase backupConnection = await _openConnection(
            legacyBackup,
            encryptionKey,
          );
          await backupConnection.close();
          await _renameFile(legacyBackup, _rekeyBackupFile.path);
        } on Object catch (_) {
          // Legacy backup belongs to another key or cannot be opened.
        }
      }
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

    await _renameFile(_legacyDatabaseFile, _storageFile.path);
    for (final String suffix in <String>['-wal', '-shm']) {
      final File sidecar = File('${_legacyDatabaseFile.path}$suffix');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
    if (await legacyBackup.exists() && !await _rekeyBackupFile.exists()) {
      await _renameFile(legacyBackup, _rekeyBackupFile.path);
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

  /// Returns the last applied embedded-node wipe generation for [chainId].
  Future<int> readLastAppliedWipeGeneration(int chainId) => _withDao(
    (HtlcSwapsDao dao) => dao.readLastAppliedWipeGeneration(chainId),
  );

  /// Atomically resets the last scanned HTLC block height to `0` and records
  /// [wipeGeneration] for [chainId].
  Future<void> resetLastCheckedHtlcBlockHeightForGeneration({
    required int chainId,
    required int wipeGeneration,
  }) => _withDao(
    (HtlcSwapsDao dao) => dao.resetLastCheckedHtlcBlockHeightForGeneration(
      chainId: chainId,
      wipeGeneration: wipeGeneration,
    ),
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
    final Future<HtlcSwapsDatabase> Function(File, List<int>)? override =
        _openConnectionOverride;
    if (override != null) {
      return await override(file, encryptionKey);
    }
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
    if (!await _rekeyBackupFile.exists()) {
      throw StateError('The HTLC swaps rekey backup does not exist');
    }

    await _deleteSqliteFiles(_storageFile);
    await _rekeyBackupFile.rename(_storageFile.path);
    _connection = await _openConnection(_storageFile, oldEncryptionKey);
  }

  Future<void> _deleteSqliteFiles(File storageFile) async {
    for (final String suffix in <String>['', '-wal', '-shm']) {
      final File file = File('${storageFile.path}$suffix');
      if (await file.exists()) {
        await file.delete();
      }
    }
  }
}

class _QuarantinedCandidate {
  const _QuarantinedCandidate({
    required this.file,
    required this.timestamp,
    required this.collisionSuffix,
    required this.lastModified,
  });

  final File file;
  final int timestamp;
  final int collisionSuffix;
  final DateTime lastModified;
}
