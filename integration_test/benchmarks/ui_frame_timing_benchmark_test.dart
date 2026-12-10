import 'dart:ui' show FrameTiming;

import 'package:bloc/bloc.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../tool/benchmark/support/benchmark_app_harness.dart';
import '../../tool/benchmark/support/benchmark_fake_ws_client.dart';

const double _kFrameBudgetMs = 16.67;

class _CountingLockObserver extends BlocObserver {
  int lockResetEvents = 0;
  int lockResetEmissions = 0;

  void reset() {
    lockResetEvents = 0;
    lockResetEmissions = 0;
  }

  @override
  void onEvent(Bloc<dynamic, dynamic> bloc, Object? event) {
    super.onEvent(bloc, event);
    if (bloc is LockBloc && event is LockTimerResetRequested) {
      lockResetEvents += 1;
    }
  }

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    if (bloc is LockBloc) {
      final Object? next = change.nextState;
      if (next is WalletLockState && next.action == LockAction.resetTimer) {
        lockResetEmissions += 1;
      }
    }
  }
}

class _FrameTimingRecorder {
  final List<FrameTiming> _timings = <FrameTiming>[];
  bool _attached = false;

  void attach() {
    if (_attached) {
      return;
    }
    _attached = true;
    WidgetsBinding.instance.addTimingsCallback(_onTimings);
  }

  void detach() {
    if (!_attached) {
      return;
    }
    _attached = false;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    _timings.addAll(timings);
  }

  int get count => _timings.length;

  void clear() {
    _timings.clear();
  }

  Map<String, dynamic> summarize({Map<String, dynamic>? extra}) {
    final List<double> buildMs = <double>[];
    final List<double> rasterMs = <double>[];
    final List<double> totalMs = <double>[];
    int droppedFrames = 0;

    for (final FrameTiming timing in _timings) {
      final double build = timing.buildDuration.inMicroseconds / 1000.0;
      final double raster = timing.rasterDuration.inMicroseconds / 1000.0;
      final double total = timing.totalSpan.inMicroseconds / 1000.0;
      buildMs.add(build);
      rasterMs.add(raster);
      totalMs.add(total);
      if (build > _kFrameBudgetMs || raster > _kFrameBudgetMs) {
        droppedFrames += 1;
      }
    }

    final int frameCount = _timings.length;
    final double droppedPct = frameCount == 0
        ? 0.0
        : double.parse((droppedFrames * 100.0 / frameCount).toStringAsFixed(3));

    return <String, dynamic>{
      'frame_count': frameCount,
      'build_ms': statsSummary(buildMs),
      'raster_ms': statsSummary(rasterMs),
      'total_ms': statsSummary(totalMs),
      'dropped_frames': droppedFrames,
      'dropped_frame_pct': droppedPct,
      ...?extra,
    };
  }
}

Future<void> _flushTimings(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 32));
  await Future<void>.delayed(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 16));
}

Future<void> _tapNavRailIcon(
  WidgetTester tester,
  IconData inactiveIcon,
  IconData activeIcon,
) async {
  final Finder rail = find.byType(SyriusNavigationRail);
  expect(rail, findsOneWidget);
  final Finder inactiveFinder = find.descendant(
    of: rail,
    matching: find.byIcon(inactiveIcon),
  );
  if (inactiveFinder.evaluate().isNotEmpty) {
    await tester.tap(inactiveFinder.first);
  } else {
    final Finder activeFinder = find.descendant(
      of: rail,
      matching: find.byIcon(activeIcon),
    );
    expect(activeFinder, findsOneWidget);
    await tester.tap(activeFinder.first);
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _typeProgressively(
  WidgetTester tester,
  Finder field,
  String text,
) async {
  for (int i = 1; i <= text.length; i += 1) {
    await tester.enterText(field, text.substring(0, i));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized()
        ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  final BenchmarkFixtures sharedFixtures = BenchmarkFixtures();
  final Map<String, dynamic> scenarios = <String, dynamic>{};

  setUpAll(() async {
    await BenchmarkAppHarness.initSharedHive();
  });

  tearDownAll(() async {
    await BenchmarkAppHarness.closeSharedHive();
    final Map<String, dynamic> payload = <String, dynamic>{
      'suite': 'ui_frame_timing',
      'frame_budget_ms': _kFrameBudgetMs,
      'frame_budget_reference': '60 Hz reference budget (16.67 ms/frame)',
      'scenarios': scenarios,
    };
    binding.reportData = <String, dynamic>{'bench_json': payload};
    emitBenchJson(payload);
  });

  testWidgets('macOS --profile UI frame-timing benchmark suite', (
    WidgetTester tester,
  ) async {
    final BlocObserver previousObserver = Bloc.observer;
    final _CountingLockObserver lockObserver = _CountingLockObserver();
    Bloc.observer = lockObserver;

    final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
      fixtures: sharedFixtures,
      syntheticLatency: Duration.zero,
      addressCount: 20,
      useZeroUnreceived: true,
      installPlatformChannelMocks: false,
    );

    final _FrameTimingRecorder recorder = _FrameTimingRecorder()..attach();

    try {
      await tester.pumpWidget(const app.MyApp());
      await tester.pump();

      // Navigate into unlocked MainAppContainer so MyApp's root input
      // wrappers, LockBloc, SyriusHeroBanner, and SyriusStatusStrip are active.
      // Guard against SplashScreen already having pushed MainAppContainer on
      // fast boots, and clear the stack so only one MainAppContainer mounts.
      if (find.byType(MainAppContainer).evaluate().isEmpty) {
        app.globalNavigatorKey.currentState!.pushNamedAndRemoveUntil(
          MainAppContainer.route,
          (Route<dynamic> route) => false,
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await harness.pumpUntilRpcSettled(
        tester,
        step: const Duration(milliseconds: 50),
        maxSteps: 30,
      );
      expect(find.byType(MainAppContainer), findsOneWidget);

      // Load all 200 Activity rows into LatestTransactionsBloc.
      final Address primaryAddr = Address.parse(kSelectedAddress!);
      for (int p = 0; p < 25; p += 1) {
        final int loaded =
            harness.latestTransactionsBloc.state.data?.length ?? 0;
        if (loaded >= 200 ||
            harness.latestTransactionsBloc.state.hasReachedMax) {
          break;
        }
        harness.latestTransactionsBloc.add(
          InfiniteListMoreRequested(address: primaryAddr),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      await _flushTimings(tester);

      // (a) 2-second real-time idle window on Dashboard without manual
      //     tester.pump() calls. Note: production ambient animations are gated
      //     on `WidgetsBinding.instance is WidgetsFlutterBinding` (disabled
      //     under IntegrationTestWidgetsFlutterBinding) and `fullyLive` latches
      //     vsync frames after any scheduled frame, so this scenario is tracked
      //     for regression awareness rather than as a proportional goal metric.
      recorder.clear();
      const Duration idleWindow = Duration(seconds: 2);
      final Stopwatch idleSw = Stopwatch()..start();
      await Future<void>.delayed(idleWindow);
      idleSw.stop();
      // Allow any in-flight FrameTiming callbacks to flush without pumping a
      // synthetic frame.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final double elapsedSec = idleSw.elapsedMicroseconds / 1000000.0;
      final double spontaneousFps = elapsedSec > 0
          ? double.parse((recorder.count / elapsedSec).toStringAsFixed(2))
          : 0.0;
      scenarios['dashboard_idle_2s'] = recorder.summarize(
        extra: <String, dynamic>{
          'window_ms': idleSw.elapsedMilliseconds,
          'spontaneous_fps': spontaneousFps,
        },
      );

      // (b) 500 pointer hover/move burst over MyApp root.
      final Size viewport = tester.getSize(find.byType(MaterialApp));
      final double maxX = (viewport.width - 80.0).clamp(160.0, 1200.0);
      final double maxY = (viewport.height - 80.0).clamp(160.0, 800.0);
      final TestGesture gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await gesture.addPointer(location: Offset(maxX * 0.5, maxY * 0.5));
      await tester.pump(const Duration(milliseconds: 16));

      lockObserver.reset();
      recorder.clear();
      for (int i = 0; i < 500; i += 1) {
        final double x = 60.0 + ((i * 23) % maxX.floor());
        final double y = 60.0 + ((i * 19) % maxY.floor());
        await gesture.moveTo(Offset(x, y));
        if (i % 20 == 19) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }
      await _flushTimings(tester);
      await gesture.removePointer();
      scenarios['pointer_burst_500'] = recorder.summarize(
        extra: <String, dynamic>{
          'lock_bloc_events': lockObserver.lockResetEvents,
          'lock_bloc_emissions': lockObserver.lockResetEmissions,
        },
      );

      // (c) Dashboard 200-row Activity list scroll.
      final Finder dashList = find
          .descendant(
            of: find.byType(DashboardTabChild),
            matching: find.byType(ListView),
          )
          .first;
      expect(dashList, findsOneWidget);
      recorder.clear();
      for (int step = 0; step < 5; step += 1) {
        await tester.drag(dashList, const Offset(0, -450));
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (int step = 0; step < 5; step += 1) {
        await tester.drag(dashList, const Offset(0, 450));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _flushTimings(tester);
      scenarios['dashboard_scroll_200'] = recorder.summarize();

      // (d.1) Transfer typing (40-char recipient + 8-char amount).
      await _tapNavRailIcon(tester, Icons.send_outlined, Icons.send_rounded);
      await harness.pumpUntilRpcSettled(
        tester,
        step: const Duration(milliseconds: 30),
        maxSteps: 20,
      );
      await _flushTimings(tester);

      final Finder recipientField = find.byKey(
        const Key('send_recipient_field'),
      );
      final Finder amountField = find.byKey(const Key('send_amount_field'));
      expect(recipientField, findsOneWidget);
      expect(amountField, findsOneWidget);
      final String recipientAddr = sharedFixtures.counterpartyAddresses.first
          .toString();

      recorder.clear();
      await _typeProgressively(tester, recipientField, recipientAddr);
      await _typeProgressively(tester, amountField, '123.4567');
      await _flushTimings(tester);
      scenarios['transfer_typing'] = recorder.summarize();

      // (d.2) Pillars 150-row scroll, search, and sort cycle.
      await _tapNavRailIcon(
        tester,
        Icons.layers_outlined,
        Icons.layers_rounded,
      );
      await harness.pumpUntilRpcSettled(
        tester,
        step: const Duration(milliseconds: 30),
        maxSteps: 40,
      );
      await _flushTimings(tester);

      final Finder pillarsSearch = find
          .descendant(
            of: find.byType(PillarsTabChild),
            matching: find.byType(TextField),
          )
          .first;
      final Finder pillarsList = find
          .descendant(
            of: find.byType(PillarsTabChild),
            matching: find.byType(ListView),
          )
          .first;
      expect(pillarsSearch, findsOneWidget);
      expect(pillarsList, findsOneWidget);

      recorder.clear();
      for (int step = 0; step < 5; step += 1) {
        await tester.drag(pillarsList, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _typeProgressively(tester, pillarsSearch, 'Pillar');
      await tester.enterText(pillarsSearch, '');
      await tester.pump(const Duration(milliseconds: 16));

      for (final String sortLabel in const <String>[
        'APR est.',
        'Uptime',
        'Name',
        'Weight',
      ]) {
        final Finder sortMenu = find.descendant(
          of: find.byType(PillarsTabChild),
          matching: find.byWidgetPredicate(
            (Widget w) => w.runtimeType.toString().contains('PillarSortField'),
          ),
        );
        if (sortMenu.evaluate().isNotEmpty) {
          await tester.tap(sortMenu.first);
          await tester.pump(const Duration(milliseconds: 250));
          final Finder item = find.text(sortLabel);
          if (item.evaluate().isNotEmpty) {
            await tester.tap(item.last);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
          }
        }
      }
      await _flushTimings(tester);
      scenarios['pillars_scroll_sort'] = recorder.summarize();

      // (d.3) Tokens 200-row scroll and search.
      await _tapNavRailIcon(
        tester,
        Icons.adjust_outlined,
        Icons.adjust_rounded,
      );
      await harness.pumpUntilRpcSettled(
        tester,
        step: const Duration(milliseconds: 30),
        maxSteps: 30,
      );
      final Finder allSegment = find.descendant(
        of: find.byType(TokensTabChild),
        matching: find.text('All'),
      );
      if (allSegment.evaluate().isNotEmpty) {
        await tester.tap(allSegment.first);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await _flushTimings(tester);

      final Finder tokensSearch = find
          .descendant(
            of: find.byType(TokensTabChild),
            matching: find.byType(TextField),
          )
          .first;
      final Finder tokensList = find
          .descendant(
            of: find.byType(TokensTabChild),
            matching: find.byType(ListView),
          )
          .first;
      expect(tokensSearch, findsOneWidget);
      expect(tokensList, findsOneWidget);

      recorder.clear();
      for (int step = 0; step < 5; step += 1) {
        await tester.drag(tokensList, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _typeProgressively(tester, tokensSearch, 'ZTS01');
      await tester.pump(const Duration(milliseconds: 400));
      await _flushTimings(tester);
      scenarios['tokens_scroll_search'] = recorder.summarize();

      // (d.4) Settings open (captures 7-pane IndexedStack + LicenseRegistry).
      recorder.clear();
      await _tapNavRailIcon(
        tester,
        Icons.settings_outlined,
        Icons.settings_rounded,
      );
      await harness.pumpUntilRpcSettled(
        tester,
        step: const Duration(milliseconds: 30),
        maxSteps: 20,
      );
      await _flushTimings(tester);
      expect(find.byType(SettingsTabChild), findsOneWidget);
      scenarios['settings_open'] = recorder.summarize();

      expect(harness.fakeWs.unhandledMethods, isEmpty);
      expect(tester.takeException(), isNull);
    } finally {
      recorder.detach();
      Bloc.observer = previousObserver;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      await harness.dispose();
    }
  });
}
