import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/utils/syrius_log_writer.dart';

void main() {
  group('SyriusLogWriter', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_log_writer_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('redacts sensitive secrets synchronously before buffering and '
        'writing to disk', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
      const String sampleAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      const String deepLink =
          'syrius://transfer?amount=10&address=$sampleAddress';
      const String secretJson =
          '{"mnemonic":"alpha beta gamma", '
          '"privateKey":"0x9999", "password":"pw"}';
      final SyriusLogWriter writer =
          SyriusLogWriter(
            logDirectory: logDir,
            flushInterval: const Duration(seconds: 60),
          )..writeRecord(
            LogRecord(
              Level.WARNING,
              'wc:secret123@2?relay-protocol=irn&symKey=deadbeef '
                  '$deepLink $secretJson passphrase=dontleak&seed=abcdef',
              'TestLogger',
            ),
          );

      await writer.flushAndClose();

      final String content = await writer.currentLogFile.readAsString();
      expect(content, contains('wc:[REDACTED]'));
      expect(content, contains('syrius://transfer?[REDACTED]'));
      expect(content, contains('"mnemonic":"[REDACTED]"'));
      expect(content, contains('"privateKey":"[REDACTED]"'));
      expect(content, contains('"password":"[REDACTED]"'));
      expect(content, contains('passphrase=[REDACTED]'));
      expect(content, isNot(contains('deadbeef')));
      expect(content, isNot(contains('alpha beta gamma')));
      expect(content, isNot(contains('0x9999')));
      expect(content, isNot(contains('dontleak')));
      expect(
        content,
        isNot(contains('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7')),
      );
      expect(writer.totalBytesWritten, greaterThan(0));
    });

    test(
      'flushes buffered INFO lines on timer and on byte threshold',
      () async {
        final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
        final SyriusLogWriter writer = SyriusLogWriter(
          logDirectory: logDir,
          flushInterval: const Duration(milliseconds: 50),
          flushThresholdBytes: 128,
        )..writeRawLine('INFO timer line\n');

        // Small write below threshold should flush on the timer.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await writer.flush();
        expect(
          await writer.currentLogFile.readAsString(),
          contains('INFO timer line'),
        );

        // Exceeding threshold triggers immediate write without waiting.
        final String largeLine = 'INFO ${'x' * 200}\n';
        writer.writeRawLine(largeLine);
        await writer.flush();
        expect(await writer.currentLogFile.readAsString(), contains('x' * 200));

        await writer.flushAndClose();
      },
    );

    test('flushes Level.SEVERE and Level.SHOUT records immediately', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
      final SyriusLogWriter writer =
          SyriusLogWriter(
              logDirectory: logDir,
              flushInterval: const Duration(hours: 1),
              flushThresholdBytes: 1024 * 1024,
            )
            ..writeRawLine('INFO buffered before severe\n')
            ..writeRecord(LogRecord(Level.SEVERE, 'critical failure', 'Core'));

      // Allow the immediate I/O future to finish without calling flush().
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(writer.currentLogFile.existsSync(), isTrue);
      final String afterSevere = await writer.currentLogFile.readAsString();
      expect(afterSevere, contains('INFO buffered before severe'));
      expect(afterSevere, contains('SEVERE Core critical failure'));

      writer.writeRecord(LogRecord(Level.SHOUT, 'fatal shout', 'Core'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final String afterShout = await writer.currentLogFile.readAsString();
      expect(afterShout, contains('SHOUT Core fatal shout'));

      await writer.flushAndClose();
    });

    test(
      'rotates at maxFileBytes and asynchronously prunes to maxFiles',
      () async {
        final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
        int tick = 1760000000000;
        final SyriusLogWriter writer = SyriusLogWriter(
          logDirectory: logDir,
          maxFileBytes: 256,
          maxFiles: 3,
          flushThresholdBytes: 64,
          now: () => DateTime.fromMillisecondsSinceEpoch(tick += 1000),
        );

        for (int i = 0; i < 20; i += 1) {
          writer.writeRawLine('INFO line $i ${'a' * 70}\n');
        }
        await writer.flushAndClose();

        expect(writer.rotationCount, greaterThanOrEqualTo(3));

        final List<File> remainingLogs = logDir
            .listSync()
            .whereType<File>()
            .where(
              (File f) =>
                  path.basename(f.path).startsWith('syrius-') &&
                  path.basename(f.path).endsWith('.log'),
            )
            .toList();
        expect(remainingLogs.length, lessThanOrEqualTo(3));
      },
    );

    test('flushAndClose ignores subsequent writes cleanly', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
      final SyriusLogWriter writer = SyriusLogWriter(logDirectory: logDir)
        ..writeRawLine('INFO before close\n');

      await writer.flushAndClose();
      expect(writer.isClosed, isTrue);

      final int bytesAtClose = writer.totalBytesWritten;
      writer.writeRawLine('INFO after close\n');
      await writer.flushAndClose();

      expect(writer.totalBytesWritten, bytesAtClose);
      final String content = await writer.currentLogFile.readAsString();
      expect(content, contains('INFO before close'));
      expect(content, isNot(contains('INFO after close')));
    });

    test('pruneSyriusLogDirectoryAsync retains only newest maxFiles logs '
        'and preserves unrelated files', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'prune_logs'))
        ..createSync(recursive: true);
      for (int i = 1; i <= 7; i += 1) {
        File(
          path.join(logDir.path, 'syrius-100000000$i-0.log'),
        ).writeAsStringSync('log $i');
      }
      File(path.join(logDir.path, 'keep.txt')).writeAsStringSync('keep');

      await pruneSyriusLogDirectoryAsync(logDir, maxFiles: 3);

      final List<String> remaining =
          logDir
              .listSync()
              .whereType<File>()
              .map((File f) => path.basename(f.path))
              .toList()
            ..sort();
      expect(remaining, <String>[
        'keep.txt',
        'syrius-1000000005-0.log',
        'syrius-1000000006-0.log',
        'syrius-1000000007-0.log',
      ]);
    });

    test('pruneAsync before first write leaves room for current log file so '
        'total logs stay <= maxFiles', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'cap_logs'))
        ..createSync(recursive: true);
      for (int i = 1; i <= 5; i += 1) {
        File(
          path.join(logDir.path, 'syrius-100000000$i-0.log'),
        ).writeAsStringSync('stale $i');
      }

      final SyriusLogWriter writer = SyriusLogWriter(
        logDirectory: logDir,
        now: () => DateTime.fromMillisecondsSinceEpoch(2000000000),
      );
      addTearDown(writer.flushAndClose);

      await writer.pruneAsync();
      writer.writeRawLine('INFO first write\n');
      await writer.flush();

      final List<File> logs = logDir
          .listSync()
          .whereType<File>()
          .where((File f) => path.basename(f.path).startsWith('syrius-'))
          .toList();
      expect(logs.length, lessThanOrEqualTo(5));
      expect(writer.currentLogFile.existsSync(), isTrue);
    });

    test(
      'WARNING drains promptly without waiting for flush interval',
      () async {
        final Directory logDir = Directory(
          path.join(tempRoot.path, 'warn_logs'),
        );
        final SyriusLogWriter writer = SyriusLogWriter(
          logDirectory: logDir,
          flushInterval: const Duration(minutes: 5),
          flushThresholdBytes: 1024 * 1024,
        );
        addTearDown(writer.flushAndClose);

        writer.writeRawLine('WARNING prompt drain\n', level: Level.WARNING);

        for (int attempt = 0; attempt < 40; attempt += 1) {
          if (writer.currentLogFile.existsSync() &&
              writer.currentLogFile.readAsStringSync().contains(
                'WARNING prompt drain',
              )) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(writer.currentLogFile.existsSync(), isTrue);
        expect(
          writer.currentLogFile.readAsStringSync(),
          contains('WARNING prompt drain'),
        );
      },
    );

    test('recovers cleanly after a write/open error once log path becomes '
        'writable again', () async {
      final String blockedPath = path.join(tempRoot.path, 'blocked_logs');
      final File blocker = File(blockedPath)..writeAsStringSync('not a dir');
      final SyriusLogWriter writer = SyriusLogWriter(
        logDirectory: Directory(blockedPath),
      );
      addTearDown(writer.flushAndClose);

      writer.writeRawLine('INFO during failure\n');
      await writer.flush();
      expect(writer.totalBytesWritten, 0);

      blocker.deleteSync();
      writer.writeRawLine('INFO recovered write\n');
      await writer.flush();

      expect(writer.currentLogFile.existsSync(), isTrue);
      expect(
        writer.currentLogFile.readAsStringSync(),
        contains('INFO recovered write'),
      );
    });
  });
}
