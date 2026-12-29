import 'dart:async';

import 'package:flutter/material.dart';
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
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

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

class _FakeMobileAuthService implements MobileAuthService {
  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {}

  @override
  Future<void> disableBiometricUnlock() async {}

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async => true;

  @override
  Future<bool> isBiometricAvailable() async => false;

  @override
  Future<bool> isBiometricUnlockEnabled() async => false;
}

class _FakeAutoNodeConnector implements MobileAutoNodeConnector {
  @override
  Future<void> connectInBackground() async {}

  @override
  Future<String?> ensureDefaultNodeSelected() async =>
      'wss://my.hc1node.com:35998';
}

class _FakeBackupStatusWriter implements OnboardingBackupStatusWriter {
  @override
  Future<void> markBackedUp({
    required String walletPath,
    DateTime? timestamp,
  }) async {}

  @override
  Future<void> markCreatedUnbacked({
    required String walletPath,
    DateTime? createdAt,
  }) async {}
}

void main() {
  const String primaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String secondaryAddress = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';
  const WalletFileEntry walletA = WalletFileEntry(
    path: '/mobile/wallet/Main',
    fileName: 'Main',
    displayName: 'Main',
    baseAddress: primaryAddress,
    isHardwareWallet: false,
  );
  const WalletFileEntry walletB = WalletFileEntry(
    path: '/mobile/wallet/Trading',
    fileName: 'Trading',
    displayName: 'Trading',
    baseAddress: 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
    isHardwareWallet: false,
  );

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockEmbeddedApi mockEmbeddedApi;
  late _MockStakeApi mockStakeApi;
  late _MockPillarApi mockPillarApi;
  late _MockSentinelApi mockSentinelApi;
  late _MockPlasmaApi mockPlasmaApi;
  late _MockWeb3WalletService mockWeb3WalletService;
  late StreamController<bool> wsRestartController;
  late MultipleBalanceBloc balanceBloc;
  late LatestTransactionsBloc latestBloc;
  late PendingTransactionsBloc pendingBloc;
  late SendTransactionBloc sendBloc;
  late DelegationStatsBloc delegationStatsBloc;
  late PlasmaStatsBloc plasmaStatsBloc;

  late Zenon? previousZenon;
  late String? previousWalletPath;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousLabelMap;
  late SharedPrefsService? previousSharedPrefs;

  setUpAll(() {
    registerFallbackValue(Address.parse(primaryAddress));
  });

  setUp(() async {
    previousZenon = zenon;
    previousWalletPath = kWalletPath;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);
    previousLabelMap = Map<String, String>.of(kAddressLabelMap);
    previousSharedPrefs = sharedPrefsService;

    wsRestartController = StreamController<bool>.broadcast();
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockEmbeddedApi = _MockEmbeddedApi();
    mockStakeApi = _MockStakeApi();
    mockPillarApi = _MockPillarApi();
    mockSentinelApi = _MockSentinelApi();
    mockPlasmaApi = _MockPlasmaApi();
    mockWeb3WalletService = _MockWeb3WalletService();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => wsRestartController.stream);
    when(() => mockWsClient.status()).thenReturn(WebsocketStatus.running);
    when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
    when(() => mockZenon.embedded).thenReturn(mockEmbeddedApi);
    when(() => mockEmbeddedApi.stake).thenReturn(mockStakeApi);
    when(() => mockEmbeddedApi.pillar).thenReturn(mockPillarApi);
    when(() => mockEmbeddedApi.sentinel).thenReturn(mockSentinelApi);
    when(() => mockEmbeddedApi.plasma).thenReturn(mockPlasmaApi);
    when(() => mockStakeApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': primaryAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      }),
    );
    when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': primaryAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      }),
    );
    when(() => mockSentinelApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': primaryAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      }),
    );
    when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer((
      Invocation inv,
    ) async {
      final Address addr = inv.positionalArguments.first as Address;
      return AccountInfo(
        address: addr.toString(),
        blockCount: 0,
        balanceInfoList: const <BalanceInfoListItem>[],
      );
    });
    when(
      () => mockLedgerApi.getAccountBlocksByPage(
        any(),
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
    );
    when(
      () => mockLedgerApi.getUnreceivedBlocksByAddress(
        any(),
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
    );
    when(() => mockPlasmaApi.get(any())).thenAnswer(
      (_) async => PlasmaInfo(
        currentPlasma: 0,
        maxPlasma: 100000,
        qsrAmount: BigInt.zero,
      ),
    );
    when(
      () => mockWeb3WalletService.emitAddressChangeEvent(any()),
    ).thenAnswer((_) async {});

    zenon = mockZenon;
    sharedPrefsService = _FakeSharedPrefsService();
    kWalletPath = walletA.path;
    kSelectedAddress = primaryAddress;
    kDefaultAddressList = <String?>[primaryAddress, secondaryAddress];
    kAddressLabelMap = <String, String>{
      primaryAddress: 'Primary',
      secondaryAddress: 'Secondary',
    };

    if (sl.isRegistered<IWeb3WalletService>()) {
      await sl.unregister<IWeb3WalletService>();
    }
    sl.registerSingleton<IWeb3WalletService>(mockWeb3WalletService);

    balanceBloc = MultipleBalanceBloc(zenon: mockZenon);
    latestBloc = LatestTransactionsBloc(zenon: mockZenon);
    pendingBloc = PendingTransactionsBloc(zenon: mockZenon);
    sendBloc = SendTransactionBloc();
    delegationStatsBloc = DelegationStatsBloc(zenon: mockZenon);
    plasmaStatsBloc = PlasmaStatsBloc(zenon: mockZenon);
  });

  tearDown(() async {
    await balanceBloc.close();
    await latestBloc.close();
    await pendingBloc.close();
    await sendBloc.close();
    await delegationStatsBloc.close();
    await plasmaStatsBloc.close();
    await wsRestartController.close();
    if (sl.isRegistered<IWeb3WalletService>()) {
      await sl.unregister<IWeb3WalletService>();
    }
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    zenon = previousZenon;
    kWalletPath = previousWalletPath;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap = previousLabelMap;
    sharedPrefsService = previousSharedPrefs;
  });

  Widget buildHarness(Widget child) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<AppThemeNotifier>(
          create: (_) => AppThemeNotifier(),
        ),
        ChangeNotifierProvider<AppUiPreferencesNotifier>(
          create: (_) => AppUiPreferencesNotifier(),
        ),
        ChangeNotifierProvider<SelectedAddressNotifier>(
          create: (_) => SelectedAddressNotifier(),
        ),
        BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
        BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
        BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
        BlocProvider<SendTransactionBloc>.value(value: sendBloc),
        BlocProvider<DelegationStatsBloc>.value(value: delegationStatsBloc),
        BlocProvider<PlasmaStatsBloc>.value(value: plasmaStatsBloc),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  group('Mobile in-app multi-wallet switcher', () {
    testWidgets(
      'MobileWalletTab switcher sheet shows derived addresses, Wallets '
      'section, and locks app after selecting another wallet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<String> switchedTo = <String>[];
        int lockCalls = 0;

        await tester.pumpWidget(
          buildHarness(
            MobileAppShell(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
                explorerUrl: kHubCommunityExplorer,
              ),
              onLockPressed: () => lockCalls += 1,
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
              mobileAuthService: _FakeMobileAuthService(),
              listWalletFiles: () async => <WalletFileEntry>[walletA, walletB],
              selectWalletPath: (String p) async {
                switchedTo.add(p);
                kWalletPath = p;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const Key('mobile_address_switcher_pill')));
        await tester.pumpAndSettle();

        expect(find.text('Select address'), findsOneWidget);
        expect(find.text('Primary'), findsOneWidget);
        expect(find.text('Secondary'), findsOneWidget);
        expect(find.text('WALLETS'), findsOneWidget);
        expect(find.text('Main'), findsOneWidget);
        expect(find.text('Trading'), findsOneWidget);
        expect(
          find.byKey(const Key('mobile_wallet_switcher_add_wallet_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('mobile_wallet_switcher_item_Trading')),
        );
        await tester.pumpAndSettle();

        expect(switchedTo, <String>[walletB.path]);
        expect(lockCalls, 1);
      },
    );

    testWidgets(
      'MobileSettingsTab shows Wallets tile with active name and count, opens '
      'switcher sheet, and routes Add a wallet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<String> switchedTo = <String>[];
        int lockCalls = 0;
        int addWalletCalls = 0;

        await tester.pumpWidget(
          buildHarness(
            MobileAppShell(
              initialTabIndex: 3,
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
                explorerUrl: kHubCommunityExplorer,
              ),
              onLockPressed: () => lockCalls += 1,
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
              mobileAuthService: _FakeMobileAuthService(),
              listWalletFiles: () async => <WalletFileEntry>[walletA, walletB],
              selectWalletPath: (String p) async {
                switchedTo.add(p);
                kWalletPath = p;
              },
              onAddWalletPressed: () => addWalletCalls += 1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder walletsTile = find.byKey(
          const Key('mobile_settings_wallets_tile'),
        );
        await tester.scrollUntilVisible(
          walletsTile,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(walletsTile, findsOneWidget);
        expect(find.text('Wallets'), findsOneWidget);
        expect(find.text('Main · 2 wallets'), findsOneWidget);

        await tester.tap(walletsTile);
        await tester.pumpAndSettle();

        // Tap "Add a wallet".
        await tester.tap(
          find.byKey(const Key('mobile_wallet_switcher_add_wallet_button')),
        );
        await tester.pumpAndSettle();
        expect(addWalletCalls, 1);

        // Re-open and switch to Wallet B -> locks wallet cleanly.
        await tester.tap(walletsTile);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_wallet_switcher_item_Trading')),
        );
        await tester.pumpAndSettle();

        expect(switchedTo, <String>[walletB.path]);
        expect(lockCalls, 1);
      },
    );

    testWidgets(
      'MobileCreateWalletScreen does not eagerly clear kAddressesBox on mount '
      'or submit',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.ios(),
        );
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int clearCalls = 0;
        final _MockKeyStoreWalletFile created = _MockKeyStoreWalletFile();
        when(() => created.walletPath).thenReturn('/mobile/wallet/wallet_2');
        final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => created,
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: MobileCreateWalletScreen(
                keyStoreFileBloc: keyStoreBloc,
                mobileAuthService: _FakeMobileAuthService(),
                backupStatusWriter: _FakeBackupStatusWriter(),
                autoNodeConnector: _FakeAutoNodeConnector(),
                mnemonicGenerator: (_) =>
                    'abandon abandon abandon abandon abandon abandon '
                    'abandon abandon abandon abandon abandon about',
                clearAddressesBox: () async {
                  clearCalls += 1;
                },
                homeBuilder: (_) => const Scaffold(body: Text('Wallet 2 Home')),
                capabilities: const RuntimePlatformCapabilities.ios(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Opening the screen (or backing out) MUST NOT wipe Wallet 1's box.
          expect(clearCalls, 0);

          await tester.enterText(
            find.descendant(
              of: find.byKey(const Key('mobile_create_password_field')),
              matching: find.byType(TextFormField),
            ),
            'StrongPass1!',
          );
          await tester.enterText(
            find.descendant(
              of: find.byKey(const Key('mobile_create_confirm_password_field')),
              matching: find.byType(TextFormField),
            ),
            'StrongPass1!',
          );
          await tester.pumpAndSettle();

          final Finder submit = find.byKey(
            const Key('mobile_create_wallet_submit_button'),
          );
          await tester.ensureVisible(submit);
          await tester.tap(submit);
          await tester.pumpAndSettle();

          // ZenonAddressUtils.setAddresses isolates & migrates per wallet by
          // baseAddress on decryption, so kAddressesBox is never cleared
          // eagerly before wallet creation.
          expect(clearCalls, 0);
          expect(find.text('Wallet 2 Home'), findsOneWidget);
        } finally {
          await keyStoreBloc.close();
        }
      },
    );

    test(
      'WalletUtils.selectWalletPath resets shared transaction, balance, and '
      'plasma BLoCs dormant and requestInitialTransactionsForAddress wakes '
      'PlasmaStatsBloc',
      () async {
        final LatestTransactionsBloc sharedLatest = LatestTransactionsBloc(
          zenon: mockZenon,
        );
        final PendingTransactionsBloc sharedPending = PendingTransactionsBloc(
          zenon: mockZenon,
        );
        final MultipleBalanceBloc sharedBalance = MultipleBalanceBloc(
          zenon: mockZenon,
        );
        final PlasmaStatsBloc sharedPlasma = PlasmaStatsBloc(zenon: mockZenon);
        sl
          ..registerSingleton<LatestTransactionsBloc>(sharedLatest)
          ..registerSingleton<PendingTransactionsBloc>(sharedPending)
          ..registerSingleton<MultipleBalanceBloc>(sharedBalance)
          ..registerSingleton<PlasmaStatsBloc>(sharedPlasma);
        addTearDown(() async {
          await sharedLatest.close();
          await sharedPending.close();
          await sharedBalance.close();
          await sharedPlasma.close();
        });

        kWalletPath = '/wallets/wallet_a';
        await WalletUtils.selectWalletPath(
          '/wallets/wallet_b',
          capabilities: const RuntimePlatformCapabilities.ios(),
          storeWalletPath: (_) async {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
        );

        expect(sharedLatest.isWalletResetDormant, isTrue);
        expect(sharedPending.isWalletResetDormant, isTrue);
        expect(sharedPlasma.isWalletResetDormant, isTrue);
        expect(sharedBalance.state.data, isNull);

        requestInitialTransactionsForAddress(primaryAddress, reset: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(sharedLatest.isWalletResetDormant, isFalse);
        expect(sharedPending.isWalletResetDormant, isFalse);
        expect(sharedPlasma.isWalletResetDormant, isFalse);
      },
    );
  });
}
