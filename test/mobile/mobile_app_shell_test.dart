import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart' hide Address;
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockStorage extends Mock implements Storage {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockNodeManagementRepository extends Mock
    implements NodeManagementRepository {}

class _FakeMobileAuthService implements MobileAuthService {
  bool available = true;
  bool enabled = false;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();

  @override
  Future<void> clearStoredCredential() async {
    enabled = false;
  }

  @override
  Future<void> disableBiometricUnlock() async {
    enabled = false;
  }

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async {
    enabled = true;
    return true;
  }

  @override
  Future<bool> isBiometricAvailable() async => available;

  @override
  Future<bool> isBiometricUnlockEnabled() async => enabled;
}

void main() {
  const String primaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String secondaryAddress = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';

  late _MockStorage mockStorage;
  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockEmbeddedApi mockEmbeddedApi;
  late _MockStakeApi mockStakeApi;
  late _MockPillarApi mockPillarApi;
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
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;

  setUpAll(() {
    registerFallbackValue(Address.parse(primaryAddress));
    registerFallbackValue(Uri.parse('wc:test@2'));
  });

  setUp(() async {
    previousZenon = zenon;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);

    mockStorage = _MockStorage();
    when(() => mockStorage.read(any())).thenReturn(null);
    when(
      () => mockStorage.write(any(), any<dynamic>()),
    ).thenAnswer((_) async {});
    when(() => mockStorage.delete(any())).thenAnswer((_) async {});
    when(mockStorage.clear).thenAnswer((_) async {});
    HydratedBloc.storage = mockStorage;

    wsRestartController = StreamController<bool>.broadcast();
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockEmbeddedApi = _MockEmbeddedApi();
    mockStakeApi = _MockStakeApi();
    mockPillarApi = _MockPillarApi();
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
    when(() => mockEmbeddedApi.plasma).thenReturn(mockPlasmaApi);

    when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer((
      Invocation inv,
    ) async {
      final Address addr = inv.positionalArguments.first as Address;
      return AccountInfo(
        address: addr.toString(),
        blockCount: 4,
        balanceInfoList: <BalanceInfoListItem>[
          BalanceInfoListItem(
            token: kZnnCoin,
            balance: BigInt.from(12500000000),
          ),
          BalanceInfoListItem(
            token: kQsrCoin,
            balance: BigInt.from(45000000000),
          ),
        ],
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
    when(mockLedgerApi.getFrontierMomentum).thenAnswer(
      (_) async => Momentum.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': 1000,
        'timestamp': 1700000000,
        'data': '',
        'content': <dynamic>[],
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'producer': primaryAddress,
      }),
    );

    when(
      () => mockStakeApi.getEntriesByAddress(
        any(),
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => StakeList(
        totalAmount: BigInt.zero,
        totalWeightedAmount: BigInt.zero,
        count: 0,
        list: const <StakeEntry>[],
      ),
    );
    when(() => mockStakeApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': primaryAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      }),
    );
    when(
      () => mockPillarApi.getAll(
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => PillarInfoList.fromJson(<String, dynamic>{
        'count': 0,
        'list': <dynamic>[],
      }),
    );
    when(
      () => mockPillarApi.getDelegatedPillar(any()),
    ).thenAnswer((_) async => null);
    when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': primaryAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      }),
    );
    when(() => mockPlasmaApi.get(any())).thenAnswer(
      (_) async => PlasmaInfo(
        currentPlasma: 84000,
        maxPlasma: 100000,
        qsrAmount: BigInt.from(4000000000),
      ),
    );
    when(
      () => mockPlasmaApi.getEntriesByAddress(
        any(),
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => FusionEntryList.fromJson(<String, dynamic>{
        'qsrAmount': '0',
        'count': 0,
        'list': <dynamic>[],
      }),
    );

    when(
      () => mockWeb3WalletService.sessions,
    ).thenReturn(ValueNotifier<List<SessionData>>(<SessionData>[]));
    when(
      () => mockWeb3WalletService.pairings,
    ).thenReturn(ValueNotifier<List<PairingInfo>>(<PairingInfo>[]));
    when(
      () => mockWeb3WalletService.emitAddressChangeEvent(any()),
    ).thenAnswer((_) async {});

    zenon = mockZenon;
    kSelectedAddress = primaryAddress;
    kDefaultAddressList = <String?>[primaryAddress, secondaryAddress];

    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    sl.registerSingleton<PlatformCapabilities>(
      const RuntimePlatformCapabilities.ios(),
    );
    if (sl.isRegistered<IWeb3WalletService>()) {
      await sl.unregister<IWeb3WalletService>();
    }
    sl.registerSingleton<IWeb3WalletService>(mockWeb3WalletService);

    balanceBloc = MultipleBalanceBloc(zenon: mockZenon)
      ..add(
        const MultipleBalanceFetch(
          addresses: <String>[primaryAddress, secondaryAddress],
        ),
      );
    latestBloc = LatestTransactionsBloc(zenon: mockZenon)
      ..add(InfiniteListRequested(address: Address.parse(primaryAddress)));
    pendingBloc = PendingTransactionsBloc(zenon: mockZenon)
      ..add(InfiniteListRequested(address: Address.parse(primaryAddress)));
    sendBloc = SendTransactionBloc();
    delegationStatsBloc = DelegationStatsBloc(zenon: mockZenon)
      ..add(FetchRequestData(address: Address.parse(primaryAddress)));
    plasmaStatsBloc = PlasmaStatsBloc(zenon: mockZenon)
      ..add(const InfiniteListRequested());
  });

  tearDown(() async {
    await balanceBloc.close();
    await latestBloc.close();
    await pendingBloc.close();
    await sendBloc.close();
    await delegationStatsBloc.close();
    await plasmaStatsBloc.close();
    await wsRestartController.close();
    zenon = previousZenon;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    if (sl.isRegistered<IWeb3WalletService>()) {
      await sl.unregister<IWeb3WalletService>();
    }
  });

  Future<void> pumpMobileShell(
    WidgetTester tester, {
    required Size viewport,
    int initialTabIndex = 0,
    MobileAuthService? authService,
    MobilePrivacyScreenService? privacyService,
    Future<void> Function(String text)? onShareText,
    VoidCallback? onLockPressed,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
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
            home: MobileAppShell(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              initialTabIndex: initialTabIndex,
              onLockPressed: onLockPressed ?? () {},
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
              mobileAuthService: authService ?? _FakeMobileAuthService(),
              mobilePrivacyScreenService:
                  privacyService ??
                  MobilePrivacyScreenService(
                    capabilities: const RuntimePlatformCapabilities.ios(),
                    applyNativeFlag: ({required bool enabled}) async {},
                  ),
              onShareText: onShareText,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  group('MobileAppShell phone viewport tests', () {
    for (final Size viewport in const <Size>[Size(390, 844), Size(412, 915)]) {
      testWidgets(
        'renders all 4 primary tabs and Earn segments with zero overflow at '
        '${viewport.width.toInt()}x${viewport.height.toInt()}',
        (WidgetTester tester) async {
          bool locked = false;
          String? sharedAddress;
          await pumpMobileShell(
            tester,
            viewport: viewport,
            onLockPressed: () => locked = true,
            onShareText: (String text) async => sharedAddress = text,
          );

          // Wallet tab: Syrius hero banner, balances, quick actions.
          expect(tester.takeException(), isNull);
          expect(find.text('125'), findsWidgets);
          expect(find.text('450'), findsWidgets);
          expect(
            find.byKey(const Key('mobile_quick_send_button')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('mobile_quick_receive_button')),
            findsOneWidget,
          );

          // Open Receive sheet and tap Share.
          await tester.tap(
            find.byKey(const Key('mobile_quick_receive_button')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.byKey(const Key('mobile_receive_share_button')),
          );
          await tester.pumpAndSettle();
          expect(sharedAddress, primaryAddress);
          Navigator.of(tester.element(find.byType(MobileReceiveSheet))).pop();
          await tester.pumpAndSettle();

          // Switch to Activity tab.
          await tester.tap(find.byKey(const Key('mobile_nav_activity')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Activity'), findsWidgets);

          // Switch to Earn tab and toggle Staking / Pillars / Plasma.
          await tester.tap(find.byKey(const Key('mobile_nav_earn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('mobile_open_stake_button')),
            findsOneWidget,
          );

          await tester.tap(find.text('Pillars'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Plasma'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('mobile_open_fuse_button')),
            findsOneWidget,
          );

          // Switch to Settings tab and verify mobile-only toggles.
          await tester.tap(find.byKey(const Key('mobile_nav_settings')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('mobile_settings_biometric_switch')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('mobile_settings_privacy_switch')),
            findsOneWidget,
          );
          expect(find.text('Launch at startup'), findsNothing);
          expect(find.text('Enable clipboard watcher'), findsNothing);

          // Lock button triggers callback.
          await tester.tap(find.byKey(const Key('mobile_shell_lock_button')));
          await tester.pump();
          expect(locked, isTrue);
        },
      );
    }

    testWidgets(
      'MobileSendScreen and MobileWalletConnectScreen render cleanly on '
      '390x844',
      (WidgetTester tester) async {
        await pumpMobileShell(tester, viewport: const Size(390, 844));

        // Open MobileSendScreen.
        await tester.tap(find.byKey(const Key('mobile_quick_send_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('mobile_send_recipient_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_send_amount_field')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(MobileSendScreen))).pop();
        await tester.pumpAndSettle();

        // Open MobileWalletConnectScreen from Settings.
        await tester.tap(find.byKey(const Key('mobile_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_settings_wallet_connect_tile')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('mobile_wc_uri_field')), findsOneWidget);
        expect(find.text('No active sessions'), findsOneWidget);
        Navigator.of(
          tester.element(find.byType(MobileWalletConnectScreen)),
        ).pop();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'MobileNodeManagementScreen renders remote wss nodes cleanly on 390x844',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockNodeManagementRepository repo =
            _MockNodeManagementRepository();
        when(repo.shuffleCommunityNodes).thenReturn(null);
        when(
          () => repo.getCurrentNode(fallback: any(named: 'fallback')),
        ).thenReturn('wss://my.hc1node.com:35998');
        when(
          repo.getAvailableNodes,
        ).thenReturn(<String>['wss://my.hc1node.com:35998']);
        when(repo.getClientChainId).thenReturn(1);
        when(repo.getAutoReceive).thenReturn(true);
        when(() => repo.isDefaultNode(any())).thenReturn(false);
        when(() => repo.isCommunityNode(any())).thenReturn(true);
        final NodeManagementBloc nodeBloc = NodeManagementBloc(
          checkChainIdMismatch: true,
          resetHtlcBlockHeightOnChange: false,
          repository: repo,
          shuffleCommunityNodes: false,
        );
        addTearDown(nodeBloc.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(bloc: nodeBloc),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('wss://my.hc1node.com:35998'), findsWidgets);
        expect(find.text('Embedded node'), findsNothing);
      },
    );

    testWidgets(
      'Onboarding AccessWalletScreen and WalletSuccessScreen render cleanly '
      'on 390x844 mobile viewport',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AccessWalletScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.text('Create wallet'), findsOneWidget);
        expect(find.text('Import wallet'), findsOneWidget);
        expect(find.text('Hardware wallet'), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const WalletSuccessScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.text("You're all set"), findsOneWidget);
      },
    );
  });
}
