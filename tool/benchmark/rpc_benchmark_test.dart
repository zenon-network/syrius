import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

import 'support/benchmark_app_harness.dart';
import 'support/benchmark_fake_ws_client.dart';

const int _kIterations = 10;
const Duration _kSyntheticLatency = Duration(milliseconds: 20);
const Size _kDesktopViewport = Size(1440, 960);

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
  for (int i = 0; i < 20; i += 1) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<({int rpcs, double simMs})> _measureNavStep(
  WidgetTester tester,
  BenchmarkAppHarness harness,
  IconData inactiveIcon,
  IconData activeIcon,
) async {
  final int beforeRpcs = harness.fakeWs.totalRpcCalls;
  final int startRecord = harness.fakeWs.records.length;
  final int startUs = harness.fakeWs.nowUs();
  await _tapNavRailIcon(tester, inactiveIcon, activeIcon);
  await harness.pumpUntilRpcSettled(tester);
  final int stepRpcs = harness.fakeWs.totalRpcCalls - beforeRpcs;
  final double stepSimMs =
      harness.fakeWs.elapsedForRecordsSince(
        startRecordIndex: startRecord,
        originUs: startUs,
      ) /
      1000.0;
  return (rpcs: stepRpcs, simMs: stepSimMs);
}

void main() {
  final BenchmarkFixtures sharedFixtures = BenchmarkFixtures();
  final Map<String, dynamic> results = <String, dynamic>{
    'suite': 'rpc',
    'synthetic_latency_ms': _kSyntheticLatency.inMilliseconds,
    'iterations': _kIterations,
    's1_post_unlock': <String, dynamic>{},
  };

  setUpAll(() async {
    await BenchmarkAppHarness.initSharedHive();
  });

  tearDownAll(() async {
    await BenchmarkAppHarness.closeSharedHive();
    emitBenchJson(results);
  });

  group('RPC Benchmarks', () {
    for (final int addressCount in const <int>[1, 5, 10]) {
      testWidgets(
        'S1 post-unlock to Dashboard populated (N=$addressCount addresses)',
        (WidgetTester tester) async {
          tester.view.physicalSize = _kDesktopViewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final List<int> immediateRpcs = <int>[];
          final List<int> immediateDups = <int>[];
          final List<double> immediateWallMs = <double>[];
          final List<int> post5sTotalRpcs = <int>[];
          final List<int> post5sDupRpcs = <int>[];
          int maxInFlightSample = 0;
          Map<String, int> methodsSample = <String, int>{};
          Map<String, int> duplicatesSample = <String, int>{};

          for (int iter = 0; iter < _kIterations; iter += 1) {
            final BenchmarkAppHarness harness =
                await BenchmarkAppHarness.create(
                  fixtures: sharedFixtures,
                  addressCount: addressCount,
                  useZeroUnreceived: true,
                  nowUsProvider: () =>
                      tester.binding.clock.now().microsecondsSinceEpoch,
                );
            try {
              final int startUs = harness.fakeWs.nowUs();

              // 1. Trigger post-unlock WebSocket connection setup.
              unawaited(NodeUtils.reuseConnectedWebSocketForActiveWallet());

              // 2. Mount unlocked desktop shell (Dashboard + StatusStrip +
              //    balance & transaction BLoCs).
              await tester.pumpWidget(harness.buildShellApp());
              await tester.pump();

              // 3. Start NodeSyncStatusCubit periodic sync (mirrors
              //    MainAppContainer._afterAppInitCallback).
              final NodeSyncStatusCubit syncCubit = tester
                  .element(find.byType(DashboardTabChild))
                  .read<NodeSyncStatusCubit>();
              unawaited(syncCubit.fetchDataPeriodically());

              // Advance simulated time until immediate unlock burst settles.
              await harness.pumpUntilRpcSettled(tester);

              final int immRpc = harness.fakeWs.totalRpcCalls;
              final int immDup = harness.fakeWs.duplicateRpcCalls;
              final double immMs =
                  harness.fakeWs.elapsedSinceUs(startUs) / 1000.0;
              if (harness.fakeWs.maxInFlight > maxInFlightSample) {
                maxInFlightSample = harness.fakeWs.maxInFlight;
              }

              // Advance 6s to capture the 5s NodeSyncStatusCubit duplicate
              // `NodeUtils.getUnreceivedTransactions()` sweep (stopping before
              // the 10s periodic sync tick).
              for (int sec = 0; sec < 6; sec += 1) {
                await tester.pump(const Duration(seconds: 1));
              }
              await harness.pumpUntilRpcSettled(tester);

              immediateRpcs.add(immRpc);
              immediateDups.add(immDup);
              immediateWallMs.add(immMs);
              post5sTotalRpcs.add(harness.fakeWs.totalRpcCalls);
              post5sDupRpcs.add(harness.fakeWs.duplicateRpcCalls);

              if (iter == _kIterations - 1) {
                methodsSample = Map<String, int>.of(
                  harness.fakeWs.callsByMethod,
                );
                duplicatesSample = Map<String, int>.of(
                  harness.fakeWs.duplicateCallsByKey,
                );
              }

              expect(tester.takeException(), isNull);
              expect(harness.fakeWs.unhandledMethods, isEmpty);
              expect(immRpc, greaterThan(0));
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(milliseconds: 500));
              await tester.runAsync(harness.dispose);
              await tester.pump(const Duration(milliseconds: 500));
            }
          }

          (results['s1_post_unlock']
              as Map<String, dynamic>)['n$addressCount'] = <String, dynamic>{
            'address_count': addressCount,
            'immediate_rpc_count': statsSummary(immediateRpcs),
            'immediate_duplicate_rpc_count': statsSummary(immediateDups),
            'immediate_sim_ms': statsSummary(immediateWallMs),
            'post_5s_sweep_total_rpc_count': statsSummary(post5sTotalRpcs),
            'post_5s_sweep_duplicate_rpc_count': statsSummary(post5sDupRpcs),
            'max_in_flight': maxInFlightSample,
            'methods_sample': methodsSample,
            'duplicates_sample': duplicatesSample,
          };
        },
      );
    }

    testWidgets('S2 address switch and tab round-trip '
        '(Dashboard -> Pillars -> Settings -> Tokens -> Dashboard)', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = _kDesktopViewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const int addressCount = 5;
      final List<int> addrSwitchRpcs = <int>[];
      final List<int> addrSwitchDups = <int>[];
      final List<double> addrSwitchSimMs = <double>[];
      final List<int> roundTripRpcs = <int>[];
      final List<int> roundTripDups = <int>[];
      final List<double> roundTripSimMs = <double>[];
      final List<int> totalRpcs = <int>[];
      final List<int> totalDups = <int>[];
      final List<double> totalSimMs = <double>[];
      Map<String, int> perStepSample = <String, int>{};
      Map<String, double> perStepSimMsSample = <String, double>{};
      Map<String, int> methodsSample = <String, int>{};

      for (int iter = 0; iter < _kIterations; iter += 1) {
        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: sharedFixtures,
          useZeroUnreceived: true,
          nowUsProvider: () =>
              tester.binding.clock.now().microsecondsSinceEpoch,
        );
        try {
          await tester.pumpWidget(harness.buildShellApp());
          await harness.pumpUntilRpcSettled(tester);

          // Open the address picker menu before starting the S2 measurement so
          // the hard-coded 250ms menu-open animation is excluded.
          await tester.tap(
            find.byKey(const Key('dashboard_activity_filter_button')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Assert the initial shell load had zero unhandled RPC methods before
          // resetting counters so S2 measures only address switch + tab hops.
          expect(
            harness.fakeWs.unhandledMethods,
            isEmpty,
            reason:
                'Unexpected unhandled RPC methods during S2 initial load: '
                '${harness.fakeWs.unhandledMethods}',
          );
          harness.fakeWs.resetMetrics();

          // Step 1: Dashboard address switch (Address 1 -> Address 2).
          final int swStartRecord = harness.fakeWs.records.length;
          final int swStartUs = harness.fakeWs.nowUs();
          await tester.tap(find.text('Address 2').last);
          await harness.pumpUntilRpcSettled(tester);
          final int swRpcs = harness.fakeWs.totalRpcCalls;
          final int swDups = harness.fakeWs.duplicateRpcCalls;
          final double swMs =
              harness.fakeWs.elapsedForRecordsSince(
                startRecordIndex: swStartRecord,
                originUs: swStartUs,
              ) /
              1000.0;

          final int beforeRoundTripRpcs = harness.fakeWs.totalRpcCalls;
          final int beforeRoundTripDups = harness.fakeWs.duplicateRpcCalls;

          // Step 2: Dashboard -> Pillars (Nodes).
          final ({int rpcs, double simMs}) pillarsStep = await _measureNavStep(
            tester,
            harness,
            Icons.layers_outlined,
            Icons.layers_rounded,
          );

          // Step 3: Pillars -> Settings.
          final ({int rpcs, double simMs}) settingsStep = await _measureNavStep(
            tester,
            harness,
            Icons.settings_outlined,
            Icons.settings_rounded,
          );

          // Step 4: Settings -> Tokens.
          final ({int rpcs, double simMs}) tokensStep = await _measureNavStep(
            tester,
            harness,
            Icons.adjust_outlined,
            Icons.adjust_rounded,
          );

          // Step 5: Tokens -> Dashboard.
          final ({int rpcs, double simMs}) dashStep = await _measureNavStep(
            tester,
            harness,
            Icons.home_outlined,
            Icons.home_rounded,
          );

          final int rtRpcs = harness.fakeWs.totalRpcCalls - beforeRoundTripRpcs;
          final int rtDups =
              harness.fakeWs.duplicateRpcCalls - beforeRoundTripDups;
          final double rtMs =
              pillarsStep.simMs +
              settingsStep.simMs +
              tokensStep.simMs +
              dashStep.simMs;
          final double allMs = swMs + rtMs;

          addrSwitchRpcs.add(swRpcs);
          addrSwitchDups.add(swDups);
          addrSwitchSimMs.add(swMs);
          roundTripRpcs.add(rtRpcs);
          roundTripDups.add(rtDups);
          roundTripSimMs.add(rtMs);
          totalRpcs.add(harness.fakeWs.totalRpcCalls);
          totalDups.add(harness.fakeWs.duplicateRpcCalls);
          totalSimMs.add(allMs);

          if (iter == _kIterations - 1) {
            perStepSample = <String, int>{
              'address_switch': swRpcs,
              'pillars': pillarsStep.rpcs,
              'settings': settingsStep.rpcs,
              'tokens': tokensStep.rpcs,
              'dashboard_return': dashStep.rpcs,
            };
            perStepSimMsSample = <String, double>{
              'address_switch': double.parse(swMs.toStringAsFixed(3)),
              'pillars': double.parse(pillarsStep.simMs.toStringAsFixed(3)),
              'settings': double.parse(settingsStep.simMs.toStringAsFixed(3)),
              'tokens': double.parse(tokensStep.simMs.toStringAsFixed(3)),
              'dashboard_return': double.parse(
                dashStep.simMs.toStringAsFixed(3),
              ),
            };
            methodsSample = Map<String, int>.of(harness.fakeWs.callsByMethod);
          }

          expect(tester.takeException(), isNull);
          expect(harness.fakeWs.unhandledMethods, isEmpty);
          expect(harness.fakeWs.totalRpcCalls, greaterThan(0));
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await tester.runAsync(harness.dispose);
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      results['s2_address_switch_and_tab_roundtrip'] = <String, dynamic>{
        'address_count': addressCount,
        'address_switch_rpc_count': statsSummary(addrSwitchRpcs),
        'address_switch_duplicate_rpc_count': statsSummary(addrSwitchDups),
        'address_switch_sim_ms': statsSummary(addrSwitchSimMs),
        'tab_roundtrip_rpc_count': statsSummary(roundTripRpcs),
        'tab_roundtrip_duplicate_rpc_count': statsSummary(roundTripDups),
        'tab_roundtrip_sim_ms': statsSummary(roundTripSimMs),
        'total_rpc_count': statsSummary(totalRpcs),
        'total_duplicate_rpc_count': statsSummary(totalDups),
        'total_sim_ms': statsSummary(totalSimMs),
        'per_step_rpc_sample': perStepSample,
        'per_step_sim_ms_sample': perStepSimMsSample,
        'methods_sample': methodsSample,
      };
    });

    testWidgets('S3 background idle poll budget (60s unlocked + 60s locked)', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = _kDesktopViewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
        fixtures: sharedFixtures,
        useZeroUnreceived: true,
        autoLockMinutes: 0,
        nowUsProvider: () => tester.binding.clock.now().microsecondsSinceEpoch,
      );
      final LockBloc lockBloc = LockBloc();
      try {
        await tester.pumpWidget(harness.buildShellApp(lockBloc: lockBloc));
        await tester.pump();

        final NodeSyncStatusCubit syncCubit = tester
            .element(find.byType(DashboardTabChild))
            .read<NodeSyncStatusCubit>();
        unawaited(syncCubit.fetchDataPeriodically());
        harness.htlcSwapSyncService.start();

        // Warm up past initial unlock burst and the 5s duplicate sweep so
        // the 60s window measures pure steady-state idle polling.
        for (int sec = 0; sec < 7; sec += 1) {
          await tester.pump(const Duration(seconds: 1));
        }
        await harness.pumpUntilRpcSettled(tester);

        // --- Window A: 60s idle while unlocked ---
        harness.fakeWs.resetMetrics();
        harness.htlcSwapRepository.resetCounters();
        for (int sec = 0; sec < 60; sec += 1) {
          await tester.pump(const Duration(seconds: 1));
        }
        await harness.pumpUntilRpcSettled(tester);

        final int unlockedRpcsPerMin = harness.fakeWs.totalRpcCalls;
        final Map<String, int> unlockedMethods = Map<String, int>.of(
          harness.fakeWs.callsByMethod,
        );
        final int htlcQueriesUnlocked =
            harness.htlcSwapRepository.getSwapsByStateCalls;

        // --- Transition to Locked state via LockBloc ---
        lockBloc.add(const LockNavigateToLockRequested());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await harness.pumpUntilRpcSettled(tester);

        // --- Window B: 60s idle while locked ---
        harness.fakeWs.resetMetrics();
        harness.htlcSwapRepository.resetCounters();
        for (int sec = 0; sec < 60; sec += 1) {
          await tester.pump(const Duration(seconds: 1));
        }
        await harness.pumpUntilRpcSettled(tester);

        final int lockedRpcsPerMin = harness.fakeWs.totalRpcCalls;
        final Map<String, int> lockedMethods = Map<String, int>.of(
          harness.fakeWs.callsByMethod,
        );
        final int htlcQueriesLocked =
            harness.htlcSwapRepository.getSwapsByStateCalls;

        expect(tester.takeException(), isNull);
        expect(harness.fakeWs.unhandledMethods, isEmpty);
        expect(unlockedRpcsPerMin, greaterThan(0));

        results['s3_background_idle_poll_budget'] = <String, dynamic>{
          'window_seconds': 60,
          'unlocked_rpcs_per_min': unlockedRpcsPerMin,
          'locked_rpcs_per_min': lockedRpcsPerMin,
          'unlocked_methods': unlockedMethods,
          'locked_methods': lockedMethods,
          'htlc_sync_repo_reads_per_min_unlocked': htlcQueriesUnlocked,
          'htlc_sync_repo_reads_per_min_locked': htlcQueriesLocked,
        };
      } finally {
        unawaited(lockBloc.close());
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(harness.dispose);
        await tester.pump(const Duration(milliseconds: 500));
      }
    });
  });
}
