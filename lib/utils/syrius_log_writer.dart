// Async dart:io checks are used intentionally so log directory creation and
// rotation pruning never block the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart'
    show kMaxLogFileBytes, kMaxLogFiles, redactSensitiveLogText;

/// Default periodic flush interval for buffered log lines.
const Duration kDefaultLogFlushInterval = Duration(milliseconds: 250);

/// Default buffered byte threshold triggering an immediate background write.
const int kDefaultLogFlushThresholdBytes = 24 * 1024;

/// Asynchronously removes older `syrius-*.log` files in [logDirectory] so at
/// most [maxFiles] remain on disk.
Future<void> pruneSyriusLogDirectoryAsync(
  Directory logDirectory, {
  int maxFiles = kMaxLogFiles,
}) async {
  if (maxFiles < 0) {
    return;
  }
  try {
    if (!await logDirectory.exists()) {
      return;
    }
    final List<File> logFiles = <File>[];
    await for (final FileSystemEntity entity in logDirectory.list()) {
      if (entity is! File) {
        continue;
      }
      final String name = path.basename(entity.path);
      if (name.startsWith('syrius-') && name.endsWith('.log')) {
        logFiles.add(entity);
      }
    }
    if (logFiles.length <= maxFiles) {
      return;
    }
    logFiles.sort(
      (File a, File b) =>
          path.basename(b.path).compareTo(path.basename(a.path)),
    );
    for (final File stale in logFiles.skip(maxFiles)) {
      try {
        await stale.delete();
      } on Object {
        // Best-effort log rotation cleanup.
      }
    }
  } on Object {
    // Best-effort log rotation cleanup.
  }
}

/// Asynchronous, buffered rotating file writer for Syrius application logs.
///
/// Security and durability guarantees:
/// - Runs [redactSensitiveLogText] synchronously **before** appending to the
///   in-memory byte buffer so secrets never enter RAM buffers or crash dumps.
/// - UTF-8 encodes each redacted line exactly once into a [BytesBuilder].
/// - Holds an open [RandomAccessFile] handle and batches writes on a 250 ms
///   timer or 24 KiB threshold, eliminating per-line open/fsync/close syscalls.
/// - Flushes immediately (including `RandomAccessFile.flush`) for
///   [Level.SEVERE] and [Level.SHOUT] records, on rotation, and on
///   [flushAndClose] prior to process exit, and drains promptly (without
///   blocking on `fsync`) for [Level.WARNING] records.
/// - Rotates at `maxFileBytes` (default 512 KiB) and prunes asynchronously to
///   retain at most `maxFiles` (default 5) log files.
class SyriusLogWriter {
  /// Creates a [SyriusLogWriter] writing rotated logs under `logDirectory`.
  SyriusLogWriter({
    required Directory logDirectory,
    int maxFileBytes = kMaxLogFileBytes,
    int maxFiles = kMaxLogFiles,
    Duration flushInterval = kDefaultLogFlushInterval,
    int flushThresholdBytes = kDefaultLogFlushThresholdBytes,
    String Function(String input) redact = redactSensitiveLogText,
    DateTime Function()? now,
    bool echoInDebugMode = false,
  }) : this._(
         logDirectory,
         maxFileBytes,
         maxFiles,
         flushInterval,
         flushThresholdBytes,
         redact,
         now ?? DateTime.now,
         echoInDebugMode,
       );

  SyriusLogWriter._(
    this._logDirectory,
    this._maxFileBytes,
    this._maxFiles,
    this._flushInterval,
    this._flushThresholdBytes,
    this._redact,
    this._now,
    this._echoInDebugMode,
  ) {
    _currentLogFile = _nextLogFile();
  }

  final Directory _logDirectory;
  final int _maxFileBytes;
  final int _maxFiles;
  final Duration _flushInterval;
  final int _flushThresholdBytes;
  final String Function(String input) _redact;
  final DateTime Function() _now;
  final bool _echoInDebugMode;

  final BytesBuilder _pendingBytes = BytesBuilder(copy: false);
  int _pendingByteCount = 0;
  Timer? _flushTimer;

  int _rotationSequence = 0;
  late File _currentLogFile;
  RandomAccessFile? _raf;
  bool _dirEnsured = false;
  int _currentFileBytes = 0;
  int _totalBytesWritten = 0;
  int _rotationCount = 0;
  bool _closed = false;
  Future<void> _ioChain = Future<void>.value();

  /// Active log file currently targeted by this writer.
  File get currentLogFile => _currentLogFile;

  /// Cumulative redacted UTF-8 bytes written across all files by this writer.
  int get totalBytesWritten => _totalBytesWritten;

  /// Number of log file rotations performed by this writer.
  int get rotationCount => _rotationCount;

  /// Whether [flushAndClose] has been initiated.
  bool get isClosed => _closed;

  File _nextLogFile() {
    final int epochMs = _now().millisecondsSinceEpoch;
    return File(
      '${_logDirectory.path}${path.separator}'
      'syrius-$epochMs-$_rotationSequence.log',
    );
  }

  /// Formats, synchronously redacts, UTF-8 encodes once, and buffers [record].
  void writeRecord(LogRecord record) {
    final String rawLine =
        '${record.level.name} ${record.loggerName} ${record.message} '
        '${record.time}: ${record.error} ${record.stackTrace}\n';
    writeRawLine(rawLine, level: record.level);
  }

  /// Synchronously redacts [rawLine], UTF-8 encodes it once, and queues it
  /// for buffered disk output.
  ///
  /// Records at [Level.SEVERE] or [Level.SHOUT] trigger an immediate disk
  /// flush.
  void writeRawLine(String rawLine, {Level level = Level.INFO}) {
    if (_closed) {
      return;
    }

    // Always redact synchronously BEFORE touching any RAM buffer.
    final String sanitizedLine = _redact(rawLine);
    if (_echoInDebugMode && kDebugMode) {
      // Debug-only console mirror of redacted log entries.
      // ignore: avoid_print
      print(sanitizedLine);
    }

    final List<int> encoded = utf8.encode(sanitizedLine);
    if (encoded.isEmpty) {
      return;
    }

    _pendingBytes.add(encoded);
    _pendingByteCount += encoded.length;

    final bool syncToDisk = level >= Level.SEVERE;
    final bool drainPromptly =
        level >= Level.WARNING || _pendingByteCount >= _flushThresholdBytes;
    if (drainPromptly) {
      _enqueueDrain(syncToDisk: syncToDisk);
    } else {
      _flushTimer ??= Timer(_flushInterval, _onFlushTimer);
    }
  }

  void _onFlushTimer() {
    _flushTimer = null;
    if (_closed || _pendingByteCount == 0) {
      return;
    }
    _enqueueDrain(syncToDisk: false);
  }

  void _enqueueDrain({required bool syncToDisk}) {
    _flushTimer?.cancel();
    _flushTimer = null;

    final Uint8List chunk = _pendingByteCount > 0
        ? _pendingBytes.takeBytes()
        : Uint8List(0);
    _pendingByteCount = 0;

    if (chunk.isEmpty && !syncToDisk) {
      return;
    }

    _ioChain = _ioChain.then(
      (_) => _writeChunkToDisk(chunk, syncToDisk: syncToDisk),
    );
  }

  Future<void> _ensureDirectoryExists() async {
    if (_dirEnsured) {
      return;
    }
    if (!await _logDirectory.exists()) {
      await _logDirectory.create(recursive: true);
    }
    _dirEnsured = true;
  }

  Future<RandomAccessFile> _ensureOpenHandle() async {
    await _ensureDirectoryExists();
    return _raf ??= await _currentLogFile.open(mode: FileMode.append);
  }

  Future<void> _rotateFileLocked() async {
    try {
      await _raf?.flush();
    } on Object {
      // Best-effort flush before rotation.
    }
    try {
      await _raf?.close();
    } on Object {
      // Best-effort close before rotation.
    }
    _raf = null;
    _rotationSequence += 1;
    _rotationCount += 1;
    _currentLogFile = _nextLogFile();
    _currentFileBytes = 0;
    await pruneSyriusLogDirectoryAsync(
      _logDirectory,
      maxFiles: _maxFiles > 0 ? _maxFiles - 1 : 0,
    );
  }

  Future<void> _writeChunkToDisk(
    Uint8List chunk, {
    required bool syncToDisk,
  }) async {
    try {
      if (chunk.isNotEmpty) {
        if (_currentFileBytes > 0 &&
            _currentFileBytes + chunk.length > _maxFileBytes) {
          await _rotateFileLocked();
        }
        final RandomAccessFile raf = await _ensureOpenHandle();
        await raf.writeFrom(chunk);
        _currentFileBytes += chunk.length;
        _totalBytesWritten += chunk.length;
      }
      if (syncToDisk && _raf != null) {
        await _raf!.flush();
      }
    } on Object {
      // Close and discard a potentially broken handle so subsequent writes can
      // recreate the directory and reopen cleanly instead of failing forever.
      final RandomAccessFile? broken = _raf;
      _raf = null;
      _dirEnsured = false;
      if (broken != null) {
        try {
          await broken.close();
        } on Object {
          // Best-effort close of broken handle.
        }
      }
    }
  }

  /// Asynchronously prunes stale log files in the target log directory,
  /// retaining at most `maxFiles` files (or `maxFiles - 1` when the current
  /// log file has not yet been created so total files never exceed `maxFiles`).
  Future<void> pruneAsync() {
    return _ioChain = _ioChain.then((_) async {
      final bool currentExists = _raf != null || await _currentLogFile.exists();
      final int retentionCap = currentExists
          ? _maxFiles
          : (_maxFiles > 0 ? _maxFiles - 1 : 0);
      await pruneSyriusLogDirectoryAsync(_logDirectory, maxFiles: retentionCap);
    });
  }

  /// Flushes all buffered log bytes to the operating system and waits for all
  /// queued writes to complete.
  Future<void> flush() {
    if (_closed) {
      return _ioChain;
    }
    _enqueueDrain(syncToDisk: true);
    return _ioChain;
  }

  /// Flushes any remaining buffered bytes, closes the underlying file handle,
  /// and prevents further writes.
  Future<void> flushAndClose() {
    if (_closed) {
      return _ioChain;
    }
    _closed = true;
    _flushTimer?.cancel();
    _flushTimer = null;

    final Uint8List remaining = _pendingByteCount > 0
        ? _pendingBytes.takeBytes()
        : Uint8List(0);
    _pendingByteCount = 0;

    return _ioChain = _ioChain.then((_) async {
      if (remaining.isNotEmpty) {
        await _writeChunkToDisk(remaining, syncToDisk: true);
      } else if (_raf != null) {
        try {
          await _raf!.flush();
        } on Object {
          // Best-effort flush on shutdown.
        }
      }
      try {
        await _raf?.close();
      } on Object {
        // Best-effort close on shutdown.
      }
      _raf = null;
    });
  }
}
