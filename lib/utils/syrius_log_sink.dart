import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

/// Maximum number of rotated Syrius log files retained on disk.
const int kMaxLogFiles = 5;

/// Maximum size (in bytes) of a single Syrius log file before rotation.
const int kMaxLogFileBytes = 512 * 1024;

final RegExp _wcUriLogPattern = RegExp(
  r'''wc:[^\s"'}\],]+''',
  caseSensitive: false,
);
final RegExp _syriusUriQueryLogPattern = RegExp(
  r'''(syrius://[^\s?"'}\],]+)\?[^\s"'}\]]+''',
  caseSensitive: false,
);
final RegExp _sensitiveJsonLogPattern = RegExp(
  r'''("(?:cipherData|ciphertext|mnemonic|entropy|password|passphrase|privateKey|secretKey|seed|symKey|nonce|salt)"\s*:\s*)(?:"(?:[^"\\]|\\.)*"|\[[^\]]*\]|\{[^}]*\}|[^\s,}]+)''',
  caseSensitive: false,
);
final RegExp _sensitiveQueryLogPattern = RegExp(
  r'''(\b(?:symKey|password|passphrase|mnemonic|entropy|seed|privateKey|secretKey)=)[^\s&"'}\],]+''',
  caseSensitive: false,
);

/// Redacts sensitive wallet secrets, encrypted keystore JSON fields, and
/// WalletConnect / deep-link URIs before log entries are emitted to console or
/// disk.
@visibleForTesting
String redactSensitiveLogText(String input) {
  return input
      .replaceAll(_wcUriLogPattern, 'wc:[REDACTED]')
      .replaceAllMapped(
        _syriusUriQueryLogPattern,
        (Match match) => '${match.group(1)}?[REDACTED]',
      )
      .replaceAllMapped(
        _sensitiveJsonLogPattern,
        (Match match) => '${match.group(1)}"[REDACTED]"',
      )
      .replaceAllMapped(
        _sensitiveQueryLogPattern,
        (Match match) => '${match.group(1)}[REDACTED]',
      );
}

/// Removes older `syrius-*.log` files in [logDirectory] so at most [maxFiles]
/// remain on disk.
@visibleForTesting
void pruneSyriusLogDirectory(
  Directory logDirectory, {
  int maxFiles = kMaxLogFiles,
}) {
  if (!logDirectory.existsSync() || maxFiles < 0) {
    return;
  }
  try {
    final List<File> logFiles =
        logDirectory.listSync().whereType<File>().where((File file) {
          final String name = path.basename(file.path);
          return name.startsWith('syrius-') && name.endsWith('.log');
        }).toList()..sort(
          (File a, File b) =>
              path.basename(b.path).compareTo(path.basename(a.path)),
        );
    if (logFiles.length <= maxFiles) {
      return;
    }
    for (final File stale in logFiles.skip(maxFiles)) {
      try {
        stale.deleteSync();
      } on Object {
        // Best-effort log rotation cleanup.
      }
    }
  } on Object {
    // Best-effort log rotation cleanup.
  }
}

/// Rotating, redacting file log sink used by Syrius startup logging and
/// exercised directly by I/O benchmarks.
class SyriusFileLogSink {
  /// Creates a [SyriusFileLogSink] writing rotated `syrius-*.log` files inside
  /// `logDirectory`.
  SyriusFileLogSink({
    required this._logDirectory,
    this._maxFiles = kMaxLogFiles,
    this._maxFileBytes = kMaxLogFileBytes,
    this._mirrorToConsole = false,
    void Function(String line)? consoleWriter,
    int Function()? nowMillis,
  }) : _consoleWriter = consoleWriter ?? _defaultConsoleWriter,
       _nowMillis = nowMillis ?? _defaultNowMillis {
    if (!_logDirectory.existsSync()) {
      _logDirectory.createSync(recursive: true);
    }
    pruneSyriusLogDirectory(_logDirectory, maxFiles: _maxFiles - 1);
    _currentLogFile = _nextLogFile();
  }

  final Directory _logDirectory;
  final int _maxFiles;
  final int _maxFileBytes;
  final bool _mirrorToConsole;
  final void Function(String line) _consoleWriter;
  final int Function() _nowMillis;

  int _logRotationSequence = 0;
  late File _currentLogFile;
  int _currentLogBytes = 0;
  int _totalBytesWritten = 0;
  int _rotationCount = 0;
  Future<void> _logWriteChain = Future<void>.value();

  static void _defaultConsoleWriter(String line) {
    if (kDebugMode) {
      print(line);
    }
  }

  static int _defaultNowMillis() => DateTime.now().millisecondsSinceEpoch;

  File _nextLogFile() => File(
    '${_logDirectory.path}${path.separator}'
    'syrius-${_nowMillis()}-$_logRotationSequence.log',
  );

  /// Formats a [LogRecord] into the canonical single-record log line written to
  /// disk.
  static String formatRecord(LogRecord record) {
    return '${record.level.name} ${record.loggerName} ${record.message} '
        '${record.time}: ${record.error} ${record.stackTrace}\n';
  }

  /// Active log file currently receiving appended entries.
  File get currentLogFile => _currentLogFile;

  /// Cumulative UTF-8 bytes written across all log files by this sink.
  int get totalBytesWritten => _totalBytesWritten;

  /// Number of size-triggered log file rotations performed by this sink.
  int get rotationCount => _rotationCount;

  /// Formats, redacts, and appends [record] to the rotating log file.
  void writeRecord(LogRecord record) {
    writeRawLine(formatRecord(record));
  }

  /// Redacts and appends a pre-formatted [rawLine] to the rotating log file.
  void writeRawLine(String rawLine) {
    final String sanitizedLine = redactSensitiveLogText(rawLine);
    if (_mirrorToConsole) {
      _consoleWriter(sanitizedLine);
    }
    final int lineBytes = utf8.encode(sanitizedLine).length;
    _logWriteChain = _logWriteChain.then((_) async {
      try {
        if (_currentLogBytes + lineBytes > _maxFileBytes) {
          _logRotationSequence += 1;
          _rotationCount += 1;
          _currentLogFile = _nextLogFile();
          _currentLogBytes = 0;
          pruneSyriusLogDirectory(_logDirectory, maxFiles: _maxFiles - 1);
        }
        await _currentLogFile.writeAsString(
          sanitizedLine,
          mode: FileMode.append,
          flush: true,
        );
        _currentLogBytes += lineBytes;
        _totalBytesWritten += lineBytes;
      } on Object {
        // Avoid crashing the app if log storage is full or temporarily locked.
      }
    });
  }

  /// Waits for all queued log file writes to finish.
  Future<void> flush() => _logWriteChain;
}
