import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class _PerWalletMobileAuthService implements MobileAuthService {
  _PerWalletMobileAuthService({
    required this.enabledWalletPaths,
    required this.activeWalletPathProvider,
  });

  final Set<String> enabledWalletPaths;
  final String? Function() activeWalletPathProvider;
  int checkEnabledCalls = 0;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> isBiometricUnlockEnabled() async {
    checkEnabledCalls += 1;
    final String? active = activeWalletPathProvider();
    return active != null && enabledWalletPaths.contains(active);
  }

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async => true;

  @override
  Future<void> disableBiometricUnlock() async {}

  @override
  Future<void> clearStoredCredential() async {}

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();
}

Widget _buildTestApp(Widget child) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  const WalletFileEntry walletA = WalletFileEntry(
    path: '/wallets/Main',
    fileName: 'Main',
    displayName: 'Main',
    baseAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
    isHardwareWallet: false,
  );
  const WalletFileEntry walletB = WalletFileEntry(
    path: '/wallets/Savings',
    fileName: 'Savings',
    displayName: 'Savings',
    baseAddress: 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
    isHardwareWallet: false,
  );

  late String? originalWalletPath;
  late String? originalSelectedAddress;
  late bool originalInitCompleted;

  setUp(() {
    originalWalletPath = kWalletPath;
    originalSelectedAddress = kSelectedAddress;
    originalInitCompleted = kWalletInitCompleted;
    kWalletPath = walletA.path;
    kSelectedAddress = null;
    kWalletInitCompleted = false;
  });

  tearDown(() async {
    kWalletPath = originalWalletPath;
    kSelectedAddress = originalSelectedAddress;
    kWalletInitCompleted = originalInitCompleted;
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
  });

  group('LockTabChild clickable wallet switcher dropdown', () {
    testWidgets(
      'mobile compact viewport opens modal bottom sheet with backup badges, '
      'switches wallet, clears password & transient error without resetting '
      'failed attempts, and reloads per-wallet biometrics',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.ios(),
        );
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _FakeSharedPrefsService prefs = _FakeSharedPrefsService();
        final WalletBackupStore backupStore = WalletBackupStore(
          prefsService: prefs,
        );
        await backupStore.markBackedUp(walletPath: walletA.path);
        await backupStore.markCreatedUnbacked(walletPath: walletB.path);

        String activePath = walletA.path;
        final List<String> selectedPaths = <String>[];
        final _PerWalletMobileAuthService authService =
            _PerWalletMobileAuthService(
              enabledWalletPaths: <String>{walletB.path},
              activeWalletPathProvider: () => activePath,
            );

        int failedAttempts = 0;
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(IncorrectPasswordException()),
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => activePath,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => false,
          getNumFailedAttempts: () => failedAttempts,
          saveNumFailedAttempts: (int n) async => failedAttempts = n,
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
                mobileAuthService: authService,
                backupStore: backupStore,
                listWalletFiles: () async => <WalletFileEntry>[
                  walletA,
                  walletB,
                ],
                selectWalletPath: (String p) async {
                  selectedPaths.add(p);
                  activePath = p;
                  kWalletPath = p;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byIcon(Icons.keyboard_arrow_down_rounded),
            findsOneWidget,
          );
          expect(find.text('Main'), findsOneWidget);
          expect(
            find.byKey(const Key('wallet_biometric_unlock_button')),
            findsNothing,
          );

          // Trigger a failed attempt on Wallet A (remaining attempts: 3 -> 2).
          await tester.enterText(
            find.descendant(
              of: find.byKey(const Key('wallet_password_field')),
              matching: find.byType(TextFormField),
            ),
            'wrong-pass',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('wallet_unlock_button')));
          await tester.pumpAndSettle();
          expect(bloc.state.status, WalletUnlockStatus.failure);
          expect(bloc.state.remainingAttempts, 2);

          // Tap active wallet tile to open bottom sheet picker.
          await tester.tap(find.byKey(const Key('lock_wallet_picker_trigger')));
          await tester.pumpAndSettle();

          expect(find.text('Select wallet'), findsOneWidget);
          expect(find.text('Savings'), findsOneWidget);
          expect(find.text('Backed Up'), findsOneWidget);
          expect(find.text('Not Backed Up'), findsOneWidget);
          expect(
            find.byKey(const Key('lock_wallet_picker_add_wallet_button')),
            findsOneWidget,
          );

          // Select Wallet B ("Savings").
          await tester.tap(
            find.byKey(const Key('lock_wallet_picker_item_Savings')),
          );
          await tester.pumpAndSettle();

          expect(selectedPaths, <String>[walletB.path]);
          expect(find.text('Savings'), findsOneWidget);

          // Password input cleared, transient failure cleared,
          // remainingAttempts strictly preserved at 2 (LAWS.bend intact!).
          final TextFormField field = tester.widget<TextFormField>(
            find.descendant(
              of: find.byKey(const Key('wallet_password_field')),
              matching: find.byType(TextFormField),
            ),
          );
          expect(field.controller!.text, isEmpty);
          expect(bloc.state.status, WalletUnlockStatus.initial);
          expect(bloc.state.remainingAttempts, 2);
          expect(failedAttempts, 1);

          // Biometric availability reloaded for Wallet B -> button visible!
          expect(
            find.byKey(const Key('wallet_biometric_unlock_button')),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'desktop viewport opens wallet picker dialog even with 1 wallet and '
      'routes Add a wallet to AccessWalletScreen',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.macOS(),
        );
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockWalletFile walletFile = _MockWalletFile();
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => walletFile,
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => walletA.path,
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
                listWalletFiles: () async => <WalletFileEntry>[walletA],
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Chevron present and clickable even with only 1 wallet.
          expect(
            find.byIcon(Icons.keyboard_arrow_down_rounded),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const Key('lock_wallet_picker_trigger')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('lock_wallet_picker_menu')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('lock_wallet_picker_item_Main')),
            findsOneWidget,
          );

          // Tap "Add a wallet" inside inline dropdown -> navigates to
          // AccessWalletScreen.
          await tester.tap(
            find.byKey(const Key('lock_wallet_picker_add_wallet_button')),
          );
          await tester.pumpAndSettle();

          expect(find.byType(AccessWalletScreen), findsOneWidget);
          final BuildContext accessContext = tester.element(
            find.byType(AccessWalletScreen),
          );
          expect(
            ModalRoute.of(accessContext)?.settings.name,
            AccessWalletScreen.route,
          );

          // Back button on pushed AccessWalletScreen returns cleanly to Lock.
          final Finder backButton = find.byKey(
            const Key('welcome_back_button'),
          );
          expect(backButton, findsOneWidget);
          await tester.tap(backButton);
          await tester.pumpAndSettle();

          expect(find.byType(AccessWalletScreen), findsNothing);
          expect(
            find.byKey(const Key('lock_wallet_picker_trigger')),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );
  });
}
