import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lottie/lottie.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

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

File _writeQrPng(Directory dir, String fileName, String payload) {
  final QrCode qrCode = QrCode.fromData(
    data: payload,
    errorCorrectLevel: QrErrorCorrectLevel.M,
  );
  final QrImage qrImage = QrImage(qrCode);
  const int moduleSize = 6;
  const int quietModules = 4;
  final int totalModules = qrImage.moduleCount + quietModules * 2;
  final int dim = totalModules * moduleSize;
  final img.Image canvas = img.Image(width: dim, height: dim);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  for (int row = 0; row < qrImage.moduleCount; row += 1) {
    for (int col = 0; col < qrImage.moduleCount; col += 1) {
      if (qrImage.isDark(row, col)) {
        final int x0 = (col + quietModules) * moduleSize;
        final int y0 = (row + quietModules) * moduleSize;
        img.fillRect(
          canvas,
          x1: x0,
          y1: y0,
          x2: x0 + moduleSize - 1,
          y2: y0 + moduleSize - 1,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
  }
  final File file = File('${dir.path}/$fileName')
    ..writeAsBytesSync(img.encodePng(canvas));
  return file;
}

void main() {
  group('Stage 3 Real Isolate Offload Helpers', () {
    test('decodeQrCodeFromPngFileInIsolate decodes a real QR PNG and handles '
        'invalid PNG bytes cleanly on a worker isolate', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'syrius_qr_isolate_test_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const String expectedUri =
          'wc:a1b2c3d4e5f60718293a4b5c6d7e8f90@2'
          '?relay-protocol=irn&symKey=0123456789abcdef';
      final File qrPng = _writeQrPng(tempDir, 'wc_qr.png', expectedUri);
      final String? decoded = await decodeQrCodeFromPngFileInIsolate(
        qrPng.path,
      );
      expect(decoded, expectedUri);

      final File invalidPng = File('${tempDir.path}/not_a_png.png')
        ..writeAsBytesSync(const <int>[0, 1, 2, 3, 4]);
      final String? decodedInvalid = await decodeQrCodeFromPngFileInIsolate(
        invalidPng.path,
      );
      expect(decodedInvalid, isNull);
    });

    test('import base-address isolate helpers derive exact Bech32 base address '
        'on a worker isolate without unsendable closure captures', () async {
      final String mnemonic = Mnemonic.generateMnemonic(128);
      final KeyStore reference = KeyStore.fromMnemonic(mnemonic);
      final String expectedAddress =
          (await (await reference.getAccount()).getAddress()).toString();

      final String fromDecrypt = await deriveDecryptBaseAddressInIsolate(
        mnemonic,
      );
      final String fromSeedChoice = await deriveSeedChoiceBaseAddressInIsolate(
        mnemonic,
      );

      expect(fromDecrypt, expectedAddress);
      expect(fromSeedChoice, expectedAddress);
    });
  });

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

    testWidgets('deadline auto-lock timer uses monotonic elapsed time, avoids '
        'per-event Timer reallocation, fails closed on hung HTLC check timeout '
        'when idle, preserves activity during timeout, and respects HTLC '
        'suppression', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
        fixtures: fixtures,
        syntheticLatency: Duration.zero,
        useZeroUnreceived: true,
      );

      final _MockHtlcSwapSyncService mockHtlc = _MockHtlcSwapSyncService();
      bool hangHtlcCheck = false;
      when(mockHtlc.hasActiveIncomingSwaps).thenAnswer((_) {
        if (hangHtlcCheck) {
          return Completer<bool>().future;
        }
        return Future<bool>.value(true);
      });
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
      Duration fakeElapsed = Duration.zero;
      final List<Duration> scheduledDelays = <Duration>[];

      try {
        await runZoned<Future<void>>(
          () async {
            await tester.pumpWidget(
              harness.buildShellApp(
                home: MainAppContainer(
                  autoLockElapsed: () => fakeElapsed,
                  htlcCheckTimeout: const Duration(seconds: 5),
                ),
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
            fakeElapsed += const Duration(seconds: 20);
            for (int i = 0; i < 100; i += 1) {
              lockBloc.add(const LockTimerResetRequested());
            }
            await tester.pump();
            expect(scheduledDelays.length, 1);

            // First deadline fires at T=60s -> detects activity at T=20s
            // (elapsed=40s < 60s) and reschedules one-shot for remaining 20s.
            fakeElapsed += const Duration(seconds: 40);
            await tester.pump(const Duration(minutes: 1));
            await tester.pump();
            expect(kCurrentPage, isNot(Tabs.lock));
            expect(scheduledDelays, <Duration>[
              const Duration(minutes: 1),
              const Duration(seconds: 20),
            ]);

            // Rescheduled deadline fires at T=80s while incoming HTLC is
            // active -> stays unlocked and re-arms full 1m timer.
            fakeElapsed += const Duration(seconds: 20);
            await tester.pump(const Duration(seconds: 20));
            await tester.pump();
            expect(kCurrentPage, isNot(Tabs.lock));
            expect(scheduledDelays, <Duration>[
              const Duration(minutes: 1),
              const Duration(seconds: 20),
              const Duration(minutes: 1),
            ]);

            // Hung HTLC check with user activity during the 5s wait ->
            // activity at T+2s allocates a fresh 1m timer immediately,
            // superseding the stale hung check so its timeout at T+5s aborts
            // without locking.
            hangHtlcCheck = true;
            fakeElapsed += const Duration(minutes: 1);
            await tester.pump(const Duration(minutes: 1));
            fakeElapsed += const Duration(seconds: 2);
            await tester.pump(const Duration(seconds: 2));
            lockBloc.add(const LockTimerResetRequested());
            await tester.pump();
            fakeElapsed += const Duration(seconds: 3);
            await tester.pump(const Duration(seconds: 3));
            await tester.pump();
            expect(kCurrentPage, isNot(Tabs.lock));
            expect(scheduledDelays, <Duration>[
              const Duration(minutes: 1),
              const Duration(seconds: 20),
              const Duration(minutes: 1),
              const Duration(minutes: 1),
            ]);

            // Fresh 1m timer fires at +57s (3s elapsed since T+2s) while
            // genuinely idle -> hits bounded 5s timeout and fails closed by
            // locking the wallet without re-arming.
            fakeElapsed += const Duration(seconds: 57);
            await tester.pump(const Duration(seconds: 57));
            fakeElapsed += const Duration(seconds: 5);
            await tester.pump(const Duration(seconds: 5));
            await tester.pump();
            expect(kCurrentPage, Tabs.lock);
            expect(scheduledDelays, <Duration>[
              const Duration(minutes: 1),
              const Duration(seconds: 20),
              const Duration(minutes: 1),
              const Duration(minutes: 1),
            ]);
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
    });

    testWidgets(
      'deadline auto-lock timer locks when HTLC check returns false',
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
        when(
          mockHtlc.hasActiveIncomingSwaps,
        ).thenAnswer((_) => Future<bool>.value(false));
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
        Duration fakeElapsed = Duration.zero;

        try {
          await tester.pumpWidget(
            harness.buildShellApp(
              home: MainAppContainer(
                autoLockElapsed: () => fakeElapsed,
                htlcCheckTimeout: const Duration(seconds: 5),
              ),
              lockBloc: lockBloc,
            ),
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 10,
          );

          lockBloc.add(const LockTimerResetRequested());
          await tester.pump();
          expect(kCurrentPage, isNot(Tabs.lock));

          fakeElapsed += const Duration(minutes: 1);
          await tester.pump(const Duration(minutes: 1));
          await tester.pump();
          expect(kCurrentPage, Tabs.lock);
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
      'deadline auto-lock timer fails closed when HTLC check throws',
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
        when(
          mockHtlc.hasActiveIncomingSwaps,
        ).thenAnswer((_) => Future<bool>.error(StateError('swap db error')));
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
        Duration fakeElapsed = Duration.zero;

        try {
          await tester.pumpWidget(
            harness.buildShellApp(
              home: MainAppContainer(
                autoLockElapsed: () => fakeElapsed,
                htlcCheckTimeout: const Duration(seconds: 5),
              ),
              lockBloc: lockBloc,
            ),
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 10,
          );

          lockBloc.add(const LockTimerResetRequested());
          await tester.pump();
          expect(kCurrentPage, isNot(Tabs.lock));

          fakeElapsed += const Duration(minutes: 1);
          await tester.pump(const Duration(minutes: 1));
          await tester.pump();
          expect(kCurrentPage, Tabs.lock);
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
      'mobile background-resume auto-lock fails closed and releases privacy '
      'curtain when HTLC swap check throws or times out',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final bool hangForever in <bool>[false, true]) {
          final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
            fixtures: fixtures,
            syntheticLatency: Duration.zero,
            useZeroUnreceived: true,
          );

          final PlatformCapabilities? prevCaps =
              app.sl.isRegistered<PlatformCapabilities>()
              ? app.sl<PlatformCapabilities>()
              : null;
          final MobilePrivacyScreenService? prevPrivacy =
              app.sl.isRegistered<MobilePrivacyScreenService>()
              ? app.sl<MobilePrivacyScreenService>()
              : null;
          const PlatformCapabilities mobileCaps =
              RuntimePlatformCapabilities.ios();
          final MobilePrivacyScreenService privacyService =
              MobilePrivacyScreenService(
                capabilities: mobileCaps,
                applyNativeFlag: ({required bool enabled}) async {},
              );
          if (app.sl.isRegistered<PlatformCapabilities>()) {
            await app.sl.unregister<PlatformCapabilities>();
          }
          app.sl.registerSingleton<PlatformCapabilities>(mobileCaps);
          if (app.sl.isRegistered<MobilePrivacyScreenService>()) {
            await app.sl.unregister<MobilePrivacyScreenService>();
          }
          app.sl.registerSingleton<MobilePrivacyScreenService>(privacyService);

          final _MockHtlcSwapSyncService mockHtlc = _MockHtlcSwapSyncService();
          final Completer<bool> neverCompletes = Completer<bool>();
          when(mockHtlc.hasActiveIncomingSwaps).thenAnswer(
            (_) => hangForever
                ? neverCompletes.future
                : Future<bool>.error(StateError('db closed on resume')),
          );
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
          kAutoLockWalletMinutes = 2;
          DateTime fakeNow = DateTime(2026, 12, 27, 12);

          try {
            await tester.pumpWidget(
              harness.buildShellApp(
                home: MainAppContainer(
                  htlcCheckTimeout: const Duration(milliseconds: 50),
                  mobileResumeNow: () => fakeNow,
                ),
                lockBloc: lockBloc,
              ),
            );
            await harness.pumpUntilRpcSettled(
              tester,
              step: const Duration(milliseconds: 50),
              maxSteps: 10,
            );

            expect(kCurrentPage, isNot(Tabs.lock));

            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            await tester.pump();
            expect(privacyService.isResumeEvaluationPending, isTrue);

            fakeNow = fakeNow.add(const Duration(minutes: 5));
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            await tester.pump();

            expect(
              kCurrentPage,
              Tabs.lock,
              reason: hangForever
                  ? 'Must fail closed to lock when resume HTLC check hangs'
                  : 'Must fail closed to lock when resume HTLC check throws',
            );
            expect(
              privacyService.isResumeEvaluationPending,
              isFalse,
              reason: 'Privacy curtain hold must never stay stuck after resume',
            );
          } finally {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            kAutoLockWalletMinutes = prevAutoLockMinutes;
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 500));
            unawaited(lockBloc.close());
            await harness.dispose();
            if (app.sl.isRegistered<PlatformCapabilities>()) {
              await app.sl.unregister<PlatformCapabilities>();
            }
            if (prevCaps != null) {
              app.sl.registerSingleton<PlatformCapabilities>(prevCaps);
            }
            if (app.sl.isRegistered<MobilePrivacyScreenService>()) {
              await app.sl.unregister<MobilePrivacyScreenService>();
            }
            if (prevPrivacy != null) {
              app.sl.registerSingleton<MobilePrivacyScreenService>(prevPrivacy);
            }
            await tester.pump(const Duration(milliseconds: 500));
          }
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

    testWidgets(
      'MainAppContainer starts the node sync status polling when it opens '
      'straight from onboarding',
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
          kWalletInitCompleted = true;
          await tester.pumpWidget(
            harness.buildShellApp(
              home: const MainAppContainer(redirectedFromWalletSuccess: true),
            ),
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 10,
          );

          final NodeSyncStatusState syncState = tester
              .element(find.byType(DashboardTabChild))
              .read<NodeSyncStatusCubit>()
              .state;
          expect(syncState.status, TimerStatus.success);
          expect(syncState.data?.first, SyncState.syncDone);
        } finally {
          kWalletInitCompleted = prevWalletInit;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }
      },
    );

    testWidgets(
      'TransferTabChild preserves lookalike dismissal on cursor movement '
      'and resets only when trimmed recipient text changes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String legitimateL = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String attackerP = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';

        final BenchmarkAppHarness harness = await BenchmarkAppHarness.create(
          fixtures: fixtures,
          syntheticLatency: Duration.zero,
          useZeroUnreceived: true,
        );

        try {
          await harness.uiPrefs.saveContact(legitimateL, 'Alice');
          await tester.pumpWidget(
            harness.buildShellApp(
              home: const Scaffold(body: TransferTabChild()),
            ),
          );
          await harness.pumpUntilRpcSettled(
            tester,
            step: const Duration(milliseconds: 50),
            maxSteps: 10,
          );

          final Finder recipientFinder = find.byKey(
            const Key('send_recipient_field'),
          );
          await tester.enterText(recipientFinder, attackerP);
          await tester.pump();

          expect(
            find.textContaining('Same first and last characters'),
            findsOneWidget,
          );
          final Finder sendAnyway = find.text(
            'Send to the typed address anyway',
          );
          expect(sendAnyway, findsOneWidget);
          await tester.tap(sendAnyway);
          await tester.pump();

          // Dismissal hides warning banner.
          expect(
            find.textContaining('Same first and last characters'),
            findsNothing,
          );

          // Moving cursor/selection without changing trimmed text MUST keep
          // the lookalike warning dismissed!
          final TextField field = tester.widget<TextField>(recipientFinder);
          field.controller!.selection = const TextSelection.collapsed(
            offset: 5,
          );
          await tester.pump();
          expect(
            find.textContaining('Same first and last characters'),
            findsNothing,
          );

          // Changing text to a different string then back to attackerP resets
          // dismissal and shows the warning again.
          await tester.enterText(recipientFinder, attackerP.substring(0, 39));
          await tester.pump();
          await tester.enterText(recipientFinder, attackerP);
          await tester.pump();
          expect(
            find.textContaining('Same first and last characters'),
            findsOneWidget,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await harness.dispose();
          await tester.pump(const Duration(milliseconds: 500));
        }
      },
    );
  });
}
