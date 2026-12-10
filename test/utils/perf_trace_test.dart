import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/utils/perf_trace.dart';

Map<String, dynamic> _decodePerfLine(String line) {
  expect(line, startsWith(kPerfTraceLinePrefix));
  expect(line.contains('\n'), isFalse);
  final String jsonPart = line.substring(kPerfTraceLinePrefix.length);
  return jsonDecode(jsonPart) as Map<String, dynamic>;
}

void main() {
  group('PerfTrace compile-time defaults', () {
    test('tracing and exit-after are disabled by default', () {
      expect(kPerfTraceEnabled, isFalse);
      expect(kPerfExitAfter, isEmpty);
      expect(kPerfTraceLinePrefix, '[SYRIUS_PERF] ');
    });

    test('disabled PerfTrace facade is a zero-allocation no-op', () async {
      PerfTrace.markProcessStart();
      final int syncToken = PerfTrace.beginSync('binding_init');
      expect(syncToken, -1);
      PerfTrace.endSync('binding_init', syncToken);

      final PerfSpan? asyncSpan = PerfTrace.startAsyncSpan('znn_paths_init');
      expect(asyncSpan, isNull);

      PerfTrace.milestone('first_frame');
      expect(PerfTrace.maybeExitAfter('first_frame'), isFalse);
      expect(PerfTrace.maybeExitAfter('access_ready'), isFalse);
      expect(PerfTrace.maybeExitAfter(''), isFalse);

      final int syncValue = PerfTrace.traceSync<int>('sync_op', () => 42);
      expect(syncValue, 42);

      final String asyncValue = await PerfTrace.traceAsync<String>(
        'async_op',
        () async => 'done',
      );
      expect(asyncValue, 'done');
    });
  });

  group('PerfTrace JSON formatting', () {
    test('formatPerfSpanLine emits single-line JSON with expected keys', () {
      final String line = formatPerfSpanLine(
        name: 'znn_paths_init',
        startUs: 100,
        durUs: 250,
      );
      final Map<String, dynamic> decoded = _decodePerfLine(line);
      expect(decoded, <String, dynamic>{
        'type': 'span',
        'name': 'znn_paths_init',
        'start_us': 100,
        'end_us': 350,
        'dur_us': 250,
      });
    });

    test('formatPerfSpanLine clamps negative durUs and includes args', () {
      final String line = formatPerfSpanLine(
        name: 'unlock_decrypt',
        startUs: 500,
        durUs: -10,
        args: const <String, Object?>{'walletType': 'keyStore'},
      );
      final Map<String, dynamic> decoded = _decodePerfLine(line);
      expect(decoded['dur_us'], 0);
      expect(decoded['end_us'], 500);
      expect(decoded['args'], <String, dynamic>{'walletType': 'keyStore'});
    });

    test(
      'formatPerfMilestoneLine emits single-line JSON with optional args',
      () {
        final String plain = formatPerfMilestoneLine(
          name: 'access_ready',
          tUs: 123456,
        );
        expect(_decodePerfLine(plain), <String, dynamic>{
          'type': 'milestone',
          'name': 'access_ready',
          't_us': 123456,
        });

        final String withArgs = formatPerfMilestoneLine(
          name: 'splash_done',
          tUs: 98765,
          args: const <String, Object?>{'destination': 'accessWallet'},
        );
        expect(_decodePerfLine(withArgs), <String, dynamic>{
          'type': 'milestone',
          'name': 'splash_done',
          't_us': 98765,
          'args': <String, dynamic>{'destination': 'accessWallet'},
        });
      },
    );
  });

  group('PerfTraceRecorder', () {
    test(
      'records process start, sync/async spans, and milestones via sink',
      () async {
        final List<String> lines = <String>[];
        final PerfTraceRecorder recorder = PerfTraceRecorder(
          sink: lines.add,
          flushSink: () async {},
          exitProcess: (int _) => fail('exit should not be called'),
        )..markProcessStart();

        final int syncResult = recorder.traceSync<int>('binding_init', () {
          return 7;
        });
        expect(syncResult, 7);

        final String asyncResult = await recorder.traceAsync<String>(
          'splash_init_app',
          () async {
            await Future<void>.delayed(const Duration(milliseconds: 1));
            return 'ready';
          },
        );
        expect(asyncResult, 'ready');

        recorder.startAsyncSpan('unlock_decrypt')
          ..finish()
          ..finish(); // Idempotent second call must not emit duplicate span.
        recorder.milestone('access_ready');

        expect(lines, hasLength(5));

        final Map<String, dynamic> mainStart = _decodePerfLine(lines[0]);
        expect(mainStart['type'], 'milestone');
        expect(mainStart['name'], 'main_start');
        expect(mainStart['t_us'], 0);

        final Map<String, dynamic> bindingSpan = _decodePerfLine(lines[1]);
        expect(bindingSpan['type'], 'span');
        expect(bindingSpan['name'], 'binding_init');
        expect(bindingSpan['start_us'], isA<int>());
        expect(bindingSpan['dur_us'], greaterThanOrEqualTo(0));
        expect(
          bindingSpan['end_us'],
          (bindingSpan['start_us'] as int) + (bindingSpan['dur_us'] as int),
        );

        final Map<String, dynamic> splashInitSpan = _decodePerfLine(lines[2]);
        expect(splashInitSpan['type'], 'span');
        expect(splashInitSpan['name'], 'splash_init_app');
        expect(splashInitSpan['dur_us'], greaterThanOrEqualTo(0));

        final Map<String, dynamic> unlockSpan = _decodePerfLine(lines[3]);
        expect(unlockSpan['type'], 'span');
        expect(unlockSpan['name'], 'unlock_decrypt');

        final Map<String, dynamic> accessReady = _decodePerfLine(lines[4]);
        expect(accessReady['type'], 'milestone');
        expect(accessReady['name'], 'access_ready');
        expect(accessReady['t_us'], greaterThanOrEqualTo(0));
      },
    );

    test('finishes spans even when traced actions throw', () async {
      final List<String> lines = <String>[];
      final PerfTraceRecorder recorder = PerfTraceRecorder(
        sink: lines.add,
        flushSink: () async {},
        exitProcess: (int _) {},
      );

      expect(
        () => recorder.traceSync<void>(
          'failing_sync',
          () => throw StateError('boom-sync'),
        ),
        throwsStateError,
      );

      await expectLater(
        recorder.traceAsync<void>(
          'failing_async',
          () async => throw StateError('boom-async'),
        ),
        throwsStateError,
      );

      expect(lines, hasLength(2));
      expect(_decodePerfLine(lines[0])['name'], 'failing_sync');
      expect(_decodePerfLine(lines[1])['name'], 'failing_async');
    });

    test('swallows sink exceptions without crashing caller', () {
      final PerfTraceRecorder recorder = PerfTraceRecorder(
        sink: (String _) => throw StateError('broken pipe'),
        flushSink: () async {},
        exitProcess: (int _) {},
      );

      expect(() => recorder.milestone('first_frame'), returnsNormally);
    });

    test('maybeExitAfter flushes before exit(0) only on exact match', () async {
      final List<String> events = <String>[];
      final Completer<void> flushCompleter = Completer<void>();
      int? exitCode;

      final PerfTraceRecorder recorder = PerfTraceRecorder(
        exitAfterMilestone: 'access_ready',
        sink: (String line) => events.add('write:$line'),
        flushSink: () {
          events.add('flush_start');
          return flushCompleter.future.whenComplete(
            () => events.add('flush_done'),
          );
        },
        exitProcess: (int code) {
          exitCode = code;
          events.add('exit:$code');
        },
      )..milestone('first_frame');
      expect(recorder.maybeExitAfter('first_frame'), isFalse);
      expect(recorder.exitTriggered, isFalse);
      expect(exitCode, isNull);

      recorder.milestone('access_ready');
      expect(recorder.maybeExitAfter('access_ready'), isTrue);
      // Repeated call while flushing is idempotent.
      expect(recorder.maybeExitAfter('access_ready'), isTrue);
      expect(recorder.exitTriggered, isTrue);
      expect(exitCode, isNull);

      // Trailing writes after exit trigger are ignored while flushing.
      recorder.milestone('late_trailing_event');

      flushCompleter.complete();
      await recorder.pendingExitFuture;

      expect(exitCode, 0);
      expect(events.where((String e) => e.startsWith('write:')).length, 2);
      expect(events.indexOf('flush_done'), lessThan(events.indexOf('exit:0')));
      expect(events.where((String e) => e == 'flush_start'), hasLength(1));
      expect(events.where((String e) => e == 'exit:0'), hasLength(1));
    });

    test('maybeExitAfter still exits with 0 if flush throws', () async {
      int? exitCode;
      final PerfTraceRecorder recorder = PerfTraceRecorder(
        exitAfterMilestone: 'splash_done',
        sink: (String _) {},
        flushSink: () async => throw StateError('flush error'),
        exitProcess: (int code) => exitCode = code,
      );

      expect(recorder.maybeExitAfter('splash_done'), isTrue);
      await recorder.pendingExitFuture;
      expect(exitCode, 0);
    });
  });
}
