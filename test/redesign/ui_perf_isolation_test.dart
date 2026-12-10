import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

import '../../tool/benchmark/support/benchmark_app_harness.dart';
import '../../tool/benchmark/support/benchmark_fake_ws_client.dart';

class _MockHtlcSwapSyncService extends Mock implements HtlcSwapSyncService {}

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Stage 3 UI Repaint & Blur Isolation', () {
    testWidgets(
      'SyriusHeroBanner isolates animated light-field in RepaintBoundary '
      'and keeps child content outside AnimatedBuilder',
      (WidgetTester tester) async {
        const Key childKey = Key('hero-child');
        await tester.pumpWidget(
          _wrapApp(
            const SyriusHeroBanner(
              animate: true,
              child: Text('Hero Title', key: childKey),
            ),
          ),
        );
        await tester.pump();

        final Finder bannerFinder = find.byType(SyriusHeroBanner);
        final Finder animatedBuilderFinder = find.descendant(
          of: bannerFinder,
          matching: find.byType(AnimatedBuilder),
        );
        expect(animatedBuilderFinder, findsOneWidget);

        // Animated light-field has an ancestor RepaintBoundary inside banner.
        final Finder lightFieldBoundary = find.ancestor(
          of: animatedBuilderFinder,
          matching: find.descendant(
            of: bannerFinder,
            matching: find.byType(RepaintBoundary),
          ),
        );
        expect(lightFieldBoundary, findsOneWidget);

        // Child content sits outside AnimatedBuilder and inside its own
        // RepaintBoundary.
        final Finder childInsideAnim = find.descendant(
          of: animatedBuilderFinder,
          matching: find.byKey(childKey),
        );
        expect(childInsideAnim, findsNothing);

        final Finder childBoundary = find.ancestor(
          of: find.byKey(childKey),
          matching: find.descendant(
            of: bannerFinder,
            matching: find.byType(RepaintBoundary),
          ),
        );
        expect(childBoundary, findsOneWidget);
      },
    );

    testWidgets('showSyriusBlurredDialog + SyriusModalShell renders a single '
        'BackdropFilter (no double-nested blur pass)', (
      WidgetTester tester,
    ) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (BuildContext context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      unawaited(
        showSyriusBlurredDialog<void>(
          context: capturedContext,
          builder: (_) => const SyriusModalShell(
            title: 'Single Blur Modal',
            child: Text('Body'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SyriusModalShell), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets(
      'standalone SyriusModalShell retains its own single BackdropFilter',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const Center(
              child: SyriusModalShell(
                title: 'Standalone Modal',
                child: Text('Body'),
              ),
            ),
          ),
        );

        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(find.byType(BackdropFilter), findsOneWidget);
      },
    );

    testWidgets(
      'SyriusHoverLottie uses backgroundLoading and RepaintBoundary',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const SyriusHoverLottie(
              assetPath: 'assets/lottie/ic_anim_no_data.json',
              width: 32,
              height: 32,
            ),
          ),
        );

        final Finder lottieFinder = find.byType(LottieBuilder);
        expect(lottieFinder, findsOneWidget);
        final LottieBuilder lottieWidget = tester.widget<LottieBuilder>(
          lottieFinder,
        );
        final AssetLottie provider = lottieWidget.lottie as AssetLottie;
        expect(provider.backgroundLoading, isTrue);

        final Finder hoverBoundary = find.ancestor(
          of: lottieFinder,
          matching: find.descendant(
            of: find.byType(SyriusHoverLottie),
            matching: find.byType(RepaintBoundary),
          ),
        );
        expect(hoverBoundary, findsOneWidget);
      },
    );
  });

  group('Stage 3 MainAppContainer Deadline Timer & Rebuild Scoping', () {
    final BenchmarkFixtures fixtures = BenchmarkFixtures();

    setUpAll(() async {
      await BenchmarkAppHarness.initSharedHive();
    });

    tearDownAll(() async {
      await BenchmarkAppHarness.closeSharedHive();
    });

    testWidgets(
      'deadline auto-lock timer avoids per-event Timer reallocation, fires '
      'on inactivity, and respects HTLC suppression',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: fixtures,
          syntheticLatency: Duration.zero,
          useZeroUnreceived: true,
        );

        final _MockHtlcSwapSyncService mockHtlc = _MockHtlcSwapSyncService();
        bool hasIncomingHtlc = true;
        when(
          mockHtlc.hasActiveIncomingSwaps,
        ).thenAnswer((_) async => hasIncomingHtlc);
        await tester.runAsync(() async {
          if (harness.htlcSwapSyncService.isRunning) {
            await harness.htlcSwapSyncService.stop();
          }
        });
        if (app.sl.isRegistered<HtlcSwapSyncService>()) {
          await app.sl.unregister<HtlcSwapSyncService>();
        }
        app.sl.registerSingleton<HtlcSwapSyncService>(mockHtlc);

        final LockBloc lockBloc = LockBloc();
        final int? prevAutoLockMinutes = kAutoLockWalletMinutes;
        kAutoLockWalletMinutes = 1;
        DateTime fakeNow = DateTime(2026, 12, 10, 12);
        final List<Duration> scheduledDelays = <Duration>[];

        try {
          await runZoned<Future<void>>(
            () async {
              await tester.pumpWidget(
                harness.buildShellApp(
                  home: MainAppContainer(autoLockNow: () => fakeNow),
                  lockBloc: lockBloc,
                ),
              );
              await harness.pumpUntilRpcSettled(
                tester,
                step: const Duration(milliseconds: 50),
                maxSteps: 10,
              );

              // Arm timer with first reset event at T=0s.
              lockBloc.add(const LockTimerResetRequested());
              await tester.pump();
              expect(scheduledDelays, <Duration>[const Duration(minutes: 1)]);

              // Burst 100 consecutive reset events at T=20s: must allocate 0
              // new timers.
              fakeNow = fakeNow.add(const Duration(seconds: 20));
              for (int i = 0; i < 100; i += 1) {
                lockBloc.add(const LockTimerResetRequested());
              }
              await tester.pump();
              expect(scheduledDelays.length, 1);

              // First deadline fires at T=60s -> detects activity at T=20s
              // (elapsed=40s < 60s) and reschedules one-shot for remaining 20s.
              fakeNow = fakeNow.add(const Duration(seconds: 40));
              await tester.pump(const Duration(minutes: 1));
              await tester.pump();
              expect(kCurrentPage, isNot(Tabs.lock));
              expect(scheduledDelays, <Duration>[
                const Duration(minutes: 1),
                const Duration(seconds: 20),
              ]);

              // Rescheduled deadline fires at T=80s while incoming HTLC is
              // active -> stays unlocked and re-arms full 1m timer.
              fakeNow = fakeNow.add(const Duration(seconds: 20));
              await tester.pump(const Duration(seconds: 20));
              await tester.pump();
              expect(kCurrentPage, isNot(Tabs.lock));
              expect(scheduledDelays, <Duration>[
                const Duration(minutes: 1),
                const Duration(seconds: 20),
                const Duration(minutes: 1),
              ]);

              // Clear HTLC -> next deadline at T=140s locks the wallet.
              hasIncomingHtlc = false;
              fakeNow = fakeNow.add(const Duration(minutes: 1));
              await tester.pump(const Duration(minutes: 1));
              await tester.pump();
              expect(kCurrentPage, Tabs.lock);
            },
            zoneSpecification: ZoneSpecification(
              createTimer:
                  (
                    Zone self,
                    ZoneDelegate parent,
                    Zone zone,
                    Duration duration,
                    void Function() f,
                  ) {
                    if (duration == const Duration(minutes: 1) ||
                        duration == const Duration(seconds: 20)) {
                      scheduledDelays.add(duration);
                    }
                    return parent.createTimer(zone, duration, f);
                  },
              createPeriodicTimer:
                  (
                    Zone self,
                    ZoneDelegate parent,
                    Zone zone,
                    Duration period,
                    void Function(Timer) f,
                  ) {
                    if (period == const Duration(minutes: 1)) {
                      scheduledDelays.add(period);
                    }
                    return parent.createPeriodicTimer(zone, period, f);
                  },
            ),
          );
        } finally {
          kAutoLockWalletMinutes = prevAutoLockMinutes;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          unawaited(lockBloc.close());
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }
      },
    );

    testWidgets(
      'MainAppContainer does not mount SendTransactionBloc listener when '
      'locked and does not rebuild TabBarView on hideBalances toggle',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: fixtures,
          syntheticLatency: Duration.zero,
          useZeroUnreceived: true,
        );

        final bool prevWalletInit = kWalletInitCompleted;
        try {
          // 1. Locked state: SendTransactionBloc BlocListener must NOT mount.
          kWalletInitCompleted = false;
          await tester.pumpWidget(
            harness.buildShellApp(home: const MainAppContainer()),
          );
          await tester.pump();
          expect(find.byType(LockTabChild), findsOneWidget);
          expect(
            find.byType(
              BlocListener<SendTransactionBloc, SendTransactionState>,
            ),
            findsNothing,
          );

          // 2. Unlocked state: toggling hideBalances must NOT rebuild
          //    TabBarView (MainAppContainer root Consumer2 removed).
          kWalletInitCompleted = true;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.pumpWidget(harness.buildShellApp());
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 10,
          );

          expect(
            find.byType(
              BlocListener<SendTransactionBloc, SendTransactionState>,
            ),
            findsOneWidget,
          );

          int tabBarViewRebuilds = 0;
          final RebuildDirtyWidgetCallback? prevHook =
              debugOnRebuildDirtyWidget;
          debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
            if (e.widget is TabBarView) {
              tabBarViewRebuilds += 1;
            }
            prevHook?.call(e, builtOnce);
          };
          try {
            harness.uiPrefs.toggleHideBalances();
            await tester.pump();
          } finally {
            debugOnRebuildDirtyWidget = prevHook;
          }
          expect(tabBarViewRebuilds, 0);
        } finally {
          kWalletInitCompleted = prevWalletInit;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }
      },
    );
  });
}
