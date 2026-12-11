import 'dart:convert';

import 'package:integration_test/integration_test_driver.dart';

/// Host driver enabling genuine `--profile` execution of
/// `integration_test/benchmarks/ui_frame_timing_benchmark_test.dart`:
///
/// ```bash
/// flutter drive -d macos --profile \
///   --driver=integration_test/benchmarks/driver.dart \
///   --target=integration_test/benchmarks/ui_frame_timing_benchmark_test.dart
/// ```
Future<void> main() => integrationDriver(
  responseDataCallback: (Map<String, dynamic>? data) async {
    final Object? benchJson = data?['bench_json'];
    if (benchJson != null) {
      // Host driver intentionally emits the single machine-readable JSON line
      // so `tool/benchmark/run_all.py` parses `--profile` runs reliably.
      // ignore: avoid_print
      print('[BENCH_JSON] ${jsonEncode(benchJson)}');
    }
  },
);
