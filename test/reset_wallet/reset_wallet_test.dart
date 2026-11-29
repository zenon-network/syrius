import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/reset_wallet/reset_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

void main() {
  group('ResetWalletCubit', () {
    blocTest<ResetWalletCubit, ResetWalletState>(
      'closes embedded node, dismisses notification, and emits readyToNavigate',
      build: () => ResetWalletCubit(
        closeEmbeddedNode: () async {},
        dismissLastNotification: () {},
      ),
      act: (ResetWalletCubit cubit) => cubit.confirmReset(),
      expect: () => const <ResetWalletState>[
        ResetWalletInProgress(),
        ResetWalletReadyToNavigate(),
      ],
    );

    blocTest<ResetWalletCubit, ResetWalletState>(
      'still emits readyToNavigate if closing embedded node throws',
      build: () => ResetWalletCubit(
        closeEmbeddedNode: () async => throw StateError('node hung'),
        dismissLastNotification: () {},
      ),
      act: (ResetWalletCubit cubit) => cubit.confirmReset(),
      expect: () => const <ResetWalletState>[
        ResetWalletInProgress(),
        ResetWalletReadyToNavigate(),
      ],
    );

    blocTest<ResetWalletCubit, ResetWalletState>(
      'times out hanging embedded node shutdown and emits readyToNavigate',
      build: () => ResetWalletCubit(
        closeEmbeddedNode: () => Completer<void>().future,
        dismissLastNotification: () {},
        closeTimeout: const Duration(milliseconds: 20),
      ),
      act: (ResetWalletCubit cubit) => cubit.confirmReset(),
      expect: () => const <ResetWalletState>[
        ResetWalletInProgress(),
        ResetWalletReadyToNavigate(),
      ],
    );
  });

  group('ResetWalletScreen', () {
    testWidgets('tapping Reset triggers cleanup and splash navigation', (
      WidgetTester tester,
    ) async {
      bool closedEmbedded = false;
      bool dismissedNotification = false;
      bool navigatedToResetSplash = false;

      final ResetWalletCubit cubit = ResetWalletCubit(
        closeEmbeddedNode: () async {
          closedEmbedded = true;
        },
        dismissLastNotification: () {
          dismissedNotification = true;
        },
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ResetWalletScreen(
            cubit: cubit,
            onNavigateToResetSplash: () {
              navigatedToResetSplash = true;
            },
          ),
        ),
      );

      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();

      expect(closedEmbedded, isTrue);
      expect(dismissedNotification, isTrue);
      expect(navigatedToResetSplash, isTrue);
    });

    testWidgets(
      'gates Reset behind seed word confirmation when seed check is required',
      (WidgetTester tester) async {
        bool navigated = false;
        final ResetWalletCubit cubit = ResetWalletCubit(
          closeEmbeddedNode: () async {},
          dismissLastNotification: () {},
        );
        addTearDown(cubit.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ResetWalletScreen(
              cubit: cubit,
              requireSeedCheck: true,
              loadSeedWords: () async => const <String>[
                'alpha',
                'bravo',
                'charlie',
                'delta',
              ],
              seedCheckIndexes: const <int>[0, 2],
              onNavigateToResetSplash: () => navigated = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        SyriusPillButton resetBtn() => tester.widget<SyriusPillButton>(
          find.byKey(const Key('reset_wallet_confirm_button')),
        );

        expect(resetBtn().onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('reset_seed_word_1')),
          'wrong',
        );
        await tester.enterText(
          find.byKey(const Key('reset_seed_word_3')),
          'charlie',
        );
        await tester.pump();
        expect(resetBtn().onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('reset_seed_word_1')),
          'alpha',
        );
        await tester.pump();
        expect(resetBtn().onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('reset_wallet_confirm_button')));
        await tester.pumpAndSettle();
        expect(navigated, isTrue);
      },
    );

    testWidgets(
      'fails closed when seed loading throws and no password fallback exists',
      (WidgetTester tester) async {
        bool navigated = false;
        final ResetWalletCubit cubit = ResetWalletCubit(
          closeEmbeddedNode: () async {},
          dismissLastNotification: () {},
        );
        addTearDown(cubit.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ResetWalletScreen(
              cubit: cubit,
              requireSeedCheck: true,
              walletPath: '',
              loadSeedWords: () =>
                  Future<List<String>?>.error(StateError('keystore closed')),
              onNavigateToResetSplash: () => navigated = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final SyriusPillButton resetBtn = tester.widget<SyriusPillButton>(
          find.byKey(const Key('reset_wallet_confirm_button')),
        );
        expect(resetBtn.onPressed, isNull);
        expect(find.text('Unable to verify seed phrase.'), findsOneWidget);
        expect(navigated, isFalse);
      },
    );

    testWidgets(
      'falls back to password verification when seed loading returns null',
      (WidgetTester tester) async {
        bool navigated = false;
        final ResetWalletCubit cubit = ResetWalletCubit(
          closeEmbeddedNode: () async {},
          dismissLastNotification: () {},
        );
        addTearDown(cubit.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ResetWalletScreen(
              cubit: cubit,
              requireSeedCheck: true,
              loadSeedWords: () async => null,
              verifyFallbackPassword: (String password) async =>
                  password == 'CorrectPass1!',
              onNavigateToResetSplash: () => navigated = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        SyriusPillButton resetBtn() => tester.widget<SyriusPillButton>(
          find.byKey(const Key('reset_wallet_confirm_button')),
        );

        // Disabled until password entered.
        expect(resetBtn().onPressed, isNull);

        final Finder passwordField = find.descendant(
          of: find.byKey(const Key('reset_fallback_password_field')),
          matching: find.byType(TextFormField),
        );
        await tester.enterText(passwordField, 'WrongPass');
        await tester.pump();
        expect(resetBtn().onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('reset_wallet_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.text('Incorrect password'), findsOneWidget);
        expect(navigated, isFalse);

        await tester.enterText(passwordField, 'CorrectPass1!');
        await tester.pump();
        await tester.tap(find.byKey(const Key('reset_wallet_confirm_button')));
        await tester.pumpAndSettle();
        expect(navigated, isTrue);
      },
    );

    testWidgets(
      'displays target wallet name and tailored single-wallet vs last-wallet '
      'warning copy (Minor e)',
      (WidgetTester tester) async {
        final ResetWalletCubit cubit = ResetWalletCubit(
          closeEmbeddedNode: () async {},
          dismissLastNotification: () {},
        );
        addTearDown(cubit.close);

        // Multi-wallet case: single wallet removal copy + wallet name.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ResetWalletScreen(
              cubit: cubit,
              walletPath: '/wallets/Savings',
              discoverWallets: () async => const <WalletFileMetadata>[
                WalletFileMetadata(
                  walletPath: '/wallets/Main',
                  displayName: 'Main',
                  walletType: 'keyStore',
                ),
                WalletFileMetadata(
                  walletPath: '/wallets/Savings',
                  displayName: 'Savings',
                  walletType: 'keyStore',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Savings'), findsOneWidget);
        expect(find.text('Remove wallet'), findsNWidgets(2));
        expect(
          find.textContaining('This deletes the encrypted wallet file'),
          findsOneWidget,
        );

        // Last wallet case: full wipe copy + wallet name.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ResetWalletScreen(
              cubit: cubit,
              walletPath: '/wallets/OnlyWallet',
              hasOtherWallets: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('OnlyWallet'), findsOneWidget);
        expect(find.text('Reset wallet'), findsOneWidget);
        expect(
          find.textContaining('All your wallet data will be erased'),
          findsOneWidget,
        );
      },
    );
  });
}
