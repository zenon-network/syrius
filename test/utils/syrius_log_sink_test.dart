import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/utils/syrius_log_sink.dart';

void main() {
  group('SyriusFileLogSink', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_log_sink_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('formats, redacts, mirrors, and writes LogRecord lines', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'logs'));
      final List<String> mirrored = <String>[];
      final SyriusFileLogSink sink = SyriusFileLogSink(
        logDirectory: logDir,
        mirrorToConsole: true,
        consoleWriter: mirrored.add,
        nowMillis: () => 1760000000000,
      );

      final LogRecord record = LogRecord(
        Level.WARNING,
        'Pairing wc:secret123@2?symKey=deadbeef '
            '{"mnemonic":"alpha beta","password":"hunter2"}',
        'Web3WalletService',
      );
      sink.writeRecord(record);
      await sink.flush();

      expect(sink.currentLogFile.existsSync(), isTrue);
      final String disk = sink.currentLogFile.readAsStringSync();
      expect(disk, contains('WARNING Web3WalletService'));
      expect(disk, contains('wc:[REDACTED]'));
      expect(disk, contains('"mnemonic":"[REDACTED]"'));
      expect(disk, contains('"password":"[REDACTED]"'));
      expect(disk, isNot(contains('secret123')));
      expect(disk, isNot(contains('deadbeef')));
      expect(disk, isNot(contains('alpha beta')));
      expect(disk, isNot(contains('hunter2')));
      expect(mirrored, <String>[disk]);
      expect(sink.totalBytesWritten, disk.length);
      expect(sink.rotationCount, 0);
    });

    test(
      'rotates when maxFileBytes is exceeded and prunes stale files',
      () async {
        final Directory logDir = Directory(path.join(tempRoot.path, 'rot'));
        int tick = 1760000000000;
        final SyriusFileLogSink sink = SyriusFileLogSink(
          logDirectory: logDir,
          maxFiles: 3,
          maxFileBytes: 40,
          nowMillis: () => tick += 10,
        );

        for (int i = 0; i < 6; i += 1) {
          sink.writeRawLine('INFO Test message-$i 12345678901234567890\n');
        }
        await sink.flush();

        expect(sink.rotationCount, greaterThanOrEqualTo(4));
        final List<File> files = logDir
            .listSync()
            .whereType<File>()
            .where((File f) => path.basename(f.path).endsWith('.log'))
            .toList();
        expect(files.length, lessThanOrEqualTo(3));
      },
    );

    test('swallows write errors when log directory is removed', () async {
      final Directory logDir = Directory(path.join(tempRoot.path, 'gone'));
      final SyriusFileLogSink sink = SyriusFileLogSink(
        logDirectory: logDir,
        nowMillis: () => 1760000000000,
      );
      logDir.deleteSync(recursive: true);

      sink.writeRawLine('INFO Test after delete\n');
      await expectLater(sink.flush(), completes);
    });
  });
}
