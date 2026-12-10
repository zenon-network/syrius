import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import 'support/benchmark_app_harness.dart';
import 'support/benchmark_fake_ws_client.dart';

const int _kIterations = 10;
const Size _kDesktopViewport = Size(1280, 800);
const int _kAutoLockMinutes = 5;

class _CountingLockBlocObserver extends BlocObserver {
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

class _RebuildSample {
  const _RebuildSample({required this.cpuMs, required this.widgetRebuilds});

  final double cpuMs;
  final int widgetRebuilds;
}

Future<_RebuildSample> _measureRebuilds(Future<void> Function() action) async {
  final RebuildDirtyWidgetCallback? previousHook = debugOnRebuildDirtyWidget;
  int rebuilds = 0;
  debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
    rebuilds += 1;
    previousHook?.call(element, builtOnce);
  };
  final Stopwatch sw = Stopwatch()..start();
  try {
    await action();
  } finally {
    sw.stop();
    debugOnRebuildDirtyWidget = previousHook;
  }
  return _RebuildSample(
    cpuMs: sw.elapsedMicroseconds / 1000.0,
    widgetRebuilds: rebuilds,
  );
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
  // Allow TabBarView's 300ms slide transition to finish completely.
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
    await tester.pump();
  }
}

void main() {
  final BenchmarkFixtures sharedFixtures = BenchmarkFixtures();
  final Map<String, dynamic> results = <String, dynamic>{
    'suite': 'ui_micro',
    'warmup_iterations': 1,
    'iterations': _kIterations,
    'widget_rebuilds': <String, dynamic>{},
  };

  setUpAll(() async {
    await BenchmarkAppHarness.initSharedHive();
  });

  tearDownAll(() async {
    await BenchmarkAppHarness.closeSharedHive();
    emitBenchJson(results);
  });

  group('UI Microbenchmarks', () {
    testWidgets(
      'Pointer-burst benchmark (500 hover/move + 20 scroll + 20 key x '
      '$_kIterations)',
      (WidgetTester tester) async {
        tester.view.physicalSize = _kDesktopViewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final BlocObserver previousObserver = Bloc.observer;
        final _CountingLockBlocObserver observer = _CountingLockBlocObserver();
        Bloc.observer = observer;

        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: sharedFixtures,
          syntheticLatency: Duration.zero,
          useZeroUnreceived: true,
        );

        int autoLockTimerRecreations = 0;
        const Duration autoLockDuration = Duration(minutes: _kAutoLockMinutes);

        final List<int> eventsSamples = <int>[];
        final List<int> emissionsSamples = <int>[];
        final List<int> timerSamples = <int>[];
        final List<double> burstCpuMsSamples = <double>[];

        try {
          await runZoned<Future<void>>(
            () async {
              int virtualClockUs = 0;
              await tester.pumpWidget(
                app.MyApp(
                  // Benchmark uses deterministic virtual clock between bursts.
                  // ignore: invalid_use_of_visible_for_testing_member
                  activityClockMicroseconds: () => virtualClockUs,
                ),
              );
              await tester.pump();

              // Route directly to unlocked MainAppContainer inside MyApp so
              // both MyApp's root Listener/MouseRegion/KeyboardListener and
              // MainAppContainer._initLockBlock timer recreation are live.
              app.globalNavigatorKey.currentState!.pushReplacementNamed(
                MainAppContainer.route,
              );
              await harness.pumpUntilRpcSettled(
                tester,
                step: const Duration(milliseconds: 50),
                maxSteps: 20,
              );
              expect(find.byType(MainAppContainer), findsOneWidget);
              expect(kCurrentPage, Tabs.dashboard);

              final FocusNode rootKeyFocus = tester
                  .widget<KeyboardListener>(find.byType(KeyboardListener).first)
                  .focusNode;

              for (int iter = -1; iter < _kIterations; iter += 1) {
                rootKeyFocus.requestFocus();
                await tester.pump();

                final TestGesture gesture = await tester.createGesture(
                  kind: PointerDeviceKind.mouse,
                );
                await gesture.addPointer(location: const Offset(300, 300));
                await tester.pump();

                // Advance the monotonic virtual clock past the throttle window
                // right before the measured burst so addPointer's hover-enter
                // setup does not consume the burst's leading-edge event.
                virtualClockUs += const Duration(seconds: 4).inMicroseconds;
                observer.reset();
                autoLockTimerRecreations = 0;

                final Stopwatch sw = Stopwatch()..start();

                // 500 deterministic pointer hover/move events across desktop.
                for (int i = 0; i < 500; i += 1) {
                  final double x = 220.0 + ((i * 17) % 900);
                  final double y = 80.0 + ((i * 13) % 620);
                  await gesture.moveTo(Offset(x, y));
                  if (i % 50 == 49) {
                    await tester.pump();
                  }
                }

                // 20 pointer scroll events.
                for (int i = 0; i < 20; i += 1) {
                  tester.binding.handlePointerEvent(
                    PointerScrollEvent(
                      position: const Offset(640, 400),
                      scrollDelta: Offset(0, i.isEven ? 24 : -24),
                    ),
                  );
                }
                await tester.pump();

                // 20 key events (10 key down + 10 key up).
                for (int i = 0; i < 10; i += 1) {
                  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
                  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
                }
                await tester.pump();
                await tester.pump();

                sw.stop();
                await gesture.removePointer();
                await tester.pump();

                if (iter >= 0) {
                  eventsSamples.add(observer.lockResetEvents);
                  emissionsSamples.add(observer.lockResetEmissions);
                  timerSamples.add(autoLockTimerRecreations);
                  burstCpuMsSamples.add(sw.elapsedMicroseconds / 1000.0);
                }

                expect(tester.takeException(), isNull);
                expect(harness.fakeWs.unhandledMethods, isEmpty);
                expect(observer.lockResetEvents, greaterThan(0));
              }
            },
            zoneSpecification: ZoneSpecification(
              createPeriodicTimer:
                  (
                    Zone self,
                    ZoneDelegate parent,
                    Zone zone,
                    Duration period,
                    void Function(Timer) f,
                  ) {
                    if (period == autoLockDuration) {
                      autoLockTimerRecreations += 1;
                    }
                    return parent.createPeriodicTimer(zone, period, f);
                  },
              createTimer:
                  (
                    Zone self,
                    ZoneDelegate parent,
                    Zone zone,
                    Duration duration,
                    void Function() f,
                  ) {
                    if (duration == autoLockDuration) {
                      autoLockTimerRecreations += 1;
                    }
                    return parent.createTimer(zone, duration, f);
                  },
            ),
          );
        } finally {
          Bloc.observer = previousObserver;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }

        results['pointer_burst'] = <String, dynamic>{
          'hover_move_events': 500,
          'scroll_events': 20,
          'key_events': 20,
          'lock_bloc_events': statsSummary(eventsSamples),
          'lock_bloc_emissions': statsSummary(emissionsSamples),
          'auto_lock_timer_recreations': statsSummary(timerSamples),
          'burst_cpu_ms': statsSummary(burstCpuMsSamples),
        };
      },
    );

    testWidgets(
      'Widget rebuilds: Dashboard 200-row scroll, Transfer 48-keystroke '
      'typing, Pillars 150-row scroll/search/sort, Tokens 200-row '
      'scroll/search',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: sharedFixtures,
          syntheticLatency: Duration.zero,
          addressCount: 20,
        );

        final List<double> dashCpu = <double>[];
        final List<int> dashRebuilds = <int>[];
        final List<double> transferCpu = <double>[];
        final List<int> transferRebuilds = <int>[];
        final List<double> pillarsCpu = <double>[];
        final List<int> pillarsRebuilds = <int>[];
        final List<double> tokensCpu = <double>[];
        final List<int> tokensRebuilds = <int>[];

        try {
          await tester.pumpWidget(harness.buildShellApp());
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 20,
          );

          // Pre-paginate LatestTransactionsBloc so all 200 rows are loaded in
          // Dashboard Activity and Transfer lookalike scanning.
          final Address primaryAddr = Address.parse(kSelectedAddress!);
          for (int p = 0; p < 25; p += 1) {
            final int loadedCount =
                harness.latestTransactionsBloc.state.data?.length ?? 0;
            if (loadedCount >= 200 ||
                harness.latestTransactionsBloc.state.hasReachedMax) {
              break;
            }
            harness.latestTransactionsBloc.add(
              InfiniteListMoreRequested(address: primaryAddr),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(
            harness.latestTransactionsBloc.state.data?.length ?? 0,
            greaterThanOrEqualTo(200),
          );

          // 1. Dashboard scroll (200 rows).
          final Finder dashList = find
              .descendant(
                of: find.byType(DashboardTabChild),
                matching: find.byType(ListView),
              )
              .first;
          expect(dashList, findsOneWidget);

          for (int iter = -1; iter < _kIterations; iter += 1) {
            final _RebuildSample sample = await _measureRebuilds(() async {
              for (int step = 0; step < 5; step += 1) {
                await tester.drag(dashList, const Offset(0, -450));
                await tester.pump(const Duration(milliseconds: 16));
              }
              for (int step = 0; step < 5; step += 1) {
                await tester.drag(dashList, const Offset(0, 450));
                await tester.pump(const Duration(milliseconds: 16));
              }
            });
            if (iter >= 0) {
              dashCpu.add(sample.cpuMs);
              dashRebuilds.add(sample.widgetRebuilds);
            }
            expect(tester.takeException(), isNull);
          }

          // 2. Transfer typing (40-char recipient + 8-char amount = 48 keys).
          await _tapNavRailIcon(
            tester,
            Icons.send_outlined,
            Icons.send_rounded,
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 20,
          );
          final Finder recipientField = find.byKey(
            const Key('send_recipient_field'),
          );
          final Finder amountField = find.byKey(const Key('send_amount_field'));
          expect(recipientField, findsOneWidget);
          expect(amountField, findsOneWidget);

          final String recipientText = sharedFixtures
              .counterpartyAddresses
              .first
              .toString();
          const String amountText = '123.4567';
          expect(recipientText.length, 40);
          expect(amountText.length, 8);

          for (int iter = -1; iter < _kIterations; iter += 1) {
            await tester.enterText(recipientField, '');
            await tester.enterText(amountField, '');
            await tester.pump();

            final _RebuildSample sample = await _measureRebuilds(() async {
              await _typeProgressively(tester, recipientField, recipientText);
              await _typeProgressively(tester, amountField, amountText);
            });
            if (iter >= 0) {
              transferCpu.add(sample.cpuMs);
              transferRebuilds.add(sample.widgetRebuilds);
            }
            expect(tester.takeException(), isNull);
          }

          // 3. Pillars scroll/search/sort (150 rows).
          await _tapNavRailIcon(
            tester,
            Icons.layers_outlined,
            Icons.layers_rounded,
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 40,
          );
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

          for (int iter = -1; iter < _kIterations; iter += 1) {
            await tester.enterText(pillarsSearch, '');
            await tester.pump();

            final _RebuildSample sample = await _measureRebuilds(() async {
              for (int step = 0; step < 4; step += 1) {
                await tester.drag(pillarsList, const Offset(0, -400));
                await tester.pump(const Duration(milliseconds: 16));
              }
              await _typeProgressively(tester, pillarsSearch, 'Pillar');
              await tester.enterText(pillarsSearch, '');
              await tester.pump();

              // Cycle sort menu across Weight -> APR -> Uptime -> Name ->
              // Weight.
              for (final String sortLabel in const <String>[
                'APR est.',
                'Uptime',
                'Name',
                'Weight',
              ]) {
                final Finder sortMenu = find.descendant(
                  of: find.byType(PillarsTabChild),
                  matching: find.byWidgetPredicate(
                    (Widget w) =>
                        w.runtimeType.toString().contains('PillarSortField'),
                  ),
                );
                if (sortMenu.evaluate().isNotEmpty) {
                  await tester.tap(sortMenu.first);
                  await tester.pump();
                  await tester.pump(const Duration(milliseconds: 250));
                  final Finder item = find.text(sortLabel);
                  if (item.evaluate().isNotEmpty) {
                    await tester.tap(item.last);
                    await tester.pump();
                    await tester.pump(const Duration(milliseconds: 350));
                  }
                }
              }
            });
            if (iter >= 0) {
              pillarsCpu.add(sample.cpuMs);
              pillarsRebuilds.add(sample.widgetRebuilds);
            }
            expect(tester.takeException(), isNull);
          }

          // 4. Tokens scroll/search (200 rows).
          await _tapNavRailIcon(
            tester,
            Icons.adjust_outlined,
            Icons.adjust_rounded,
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 30,
          );
          // Switch to 'All' filter so all 200 tokens are displayed.
          final Finder allSegment = find.descendant(
            of: find.byType(TokensTabChild),
            matching: find.text('All'),
          );
          if (allSegment.evaluate().isNotEmpty) {
            await tester.tap(allSegment.first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
          }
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

          for (int iter = -1; iter < _kIterations; iter += 1) {
            await tester.enterText(tokensSearch, '');
            await tester.pump(const Duration(milliseconds: 400));

            final _RebuildSample sample = await _measureRebuilds(() async {
              for (int step = 0; step < 4; step += 1) {
                await tester.drag(tokensList, const Offset(0, -400));
                await tester.pump(const Duration(milliseconds: 16));
              }
              await _typeProgressively(tester, tokensSearch, 'ZTS01');
              await tester.pump(const Duration(milliseconds: 400));
              await tester.enterText(tokensSearch, '');
              await tester.pump(const Duration(milliseconds: 400));
            });
            if (iter >= 0) {
              tokensCpu.add(sample.cpuMs);
              tokensRebuilds.add(sample.widgetRebuilds);
            }
            expect(tester.takeException(), isNull);
          }
          expect(harness.fakeWs.unhandledMethods, isEmpty);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }

        final Map<String, dynamic> rebuildMap =
            results['widget_rebuilds'] as Map<String, dynamic>;
        rebuildMap['dashboard_scroll_200'] = <String, dynamic>{
          'cpu_ms': statsSummary(dashCpu),
          'widget_rebuilds': statsSummary(dashRebuilds),
        };
        rebuildMap['transfer_typing_48'] = <String, dynamic>{
          'cpu_ms': statsSummary(transferCpu),
          'widget_rebuilds': statsSummary(transferRebuilds),
        };
        rebuildMap['pillars_scroll_search_sort_150'] = <String, dynamic>{
          'cpu_ms': statsSummary(pillarsCpu),
          'widget_rebuilds': statsSummary(pillarsRebuilds),
        };
        rebuildMap['tokens_scroll_search_200'] = <String, dynamic>{
          'cpu_ms': statsSummary(tokensCpu),
          'widget_rebuilds': statsSummary(tokensRebuilds),
        };
      },
    );

    testWidgets('Widget rebuilds: Settings open (20 addresses + 30 contacts x '
        '$_kIterations)', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final List<double> settingsCpu = <double>[];
      final List<int> settingsRebuilds = <int>[];

      for (int iter = -1; iter < _kIterations; iter += 1) {
        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: sharedFixtures,
          syntheticLatency: Duration.zero,
          addressCount: 20,
          useZeroUnreceived: true,
        );
        try {
          await tester.pumpWidget(harness.buildShellApp());
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 15,
          );

          final _RebuildSample sample = await _measureRebuilds(() async {
            await _tapNavRailIcon(
              tester,
              Icons.settings_outlined,
              Icons.settings_rounded,
            );
            await tester.pump();
            await harness.pumpUntilRpcSettled(
              tester,
              step: const Duration(milliseconds: 50),
              maxSteps: 15,
            );
          });
          if (iter >= 0) {
            settingsCpu.add(sample.cpuMs);
            settingsRebuilds.add(sample.widgetRebuilds);
          }
          expect(find.byType(SettingsTabChild), findsOneWidget);
          expect(harness.fakeWs.unhandledMethods, isEmpty);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await harness.dispose();
        }
      }

      (results['widget_rebuilds']
          as Map<String, dynamic>)['settings_open'] = <String, dynamic>{
        'cpu_ms': statsSummary(settingsCpu),
        'widget_rebuilds': statsSummary(settingsRebuilds),
      };
    });
  });
}
