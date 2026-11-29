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
}
