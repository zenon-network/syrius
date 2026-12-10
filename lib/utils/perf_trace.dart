import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:developer' show Timeline, TimelineTask;
import 'dart:io' show exit, stdout;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Compile-time opt-in flag enabling startup and unlock performance tracing.
///
/// Defaults to `false`, allowing Dart's AOT compiler to eliminate all tracing
/// branches with zero runtime cost or allocations in normal builds.
const bool kPerfTraceEnabled = bool.fromEnvironment('SYRIUS_PERF_TRACE');

/// Optional milestone name after which the app flushes `stdout` and exits with
/// status code `0` when [kPerfTraceEnabled] is `true`.
///
/// Defaults to `''` (never auto-exit). Ignored unless [kPerfTraceEnabled] is
/// `true`.
const String kPerfExitAfter = String.fromEnvironment('SYRIUS_PERF_EXIT_AFTER');

/// Line prefix emitted before every single-line JSON performance trace payload.
const String kPerfTraceLinePrefix = '[SYRIUS_PERF] ';

/// Formats a performance trace span as a single `[SYRIUS_PERF] {...}` line.
String formatPerfSpanLine({
  required String name,
  required int startUs,
  required int durUs,
  int? endUs,
  Map<String, Object?>? args,
}) {
  final int safeDurUs = durUs < 0 ? 0 : durUs;
  final int resolvedEndUs = endUs ?? (startUs + safeDurUs);
  final Map<String, Object?> payload = <String, Object?>{
    'type': 'span',
    'name': name,
    'start_us': startUs,
    'end_us': resolvedEndUs,
    'dur_us': safeDurUs,
    if (args != null && args.isNotEmpty) 'args': args,
  };
  return '$kPerfTraceLinePrefix${jsonEncode(payload)}';
}

/// Formats a point-in-time performance milestone as a single
/// `[SYRIUS_PERF] {...}` line.
String formatPerfMilestoneLine({
  required String name,
  required int tUs,
  Map<String, Object?>? args,
}) {
  final Map<String, Object?> payload = <String, Object?>{
    'type': 'milestone',
    'name': name,
    't_us': tUs,
    if (args != null && args.isNotEmpty) 'args': args,
  };
  return '$kPerfTraceLinePrefix${jsonEncode(payload)}';
}

/// Handle representing an active asynchronous performance trace span.
class PerfSpan {
  PerfSpan._({
    required this._name,
    required this._startUs,
    required this._recorder,
    this._task,
  });

  final String _name;
  final int _startUs;
  final PerfTraceRecorder _recorder;
  final TimelineTask? _task;
  bool _finished = false;

  /// Finishes this span and emits its `TimelineTask` completion and JSON line.
  ///
  /// Calling [finish] more than once is a no-op.
  void finish({Map<String, Object?>? args}) {
    if (_finished) {
      return;
    }
    _finished = true;
    _task?.finish(arguments: args);
    _recorder._emitSpan(
      name: _name,
      startUs: _startUs,
      endUs: _recorder.elapsedMicroseconds,
      args: args,
    );
  }
}

/// Stateful performance trace recorder backing [PerfTrace] when
/// [kPerfTraceEnabled] is `true`.
///
/// Injectable sinks and process-exit callbacks allow deterministic unit tests
/// without compile-time `--dart-define` flags or terminating the test runner.
class PerfTraceRecorder {
  /// Creates a [PerfTraceRecorder].
  PerfTraceRecorder({
    this._exitAfterMilestone = kPerfExitAfter,
    void Function(String line)? sink,
    Future<void> Function()? flushSink,
    void Function(int exitCode)? exitProcess,
    Stopwatch? stopwatch,
    this._emitTimeline = true,
  }) : _sink = sink ?? _defaultWriteStdout,
       _flushSink = flushSink ?? _defaultFlushStdout,
       _exitProcess = exitProcess ?? exit,
       _stopwatch = stopwatch ?? Stopwatch();

  final String _exitAfterMilestone;
  final void Function(String line) _sink;
  final Future<void> Function() _flushSink;
  final void Function(int exitCode) _exitProcess;
  final Stopwatch _stopwatch;
  final bool _emitTimeline;

  bool _exitTriggered = false;
  Future<void>? _pendingExitFuture;

  static void _defaultWriteStdout(String line) {
    stdout.writeln(line);
  }

  static Future<void> _defaultFlushStdout() {
    return stdout.flush();
  }

  /// Whether [maybeExitAfter] has initiated a benchmark exit.
  @visibleForTesting
  bool get exitTriggered => _exitTriggered;

  /// Pending flush-and-exit future initiated by [maybeExitAfter], if any.
  @visibleForTesting
  Future<void>? get pendingExitFuture => _pendingExitFuture;

  /// Monotonic microseconds elapsed since the process stopwatch started.
  int get elapsedMicroseconds {
    if (!_stopwatch.isRunning) {
      _stopwatch.start();
    }
    return _stopwatch.elapsedMicroseconds;
  }

  /// Starts the monotonic stopwatch and emits the `main_start` milestone.
  void markProcessStart() {
    final int tUs;
    if (!_stopwatch.isRunning) {
      _stopwatch.start();
      tUs = 0;
    } else {
      tUs = _stopwatch.elapsedMicroseconds;
    }
    if (_emitTimeline) {
      Timeline.instantSync('main_start');
    }
    _writeLine(formatPerfMilestoneLine(name: 'main_start', tUs: tUs));
  }

  /// Begins a synchronous span and returns its start timestamp in microseconds.
  int beginSync(String name, {Map<String, Object?>? args}) {
    final int startUs = elapsedMicroseconds;
    if (_emitTimeline) {
      Timeline.startSync(name, arguments: args);
    }
    return startUs;
  }

  /// Completes a synchronous span started by [beginSync].
  void endSync(String name, int startUs, {Map<String, Object?>? args}) {
    final int endUs = elapsedMicroseconds;
    if (_emitTimeline) {
      Timeline.finishSync();
    }
    _emitSpan(name: name, startUs: startUs, endUs: endUs, args: args);
  }

  /// Starts an asynchronous span backed by a `dart:developer` [TimelineTask].
  PerfSpan startAsyncSpan(String name, {Map<String, Object?>? args}) {
    final int startUs = elapsedMicroseconds;
    final TimelineTask? task = _emitTimeline
        ? (TimelineTask()..start(name, arguments: args))
        : null;
    return PerfSpan._(name: name, startUs: startUs, recorder: this, task: task);
  }

  /// Executes synchronous [action] wrapped in a trace span named [name].
  T traceSync<T>(
    String name,
    T Function() action, {
    Map<String, Object?>? args,
  }) {
    final int startUs = beginSync(name, args: args);
    try {
      return action();
    } finally {
      endSync(name, startUs, args: args);
    }
  }

  /// Executes asynchronous [action] wrapped in a trace span named [name].
  Future<T> traceAsync<T>(
    String name,
    Future<T> Function() action, {
    Map<String, Object?>? args,
  }) async {
    final PerfSpan span = startAsyncSpan(name, args: args);
    try {
      return await action();
    } finally {
      span.finish(args: args);
    }
  }

  /// Emits a point-in-time milestone event.
  void milestone(String name, {Map<String, Object?>? args}) {
    final int tUs = elapsedMicroseconds;
    if (_emitTimeline) {
      Timeline.instantSync(name, arguments: args);
    }
    _writeLine(formatPerfMilestoneLine(name: name, tUs: tUs, args: args));
  }

  /// Flushes the output sink and exits cleanly with status code `0` when
  /// [milestone] matches the configured exit target.
  bool maybeExitAfter(String milestone) {
    if (_exitAfterMilestone.isEmpty || _exitAfterMilestone != milestone) {
      return false;
    }
    if (_exitTriggered) {
      return true;
    }
    _exitTriggered = true;
    final Future<void> exitFuture = _flushAndExit();
    _pendingExitFuture = exitFuture;
    unawaited(exitFuture);
    return true;
  }

  void _emitSpan({
    required String name,
    required int startUs,
    required int endUs,
    Map<String, Object?>? args,
  }) {
    final int durUs = endUs >= startUs ? endUs - startUs : 0;
    _writeLine(
      formatPerfSpanLine(
        name: name,
        startUs: startUs,
        endUs: endUs,
        durUs: durUs,
        args: args,
      ),
    );
  }

  void _writeLine(String line) {
    if (_exitTriggered) {
      return;
    }
    try {
      _sink(line);
    } on Object {
      // Tracing must never crash the application.
    }
  }

  Future<void> _flushAndExit() async {
    try {
      await _flushSink();
    } on Object {
      // Best-effort flush before terminating the benchmark process.
    }
    _exitProcess(0);
  }
}

/// Zero-overhead-when-disabled performance tracer for startup and unlock
/// instrumentation.
///
/// Every method short-circuits immediately on the compile-time constant
/// [kPerfTraceEnabled] so disabled builds incur zero allocations and zero
/// runtime overhead.
abstract final class PerfTrace {
  static PerfTraceRecorder? _recorder;

  static PerfTraceRecorder _activeRecorder() {
    return _recorder ??= PerfTraceRecorder();
  }

  /// Starts the monotonic process stopwatch and emits the `main_start`
  /// milestone when [kPerfTraceEnabled] is `true`.
  static void markProcessStart() {
    if (!kPerfTraceEnabled) {
      return;
    }
    _activeRecorder().markProcessStart();
  }

  /// Begins a synchronous span using [Timeline.startSync] and returns its
  /// start timestamp in microseconds, or `-1` when tracing is disabled.
  static int beginSync(String name, {Map<String, Object?>? args}) {
    if (!kPerfTraceEnabled) {
      return -1;
    }
    return _activeRecorder().beginSync(name, args: args);
  }

  /// Finishes a synchronous span started by [beginSync].
  static void endSync(String name, int startUs, {Map<String, Object?>? args}) {
    if (!kPerfTraceEnabled || startUs < 0) {
      return;
    }
    _activeRecorder().endSync(name, startUs, args: args);
  }

  /// Starts an asynchronous span backed by [TimelineTask], or returns `null`
  /// when tracing is disabled.
  static PerfSpan? startAsyncSpan(String name, {Map<String, Object?>? args}) {
    if (!kPerfTraceEnabled) {
      return null;
    }
    return _activeRecorder().startAsyncSpan(name, args: args);
  }

  /// Executes synchronous [action] under span [name] when tracing is enabled;
  /// otherwise runs [action] directly without overhead.
  static T traceSync<T>(
    String name,
    T Function() action, {
    Map<String, Object?>? args,
  }) {
    if (!kPerfTraceEnabled) {
      return action();
    }
    return _activeRecorder().traceSync<T>(name, action, args: args);
  }

  /// Executes asynchronous [action] under span [name] when tracing is enabled;
  /// otherwise runs [action] directly without overhead.
  static Future<T> traceAsync<T>(
    String name,
    Future<T> Function() action, {
    Map<String, Object?>? args,
  }) {
    if (!kPerfTraceEnabled) {
      return action();
    }
    return _activeRecorder().traceAsync<T>(name, action, args: args);
  }

  /// Emits a point-in-time milestone when [kPerfTraceEnabled] is `true`.
  static void milestone(String name, {Map<String, Object?>? args}) {
    if (!kPerfTraceEnabled) {
      return;
    }
    _activeRecorder().milestone(name, args: args);
  }

  /// Flushes `stdout` and exits cleanly with status code `0` if and only if
  /// [kPerfTraceEnabled] is `true` and [kPerfExitAfter] equals [milestone].
  ///
  /// Returns `true` when exit has been initiated, `false` otherwise.
  static bool maybeExitAfter(String milestone) {
    if (!kPerfTraceEnabled || kPerfExitAfter != milestone) {
      return false;
    }
    return _activeRecorder().maybeExitAfter(milestone);
  }
}
