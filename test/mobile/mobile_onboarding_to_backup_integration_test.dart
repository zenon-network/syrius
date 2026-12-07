import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

const String _kSampleMnemonic =
    'alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima';
const String _kPrimaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
const String _kWalletPath = '/var/mobile/Containers/app/znn/wallet/e2e_wallet';

class _InMemorySharedPrefsService extends SharedPrefsService {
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

class _FakeKeyStore extends Fake implements KeyStore {
  _FakeKeyStore(this.mnemonic);

  @override
  final String? mnemonic;
}

class _FakeKeyStoreWalletFile extends Fake implements KeyStoreWalletFile {
  _FakeKeyStoreWalletFile(this.walletPath);

  @override
  final String walletPath;

  @override
  bool get isHardwareWallet => false;

  @override
  bool get isClosed => false;

  @override
  List<int>? get htlcDbKey => null;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) async {
    return await accessSection(_FakeKeyStore(_kSampleMnemonic));
  }

  @override
  Future<void> close() async {}
}

class _FakeMobileAuthService implements MobileAuthService {
  bool available = true;
  bool enabled = false;
  String biometricPassword = 'StrongPassword1!';

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    if (!enabled) {
      return const BiometricAuthCancelled();
    }
    return BiometricAuthSuccess(biometricPassword);
  }

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {
    enabled = false;
  }

  @override
  Future<void> disableBiometricUnlock() => clearStoredCredential();

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async {
    enabled = true;
    biometricPassword = password;
    return true;
  }

  @override
  Future<bool> isBiometricAvailable() async => available;

  @override
  Future<bool> isBiometricUnlockEnabled() async => enabled;
}

class _NoopAutoNodeConnector implements MobileAutoNodeConnector {
  @override
  Future<String> ensureDefaultNodeSelected() async {
    kCurrentNode = 'wss://community.zenon.example:35998';
    return kCurrentNode!;
  }

  @override
  Future<bool> connectInBackground() async => true;
}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

AccountInfo _accountInfo({BigInt? znn}) {
  return AccountInfo(
    address: _kPrimaryAddress,
    blockCount: znn != null && znn > BigInt.zero ? 1 : 0,
    balanceInfoList: <BalanceInfoListItem>[
      BalanceInfoListItem(token: kZnnCoin, balance: znn ?? BigInt.zero),
      BalanceInfoListItem(token: kQsrCoin, balance: BigInt.zero),
    ],
  );
}

AccountBlock _samplePendingIncomingBlock() {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': BlockTypeEnum.userSend.index,
    'hash': emptyHash.toString(),
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 10,
    },
    'address': _kPrimaryAddress,
    'toAddress': _kPrimaryAddress,
    'amount': '100000000',
    'tokenStandard': znnTokenStandard,
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': '',
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': kZnnCoin.toJson(),
  });
}

Future<void> _closeBloc(WidgetTester tester, BlocBase<dynamic> bloc) async {
  bool done = false;
  unawaited(bloc.close().whenComplete(() => done = true));
  for (int i = 0; i < 10 && !done; i++) {
    await tester.pump();
  }
}

void main() {
  late String? previousWalletPath;
  late WalletFile? previousWalletFile;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late SharedPrefsService? previousSharedPrefs;
  late String? previousCurrentNode;

  late _InMemorySharedPrefsService prefs;
  late StreamController<MultipleBalanceState> balanceController;
  late StreamController<InfiniteListState<AccountBlock>> pendingController;
  late _MockMultipleBalanceBloc balanceBloc;
  late _MockPendingTransactionsBloc pendingBloc;

  setUp(() async {
    previousWalletPath = kWalletPath;
    previousWalletFile = kWalletFile;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);
    previousSharedPrefs = sharedPrefsService;
    previousCurrentNode = kCurrentNode;

    prefs = _InMemorySharedPrefsService();
    sharedPrefsService = prefs;
    kSelectedAddress = _kPrimaryAddress;
    kDefaultAddressList = <String?>[_kPrimaryAddress];

    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    sl.registerSingleton<PlatformCapabilities>(
      const RuntimePlatformCapabilities.ios(),
    );

    balanceController = StreamController<MultipleBalanceState>.broadcast();
    pendingController =
        StreamController<InfiniteListState<AccountBlock>>.broadcast();

    balanceBloc = _MockMultipleBalanceBloc();
    pendingBloc = _MockPendingTransactionsBloc();

    final MultipleBalanceState zeroBalanceState = MultipleBalanceState(
      status: MultipleBalanceStatus.success,
      data: <String, AccountInfo>{_kPrimaryAddress: _accountInfo()},
    );
    const InfiniteListState<AccountBlock> emptyPendingState =
        InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
        );

    when(() => balanceBloc.state).thenReturn(zeroBalanceState);
    when(() => balanceBloc.stream).thenAnswer((_) => balanceController.stream);
    when(() => pendingBloc.state).thenReturn(emptyPendingState);
    when(() => pendingBloc.stream).thenAnswer((_) => pendingController.stream);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await balanceController.close();
    await pendingController.close();
    await balanceBloc.close();
    await pendingBloc.close();
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    if (sl.isRegistered<MobilePrivacyScreenService>()) {
      await sl.unregister<MobilePrivacyScreenService>();
    }
    kWalletPath = previousWalletPath;
    kWalletFile = previousWalletFile;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    sharedPrefsService = previousSharedPrefs;
    kCurrentNode = previousCurrentNode;
  });

  Widget wrapWithShellProviders(Widget home) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<AppUiPreferencesNotifier>(
          create: (_) => AppUiPreferencesNotifier(),
        ),
        ChangeNotifierProvider<SelectedAddressNotifier>(
          create: (_) => SelectedAddressNotifier(),
        ),
        ChangeNotifierProvider<AppThemeNotifier>(
          create: (_) => AppThemeNotifier(),
        ),
      ],
      child: MultiBlocProvider(
        providers: <SingleChildWidget>[
          BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
          BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
  }

  testWidgets(
    'end-to-end mobile onboarding -> MobileAppShell -> gentle -> first-receive '
    'tip -> pending/funded critical escalation -> guided backup with wired '
    'MobilePrivacyScreenService & NewWalletConfirmSeedScreen -> backed up',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final List<bool> captureProtectionLog = <bool>[];
      final MobilePrivacyScreenService privacyService =
          MobilePrivacyScreenService(
            capabilities: const RuntimePlatformCapabilities.ios(),
            prefsService: prefs,
            applyNativeFlag: ({required bool enabled}) async {},
            applySecureCaptureProtection: ({required bool enabled}) async {
              captureProtectionLog.add(enabled);
            },
          );
      sl.registerSingleton<MobilePrivacyScreenService>(privacyService);

      final _FakeMobileAuthService authService = _FakeMobileAuthService();
      final _FakeKeyStoreWalletFile createdWalletFile = _FakeKeyStoreWalletFile(
        _kWalletPath,
      );
      final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {
          kWalletPath = _kWalletPath;
          kWalletFile = createdWalletFile;
        },
        clearCachedAddresses: () async {},
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => createdWalletFile,
      );

      try {
        await tester.pumpWidget(
          wrapWithShellProviders(
            MobileCreateWalletScreen(
              keyStoreFileBloc: keyStoreBloc,
              mobileAuthService: authService,
              autoNodeConnector: _NoopAutoNodeConnector(),
              mnemonicGenerator: (_) => _kSampleMnemonic,
              clearAddressesBox: () async {},
              capabilities: const RuntimePlatformCapabilities.ios(),
              homeBuilder: (_) => MobileAppShell(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://community.zenon.example:35998',
                ),
                onLockPressed: () {},
                onRefreshRequested: () async {},
                onChangeAutoLockTime: () async {},
                mobileAuthService: authService,
                mobilePrivacyScreenService: privacyService,
                onShareText: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Streamlined password-first creation writes isBackedUp: false via
        // SharedPrefsOnboardingBackupStatusWriter -> WalletBackupStore.
        await tester.enterText(
          find.byKey(const Key('mobile_create_password_field')),
          'StrongPassword1!',
        );
        await tester.enterText(
          find.byKey(const Key('mobile_create_confirm_password_field')),
          'StrongPassword1!',
        );
        await tester.pumpAndSettle();

        final Finder createButton = find.byKey(
          const Key('mobile_create_wallet_submit_button'),
        );
        await tester.ensureVisible(createButton);
        await tester.tap(createButton);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(MobileAppShell), findsOneWidget);

        // WalletBackupStore reads the exact record persisted by onboarding.
        final WalletBackupRecord? storedRecord = WalletBackupStore(
          prefsService: prefs,
          walletPathProvider: () => _kWalletPath,
        ).read();
        expect(storedRecord, isNotNull);
        expect(storedRecord!.isBackedUp, isFalse);

        // 2. Immediately upon landing at 0 balance, MobileWalletTab renders the
        // calm gentle backup nudge.
        expect(
          find.byKey(const Key('mobile_wallet_gentle_backup_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsNothing,
        );

        // 3. Opening MobileReceiveSheet shows the non-blocking first-receive
        // tip once.
        await tester.tap(find.byKey(const Key('mobile_quick_receive_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_receive_backup_tip_banner')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(MobileReceiveSheet))).pop();
        await tester.pumpAndSettle();

        // 4. Incoming pending transaction on a 0-balance wallet immediately
        // escalates to criticalFunded at index 0 above SyriusHeroBanner.
        final InfiniteListState<AccountBlock> pendingIncomingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[_samplePendingIncomingBlock()],
            );
        when(() => pendingBloc.state).thenReturn(pendingIncomingState);
        pendingController.add(pendingIncomingState);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsOneWidget,
        );
        final Offset bannerTop = tester.getTopLeft(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
        );
        final Offset heroTop = tester.getTopLeft(find.byType(SyriusHeroBanner));
        expect(bannerTop.dy, lessThan(heroTop.dy));

        // Also verify funded balance keeps criticalFunded when pending clears.
        final MultipleBalanceState fundedState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            _kPrimaryAddress: _accountInfo(znn: BigInt.from(1500000000)),
          },
        );
        when(() => balanceBloc.state).thenReturn(fundedState);
        balanceController.add(fundedState);
        const InfiniteListState<AccountBlock> clearedPendingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
            );
        when(() => pendingBloc.state).thenReturn(clearedPendingState);
        pendingController.add(clearedPendingState);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsOneWidget,
        );

        // 5. Launch GuidedWalletBackupScreen from MobileAppShell's critical CTA
        // and verify wired MobilePrivacyScreenService +
        // NewWalletConfirmSeedScreen.
        final BuildContext walletTabContext = tester.element(
          find.byType(MobileWalletTab),
        );
        final WalletBackupStatusCubit backupCubit = walletTabContext
            .read<WalletBackupStatusCubit>();
        expect(backupCubit.state.urgency, BackupUrgency.criticalFunded);

        await tester.tap(
          find.byKey(const Key('mobile_wallet_backup_now_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(GuidedWalletBackupScreen), findsOneWidget);

        // Open a guided flow directly with injected decryptor (since disk file
        // does not exist in unit test) while still using the default wired
        // MobilePrivacyScreenService hooks and NewWalletConfirmSeedScreen.
        Navigator.of(
          tester.element(find.byType(GuidedWalletBackupScreen)),
        ).pop();
        await tester.pumpAndSettle();

        unawaited(
          openGuidedWalletBackup(
            context: walletTabContext,
            backupStatusCubit: backupCubit,
            mobileAuthService: authService,
            decryptWalletFile: (_, _) async => createdWalletFile,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_option_phrase')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('guided_backup_reveal_cta')));
        await tester.pumpAndSettle();

        // Default securityHooks engaged MobilePrivacyScreenService capture
        // protection and screenshot listener automatically.
        expect(captureProtectionLog, <bool>[true]);
        expect(find.text('alpha'), findsOneWidget);

        privacyService.notifyScreenshotDetected();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('guided_backup_screenshot_warning')),
          findsOneWidget,
        );

        // Enter NewWalletConfirmSeedScreen, verify Back returns to reveal, then
        // complete the 3-word spot-check via DragTarget / pills.
        final Finder writtenDownButton = find.byKey(
          const Key('guided_backup_written_down_button'),
        );
        await tester.ensureVisible(writtenDownButton);
        await tester.tap(writtenDownButton);
        await tester.pumpAndSettle();
        expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

        final Finder confirmBackButton = find.byKey(
          const Key('confirm_seed_back_button'),
        );
        await tester.ensureVisible(confirmBackButton);
        await tester.tap(confirmBackButton);
        await tester.pumpAndSettle();
        expect(find.byType(NewWalletConfirmSeedScreen), findsNothing);
        expect(find.text('alpha'), findsOneWidget);

        await tester.ensureVisible(writtenDownButton);
        await tester.tap(writtenDownButton);
        await tester.pumpAndSettle();
        expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

        // Identify which 3 word indices Random.secure() chose and select the
        // exact matching pills.
        final List<String> allWords = _kSampleMnemonic.split(' ');
        int matched = 0;
        for (int i = 0; i < allWords.length; i++) {
          final Finder pill = find.byKey(
            Key('confirm_seed_pill_${i}_${allWords[i]}'),
          );
          if (pill.evaluate().isNotEmpty) {
            await tester.ensureVisible(pill);
            await tester.tap(pill);
            await tester.pump();
            matched += 1;
          }
        }
        expect(matched, 3);

        final Finder verifyButton = find.byKey(
          const Key('confirm_seed_verify_button'),
        );
        await tester.ensureVisible(verifyButton);
        await tester.tap(verifyButton);
        await tester.pumpAndSettle();

        // Capture protection disabled and wallet marked backed up.
        expect(captureProtectionLog, <bool>[true, false]);
        expect(backupCubit.state.isBackedUp, isTrue);
        expect(backupCubit.state.urgency, BackupUrgency.none);

        await tester.tap(find.byKey(const Key('guided_backup_done_button')));
        await tester.pumpAndSettle();

        // 6. Back on MobileWalletTab: all backup banners are gone, and Settings
        // shows the green Backed Up badge.
        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('mobile_wallet_gentle_backup_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('mobile_nav_settings')));
        await tester.pumpAndSettle();
        final Finder settingsScrollable = find.byType(Scrollable).first;
        final Finder badgeFinder = find.byKey(
          const Key('mobile_settings_backup_status_badge'),
        );
        await tester.scrollUntilVisible(
          badgeFinder,
          200,
          scrollable: settingsScrollable,
        );
        expect(find.text('Backed Up'), findsOneWidget);
      } finally {
        await _closeBloc(tester, keyStoreBloc);
      }
    },
  );
}
