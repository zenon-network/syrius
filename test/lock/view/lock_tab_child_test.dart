import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

Widget _buildTestApp(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme ?? AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('LockTabChild', () {
    testWidgets('preserves integration keys, disables Unlock when empty, shows '
        'initializing state, and clears password on unlock success', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final _MockWalletFile walletFile = _MockWalletFile();
      final Completer<void> initCompleter = Completer<void>();
      bool initCallbackCalled = false;

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () => initCallbackCalled = true,
        decryptWallet: (_, _) async => walletFile,
        initWalletAfterDecryption: (_) => initCompleter.future,
        getWalletPath: () => '/tmp/wallet',
        setWalletFile: (_) {},
        isWalletInitCompleted: () => false,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
      );

      try {
        await tester.pumpWidget(
          _buildTestApp(
            LockTabChild(
              (_) async {},
              () {},
              unlockBloc: bloc,
              discoverWallets: () async => const <WalletFileMetadata>[],
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('wallet_password_field')), findsOneWidget);
        expect(find.byKey(const Key('wallet_unlock_button')), findsOneWidget);

        // Unlock button is disabled while password is empty.
        final SyriusGradientButton initialBtn = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('wallet_unlock_button')),
            );
        expect(initialBtn.onPressed, isNull);

        await tester.enterText(
          find.descendant(
            of: find.byKey(const Key('wallet_password_field')),
            matching: find.byType(TextFormField),
          ),
          'StrongPass1!',
        );
        await tester.pump();

        final SyriusGradientButton enabledBtn = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('wallet_unlock_button')),
            );
        expect(enabledBtn.onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('wallet_unlock_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('Initializing wallet, please wait'), findsOneWidget);

        initCompleter.complete();
        await tester.pumpAndSettle();

        expect(initCallbackCalled, isTrue);
        final TextFormField field = tester.widget<TextFormField>(
          find.descendant(
            of: find.byKey(const Key('wallet_password_field')),
            matching: find.byType(TextFormField),
          ),
        );
        expect(field.controller!.text, isEmpty);
      } finally {
        await bloc.close();
      }
    });

    testWidgets(
      'clears password and shows Incorrect password with last-attempt warning '
      'on wrong password',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        int failedAttempts = 1;
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(IncorrectPasswordException()),
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/wallet',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => failedAttempts,
          saveNumFailedAttempts: (int count) async => failedAttempts = count,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
              ),
            ),
          );

          await tester.enterText(
            find.descendant(
              of: find.byKey(const Key('wallet_password_field')),
              matching: find.byType(TextFormField),
            ),
            'wrong',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('wallet_unlock_button')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.byType(SyriusGlassCard), findsOneWidget);
          expect(
            find.textContaining(
              'Incorrect password. 1 try left, then this wallet is removed '
              'from this computer.',
            ),
            findsOneWidget,
          );
          final TextFormField field = tester.widget<TextFormField>(
            find.descendant(
              of: find.byKey(const Key('wallet_password_field')),
              matching: find.byType(TextFormField),
            ),
          );
          expect(field.controller!.text, isEmpty);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'opens wallet picker, lists discovered wallets, and switches active '
      'wallet cleanly in light theme',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String? activePath = '/tmp/Main';
        final List<WalletFileMetadata> wallets = <WalletFileMetadata>[
          const WalletFileMetadata(
            walletPath: '/tmp/Main',
            displayName: 'Main',
            walletType: 'keyStore',
            baseAddress: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          ),
          const WalletFileMetadata(
            walletPath: '/tmp/Ledger',
            displayName: 'Ledger',
            walletType: 'ledger',
            baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
          ),
        ];

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => activePath,
          selectWalletPath: (String path) async => activePath = path,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => wallets,
              ),
              theme: AppTheme.lightTheme,
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.text('Main'), findsOneWidget);
          expect(find.text('z1qq9n…g0mq'), findsOneWidget);

          await tester.tap(find.byKey(const Key('lock_wallet_picker_trigger')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('lock_wallet_picker_menu')),
            findsOneWidget,
          );
          expect(find.text('Ledger'), findsOneWidget);
          expect(find.text('z1qzmz…j8pl'), findsOneWidget);

          await tester.tap(find.text('Ledger'));
          await tester.pumpAndSettle();

          expect(activePath, '/tmp/Ledger');
          expect(
            find.byKey(const Key('lock_wallet_picker_menu')),
            findsNothing,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'navigates to SplashScreen(resetWalletFlow: true) on auto-erase',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        int failedAttempts = 2;
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(IncorrectPasswordException()),
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/wallet',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => failedAttempts,
          saveNumFailedAttempts: (int count) async => failedAttempts = count,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
              ),
            ),
          );

          await tester.enterText(
            find.descendant(
              of: find.byKey(const Key('wallet_password_field')),
              matching: find.byType(TextFormField),
            ),
            'wrong-final',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('wallet_unlock_button')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.byType(SplashScreen), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows release update pill in Lock footer only when a newer Syrius '
      'release exists',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        bool returnNewer = false;
        final ReleaseUpdateService updateService = ReleaseUpdateService(
          currentSyriusVersion: '0.2.0',
          fetcher: (String repo) async {
            if (repo != ReleaseUpdateService.kSyriusRepo) {
              return null;
            }
            return ReleaseInfo(
              repo: repo,
              tagName: returnNewer ? 'v0.3.0' : 'v0.2.0',
              version: returnNewer ? '0.3.0' : '0.2.0',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases',
              isNewer: false,
            );
          },
        );
        addTearDown(updateService.dispose);

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/wallet',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          await updateService.checkNow(force: true);
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
                releaseUpdateService: updateService,
              ),
            ),
          );
          await tester.pump();

          expect(
            find.byKey(const Key('lock_footer_what_changed_button')),
            findsNothing,
          );
          expect(find.text('What changed'), findsNothing);

          returnNewer = true;
          await updateService.checkNow(force: true);
          await tester.pump();

          expect(find.text('Syrius 0.3.0 is out'), findsOneWidget);
          expect(
            find.byKey(const Key('lock_footer_what_changed_button')),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'keeps header bound to BLoC selectedWalletPath during pending switch and '
      'disables picker/unlock while switching (Major 2 Probe 3)',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String? activePath = '/tmp/Main';
        final Completer<void> switchCompleter = Completer<void>();
        final List<WalletFileMetadata> wallets = <WalletFileMetadata>[
          const WalletFileMetadata(
            walletPath: '/tmp/Main',
            displayName: 'Main',
            walletType: 'keyStore',
            baseAddress: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          ),
          const WalletFileMetadata(
            walletPath: '/tmp/Savings',
            displayName: 'Savings',
            walletType: 'keyStore',
            baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
          ),
        ];

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => activePath,
          selectWalletPath: (String path) async {
            await switchCompleter.future;
            activePath = path;
          },
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => wallets,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          await tester.tap(find.byKey(const Key('lock_wallet_picker_trigger')));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Savings'));
          await tester.pump();

          // While switching is in flight, header MUST still show Main (never
          // prematurely flip local state), and picker trigger is disabled.
          expect(find.text('Main'), findsOneWidget);
          expect(find.text('Savings'), findsNothing);
          final InkWell triggerWhileSwitching = tester.widget<InkWell>(
            find.byKey(const Key('lock_wallet_picker_trigger')),
          );
          expect(triggerWhileSwitching.onTap, isNull);

          switchCompleter.complete();
          await tester.pumpAndSettle();

          // Only after BLoC finishes switching does header show Savings.
          expect(find.text('Savings'), findsOneWidget);
          expect(find.text('z1qzmz…j8pl'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'reloads discovered wallets when returning from Add a wallet (Minor i) '
      'and passes target wallet details to ResetWalletScreen (Minor e)',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        int discoverCalls = 0;
        final List<WalletFileMetadata> wallets = <WalletFileMetadata>[
          const WalletFileMetadata(
            walletPath: '/tmp/Main',
            displayName: 'Main',
            walletType: 'keyStore',
            baseAddress: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          ),
        ];

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/Main',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async {
                  discoverCalls += 1;
                  return List<WalletFileMetadata>.of(wallets);
                },
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(discoverCalls, 1);

          // Navigate to Add a wallet, simulate a second wallet appearing on
          // disk, then pop back -> Lock must re-run discovery!
          await tester.tap(find.text('Add a wallet'));
          await tester.pumpAndSettle();
          expect(find.byType(AccessWalletScreen), findsOneWidget);

          wallets.add(
            const WalletFileMetadata(
              walletPath: '/tmp/Vault',
              displayName: 'Vault',
              walletType: 'keyStore',
              baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
            ),
          );

          await tester.tap(find.byKey(const Key('welcome_back_button')));
          await tester.pumpAndSettle();
          expect(discoverCalls, 2);

          // Open picker and verify newly added wallet appears.
          await tester.tap(find.byKey(const Key('lock_wallet_picker_trigger')));
          await tester.pumpAndSettle();
          expect(find.text('Vault'), findsOneWidget);

          // Open Forgot the password -> ResetWalletScreen shows Main & single-
          // wallet removal copy since Vault also exists.
          await tester.tap(find.text('Forgot the password'));
          await tester.pumpAndSettle();
          expect(find.byType(ResetWalletScreen), findsOneWidget);
          expect(
            find.byKey(const Key('reset_wallet_target_name')),
            findsOneWidget,
          );
          expect(find.text('Main'), findsOneWidget);
          expect(
            find.textContaining('This deletes the encrypted wallet file'),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'SplashScreen -> LockTabChild Hero flight keeps SplashWellBanner '
      'OverflowBox constraints normalized at 1400x800',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final LottieComposition? composition = await tester.runAsync(
          () => LottieComposition.fromBytes(
            File('assets/lottie/ic_anim_splash.json').readAsBytesSync(),
          ),
        );
        expect(composition, isNotNull);

        final WalletUnlockBloc unlockBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/Main',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );
        final SplashBloc splashBloc = SplashBloc(
          getWalletPath: () => '/tmp/Main',
          getSelectedNode: () => 'Embedded Node',
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: SplashScreen(
                splashBloc: splashBloc,
                compositionFuture: Future<LottieComposition>.value(
                  composition!,
                ),
                initApp: (_) async {},
              ),
              routes: <String, WidgetBuilder>{
                MainAppContainer.route: (_) => Scaffold(
                  body: LockTabChild(
                    (_) async {},
                    () {},
                    unlockBloc: unlockBloc,
                    discoverWallets: () async => const <WalletFileMetadata>[],
                    splashCompositionFuture: Future<LottieComposition>.value(
                      composition,
                    ),
                  ),
                ),
              },
            ),
          );
          await tester.pump();
          await tester.pump();

          // Tap SplashScreen to skip intro and trigger Hero flight into
          // LockTabChild at full 1400x800 viewport size.
          await tester.tap(find.byType(SplashScreen));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(LockTabChild), findsOneWidget);
          expect(find.byType(Lottie), findsOneWidget);
        } finally {
          await splashBloc.close();
          await unlockBloc.close();
        }
      },
    );

    testWidgets('gates automatic ReleaseUpdateService.checkNow() on '
        'uiPrefs.autoCheckUpdates (Edge Thread 7)', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      int fetchCalls = 0;
      final ReleaseUpdateService updateService = ReleaseUpdateService(
        currentSyriusVersion: '0.2.0',
        fetcher: (String repo) async {
          fetchCalls += 1;
          if (repo != ReleaseUpdateService.kSyriusRepo) {
            return null;
          }
          return ReleaseInfo(
            repo: repo,
            tagName: 'v0.3.0',
            version: '0.3.0',
            htmlUrl: 'https://github.com/zenon-network/syrius/releases',
            isNewer: false,
          );
        },
      );
      addTearDown(updateService.dispose);

      final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
      addTearDown(uiPrefs.dispose);
      expect(uiPrefs.autoCheckUpdates, isFalse);

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => '/tmp/wallet',
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getAutoEraseWalletLimit: () => 3,
      );

      try {
        // Default (autoCheckUpdates == false): zero GitHub requests.
        await tester.pumpWidget(
          _buildTestApp(
            LockTabChild(
              (_) async {},
              () {},
              key: const Key('lock_default_opt_out'),
              unlockBloc: bloc,
              discoverWallets: () async => const <WalletFileMetadata>[],
              releaseUpdateService: updateService,
              uiPreferences: uiPrefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(fetchCalls, 0);
        expect(find.text('Syrius 0.3.0 is out'), findsNothing);

        // Opted-in (autoCheckUpdates == true): checks once and displays pill.
        await uiPrefs.setAutoCheckUpdates(true);
        await tester.pumpWidget(
          _buildTestApp(
            LockTabChild(
              (_) async {},
              () {},
              key: const Key('lock_opt_in'),
              unlockBloc: bloc,
              discoverWallets: () async => const <WalletFileMetadata>[],
              releaseUpdateService: updateService,
              uiPreferences: uiPrefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(fetchCalls, greaterThan(0));
        expect(find.text('Syrius 0.3.0 is out'), findsOneWidget);
      } finally {
        await bloc.close();
      }
    });
  });

  group('LockTabChild wallet selector layout and wordmark regressions '
      '(#281)', () {
    final RegExp syriusWordmarkPattern = RegExp(
      r'^S\s*Y\s*R\s*I\s*U\s*S$',
      caseSensitive: false,
    );

    Finder findAnySyriusWordmark() {
      return find.byWidgetPredicate(
        (Widget widget) =>
            widget is Text &&
            widget.data != null &&
            syriusWordmarkPattern.hasMatch(widget.data!.trim()),
      );
    }

    void expectDescendantsWithinHorizontalBounds(
      WidgetTester tester,
      Finder containerFinder,
    ) {
      final Rect containerRect = tester.getRect(containerFinder);
      final Finder textDescendants = find.descendant(
        of: containerFinder,
        matching: find.byType(Text),
      );
      final Finder iconDescendants = find.descendant(
        of: containerFinder,
        matching: find.byType(Icon),
      );
      expect(textDescendants, findsWidgets);
      for (final Element element in textDescendants.evaluate()) {
        final Rect rect = tester.getRect(
          find.byElementPredicate((Element e) => e == element),
        );
        expect(
          rect.left,
          greaterThanOrEqualTo(containerRect.left - 0.5),
          reason:
              'Text "${(element.widget as Text).data}" overflowed left bound',
        );
        expect(
          rect.right,
          lessThanOrEqualTo(containerRect.right + 0.5),
          reason:
              'Text "${(element.widget as Text).data}" overflowed right bound',
        );
      }
      for (final Element element in iconDescendants.evaluate()) {
        final Rect rect = tester.getRect(
          find.byElementPredicate((Element e) => e == element),
        );
        expect(
          rect.left,
          greaterThanOrEqualTo(containerRect.left - 0.5),
          reason: 'Icon overflowed left bound',
        );
        expect(
          rect.right,
          lessThanOrEqualTo(containerRect.right + 0.5),
          reason: 'Icon overflowed right bound',
        );
      }
    }

    testWidgets(
      'raw 40-char z1 wallet filename stays strictly within trigger and picker '
      'menu bounds with zero overflow (collapsed and expanded)',
      (WidgetTester tester) async {
        const String rawZ1Address = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        const String secondRawZ1Address =
            'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl';

        for (final Size viewportSize in const <Size>[
          Size(1400, 900),
          Size(320, 720),
        ]) {
          tester.view.physicalSize = viewportSize;
          tester.view.devicePixelRatio = 1;

          final WalletUnlockBloc bloc = WalletUnlockBloc(
            afterUnlockCallback: (_) async {},
            afterInitCallback: () {},
            getWalletPath: () => '/tmp/$rawZ1Address',
            getNumFailedAttempts: () => 0,
            saveNumFailedAttempts: (_) async {},
            getAutoEraseWalletLimit: () => 3,
          );

          try {
            // Exercise both unformatted 40-char raw z1 displayName and
            // formatted displayName in the picker list.
            await tester.pumpWidget(
              _buildTestApp(
                LockTabChild(
                  (_) async {},
                  () {},
                  key: ValueKey<String>('raw_z1_${viewportSize.width.toInt()}'),
                  unlockBloc: bloc,
                  discoverWallets: () async => <WalletFileMetadata>[
                    const WalletFileMetadata(
                      walletPath: '/tmp/$rawZ1Address',
                      displayName: rawZ1Address,
                      walletType: 'keyStore',
                      baseAddress: rawZ1Address,
                    ),
                    WalletFileMetadata(
                      walletPath: '/tmp/$secondRawZ1Address',
                      displayName: WalletFileMetadata.formatDisplayName(
                        secondRawZ1Address,
                      ),
                      walletType: 'keyStore',
                      baseAddress: secondRawZ1Address,
                    ),
                  ],
                ),
              ),
            );
            await tester.pump();
            await tester.pump();

            expect(tester.takeException(), isNull);

            final Finder triggerFinder = find.byKey(
              const Key('lock_wallet_picker_trigger'),
            );
            expect(triggerFinder, findsOneWidget);
            expectDescendantsWithinHorizontalBounds(tester, triggerFinder);

            // Label must be configured for single-line ellipsis truncation.
            final Text labelWidget = tester.widget<Text>(
              find.descendant(
                of: triggerFinder,
                matching: find.text(rawZ1Address),
              ),
            );
            expect(labelWidget.maxLines, 1);
            expect(labelWidget.softWrap, isFalse);
            expect(labelWidget.overflow, TextOverflow.ellipsis);

            // Expand inline picker menu and verify both trigger and menu rows
            // stay strictly inside bounds with zero overflow.
            await tester.tap(triggerFinder);
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            final Finder menuFinder = find.byKey(
              const Key('lock_wallet_picker_menu'),
            );
            expect(menuFinder, findsOneWidget);
            expectDescendantsWithinHorizontalBounds(tester, triggerFinder);
            expectDescendantsWithinHorizontalBounds(tester, menuFinder);

            // Verify raw z1 picker row uses single-line ellipsis as well.
            final Finder rawRowFinder = find.byKey(
              const Key('lock_wallet_picker_item_$rawZ1Address'),
            );
            expect(rawRowFinder, findsOneWidget);
            final Text rowLabel = tester.widget<Text>(
              find.descendant(
                of: rawRowFinder,
                matching: find.text(rawZ1Address),
              ),
            );
            expect(rowLabel.maxLines, 1);
            expect(rowLabel.softWrap, isFalse);
            expect(rowLabel.overflow, TextOverflow.ellipsis);
          } finally {
            await bloc.close();
          }
        }

        // Also verify listWalletFiles formats raw 40-char z1 filenames into
        // shortened z1qq9n…g0mq labels cleanly without duplicate address text.
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final WalletUnlockBloc listBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/$rawZ1Address',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );
        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                key: const Key('raw_z1_list_wallet_files'),
                unlockBloc: listBloc,
                listWalletFiles: () async => const <WalletFileEntry>[
                  WalletFileEntry(
                    path: '/tmp/$rawZ1Address',
                    fileName: rawZ1Address,
                    displayName: rawZ1Address,
                    baseAddress: rawZ1Address,
                    isHardwareWallet: false,
                  ),
                ],
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(tester.takeException(), isNull);
          final Finder triggerFinder = find.byKey(
            const Key('lock_wallet_picker_trigger'),
          );
          expect(
            find.descendant(
              of: triggerFinder,
              matching: find.text('z1qq9n…g0mq'),
            ),
            findsOneWidget,
          );
          expectDescendantsWithinHorizontalBounds(tester, triggerFinder);
        } finally {
          await listBloc.close();
        }
      },
    );

    testWidgets(
      'long custom wallet label uses full available width without premature '
      'half-width truncation and never overflows at narrow card widths',
      (WidgetTester tester) async {
        const String longLabel = 'My Zenon Testnet Hardware Wallet Primary';
        const String baseAddress = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        const String shortAddr = 'z1qq9n…g0mq';

        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        // 1) Long label WITHOUT shortAddr: should claim the full width between
        // the leading icon and trailing chevron (not ~50% via Spacer).
        final WalletUnlockBloc noAddrBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/LongWalletNoAddr',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );
        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                key: const Key('long_label_no_addr'),
                unlockBloc: noAddrBloc,
                discoverWallets: () async => const <WalletFileMetadata>[
                  WalletFileMetadata(
                    walletPath: '/tmp/LongWalletNoAddr',
                    displayName: longLabel,
                    walletType: 'ledger',
                  ),
                ],
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(tester.takeException(), isNull);

          final Finder triggerFinder = find.byKey(
            const Key('lock_wallet_picker_trigger'),
          );
          final Rect triggerRect = tester.getRect(triggerFinder);
          final Rect leadingIconRect = tester.getRect(
            find.descendant(
              of: triggerFinder,
              matching: find.byIcon(Icons.usb_rounded),
            ),
          );
          final Rect chevronRect = tester.getRect(
            find.descendant(
              of: triggerFinder,
              matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
            ),
          );
          final Rect labelRect = tester.getRect(
            find.descendant(of: triggerFinder, matching: find.text(longLabel)),
          );

          final double availableWidth =
              (chevronRect.left - 8) - (leadingIconRect.right + 8);
          expect(
            labelRect.width,
            greaterThan(availableWidth * 0.85),
            reason:
                'Long label must use the available selector width rather than '
                'truncating at ~half width while Spacer holds blank space',
          );
          expect(
            triggerRect.right - chevronRect.right,
            lessThanOrEqualTo(16),
            reason: 'Chevron must remain right-aligned inside the selector',
          );
          expectDescendantsWithinHorizontalBounds(tester, triggerFinder);
        } finally {
          await noAddrBloc.close();
        }

        // 2) Long label WITH shortAddr: label must still use all remaining
        // width left of shortAddr rather than splitting 50/50 with Spacer.
        final WalletUnlockBloc withAddrBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/LongWalletWithAddr',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );
        try {
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                key: const Key('long_label_with_addr'),
                unlockBloc: withAddrBloc,
                discoverWallets: () async => const <WalletFileMetadata>[
                  WalletFileMetadata(
                    walletPath: '/tmp/LongWalletWithAddr',
                    displayName: longLabel,
                    walletType: 'ledger',
                    baseAddress: baseAddress,
                  ),
                ],
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(tester.takeException(), isNull);

          final Finder triggerFinder = find.byKey(
            const Key('lock_wallet_picker_trigger'),
          );
          final Rect leadingIconRect = tester.getRect(
            find.descendant(
              of: triggerFinder,
              matching: find.byIcon(Icons.usb_rounded),
            ),
          );
          final Rect chevronRect = tester.getRect(
            find.descendant(
              of: triggerFinder,
              matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
            ),
          );
          final Rect labelRect = tester.getRect(
            find.descendant(of: triggerFinder, matching: find.text(longLabel)),
          );
          final Rect shortAddrRect = tester.getRect(
            find.descendant(of: triggerFinder, matching: find.text(shortAddr)),
          );

          final double availableForLabel =
              (chevronRect.left - 8) -
              (leadingIconRect.right + 8) -
              shortAddrRect.width -
              8;
          expect(
            labelRect.width,
            greaterThan(availableForLabel * 0.85),
            reason:
                'Long label with shortAddr must claim full remaining width '
                'without wasted Spacer whitespace',
          );
          expect(
            chevronRect.left - shortAddrRect.right,
            lessThanOrEqualTo(12),
            reason:
                'No large forced Spacer gap should separate shortAddr from '
                'the chevron when label overflows',
          );
          expectDescendantsWithinHorizontalBounds(tester, triggerFinder);

          // 3) Compact / narrow card widths (including 1.5x text scale) must
          // produce zero RenderFlex overflows both collapsed and expanded.
          for (final Size compactSize in const <Size>[
            Size(320, 720),
            Size(260, 720),
          ]) {
            tester.view.physicalSize = compactSize;
            tester.view.devicePixelRatio = 1;

            await tester.pumpWidget(
              _buildTestApp(
                Builder(
                  builder: (BuildContext context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: const TextScaler.linear(1.5)),
                    child: LockTabChild(
                      (_) async {},
                      () {},
                      key: ValueKey<String>(
                        'compact_long_label_${compactSize.width.toInt()}',
                      ),
                      unlockBloc: withAddrBloc,
                      discoverWallets: () async => const <WalletFileMetadata>[
                        WalletFileMetadata(
                          walletPath: '/tmp/LongWalletWithAddr',
                          displayName: longLabel,
                          walletType: 'ledger',
                          baseAddress: baseAddress,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump();

            expect(tester.takeException(), isNull);
            expectDescendantsWithinHorizontalBounds(tester, triggerFinder);

            await tester.tap(triggerFinder);
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            final Finder menuFinder = find.byKey(
              const Key('lock_wallet_picker_menu'),
            );
            expect(menuFinder, findsOneWidget);
            expectDescendantsWithinHorizontalBounds(tester, triggerFinder);
            expectDescendantsWithinHorizontalBounds(tester, menuFinder);
          }
        } finally {
          await withAddrBloc.close();
        }
      },
    );

    testWidgets(
      'renders no duplicate SYRIUS or S Y R I U S wordmark on LockTabChild or '
      'AccessWalletScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/Main',
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          // 1) Before Lottie loads (fallback banner active): at most one
          // wordmark renders and SyriusAmbientBackdrop hides its header.
          final Completer<LottieComposition> pendingLottie =
              Completer<LottieComposition>();
          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                key: const Key('lock_wordmark_fallback'),
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
                splashCompositionFuture: pendingLottie.future,
              ),
            ),
          );
          await tester.pump();

          final SyriusAmbientBackdrop lockBackdrop = tester
              .widget<SyriusAmbientBackdrop>(
                find.byType(SyriusAmbientBackdrop),
              );
          expect(lockBackdrop.showBrandHeader, isFalse);
          expect(find.text('SYRIUS'), findsNothing);
          expect(find.text('S Y R I U S'), findsNothing);
          expect(findAnySyriusWordmark(), findsOneWidget);

          // 2) After Lottie composition loads: zero text wordmarks (only the
          // animated brand well) and zero duplicate top-left SYRIUS header.
          final LottieComposition? composition = await tester.runAsync(
            () => LottieComposition.fromBytes(
              File('assets/lottie/ic_anim_splash.json').readAsBytesSync(),
            ),
          );
          expect(composition, isNotNull);

          await tester.pumpWidget(
            _buildTestApp(
              LockTabChild(
                (_) async {},
                () {},
                key: const Key('lock_wordmark_loaded'),
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
                splashCompositionFuture: Future<LottieComposition>.value(
                  composition!,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.byType(Lottie), findsOneWidget);
          expect(findAnySyriusWordmark(), findsNothing);

          // 3) Onboarding entry screen (AccessWalletScreen): exactly one
          // SYRIUS wordmark from SyriusAmbientBackdrop and no spaced duplicate.
          await tester.pumpWidget(_buildTestApp(const AccessWalletScreen()));
          await tester.pump();

          expect(find.text('SYRIUS'), findsOneWidget);
          expect(find.text('S Y R I U S'), findsNothing);
          expect(findAnySyriusWordmark(), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );
  });
}
