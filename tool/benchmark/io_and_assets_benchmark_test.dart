import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:lottie/lottie.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_lottie.dart';
import 'package:zenon_syrius_wallet_flutter/utils/syrius_log_writer.dart';

import 'support/benchmark_fake_ws_client.dart';

const int _kLoggerIterations = 10;
const int _kLoggerLinesPerIteration = 1000;
const int _kLottieIterations = 5;

const List<String> _kLottieAssets = <String>[
  'assets/lottie/ic_anim_splash.json',
  'assets/lottie/ic_anim_welcome.lottie',
  'assets/lottie/ic_anim_map.lottie',
  'assets/lottie/ic_anim_pillar.lottie',
  'assets/lottie/ic_anim_sentinel.lottie',
  'assets/lottie/ic_anim_zts.lottie',
];

const Set<String> _kRemovedLottieAssets = <String>{
  'assets/lottie/ic_anim_splash.json',
};

List<LogRecord> _buildRealisticLogRecords(int count) {
  const List<({Level level, String loggerName, String message})>
  templates = <({Level level, String loggerName, String message})>[
    (
      level: Level.INFO,
      loggerName: 'NodeUtils',
      message: 'Connected to wss://my.hc1node.com:35998 height=3281904',
    ),
    (
      level: Level.WARNING,
      loggerName: 'Web3WalletService',
      message:
          'Pairing URI received: '
          'wc:a1b2c3d4e5f6@2?relay-protocol=irn&symKey=deadbeefcafebabe1234',
    ),
    (
      level: Level.WARNING,
      loggerName: 'DeepLinkRouter',
      message:
          'Incoming URI '
          'syrius://pay?symKey=supersecret999&password=hunter2 '
          'address=z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
    ),
    (
      level: Level.WARNING,
      loggerName: 'WalletFile',
      message:
          'Keystore payload '
          '{"mnemonic":"alpha beta gamma delta", '
          '"privateKey":"0xabcdef123456", '
          '"cipherData":"0x9988776655443322", "nonce":"0x11223344", '
          '"salt":"0x55"}',
    ),
    (
      level: Level.INFO,
      loggerName: 'AutoReceiveTxWorker',
      message:
          'Checked 5 addresses unreceived=0 '
          'passphrase=shouldnotleak&seed=1234567890abcdef',
    ),
  ];
  return List<LogRecord>.generate(count, (int i) {
    final ({Level level, String loggerName, String message}) tpl =
        templates[i % templates.length];
    return LogRecord(
      tpl.level,
      '[line:${i.toString().padLeft(4, '0')}] ${tpl.message}',
      tpl.loggerName,
    );
  }, growable: false);
}

void _clearLottieAndImageCaches(String assetPath) {
  Lottie.cache.clear();
  PaintingBinding.instance.imageCache.clear();
  PaintingBinding.instance.imageCache.clearLiveImages();
  rootBundle.evict(assetPath);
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

    test('Logger microbenchmark (1,000 realistic records x $_kLoggerIterations '
        '+ 1 warmup via SyriusLogWriter)', () async {
      final List<LogRecord> records = _buildRealisticLogRecords(
        _kLoggerLinesPerIteration,
      );
      final List<double> elapsedMsSamples = <double>[];
      final List<double> linesPerSecSamples = <double>[];
      int lastBytesWritten = 0;
      int lastRotations = 0;

      for (int iter = -1; iter < _kLoggerIterations; iter += 1) {
        final Directory logDir = Directory(
          path.join(tempRoot.path, 'iter_${iter + 1}'),
        )..createSync(recursive: true);

        final SyriusLogWriter writer = SyriusLogWriter(
          logDirectory: logDir,
          now: () => DateTime.fromMillisecondsSinceEpoch(1760000000000),
        );

        final Stopwatch sw = Stopwatch()..start();
        records.forEach(writer.writeRecord);
        await writer.flushAndClose();
        sw.stop();

        if (iter >= 0) {
          final double elapsedMs = sw.elapsedMicroseconds / 1000.0;
          final double linesPerSec = elapsedMs > 0
              ? (_kLoggerLinesPerIteration * 1000.0) / elapsedMs
              : 0.0;
          elapsedMsSamples.add(elapsedMs);
          linesPerSecSamples.add(linesPerSec);
          lastBytesWritten = writer.totalBytesWritten;
          lastRotations = writer.rotationCount;
        }

        // Verify sensitive secrets were redacted on disk on first measured run.
        if (iter == 0) {
          final String written = writer.currentLogFile.readAsStringSync();
          expect(written, isNot(contains('deadbeefcafebabe1234')));
          expect(written, isNot(contains('alpha beta gamma delta')));
          expect(written, isNot(contains('supersecret999')));
          expect(written, isNot(contains('shouldnotleak')));
          expect(written, contains('[REDACTED]'));
        }

        logDir.deleteSync(recursive: true);
      }

      results['logger_1000_lines'] = <String, dynamic>{
        'warmup_iterations': 1,
        'iterations': _kLoggerIterations,
        'lines_per_iteration': _kLoggerLinesPerIteration,
        'elapsed_ms': statsSummary(elapsedMsSamples),
        'lines_per_sec': statsSummary(linesPerSecSamples),
        'total_bytes_written': lastBytesWritten,
        'rotations_per_iteration': lastRotations,
      };
    });

    test('Lottie full asset decode microbenchmark '
        '(${_kLottieAssets.length} assets x $_kLottieIterations + 1 warmup via '
        'AssetLottie.load)', () async {
      final List<Map<String, dynamic>> assetReports = <Map<String, dynamic>>[];
      int totalSizeBytes = 0;
      double totalLottieLoadMedianMs = 0;
      double totalLottieParseMedianMs = 0;

      for (final String assetPath in _kLottieAssets) {
        final File file = File(assetPath);
        if (!file.existsSync() && _kRemovedLottieAssets.contains(assetPath)) {
          assetReports.add(<String, dynamic>{
            'path': assetPath,
            'removed': true,
            'size_bytes': 0,
            'embedded_image_count': 0,
            'json_decode_ms': statsSummary(const <double>[0]),
            'lottie_parse_ms': statsSummary(const <double>[0]),
            'lottie_load_ms': statsSummary(const <double>[0]),
            'total_ms': statsSummary(const <double>[0]),
          });
          continue;
        }
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Expected Lottie asset at $assetPath',
        );
        final Uint8List preloadedBytes = file.readAsBytesSync();
        final int sizeBytes = preloadedBytes.length;
        totalSizeBytes += sizeBytes;

        // Warmup once via full AssetLottie.load() to stabilize JIT/image codecs.
        final bool isDotLottie = assetPath.endsWith('.lottie');
        _clearLottieAndImageCaches(assetPath);
        final LottieComposition warmupComp = await AssetLottie(
          assetPath,
          decoder: syriusDotLottieDecoder,
        ).load();
        expect(warmupComp.duration, greaterThan(Duration.zero));
        final int embeddedImageCount = warmupComp.images.length;
        final int warmupDecodedCount = warmupComp.images.values
            .where((LottieImageAsset img) => img.loadedImage != null)
            .length;
        expect(
          warmupDecodedCount,
          embeddedImageCount,
          reason:
              'Expected AssetLottie($assetPath).load() to decode all '
              '$embeddedImageCount embedded images.',
        );
        _clearLottieAndImageCaches(assetPath);

        final List<double> jsonDecodeMs = <double>[];
        final List<double> lottieParseMs = <double>[];
        final List<double> lottieLoadMs = <double>[];

        for (int iter = 0; iter < _kLottieIterations; iter += 1) {
          if (isDotLottie) {
            jsonDecodeMs.add(0);
          } else {
            final Stopwatch jsonSw = Stopwatch()..start();
            final Object? decodedJson = json.decode(
              utf8.decode(preloadedBytes),
            );
            jsonSw.stop();
            expect(decodedJson, isA<Map<String, dynamic>>());
            jsonDecodeMs.add(jsonSw.elapsedMicroseconds / 1000.0);
          }

          final Stopwatch parseSw = Stopwatch()..start();
          final LottieComposition parsedComp =
              await LottieComposition.fromBytes(
                preloadedBytes,
                decoder: syriusDotLottieDecoder,
              );
          parseSw.stop();
          expect(parsedComp.duration, greaterThan(Duration.zero));
          lottieParseMs.add(parseSw.elapsedMicroseconds / 1000.0);

          _clearLottieAndImageCaches(assetPath);
          final Stopwatch loadSw = Stopwatch()..start();
          final LottieComposition loadedComp = await AssetLottie(
            assetPath,
            decoder: syriusDotLottieDecoder,
          ).load();
          loadSw.stop();

          expect(loadedComp.duration, greaterThan(Duration.zero));
          final int decodedImages = loadedComp.images.values
              .where((LottieImageAsset img) => img.loadedImage != null)
              .length;
          expect(decodedImages, embeddedImageCount);
          lottieLoadMs.add(loadSw.elapsedMicroseconds / 1000.0);
          _clearLottieAndImageCaches(assetPath);
        }

        final Map<String, dynamic> parseStats = statsSummary(lottieParseMs);
        final Map<String, dynamic> loadStats = statsSummary(lottieLoadMs);
        totalLottieParseMedianMs += parseStats['median'] as double;
        totalLottieLoadMedianMs += loadStats['median'] as double;

        assetReports.add(<String, dynamic>{
          'path': assetPath,
          'size_bytes': sizeBytes,
          'embedded_image_count': embeddedImageCount,
          'json_decode_ms': statsSummary(jsonDecodeMs),
          'lottie_parse_ms': parseStats,
          'lottie_load_ms': loadStats,
          'total_ms': loadStats,
        });
      }

      results['lottie_decode'] = <String, dynamic>{
        'warmup_iterations': 1,
        'iterations': _kLottieIterations,
        'total_size_bytes': totalSizeBytes,
        'total_lottie_parse_median_ms': double.parse(
          totalLottieParseMedianMs.toStringAsFixed(3),
        ),
        'total_lottie_load_median_ms': double.parse(
          totalLottieLoadMedianMs.toStringAsFixed(3),
        ),
        'assets': assetReports,
      };
    });
  });
}
