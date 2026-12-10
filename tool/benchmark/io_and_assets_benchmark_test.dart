import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;

import 'support/benchmark_fake_ws_client.dart';

const int _kLoggerIterations = 10;
const int _kLoggerLinesPerIteration = 1000;
const int _kLottieIterations = 10;

const List<String> _kLottieAssets = <String>[
  'assets/lottie/ic_anim_splash.json',
  'assets/lottie/ic_anim_welcome.json',
  'assets/lottie/ic_anim_map.json',
  'assets/lottie/ic_anim_pillar.json',
  'assets/lottie/ic_anim_sentinel.json',
  'assets/lottie/ic_anim_zts.json',
];

List<String> _buildRealisticLogLines(int count) {
  const String l0 =
      'INFO NodeUtils Connected to wss://my.hc1node.com:35998 height=3281904 '
      '2026-12-09T18:00:00.000Z: null null\n';
  const String l1 =
      'WARNING Web3WalletService Pairing URI received: '
      'wc:a1b2c3d4e5f67890@2?relay-protocol=irn&symKey=deadbeefcafebabe1234 '
      '2026-12-09T18:00:01.000Z: null null\n';
  const String l2 =
      'WARNING DeepLinkRouter Incoming URI '
      'syrius://pay?symKey=supersecret999&password=hunter2 '
      'address=z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d '
      '2026-12-09T18:00:02.000Z: null null\n';
  const String l3 =
      'WARNING WalletFile Keystore payload '
      '{"mnemonic":"alpha beta gamma delta","privateKey":"0xabcdef123456", '
      '"cipherData":"0x9988776655443322","nonce":"0x11223344","salt":"0x55"} '
      '2026-12-09T18:00:03.000Z: null null\n';
  const String l4 =
      'INFO AutoReceiveTxWorker Checked 5 addresses unreceived=0 '
      'passphrase=shouldnotleak&seed=1234567890abcdef '
      '2026-12-09T18:00:04.000Z: null null\n';
  const List<String> templates = <String>[l0, l1, l2, l3, l4];
  return List<String>.generate(
    count,
    (int i) =>
        '[line:${i.toString().padLeft(4, '0')}] '
        '${templates[i % templates.length]}',
    growable: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, dynamic> results = <String, dynamic>{
    'suite': 'io_and_assets',
  };

  tearDownAll(() {
    emitBenchJson(results);
  });

  group('I/O and Assets Microbenchmarks', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_io_bench_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'Logger microbenchmark (1,000 realistic lines x $_kLoggerIterations)',
      () async {
        final List<String> lines = _buildRealisticLogLines(
          _kLoggerLinesPerIteration,
        );
        final List<double> elapsedMsSamples = <double>[];
        final List<double> linesPerSecSamples = <double>[];
        int lastBytesWritten = 0;
        int lastRotations = 0;

        for (int iter = 0; iter < _kLoggerIterations; iter += 1) {
          final Directory logDir = Directory(
            path.join(tempRoot.path, 'iter_$iter'),
          )..createSync(recursive: true);

          int logRotationSequence = 0;
          File currentLogFile = File(
            '${logDir.path}${path.separator}'
            'syrius-1760000000000-$logRotationSequence.log',
          );
          int currentLogBytes = 0;
          int totalBytesWritten = 0;
          int rotations = 0;
          Future<void> logWriteChain = Future<void>.value();

          final Stopwatch sw = Stopwatch()..start();

          // Exact current Syrius logger hot path from `lib/main.dart:234-264`.
          for (final String rawLine in lines) {
            // Benchmark intentionally exercises production redaction helper.
            // ignore: invalid_use_of_visible_for_testing_member
            final String sanitizedLine = app.redactSensitiveLogText(rawLine);
            final int lineBytes = utf8.encode(sanitizedLine).length;
            logWriteChain = logWriteChain.then((_) async {
              if (currentLogBytes + lineBytes > app.kMaxLogFileBytes) {
                logRotationSequence += 1;
                rotations += 1;
                currentLogFile = File(
                  '${logDir.path}${path.separator}'
                  'syrius-1760000000000-$logRotationSequence.log',
                );
                currentLogBytes = 0;
                // Benchmark intentionally exercises production prune helper.
                // ignore: invalid_use_of_visible_for_testing_member
                app.pruneSyriusLogDirectory(
                  logDir,
                  maxFiles: app.kMaxLogFiles - 1,
                );
              }
              await currentLogFile.writeAsString(
                sanitizedLine,
                mode: FileMode.append,
                flush: true,
              );
              currentLogBytes += lineBytes;
              totalBytesWritten += lineBytes;
            });
          }
          await logWriteChain;
          sw.stop();

          final double elapsedMs = sw.elapsedMicroseconds / 1000.0;
          final double linesPerSec = elapsedMs > 0
              ? (_kLoggerLinesPerIteration * 1000.0) / elapsedMs
              : 0.0;
          elapsedMsSamples.add(elapsedMs);
          linesPerSecSamples.add(linesPerSec);
          lastBytesWritten = totalBytesWritten;
          lastRotations = rotations;

          // Verify sensitive secrets were redacted on disk on first iteration.
          if (iter == 0) {
            final String written = currentLogFile.readAsStringSync();
            expect(written, isNot(contains('deadbeefcafebabe1234')));
            expect(written, isNot(contains('alpha beta gamma delta')));
            expect(written, isNot(contains('supersecret999')));
            expect(written, isNot(contains('shouldnotleak')));
            expect(written, contains('[REDACTED]'));
          }

          logDir.deleteSync(recursive: true);
        }

        results['logger_1000_lines'] = <String, dynamic>{
          'iterations': _kLoggerIterations,
          'lines_per_iteration': _kLoggerLinesPerIteration,
          'elapsed_ms': statsSummary(elapsedMsSamples),
          'lines_per_sec': statsSummary(linesPerSecSamples),
          'total_bytes_written': lastBytesWritten,
          'rotations_per_iteration': lastRotations,
        };
      },
    );

    test('Lottie asset decode microbenchmark '
        '(${_kLottieAssets.length} assets x $_kLottieIterations)', () async {
      final List<Map<String, dynamic>> assetReports = <Map<String, dynamic>>[];
      int totalSizeBytes = 0;
      double totalLottieMedianMs = 0;

      for (final String assetPath in _kLottieAssets) {
        final File file = File(assetPath);
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Expected Lottie asset at $assetPath',
        );
        final Uint8List preloadedBytes = file.readAsBytesSync();
        final int sizeBytes = preloadedBytes.length;
        totalSizeBytes += sizeBytes;

        // Warmup parse once to stabilize JIT/decoder caches before sampling.
        final LottieComposition warmupComp = await LottieComposition.fromBytes(
          preloadedBytes,
        );
        expect(warmupComp.duration, greaterThan(Duration.zero));

        final List<double> jsonDecodeMs = <double>[];
        final List<double> lottieParseMs = <double>[];
        final List<double> totalMs = <double>[];

        for (int iter = 0; iter < _kLottieIterations; iter += 1) {
          final Stopwatch jsonSw = Stopwatch()..start();
          final Object? decodedJson = json.decode(utf8.decode(preloadedBytes));
          jsonSw.stop();
          expect(decodedJson, isA<Map<String, dynamic>>());
          jsonDecodeMs.add(jsonSw.elapsedMicroseconds / 1000.0);

          final Stopwatch totalSw = Stopwatch()..start();
          final Uint8List diskBytes = file.readAsBytesSync();
          final Stopwatch lottieSw = Stopwatch()..start();
          final LottieComposition composition =
              await LottieComposition.fromBytes(diskBytes);
          lottieSw.stop();
          totalSw.stop();

          expect(composition.duration, greaterThan(Duration.zero));
          lottieParseMs.add(lottieSw.elapsedMicroseconds / 1000.0);
          totalMs.add(totalSw.elapsedMicroseconds / 1000.0);
        }

        final Map<String, dynamic> lottieStats = statsSummary(lottieParseMs);
        totalLottieMedianMs += lottieStats['median'] as double;

        assetReports.add(<String, dynamic>{
          'path': assetPath,
          'size_bytes': sizeBytes,
          'json_decode_ms': statsSummary(jsonDecodeMs),
          'lottie_parse_ms': lottieStats,
          'total_ms': statsSummary(totalMs),
        });
      }

      results['lottie_decode'] = <String, dynamic>{
        'iterations': _kLottieIterations,
        'total_size_bytes': totalSizeBytes,
        'total_lottie_parse_median_ms': double.parse(
          totalLottieMedianMs.toStringAsFixed(3),
        ),
        'assets': assetReports,
      };
    });
  });
}
