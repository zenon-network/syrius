import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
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
  });
}
