import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:lottie/lottie.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

class _InMemoryNotificationsRepository extends Fake
    implements NotificationsRepository {
  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = 0,
  }) async {}
}

class _BiometricSuccessAuthService implements MobileAuthService {
  const _BiometricSuccessAuthService();

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> isBiometricUnlockEnabled() async => true;

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async => true;

  @override
  Future<void> disableBiometricUnlock() async {}

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {}

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthSuccess('BiometricPass1!');
}

class _DelayedBiometricAuthService extends _BiometricSuccessAuthService {
  const _DelayedBiometricAuthService(this.result);

  final Completer<BiometricAuthResult> result;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) => result.future;
}

WalletUnlockBloc _buildRekeyTestBloc({
  required Future<WalletFile> Function(String path, String password)
  decryptWallet,
  Future<List<int>> Function(
    String path,
    String currentPassword,
    String previousPassword,
  )?
  recoverHtlcDbKey,
  Future<void> Function(List<int> cipherKey)? initWallet,
  Future<void> Function()? clearBiometricCredential,
  Future<void> Function(int numAttempts)? saveNumFailedAttempts,
  String walletPath = '/tmp/wallet',
}) {
  return WalletUnlockBloc(
    afterUnlockCallback: (_) async {},
    afterInitCallback: () {},
    decryptWallet: decryptWallet,
    recoverHtlcDbKey: recoverHtlcDbKey,
    initWalletAfterDecryption: initWallet ?? (_) async {},
    getWalletPath: () => walletPath,
    setWalletFile: (_) {},
    isWalletInitCompleted: () => false,
    getNumFailedAttempts: () => 0,
    saveNumFailedAttempts: saveNumFailedAttempts ?? (_) async {},
    getAutoEraseWalletLimit: () => 3,
    onFetchBalances: () {},
    sendErrorNotification: (_, _) async {},
    clearBiometricCredential: clearBiometricCredential,
  );
}

Finder _currentPasswordInput() => find.descendant(
  of: find.byKey(const Key('wallet_password_field')),
  matching: find.byType(TextFormField),
);

Finder _previousPasswordInput() => find.descendant(
  of: find.byKey(const Key('rekey_previous_password_field')),
  matching: find.byType(TextFormField),
);

Future<void> _pumpRekeyLock(
  WidgetTester tester,
  WalletUnlockBloc bloc, {
  MobileAuthService? mobileAuthService,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _buildTestApp(
      LockTabChild(
        (_) async {},
        () {},
        unlockBloc: bloc,
        discoverWallets: () async => const <WalletFileMetadata>[],
        mobileAuthService: mobileAuthService,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> _enterCurrentPassword(WidgetTester tester, String password) async {
  await tester.enterText(_currentPasswordInput(), password);
  await tester.pump();
}

Future<void> _submitCurrentPassword(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('wallet_unlock_button')));
  await tester.pump();
}

Future<void> _submitPreviousPassword(
  WidgetTester tester,
  String password,
) async {
  await tester.enterText(_previousPasswordInput(), password);
  await tester.pump();
  await tester.tap(find.byKey(const Key('rekey_confirm_button')));
  await tester.pump();
}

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
      'dismisses the wrong-password banner after unlocking, and keeps an '
      'unrelated one',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final NotificationsBloc notifications = NotificationsBloc(
          repository: _InMemoryNotificationsRepository(),
          isDesktopPlatformCheck: () => false,
        );
        sl.registerSingleton<NotificationsBloc>(notifications);
        int unlocks = 0;
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async => unlocks++,
          afterInitCallback: () {},
          decryptWallet: (_, String password) async => password == 'right'
              ? _MockWalletFile()
              : throw IncorrectPasswordException(),
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/wallet',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          onCatchUpAutoReceive: () async {},
          onUnlockWeb3WalletSession: (_, _) async {},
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
          Future<void> unlockWith(String password) async {
            await _enterCurrentPassword(tester, password);
            await tester.tap(find.byKey(const Key('wallet_unlock_button')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
          }

          await unlockWith('wrong');
          expect(
            notifications.state.activeNotification?.title,
            'Incorrect password',
          );

          await unlockWith('right');
          expect(bloc.state.status, WalletUnlockStatus.success);
          expect(notifications.state.activeNotification, isNull);

          await notifications.addErrorNotification('Offline', 'Node error');
          await unlockWith('right');
          expect(unlocks, 2);
          expect(notifications.state.activeNotification?.title, 'Node error');
        } finally {
          await sl.unregister<NotificationsBloc>();
          await bloc.close();
          // Awaiting this would hang: its sequential() transformer waits on a
          // future outside the test's fake clock.
          unawaited(notifications.close());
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
      'layout normalized at 1400x800',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final LottieComposition? composition = await tester.runAsync(
          () => LottieComposition.fromBytes(
            File(kSplashLottieAssetPath).readAsBytesSync(),
            decoder: syriusDotLottieDecoder,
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

  group('LockTabChild stale HTLC key recovery regressions', () {
    testWidgets('recovery uses the exact submitted current password even if '
        'the field is edited while decryption is pending', (
      WidgetTester tester,
    ) async {
      final _MockWalletFile walletFile = _MockWalletFile();
      final Completer<WalletFile> firstDecrypt = Completer<WalletFile>();
      int decryptCalls = 0;
      final List<(String, String, String)> recoveries =
          <(String, String, String)>[];
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return decryptCalls == 1
              ? firstDecrypt.future
              : Future<WalletFile>.value(walletFile);
        },
        recoverHtlcDbKey: (String path, String current, String previous) async {
          recoveries.add((path, current, previous));
          return List<int>.generate(32, (int i) => i);
        },
      );

      try {
        await _pumpRekeyLock(tester, bloc);
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await _enterCurrentPassword(tester, 'EditedPass2!');

        firstDecrypt.completeError(HtlcDbKeyRekeyRequiredException());
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsOneWidget,
        );

        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pumpAndSettle();
        expect(recoveries, <(String, String, String)>[
          ('/tmp/wallet', 'OriginalPass1!', 'OldPass1!'),
        ]);
        expect(bloc.state.status, WalletUnlockStatus.success);
      } finally {
        await bloc.close();
      }
    });

    testWidgets('biometric stale-key fallback requires manual current password '
        'before opening previous-password recovery', (
      WidgetTester tester,
    ) async {
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.ios(),
      );
      final _MockWalletFile walletFile = _MockWalletFile();
      int decryptCalls = 0;
      int clearBiometricCalls = 0;
      String? recoveredCurrentPassword;
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return decryptCalls <= 2
              ? Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException())
              : Future<WalletFile>.value(walletFile);
        },
        recoverHtlcDbKey: (_, String current, _) async {
          recoveredCurrentPassword = current;
          return List<int>.generate(32, (int i) => i);
        },
        clearBiometricCredential: () async => clearBiometricCalls += 1,
      );

      try {
        await _pumpRekeyLock(
          tester,
          bloc,
          mobileAuthService: const _BiometricSuccessAuthService(),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_biometric_unlock_button')),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(bloc.state.rekeyCurrentPasswordRequired, isTrue);
        expect(clearBiometricCalls, 1);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('rekey_current_password_required_notice')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Enter your current password to continue'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const Key('wallet_password_field')),
                  matching: find.byType(EditableText),
                ),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );

        await _enterCurrentPassword(tester, 'ManualPass2!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsOneWidget,
        );

        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pumpAndSettle();
        expect(recoveredCurrentPassword, 'ManualPass2!');
        expect(bloc.state.status, WalletUnlockStatus.success);
      } finally {
        await bloc.close();
        if (sl.isRegistered<PlatformCapabilities>()) {
          await sl.unregister<PlatformCapabilities>();
        }
      }
    });

    for (final bool completeBeforeRekey in <bool>[true, false]) {
      testWidgets('late biometric completion '
          '(${completeBeforeRekey ? 'before' : 'after'} rekey) cannot clear '
          'manual recovery', (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.android(),
        );
        final Completer<BiometricAuthResult> biometricResult =
            Completer<BiometricAuthResult>();
        final Completer<WalletFile> initialDecrypt = Completer<WalletFile>();
        final _MockWalletFile walletFile = _MockWalletFile();
        final List<String> decryptPasswords = <String>[];
        final List<(String, String)> recoveries = <(String, String)>[];
        final List<int> attemptWrites = <int>[];
        int clearBiometricCalls = 0;
        final WalletUnlockBloc bloc = _buildRekeyTestBloc(
          decryptWallet: (_, String password) {
            decryptPasswords.add(password);
            if (password == 'BiometricPass1!') {
              return Future<WalletFile>.error(
                HtlcDbKeyRekeyRequiredException(),
              );
            }
            if (decryptPasswords.length == 1) {
              return initialDecrypt.future;
            }
            return Future<WalletFile>.value(walletFile);
          },
          recoverHtlcDbKey: (_, String current, String previous) async {
            recoveries.add((current, previous));
            return List<int>.generate(32, (int i) => i);
          },
          saveNumFailedAttempts: (int attempts) async {
            attemptWrites.add(attempts);
          },
          clearBiometricCredential: () async => clearBiometricCalls += 1,
        );

        try {
          await _pumpRekeyLock(
            tester,
            bloc,
            mobileAuthService: _DelayedBiometricAuthService(biometricResult),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('wallet_biometric_unlock_button')),
          );
          await tester.pump();

          await _enterCurrentPassword(tester, 'ManualPass2!');
          await _submitCurrentPassword(tester);
          await tester.pump();
          expect(bloc.state.status, WalletUnlockStatus.decrypting);
          if (completeBeforeRekey) {
            biometricResult.complete(
              const BiometricAuthSuccess('BiometricPass1!'),
            );
            await tester.pump();
          }

          initialDecrypt.completeError(HtlcDbKeyRekeyRequiredException());
          await tester.pump();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('rekey_previous_password_dialog')),
            findsOneWidget,
          );
          if (!completeBeforeRekey) {
            biometricResult.complete(
              const BiometricAuthSuccess('BiometricPass1!'),
            );
            await tester.pump();
            await tester.pumpAndSettle();
            expect(bloc.state.status, WalletUnlockStatus.rekeyRequired);
            expect(bloc.state.rekeyCurrentPasswordRequired, isFalse);
          }

          await _submitPreviousPassword(tester, 'OldPass1!');
          await tester.pumpAndSettle();

          expect(recoveries, <(String, String)>[('ManualPass2!', 'OldPass1!')]);
          expect(decryptPasswords, <String>['ManualPass2!', 'ManualPass2!']);
          expect(clearBiometricCalls, 0);
          expect(bloc.state.status, WalletUnlockStatus.success);
          expect(attemptWrites.where((int attempts) => attempts > 0), isEmpty);
        } finally {
          if (!initialDecrypt.isCompleted) {
            initialDecrypt.completeError(HtlcDbKeyRekeyRequiredException());
          }
          if (!biometricResult.isCompleted) {
            biometricResult.complete(const BiometricAuthCancelled());
          }
          await bloc.close();
          if (sl.isRegistered<PlatformCapabilities>()) {
            await sl.unregister<PlatformCapabilities>();
          }
        }
      });
    }

    testWidgets('superseded biometric invalidation still disables the '
        'cleared credential without breaking manual recovery', (
      WidgetTester tester,
    ) async {
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.android(),
      );
      final Completer<BiometricAuthResult> biometricResult =
          Completer<BiometricAuthResult>();
      final _MockWalletFile walletFile = _MockWalletFile();
      final List<String> decryptPasswords = <String>[];
      final List<int> attemptWrites = <int>[];
      int decryptCalls = 0;
      int recoveryCalls = 0;
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, String password) {
          decryptPasswords.add(password);
          decryptCalls += 1;
          return decryptCalls == 1
              ? Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException())
              : Future<WalletFile>.value(walletFile);
        },
        recoverHtlcDbKey: (_, _, _) async {
          recoveryCalls += 1;
          return List<int>.generate(32, (int i) => i);
        },
        initWallet: (_) async {},
        saveNumFailedAttempts: (int attempts) async {
          attemptWrites.add(attempts);
        },
      );

      try {
        await _pumpRekeyLock(
          tester,
          bloc,
          mobileAuthService: _DelayedBiometricAuthService(biometricResult),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('wallet_biometric_unlock_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('wallet_biometric_unlock_button')),
        );
        await tester.pump();
        await _enterCurrentPassword(tester, 'ManualPass2!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsOneWidget,
        );

        // The auth service clears the stored credential before returning
        // BiometricAuthInvalidated, even though manual unlock took over.
        biometricResult.complete(const BiometricAuthInvalidated());
        await tester.pump();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('wallet_biometric_unlock_button')),
          findsNothing,
        );
        expect(
          find.text(
            'Biometrics changed. Please enter your password to unlock.',
          ),
          findsOneWidget,
        );

        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pumpAndSettle();

        expect(recoveryCalls, 1);
        expect(decryptPasswords, <String>['ManualPass2!', 'ManualPass2!']);
        expect(bloc.state.status, WalletUnlockStatus.success);
        expect(attemptWrites.where((int attempts) => attempts > 0), isEmpty);
      } finally {
        if (!biometricResult.isCompleted) {
          biometricResult.complete(const BiometricAuthCancelled());
        }
        await bloc.close();
        if (sl.isRegistered<PlatformCapabilities>()) {
          await sl.unregister<PlatformCapabilities>();
        }
      }
    });

    testWidgets('Android Back stays blocked through repair, unlock retry and '
        'initialization, then allows programmatic completion', (
      WidgetTester tester,
    ) async {
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.android(),
      );
      final Completer<List<int>> recovery = Completer<List<int>>();
      final Completer<WalletFile> postRepairDecrypt = Completer<WalletFile>();
      final Completer<void> initialization = Completer<void>();
      final _MockWalletFile walletFile = _MockWalletFile();
      final List<int> attemptWrites = <int>[];
      int decryptCalls = 0;
      int recoveryCalls = 0;
      int initCalls = 0;
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return decryptCalls == 1
              ? Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException())
              : postRepairDecrypt.future;
        },
        recoverHtlcDbKey: (_, _, _) {
          recoveryCalls += 1;
          return recovery.future;
        },
        initWallet: (_) {
          initCalls += 1;
          return initialization.future;
        },
        saveNumFailedAttempts: (int attempts) async {
          attemptWrites.add(attempts);
        },
      );

      Future<bool> sendBackAndReadDialog() async {
        final Finder dialog = find.byKey(
          const Key('rekey_previous_password_dialog'),
        );
        // Avoid popping an underlying route on the defective base after its
        // first Back has already closed the dialog.
        if (dialog.evaluate().isEmpty) {
          return false;
        }
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        return dialog.evaluate().isNotEmpty;
      }

      try {
        await _pumpRekeyLock(
          tester,
          bloc,
          mobileAuthService: const _BiometricSuccessAuthService(),
        );
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pump();
        expect(bloc.state.status, WalletUnlockStatus.decrypting);
        final bool visibleDuringRecovery = await sendBackAndReadDialog();

        recovery.complete(List<int>.generate(32, (int i) => i));
        await tester.pump();
        await tester.pump();
        expect(bloc.state.status, WalletUnlockStatus.decrypting);
        expect(decryptCalls, 2);
        final bool visibleDuringUnlockRetry = await sendBackAndReadDialog();

        postRepairDecrypt.complete(walletFile);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(bloc.state.status, WalletUnlockStatus.initializing);
        expect(initCalls, 1);
        final bool visibleDuringInitialization = await sendBackAndReadDialog();

        initialization.complete();
        await tester.pump();
        await tester.pumpAndSettle();

        expect(visibleDuringRecovery, isTrue);
        expect(visibleDuringUnlockRetry, isTrue);
        expect(visibleDuringInitialization, isTrue);
        expect(recoveryCalls, 1);
        expect(decryptCalls, 2);
        expect(initCalls, 1);
        expect(bloc.state.status, WalletUnlockStatus.success);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
        expect(attemptWrites.where((int attempts) => attempts > 0), isEmpty);
      } finally {
        if (!recovery.isCompleted) {
          recovery.complete(List<int>.generate(32, (int i) => i));
        }
        if (!postRepairDecrypt.isCompleted) {
          postRepairDecrypt.complete(walletFile);
        }
        if (!initialization.isCompleted) {
          initialization.complete();
        }
        await bloc.close();
        if (sl.isRegistered<PlatformCapabilities>()) {
          await sl.unregister<PlatformCapabilities>();
        }
      }
    });

    testWidgets('idle Android Back dismisses only the rekey dialog without '
        'recovery or charging auto-erase', (WidgetTester tester) async {
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.android(),
      );
      final List<int> attemptWrites = <int>[];
      int recoveryCalls = 0;
      final Directory tempDir = (await tester.runAsync<Directory>(
        () => Directory.systemTemp.createTemp('syrius_idle_back_'),
      ))!;
      final String walletPath = path.join(tempDir.path, 'StaleWallet');
      final List<int> bytesBeforeBack = (await tester.runAsync<List<int>>(
        () async {
          final KeyStore keyStore = await KeyStore.newRandom();
          final String baseAddress =
              (await (await keyStore.getAccount()).getAddress()).toString();
          final Map<String, dynamic> wrapped = await WalletFile.wrapHtlcDbKey(
            WalletFile.generateRandomHtlcDbKey(),
            'OldPass1!',
          );
          await WalletFile.write(
            walletPath,
            'OriginalPass1!',
            HEX.decode(keyStore.entropy),
            metadata: <String, dynamic>{
              baseAddressKey: baseAddress,
              walletTypeKey: keyStoreWalletType,
              htlcDbKeyMetadataKey: wrapped,
            },
          );
          final EncryptedFile saved = await WalletFile.read(walletPath);
          expect(saved.metadata?[htlcDbKeyMetadataKey], isNotNull);
          return File(walletPath).readAsBytesSync();
        },
      ))!;
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (String path, String password) async {
          if (path != walletPath ||
              password != 'OriginalPass1!' ||
              File(path).readAsBytesSync().isEmpty) {
            throw StateError('unexpected wallet decrypt input');
          }
          throw HtlcDbKeyRekeyRequiredException(walletPath: path);
        },
        recoverHtlcDbKey: (_, _, _) async {
          recoveryCalls += 1;
          return List<int>.generate(32, (int i) => i);
        },
        saveNumFailedAttempts: (int attempts) async {
          attemptWrites.add(attempts);
        },
        walletPath: walletPath,
      );
      final GlobalKey<NavigatorState> navigatorKey =
          GlobalKey<NavigatorState>();

      try {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('route below lock')),
          ),
        );
        navigatorKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
                mobileAuthService: const _BiometricSuccessAuthService(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsOneWidget,
        );

        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(bloc.state.status, WalletUnlockStatus.initial);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
        expect(find.byType(LockTabChild), findsOneWidget);
        expect(find.text('route below lock'), findsNothing);
        expect(recoveryCalls, 0);
        expect(attemptWrites.where((int attempts) => attempts > 0), isEmpty);
        expect(File(walletPath).existsSync(), isTrue);
        expect(File(walletPath).readAsBytesSync(), bytesBeforeBack);
      } finally {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
        await bloc.close();
        if (sl.isRegistered<PlatformCapabilities>()) {
          await sl.unregister<PlatformCapabilities>();
        }
      }
    });

    testWidgets('recovery write failure shows a distinct inline error and '
        'allows retry without re-entering the current password', (
      WidgetTester tester,
    ) async {
      final _MockWalletFile walletFile = _MockWalletFile();
      int decryptCalls = 0;
      int recoveryCalls = 0;
      final List<String> currentPasswords = <String>[];
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return decryptCalls == 1
              ? Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException())
              : Future<WalletFile>.value(walletFile);
        },
        recoverHtlcDbKey: (_, String current, _) async {
          recoveryCalls += 1;
          currentPasswords.add(current);
          if (recoveryCalls == 1) {
            throw StateError('disk full');
          }
          return List<int>.generate(32, (int i) => i);
        },
      );

      try {
        await _pumpRekeyLock(tester, bloc);
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pumpAndSettle();

        expect(bloc.state.status, WalletUnlockStatus.rekeyRequired);
        expect(bloc.state.rekeyRecoveryFailed, isTrue);
        expect(bloc.state.rekeyPreviousPasswordIncorrect, isFalse);
        expect(find.byKey(const Key('rekey_recovery_error')), findsOneWidget);
        expect(
          find.text(
            'The swap encryption key could not be updated. Check available '
            'storage and try again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<SyriusGradientButton>(
                find.byKey(const Key('rekey_confirm_button')),
              )
              .onPressed,
          isNotNull,
        );

        await tester.tap(find.byKey(const Key('rekey_confirm_button')));
        await tester.pumpAndSettle();
        expect(recoveryCalls, 2);
        expect(currentPasswords, <String>['OriginalPass1!', 'OriginalPass1!']);
        expect(bloc.state.status, WalletUnlockStatus.success);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
      } finally {
        await bloc.close();
      }
    });

    testWidgets('post-repair initialization failure closes the dialog and '
        'surfaces a retryable lock-screen error', (WidgetTester tester) async {
      final _MockWalletFile walletFile = _MockWalletFile();
      int decryptCalls = 0;
      int initCalls = 0;
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return decryptCalls == 1
              ? Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException())
              : Future<WalletFile>.value(walletFile);
        },
        recoverHtlcDbKey: (_, _, _) async =>
            List<int>.generate(32, (int i) => i),
        initWallet: (_) async {
          initCalls += 1;
          if (initCalls == 1) {
            throw StateError('initialization failed');
          }
        },
      );

      try {
        await _pumpRekeyLock(tester, bloc);
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        await _submitPreviousPassword(tester, 'OldPass1!');
        await tester.pumpAndSettle();

        expect(bloc.state.status, WalletUnlockStatus.failure);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
        expect(find.byKey(const Key('wallet_unlock_button')), findsOneWidget);
        expect(find.textContaining('Unlock failed'), findsOneWidget);
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        expect(
          tester
              .widget<SyriusGradientButton>(
                find.byKey(const Key('wallet_unlock_button')),
              )
              .onPressed,
          isNotNull,
        );
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        expect(initCalls, 2);
        expect(bloc.state.status, WalletUnlockStatus.success);
      } finally {
        await bloc.close();
      }
    });

    testWidgets('Cancel dismisses only the rekey dialog during its exit '
        'animation and never pops the underlying lock route', (
      WidgetTester tester,
    ) async {
      final WalletUnlockBloc bloc = _buildRekeyTestBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException()),
      );

      final GlobalKey<NavigatorState> navigatorKey =
          GlobalKey<NavigatorState>();
      try {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('route below lock')),
          ),
        );
        navigatorKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: LockTabChild(
                (_) async {},
                () {},
                unlockBloc: bloc,
                discoverWallets: () async => const <WalletFileMetadata>[],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('route below lock'), findsNothing);
        await _enterCurrentPassword(tester, 'OriginalPass1!');
        await _submitCurrentPassword(tester);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('rekey_cancel_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(bloc.state.status, WalletUnlockStatus.initial);
        expect(
          find.byKey(const Key('rekey_previous_password_dialog')),
          findsNothing,
        );
        expect(find.byType(LockTabChild), findsOneWidget);
        expect(find.byKey(const Key('wallet_password_field')), findsOneWidget);
        expect(find.text('route below lock'), findsNothing);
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

          // 2) Onboarding entry screen (AccessWalletScreen): exactly one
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
