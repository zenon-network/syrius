import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart' hide Address;
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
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

class _MockNodeManagementRepository extends Mock
    implements NodeManagementRepository {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockDelegationStatsBloc
    extends MockBloc<FetchEvent, FetchState<DelegationInfo>>
    implements DelegationStatsBloc {}

class _MockCancelStakeBloc extends MockBloc<CancelStakeEvent, CancelStakeState>
    implements CancelStakeBloc {}

class _MockDelegationBloc extends MockBloc<DelegationEvent, DelegationState>
    implements DelegationBloc {}

class _MockUndelegateBloc extends MockBloc<UndelegateEvent, UndelegateState>
    implements UndelegateBloc {}

class _MockFusePlasmaBloc extends MockBloc<FusePlasmaEvent, FusePlasmaState>
    implements FusePlasmaBloc {}

class _MockCancelPlasmaBloc
    extends MockBloc<CancelPlasmaEvent, CancelPlasmaState>
    implements CancelPlasmaBloc {}

class _MockAutoReceiveTxWorker extends MockCubit<AutoReceiveTxState>
    implements AutoReceiveTxWorker {}

class _InMemoryNotificationsRepo implements NotificationsRepository {
  final List<StoredWalletNotification> stored = <StoredWalletNotification>[];
  final StreamController<void> _changes = StreamController<void>.broadcast();
  int _nextKey = 0;

  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = kNotificationsEntriesLimit,
  }) async {
    if (maxEntries <= 0) {
      stored.clear();
    } else {
      stored.insert(
        0,
        StoredWalletNotification(
          key: _nextKey++,
          notification: notification,
        ),
      );
      if (stored.length > maxEntries) {
        stored.removeRange(maxEntries, stored.length);
      }
    }
    _changes.add(null);
  }

  @override
  Future<void> clearAllNotifications() async {
    stored.clear();
    _changes.add(null);
  }

  @override
  Future<void> deleteNotification(dynamic key) async {
    stored.removeWhere((StoredWalletNotification item) => item.key == key);
    _changes.add(null);
  }

  @override
  Future<List<StoredWalletNotification>> loadNotifications({
    int limit = kNotificationsResultLimit,
  }) async {
    return stored.take(limit).toList(growable: false);
  }

  @override
  Stream<void> watchChanges() => _changes.stream;
}

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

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
  bool available = true;
  bool enabled = false;
  String? enrolledPassword;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {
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
    enrolledPassword = password;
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
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late SharedPrefsService? previousSharedPrefs;
  late bool? previousAutoEraseEnabled;
  late double? previousAutoEraseLimit;
  late String? previousCurrentNode;
  late int? previousNodeChainId;

  setUpAll(() {
    registerFallbackValue(Address.parse(primaryAddress));
    registerFallbackValue(emptyHash);
    registerFallbackValue(Uri.parse('wc:test@2'));
    registerFallbackValue(BigInt.zero);
    registerFallbackValue(
      SendTransactionInitiateFromBlock(
        block: AccountBlockTemplate.send(
          Address.parse(primaryAddress),
          znnZts,
          BigInt.zero,
        ),
        fromAddress: primaryAddress,
        reasonForGeneratingPlasma: 'test',
      ),
    );
  });

  setUp(() async {
    previousZenon = zenon;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);
    previousSharedPrefs = sharedPrefsService;
    previousAutoEraseEnabled = kAutoEraseWalletEnabled;
    previousAutoEraseLimit = kAutoEraseWalletLimit;
    previousCurrentNode = kCurrentNode;
    previousNodeChainId = kNodeChainId;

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
    when(() => mockStakeApi.stake(any(), any())).thenReturn(
      AccountBlockTemplate.send(
        Address.parse(primaryAddress),
        znnZts,
        BigInt.from(1000000000),
      ),
    );
    when(mockStakeApi.collectReward).thenReturn(
      AccountBlockTemplate.send(
        Address.parse(primaryAddress),
        znnZts,
        BigInt.zero,
      ),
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
    when(mockPillarApi.collectReward).thenReturn(
      AccountBlockTemplate.send(
        Address.parse(primaryAddress),
        znnZts,
        BigInt.zero,
      ),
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
    sharedPrefsService = previousSharedPrefs;
    kAutoEraseWalletEnabled = previousAutoEraseEnabled;
    kAutoEraseWalletLimit = previousAutoEraseLimit;
    kCurrentNode = previousCurrentNode;
    kNodeChainId = previousNodeChainId;
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    if (sl.isRegistered<IWeb3WalletService>()) {
      await sl.unregister<IWeb3WalletService>();
    }
    if (sl.isRegistered<PowGeneratingStatusBloc>()) {
      await sl<PowGeneratingStatusBloc>().close();
      await sl.unregister<PowGeneratingStatusBloc>();
    }
  });

  Widget wrapWithShellProviders(
    Widget home, {
    MultipleBalanceBloc? balance,
    LatestTransactionsBloc? latest,
    PendingTransactionsBloc? pending,
    SendTransactionBloc? send,
    DelegationStatsBloc? delegationStats,
    PlasmaStatsBloc? plasmaStats,
  }) {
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
          BlocProvider<MultipleBalanceBloc>.value(
            value: balance ?? balanceBloc,
          ),
          BlocProvider<LatestTransactionsBloc>.value(
            value: latest ?? latestBloc,
          ),
          BlocProvider<PendingTransactionsBloc>.value(
            value: pending ?? pendingBloc,
          ),
          BlocProvider<SendTransactionBloc>.value(value: send ?? sendBloc),
          BlocProvider<DelegationStatsBloc>.value(
            value: delegationStats ?? delegationStatsBloc,
          ),
          BlocProvider<PlasmaStatsBloc>.value(
            value: plasmaStats ?? plasmaStatsBloc,
          ),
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

  Future<void> pumpMobileShell(
    WidgetTester tester, {
    required Size viewport,
    FakeViewPadding? viewPadding,
    int initialTabIndex = 0,
    MobileAuthService? authService,
    MobilePrivacyScreenService? privacyService,
    Future<void> Function(String text)? onShareText,
    VoidCallback? onLockPressed,
    Future<void> Function()? onRefreshRequested,
    MultipleBalanceBloc? balance,
    LatestTransactionsBloc? latest,
    PendingTransactionsBloc? pending,
    DelegationStatsBloc? delegationStats,
    Future<List<WalletFileEntry>> Function()? listWalletFiles,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    if (viewPadding != null) {
      tester.view.padding = viewPadding;
      tester.view.viewPadding = viewPadding;
    }
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithShellProviders(
        MobileAppShell(
          network: WalletNetwork.zenon(rpcUrl: 'wss://my.hc1node.com:35998'),
          initialTabIndex: initialTabIndex,
          onLockPressed: onLockPressed ?? () {},
          onRefreshRequested: onRefreshRequested ?? () async {},
          onChangeAutoLockTime: () async {},
          mobileAuthService: authService ?? _FakeMobileAuthService(),
          mobilePrivacyScreenService:
              privacyService ??
              MobilePrivacyScreenService(
                capabilities: const RuntimePlatformCapabilities.ios(),
                applyNativeFlag: ({required bool enabled}) async {},
              ),
          onShareText: onShareText,
          listWalletFiles:
              listWalletFiles ?? () async => const <WalletFileEntry>[],
        ),
        balance: balance,
        latest: latest,
        pending: pending,
        delegationStats: delegationStats,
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
          expect(
            find.byKey(const Key('mobile_settings_auto_erase_switch')),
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

    for (final ({String name, Size viewport, FakeViewPadding padding}) profile
        in const <({String name, Size viewport, FakeViewPadding padding})>[
          (
            name: 'iPhone 17 (393x852, top 59 / bottom 34)',
            viewport: Size(393, 852),
            padding: FakeViewPadding(top: 59, bottom: 34),
          ),
          (
            name: 'iPhone SE (375x667)',
            viewport: Size(375, 667),
            padding: FakeViewPadding.zero,
          ),
        ]) {
      testWidgets(
        'zero Flutter/RenderFlex overflow across all tabs, sheets, and forms '
        'on ${profile.name}',
        (WidgetTester tester) async {
          // Populate rich long content (long ZTS token, pending tx, activity
          // tx, expired stake, long pillar name, revocable plasma) to stress
          // narrow phone widths and SafeArea insets.
          final Token longToken = Token.fromJson(<String, dynamic>{
            'name': 'SuperLongZenonEcosystemGovernanceToken',
            'symbol': 'LONGZTS',
            'domain': 'long.example',
            'totalSupply': '999999999999999',
            'decimals': 8,
            'owner': primaryAddress,
            'tokenStandard': TokenStandard.fromBytes(<int>[
              1,
              2,
              3,
              4,
              5,
              6,
              7,
              8,
              9,
              10,
            ]).toString(),
            'maxSupply': '999999999999999',
            'isBurnable': true,
            'isMintable': true,
            'isUtility': true,
          });
          when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer((
            Invocation inv,
          ) async {
            final Address addr = inv.positionalArguments.first as Address;
            return AccountInfo(
              address: addr.toString(),
              blockCount: 12,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(12345678901234),
                ),
                BalanceInfoListItem(
                  token: kQsrCoin,
                  balance: BigInt.from(98765432109876),
                ),
                BalanceInfoListItem(
                  token: longToken,
                  balance: BigInt.from(55555555555555),
                ),
              ],
            );
          });
          final AccountBlock sampleBlock = AccountBlock.fromJson(
            <String, dynamic>{
              'version': 1,
              'chainIdentifier': 1,
              'blockType': BlockTypeEnum.userSend.index,
              'hash': emptyHash.toString(),
              'previousHash': emptyHash.toString(),
              'height': 1,
              'momentumAcknowledged': <String, dynamic>{
                'hash': emptyHash.toString(),
                'height': 100,
              },
              'address': primaryAddress,
              'toAddress': secondaryAddress,
              'amount': '987654321000',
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
              'confirmationDetail': <String, dynamic>{
                'numConfirmations': 5,
                'momentumHeight': 105,
                'momentumHash': emptyHash.toString(),
                'momentumTimestamp': 1700000100,
              },
            },
          );
          when(
            () => mockLedgerApi.getAccountBlocksByPage(
              any(),
              pageIndex: any(named: 'pageIndex'),
              pageSize: any(named: 'pageSize'),
            ),
          ).thenAnswer(
            (_) async =>
                AccountBlockList(count: 1, list: <AccountBlock>[sampleBlock]),
          );
          when(
            () => mockLedgerApi.getUnreceivedBlocksByAddress(
              any(),
              pageIndex: any(named: 'pageIndex'),
              pageSize: any(named: 'pageSize'),
            ),
          ).thenAnswer(
            (_) async =>
                AccountBlockList(count: 1, list: <AccountBlock>[sampleBlock]),
          );
          when(
            () => mockStakeApi.getEntriesByAddress(
              any(),
              pageIndex: any(named: 'pageIndex'),
              pageSize: any(named: 'pageSize'),
            ),
          ).thenAnswer(
            (_) async => StakeList(
              totalAmount: BigInt.from(5000000000),
              totalWeightedAmount: BigInt.from(5000000000),
              count: 1,
              list: <StakeEntry>[
                StakeEntry(
                  amount: BigInt.from(5000000000),
                  weightedAmount: BigInt.from(5000000000),
                  startTimestamp: 1600000000,
                  expirationTimestamp: 1602592000,
                  address: Address.parse(primaryAddress),
                  id: emptyHash,
                ),
              ],
            ),
          );
          when(() => mockStakeApi.getUncollectedReward(any())).thenAnswer(
            (_) async => UncollectedReward.fromJson(const <String, dynamic>{
              'address': primaryAddress,
              'znnAmount': '0',
              'qsrAmount': '2500000000',
            }),
          );
          when(
            () => mockPillarApi.getAll(
              pageIndex: any(named: 'pageIndex'),
              pageSize: any(named: 'pageSize'),
            ),
          ).thenAnswer(
            (_) async => PillarInfoList.fromJson(<String, dynamic>{
              'count': 1,
              'list': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'VeryLongZenonCommunityValidatorPillarName',
                  'rank': 0,
                  'type': 1,
                  'ownerAddress': primaryAddress,
                  'producerAddress': secondaryAddress,
                  'withdrawAddress': primaryAddress,
                  'giveMomentumRewardPercentage': 50,
                  'giveDelegateRewardPercentage': 80,
                  'isRevocable': true,
                  'revokeCooldown': 0,
                  'revokeTimestamp': 0,
                  'currentStats': <String, dynamic>{
                    'producedMomentums': 10,
                    'expectedMomentums': 10,
                  },
                  'weight': '12345600000000',
                },
              ],
            }),
          );
          when(() => mockPillarApi.getDelegatedPillar(any())).thenAnswer(
            (_) async => DelegationInfo.fromJson(const <String, dynamic>{
              'name': 'VeryLongZenonCommunityValidatorPillarName',
              'status': 1,
              'weight': '12345600000000',
            }),
          );
          when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
            (_) async => UncollectedReward.fromJson(const <String, dynamic>{
              'address': primaryAddress,
              'znnAmount': '1200000000',
              'qsrAmount': '0',
            }),
          );
          when(
            () => mockPlasmaApi.getEntriesByAddress(
              any(),
              pageIndex: any(named: 'pageIndex'),
              pageSize: any(named: 'pageSize'),
            ),
          ).thenAnswer(
            (_) async => FusionEntryList.fromJson(<String, dynamic>{
              'qsrAmount': '4000000000',
              'count': 1,
              'list': <Map<String, dynamic>>[
                <String, dynamic>{
                  'qsrAmount': '4000000000',
                  'beneficiary': primaryAddress,
                  'expirationHeight': 10,
                  'id': emptyHash.toString(),
                },
              ],
            }),
          );

          // Use mock BLoCs for the rich viewport snapshot to avoid creating
          // throttled BLoC timers inside FakeAsync.
          final _MockMultipleBalanceBloc richBalanceBloc =
              _MockMultipleBalanceBloc();
          final MultipleBalanceState richBalanceState = MultipleBalanceState(
            status: MultipleBalanceStatus.success,
            data: <String, AccountInfo>{
              primaryAddress: AccountInfo(
                address: primaryAddress,
                blockCount: 12,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(12345678901234),
                  ),
                  BalanceInfoListItem(
                    token: kQsrCoin,
                    balance: BigInt.from(98765432109876),
                  ),
                  BalanceInfoListItem(
                    token: longToken,
                    balance: BigInt.from(55555555555555),
                  ),
                ],
              ),
            },
          );
          when(() => richBalanceBloc.state).thenReturn(richBalanceState);
          whenListen(
            richBalanceBloc,
            const Stream<MultipleBalanceState>.empty(),
            initialState: richBalanceState,
          );

          final _MockLatestTransactionsBloc richLatestBloc =
              _MockLatestTransactionsBloc();
          final InfiniteListState<AccountBlock> richTxState =
              InfiniteListState<AccountBlock>(
                status: InfiniteListStatus.success,
                data: <AccountBlock>[sampleBlock],
                hasReachedMax: true,
              );
          when(() => richLatestBloc.state).thenReturn(richTxState);
          whenListen(
            richLatestBloc,
            const Stream<InfiniteListState<AccountBlock>>.empty(),
            initialState: richTxState,
          );

          final _MockPendingTransactionsBloc richPendingBloc =
              _MockPendingTransactionsBloc();
          when(() => richPendingBloc.state).thenReturn(richTxState);
          whenListen(
            richPendingBloc,
            const Stream<InfiniteListState<AccountBlock>>.empty(),
            initialState: richTxState,
          );

          final _MockDelegationStatsBloc richDelegationStatsBloc =
              _MockDelegationStatsBloc();
          final FetchPopulated<DelegationInfo> richDelState =
              FetchPopulated<DelegationInfo>(
                data: DelegationInfo.fromJson(const <String, dynamic>{
                  'name': 'VeryLongZenonCommunityValidatorPillarName',
                  'status': 1,
                  'weight': '12345600000000',
                }),
              );
          when(() => richDelegationStatsBloc.state).thenReturn(richDelState);
          whenListen(
            richDelegationStatsBloc,
            const Stream<FetchState<DelegationInfo>>.empty(),
            initialState: richDelState,
          );

          await pumpMobileShell(
            tester,
            viewport: profile.viewport,
            viewPadding: profile.padding,
            balance: richBalanceBloc,
            latest: richLatestBloc,
            pending: richPendingBloc,
            delegationStats: richDelegationStatsBloc,
          );
          await tester.pumpAndSettle();

          // Wallet tab: open address switcher sheet.
          await tester.tap(
            find.byKey(const Key('mobile_address_switcher_pill')),
          );
          await tester.pumpAndSettle();
          Navigator.of(tester.element(find.text('Select address'))).pop();
          await tester.pumpAndSettle();

          // Wallet tab: open Receive sheet.
          await tester.tap(
            find.byKey(const Key('mobile_quick_receive_button')),
          );
          await tester.pumpAndSettle();
          Navigator.of(tester.element(find.byType(MobileReceiveSheet))).pop();
          await tester.pumpAndSettle();

          // Wallet tab: open Send screen & simulate on-screen keyboard.
          await tester.tap(find.byKey(const Key('mobile_quick_send_button')));
          await tester.pumpAndSettle();
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
          Navigator.of(tester.element(find.byType(MobileSendScreen))).pop();
          await tester.pumpAndSettle();

          // Activity tab + Transaction details sheet.
          await tester.tap(find.byKey(const Key('mobile_nav_activity')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Activity tab');
          await tester.tap(find.text('Staked').last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Activity details');
          Navigator.of(tester.element(find.text('Transaction details'))).pop();
          await tester.pumpAndSettle();

          // Earn tab: Staking + create stake drawer, Pillars, Plasma + fuse.
          await tester.tap(find.byKey(const Key('mobile_nav_earn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Earn Staking');
          await tester.tap(find.byKey(const Key('mobile_open_stake_button')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Create Stake form');

          await tester.tap(find.text('Pillars'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Earn Pillars');

          await tester.tap(find.text('Plasma'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Earn Plasma');
          await tester.tap(find.byKey(const Key('mobile_open_fuse_button')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Fuse Plasma form');

          // Settings tab + WalletConnect screen.
          await tester.tap(find.byKey(const Key('mobile_nav_settings')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Settings tab');
          await tester.tap(
            find.byKey(const Key('mobile_settings_wallet_connect_tile')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'WalletConnect');
          Navigator.of(
            tester.element(find.byType(MobileWalletConnectScreen)),
          ).pop();
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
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
        when(repo.isWebSocketConnected).thenReturn(true);
        when(() => repo.isConnectedToNode(any())).thenReturn(true);
        when(repo.waitForPendingEmbeddedStop).thenAnswer((_) async => true);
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
        expect(find.text('Your wallet is ready'), findsOneWidget);
      },
    );
  });

  group('H5 Earn tab safety', () {
    testWidgets(
      'shows stake confirmation dialog with amount/duration/lockup before '
      'submitting and disables buttons while PoW is generating',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final PowGeneratingStatusBloc powBloc = PowGeneratingStatusBloc();
        sl.registerSingleton<PowGeneratingStatusBloc>(powBloc);

        final _MockSendTransactionBloc mockSend = _MockSendTransactionBloc();
        when(() => mockSend.state).thenReturn(const SendTransactionState());
        whenListen(
          mockSend,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        await tester.pumpWidget(
          wrapWithShellProviders(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
              ),
            ),
            send: mockSend,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('mobile_open_stake_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_stake_amount_field')),
          '10',
        );
        await tester.pumpAndSettle();

        // Tap Create Stake -> confirmation dialog must appear.
        await tester.tap(
          find.byKey(const Key('mobile_staking_create_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Confirm stake'), findsOneWidget);
        expect(find.textContaining('10 ZNN'), findsOneWidget);
        expect(find.textContaining('6 months'), findsOneWidget);
        expect(find.textContaining('locked until'), findsOneWidget);

        // Dismiss with No -> must NOT dispatch SendTransactionBloc.
        await tester.tap(find.text('No'));
        await tester.pumpAndSettle();
        verifyNever(() => mockSend.add(any()));

        // Re-open dialog and confirm with Yes -> dispatches stake block.
        await tester.tap(
          find.byKey(const Key('mobile_staking_create_submit_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes'));
        await tester.pumpAndSettle();
        verify(() => mockSend.add(any())).called(1);

        // Start PoW generation -> submit button must be disabled.
        powBloc.add(const PowGeneratingStatusChanged(PowStatus.generating));
        await tester.pumpAndSettle();
        final SyriusGradientButton stakeBtn = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('mobile_staking_create_submit_button')),
            );
        expect(stakeBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'CancelStakeBloc refreshes stakes on Done and surfaces Failure via '
      'SnackBar',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int stakeFetchCount = 0;
        when(
          () => mockStakeApi.getEntriesByAddress(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) async {
          stakeFetchCount++;
          return StakeList(
            totalAmount: BigInt.from(1000000000),
            totalWeightedAmount: BigInt.from(1000000000),
            count: 1,
            list: <StakeEntry>[
              StakeEntry(
                amount: BigInt.from(1000000000),
                weightedAmount: BigInt.from(1000000000),
                startTimestamp: 1600000000,
                expirationTimestamp: 1602592000,
                address: Address.parse(primaryAddress),
                id: emptyHash,
              ),
            ],
          );
        });

        final StreamController<CancelStakeState> cancelController =
            StreamController<CancelStakeState>.broadcast();
        addTearDown(cancelController.close);
        final _MockCancelStakeBloc mockCancelStake = _MockCancelStakeBloc();
        when(
          () => mockCancelStake.state,
        ).thenReturn(const CancelStakeInitial());
        whenListen(
          mockCancelStake,
          cancelController.stream,
          initialState: const CancelStakeInitial(),
        );

        await tester.pumpWidget(
          wrapWithShellProviders(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                cancelStakeBloc: mockCancelStake,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final int initialFetchCount = stakeFetchCount;

        // While CancelStakeLoading, Cancel button is disabled.
        cancelController.add(const CancelStakeLoading());
        await tester.pump();
        await tester.pump();
        final SyriusPillButton cancelBtnLoading = tester
            .widget<SyriusPillButton>(
              find.byKey(Key('mobile_cancel_stake_$emptyHash')),
            );
        expect(cancelBtnLoading.onPressed, isNull);

        // Emitting CancelStakeDone triggers a StakesBloc refresh.
        cancelController.add(const CancelStakeDone());
        await tester.pumpAndSettle();
        expect(stakeFetchCount, greaterThan(initialFetchCount));

        // Emitting CancelStakeFailure shows SnackBar error.
        final CancelStakeFailure failure = CancelStakeFailure(
          exception: SyriusException('Stake cancellation rejected'),
        );
        cancelController.add(failure);
        await tester.pumpAndSettle();
        expect(find.text('Stake cancellation rejected'), findsOneWidget);
      },
    );

    testWidgets(
      'surfaces DelegationFailure, UndelegateFailure, FusePlasmaFailure, and '
      'CancelPlasmaFailure via SnackBars and disables buttons while loading',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        when(
          () => mockPillarApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => PillarInfoList.fromJson(<String, dynamic>{
            'count': 1,
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'AlphaPillar',
                'rank': 0,
                'type': 1,
                'ownerAddress': primaryAddress,
                'producerAddress': secondaryAddress,
                'withdrawAddress': primaryAddress,
                'giveMomentumRewardPercentage': 50,
                'giveDelegateRewardPercentage': 75,
                'isRevocable': true,
                'revokeCooldown': 0,
                'revokeTimestamp': 0,
                'currentStats': <String, dynamic>{
                  'producedMomentums': 10,
                  'expectedMomentums': 10,
                },
                'weight': '50000000000',
              },
            ],
          }),
        );

        final StreamController<DelegationState> delCtrl =
            StreamController<DelegationState>.broadcast();
        final StreamController<UndelegateState> undelCtrl =
            StreamController<UndelegateState>.broadcast();
        final StreamController<FusePlasmaState> fuseCtrl =
            StreamController<FusePlasmaState>.broadcast();
        final StreamController<CancelPlasmaState> cancelPlasmaCtrl =
            StreamController<CancelPlasmaState>.broadcast();
        addTearDown(() async {
          await delCtrl.close();
          await undelCtrl.close();
          await fuseCtrl.close();
          await cancelPlasmaCtrl.close();
        });

        final _MockDelegationBloc mockDel = _MockDelegationBloc();
        final _MockUndelegateBloc mockUndel = _MockUndelegateBloc();
        final _MockFusePlasmaBloc mockFuse = _MockFusePlasmaBloc();
        final _MockCancelPlasmaBloc mockCancelPlasma = _MockCancelPlasmaBloc();

        when(() => mockDel.state).thenReturn(const DelegationInitial());
        whenListen(
          mockDel,
          delCtrl.stream,
          initialState: const DelegationInitial(),
        );
        when(() => mockUndel.state).thenReturn(const UndelegateInitial());
        whenListen(
          mockUndel,
          undelCtrl.stream,
          initialState: const UndelegateInitial(),
        );
        when(() => mockFuse.state).thenReturn(const FusePlasmaInitial());
        whenListen(
          mockFuse,
          fuseCtrl.stream,
          initialState: const FusePlasmaInitial(),
        );
        when(
          () => mockCancelPlasma.state,
        ).thenReturn(const CancelPlasmaInitial());
        whenListen(
          mockCancelPlasma,
          cancelPlasmaCtrl.stream,
          initialState: const CancelPlasmaInitial(),
        );

        await tester.pumpWidget(
          wrapWithShellProviders(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                initialSection: MobileEarnSection.pillars,
                delegationBloc: mockDel,
                undelegateBloc: mockUndel,
                fusePlasmaBloc: mockFuse,
                cancelPlasmaBloc: mockCancelPlasma,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Loading disables delegate button.
        delCtrl.add(const DelegationLoading());
        await tester.pump();
        await tester.pump();
        final SyriusPillButton delegateBtn = tester.widget<SyriusPillButton>(
          find.byKey(const Key('mobile_delegate_pillar_AlphaPillar')),
        );
        expect(delegateBtn.onPressed, isNull);

        // Failure surfaces SnackBar.
        final DelegationFailure delFail = DelegationFailure(
          exception: SyriusException('Delegation failed'),
        );
        delCtrl.add(delFail);
        await tester.pumpAndSettle();
        expect(find.text('Delegation failed'), findsOneWidget);

        final UndelegateFailure undelFail = UndelegateFailure(
          exception: SyriusException('Undelegate failed'),
        );
        undelCtrl.add(undelFail);
        await tester.pumpAndSettle();
        expect(find.text('Undelegate failed'), findsOneWidget);

        // Switch to Plasma segment and verify fuse/cancel failures surface.
        await tester.tap(find.text('Plasma'));
        await tester.pumpAndSettle();

        final FusePlasmaFailure fuseFail = FusePlasmaFailure(
          exception: SyriusException('Fuse plasma failed'),
        );
        fuseCtrl.add(fuseFail);
        await tester.pumpAndSettle();
        expect(find.text('Fuse plasma failed'), findsOneWidget);

        final CancelPlasmaFailure cancelFail = CancelPlasmaFailure(
          exception: SyriusException('Cancel plasma failed'),
        );
        cancelPlasmaCtrl.add(cancelFail);
        await tester.pumpAndSettle();
        expect(find.text('Cancel plasma failed'), findsOneWidget);
      },
    );
  });

  group('M4 + M5 + L1-L3 tab, settings, and node polish', () {
    testWidgets(
      'MobileWalletTab refreshes Activity, Delegation, and Plasma stats when '
      'switching active address',
      (WidgetTester tester) async {
        await pumpMobileShell(tester, viewport: const Size(393, 852));

        clearInteractions(mockLedgerApi);
        clearInteractions(mockPillarApi);
        clearInteractions(mockPlasmaApi);

        await tester.tap(find.byKey(const Key('mobile_address_switcher_pill')));
        await tester.pumpAndSettle();

        // Pick secondary address from the switcher sheet.
        await tester.tap(find.textContaining('z1qxemd').last);
        await tester.pumpAndSettle();

        expect(kSelectedAddress, secondaryAddress);
        final Address expectedAddr = Address.parse(secondaryAddress);
        verify(
          () => mockLedgerApi.getAccountBlocksByPage(
            expectedAddr,
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).called(greaterThanOrEqualTo(1));
        verify(
          () => mockLedgerApi.getUnreceivedBlocksByAddress(
            expectedAddr,
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).called(greaterThanOrEqualTo(1));
        verify(() => mockPillarApi.getDelegatedPillar(expectedAddr)).called(1);
        verify(() => mockPlasmaApi.get(any())).called(greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      'MobileSettingsTab Auto-Erase toggle persists desktop keys and biometric '
      'switch resyncs after returning from Change Wallet Password',
      (WidgetTester tester) async {
        final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
        sharedPrefsService = fakePrefs;
        kAutoEraseWalletEnabled = true;
        kAutoEraseWalletLimit = 5;

        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..available = true
          ..enabled = true;

        await pumpMobileShell(
          tester,
          viewport: const Size(393, 852),
          initialTabIndex: 3,
          authService: authService,
        );
        await tester.pumpAndSettle();

        // All settings switches must inherit AppTheme.switchTheme's contrasting
        // thumb color instead of overriding activeThumbColor with track green.
        for (final SwitchListTile tile in tester.widgetList<SwitchListTile>(
          find.byType(SwitchListTile),
        )) {
          expect(tile.activeThumbColor, isNull);
        }

        // Auto-erase starts ON (5 attempts) and toggles OFF without writing 0
        // to kAutoEraseNumAttemptsKey.
        final Finder autoEraseFinder = find.byKey(
          const Key('mobile_settings_auto_erase_switch'),
        );
        expect(tester.widget<SwitchListTile>(autoEraseFinder).value, isTrue);
        await tester.tap(autoEraseFinder);
        await tester.pumpAndSettle();

        expect(tester.widget<SwitchListTile>(autoEraseFinder).value, isFalse);
        expect(kAutoEraseWalletEnabled, isFalse);
        expect(fakePrefs.store[kAutoEraseEnabledKey], isFalse);
        expect(fakePrefs.store[kAutoEraseNumAttemptsKey], 5.0);

        // Biometric switch starts ON.
        final Finder bioFinder = find.byKey(
          const Key('mobile_settings_biometric_switch'),
        );
        expect(tester.widget<SwitchListTile>(bioFinder).value, isTrue);

        // Navigate to Change Wallet Password, simulate credential cleared on
        // password change, and pop back -> switch resyncs to OFF.
        await tester.scrollUntilVisible(
          find.byKey(const Key('mobile_settings_change_password_tile')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
          find.byKey(const Key('mobile_settings_change_password_tile')),
        );
        await tester.pumpAndSettle();
        await authService.clearStoredCredential();
        Navigator.of(
          tester.element(find.byType(MobileChangePasswordScreen)),
        ).pop();
        await tester.pumpAndSettle();

        expect(tester.widget<SwitchListTile>(bioFinder).value, isFalse);
      },
    );

    testWidgets(
      'MobileSettingsTab biometric password prompt closes cleanly when '
      'cancelled, dismissed, or confirmed',
      (WidgetTester tester) async {
        sharedPrefsService = _FakeSharedPrefsService();
        final _FakeMobileAuthService authService = _FakeMobileAuthService();

        await pumpMobileShell(
          tester,
          viewport: const Size(393, 852),
          initialTabIndex: 3,
          authService: authService,
        );
        await tester.pumpAndSettle();

        final Finder bioFinder = find.byKey(
          const Key('mobile_settings_biometric_switch'),
        );
        final Finder dialogFinder = find.byType(AlertDialog);
        final Finder fieldFinder = find.descendant(
          of: dialogFinder,
          matching: find.byType(TextField),
        );

        Future<void> openPromptAndType(String password) async {
          await tester.ensureVisible(bioFinder);
          await tester.pumpAndSettle();
          await tester.tap(bioFinder);
          await tester.pumpAndSettle();
          expect(dialogFinder, findsOneWidget);
          await tester.enterText(fieldFinder, password);
          await tester.pump();
        }

        // The password field stays mounted while the dialog animates out, so
        // settling after each close surfaces any use of a disposed controller.
        Future<void> expectPromptClosedCleanly() async {
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(dialogFinder, findsNothing);
        }

        await openPromptAndType('cancelled-pass');
        await tester.tap(
          find.descendant(of: dialogFinder, matching: find.text('Cancel')),
        );
        await expectPromptClosedCleanly();

        await openPromptAndType('dismissed-pass');
        await tester.tapAt(const Offset(5, 5));
        await expectPromptClosedCleanly();

        expect(authService.enrolledPassword, isNull);
        expect(tester.widget<SwitchListTile>(bioFinder).value, isFalse);

        await openPromptAndType('confirmed-pass');
        await tester.tap(
          find.descendant(of: dialogFinder, matching: find.text('Confirm')),
        );
        await expectPromptClosedCleanly();

        expect(authService.enrolledPassword, 'confirmed-pass');
        expect(tester.widget<SwitchListTile>(bioFinder).value, isTrue);
      },
    );

    testWidgets(
      'MobileNodeManagementScreen rejects ws:// URLs, preserves custom input '
      'across errors, and does not stack chain ID mismatch dialogs',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StreamController<NodeManagementState> stateCtrl =
            StreamController<NodeManagementState>.broadcast();
        addTearDown(stateCtrl.close);
        final _MockNodeManagementBloc mockNodeBloc = _MockNodeManagementBloc();
        const NodeManagementState baseState = NodeManagementState(
          nodes: <String>['wss://my.hc1node.com:35998'],
          selectedNode: 'wss://my.hc1node.com:35998',
          confirmedNode: 'wss://my.hc1node.com:35998',
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
        );
        when(() => mockNodeBloc.state).thenReturn(baseState);
        whenListen(mockNodeBloc, stateCtrl.stream, initialState: baseState);
        when(() => mockNodeBloc.isDefaultNode(any())).thenReturn(false);
        when(() => mockNodeBloc.isCommunityNode(any())).thenReturn(true);

        String? switchedNode;
        int? switchedChainId;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(
              bloc: mockNodeBloc,
              onNodeChanged: (String node, int chainId) {
                switchedNode = node;
                switchedChainId = chainId;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter insecure ws:// URL -> clear error shown and Add disabled.
        await tester.enterText(
          find.byKey(const Key('mobile_add_node_field')),
          'ws://insecure.node:35998',
        );
        await tester.pumpAndSettle();
        expect(find.text('Node URL must use wss://'), findsOneWidget);
        expect(
          tester
              .widget<SyriusPillButton>(
                find.byKey(const Key('mobile_add_node_button')),
              )
              .onPressed,
          isNull,
        );

        // Enter valid wss:// URL -> Add enabled; state rebuild without
        // nodeAddedNonce increment preserves input text!
        await tester.enterText(
          find.byKey(const Key('mobile_add_node_field')),
          'wss://custom.node:35998',
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SyriusPillButton>(
                find.byKey(const Key('mobile_add_node_button')),
              )
              .onPressed,
          isNotNull,
        );

        final NodeManagementState addingState = baseState.copyWith(
          isAddingNode: true,
        );
        when(() => mockNodeBloc.state).thenReturn(addingState);
        stateCtrl.add(addingState);
        await tester.pump();
        final NodeManagementState failedAddState = baseState.copyWith(
          isAddingNode: false,
        );
        when(() => mockNodeBloc.state).thenReturn(failedAddState);
        stateCtrl.add(failedAddState);
        await tester.pump();

        final TextField addField = tester.widget<TextField>(
          find.byKey(const Key('mobile_add_node_field')),
        );
        expect(addField.controller?.text, 'wss://custom.node:35998');

        // Confirming a node fires onNodeChanged callback cleanly.
        final NodeManagementState confirmedState = baseState.copyWith(
          confirmedNode: 'wss://custom.node:35998',
          selectedNode: 'wss://custom.node:35998',
          connectedNodeChainId: 2,
          nodeConfirmedNonce: 1,
        );
        when(() => mockNodeBloc.state).thenReturn(confirmedState);
        stateCtrl.add(confirmedState);
        await tester.pump();
        expect(switchedNode, 'wss://custom.node:35998');
        expect(switchedChainId, 2);

        // Emit chain ID mismatch prompt, then re-emit state with same prompt ->
        // exactly ONE mismatch dialog must be opened (never stacked).
        const NodeChainIdMismatchPrompt prompt = NodeChainIdMismatchPrompt(
          node: 'wss://testnet.node:35998',
          previousNode: 'wss://custom.node:35998',
          nodeChainId: 3,
          clientChainId: 1,
          successTitle: 'Connected',
          successDetails: 'Connected',
        );
        final NodeManagementState mismatchState1 = confirmedState.copyWith(
          pendingChainIdMismatch: prompt,
          isConfirmingNode: true,
        );
        when(() => mockNodeBloc.state).thenReturn(mismatchState1);
        stateCtrl.add(mismatchState1);
        await tester.pumpAndSettle();

        final NodeManagementState mismatchState2 = mismatchState1.copyWith(
          isConfirmingNode: false,
        );
        when(() => mockNodeBloc.state).thenReturn(mismatchState2);
        stateCtrl.add(mismatchState2);
        await tester.pumpAndSettle();

        expect(find.text('Chain identifier mismatch'), findsOneWidget);
      },
    );

    testWidgets(
      'MobileAppShell syncs active WalletNetwork and triggers refresh when '
      'returning from MobileNodeManagementScreen after a node switch',
      (WidgetTester tester) async {
        sharedPrefsService = _FakeSharedPrefsService();
        kCurrentNode = 'wss://my.hc1node.com:35998';
        kNodeChainId = 1;
        int refreshCount = 0;

        await pumpMobileShell(
          tester,
          viewport: const Size(393, 852),
          initialTabIndex: 3,
          onRefreshRequested: () async {
            refreshCount++;
          },
        );
        await tester.pumpAndSettle();

        expect(find.text('wss://my.hc1node.com:35998'), findsOneWidget);
        expect(find.text('Zenon Alphanet'), findsOneWidget);

        // Open Node Management from Settings, simulate a node + chainId switch,
        // and pop back to MobileAppShell.
        await tester.tap(find.byKey(const Key('mobile_settings_node_tile')));
        await tester.pumpAndSettle();

        kCurrentNode = 'wss://switched.node:35998';
        kNodeChainId = 2;
        Navigator.of(
          tester.element(find.byType(MobileNodeManagementScreen)),
        ).pop();
        await tester.pumpAndSettle();

        expect(find.text('wss://switched.node:35998'), findsOneWidget);
        expect(find.text('Zenon Network (Chain 2)'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('zenon:2'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('zenon:2'), findsOneWidget);
        expect(refreshCount, 1);
      },
    );

    testWidgets(
      'MobileAppShell renders floating notification banner, unread bell dot, '
      'and notifications bottom sheet on 390x844 viewport',
      (WidgetTester tester) async {
        final _InMemoryNotificationsRepo repo = _InMemoryNotificationsRepo();
        final NotificationsBloc notificationsBloc = NotificationsBloc(
          repository: repo,
          isDesktopPlatformCheck: () => false,
        );
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(notificationsBloc);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await notificationsBloc.close();
        });

        await pumpMobileShell(tester, viewport: const Size(390, 844));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_shell_notifications_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_shell_notifications_unread_dot')),
          findsNothing,
        );

        await notificationsBloc.addErrorNotification(
          StateError('Node unreachable'),
          'Send transaction',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('mobile_notification_banner')),
          findsOneWidget,
        );
        expect(find.text('Send transaction'), findsOneWidget);
        expect(
          find.byKey(const Key('mobile_shell_notifications_unread_dot')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('mobile_shell_notifications_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('mobile_notifications_sheet')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile_notifications_sheet')),
            matching: find.text('Send transaction'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_shell_notifications_unread_dot')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'MobileAppShell top bar surfaces Chain ID mismatch warning when '
      'connected node chain differs from client chain',
      (WidgetTester tester) async {
        final NodeConnectionSnapshot prev =
            NodeUtils.connectionStateListenable.value;
        final int prevClientChainId = getChainIdentifier();
        setChainIdentifier();
        NodeUtils.setCurrentNodeAndChainId(
          'wss://testnet.node:35998',
          connectedNodeChainId: 3,
        );
        addTearDown(() {
          setChainIdentifier(chainIdentifier: prevClientChainId);
          NodeUtils.setCurrentNodeAndChainId(
            prev.currentNode,
            connectedNodeChainId: prev.connectedNodeChainId,
          );
          NodeUtils.notifyNodeStateChanged();
        });

        await pumpMobileShell(tester, viewport: const Size(390, 844));
        await tester.pumpAndSettle();

        expect(find.text('Chain 3 · Client 1'), findsOneWidget);
      },
    );

    testWidgets(
      'MobileWalletTab and MobileActivityTab expose manual Receive buttons '
      'and sync All Addresses filter with ShellNavigationController',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        sharedPrefsService = _FakeSharedPrefsService()
          ..store[kAutoReceiveKey] = false;
        final _MockAutoReceiveTxWorker worker = _MockAutoReceiveTxWorker();
        final List<Hash> receivedHashes = <Hash>[];
        when(() => worker.running).thenReturn(false);
        when(() => worker.state).thenReturn(const AutoReceiveTxState());
        whenListen(worker, const Stream<AutoReceiveTxState>.empty());
        when(() => worker.autoReceiveTransactionHash(any())).thenAnswer((
          Invocation inv,
        ) async {
          receivedHashes.add(inv.positionalArguments.first as Hash);
          return null;
        });
        when(worker.clearPool).thenReturn(null);
        when(worker.autoReceive).thenAnswer((_) async {});
        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        sl.registerSingleton<AutoReceiveTxWorker>(worker);
        addTearDown(() async {
          if (sl.isRegistered<AutoReceiveTxWorker>()) {
            await sl.unregister<AutoReceiveTxWorker>();
          }
        });

        final Hash pendingHash = Hash.digest(<int>[1, 2, 3, 4]);
        final AccountBlock pendingBlock = AccountBlock.fromJson(
          <String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'blockType': BlockTypeEnum.userSend.index,
            'hash': pendingHash.toString(),
            'previousHash': emptyHash.toString(),
            'height': 1,
            'momentumAcknowledged': <String, dynamic>{
              'hash': emptyHash.toString(),
              'height': 1,
            },
            'address': secondaryAddress,
            'toAddress': primaryAddress,
            'amount': '500000000',
            'tokenStandard': znnTokenStandard,
            'fromBlockHash': emptyHash.toString(),
            'descendantBlocks': const <dynamic>[],
            'data': '',
            'fusedPlasma': 0,
            'difficulty': 0,
            'nonce': '0000000000000000',
            'basePlasma': 0,
            'usedPlasma': 0,
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'token': kZnnCoin.toJson(),
          },
        );
        final _MockPendingTransactionsBloc mockPending =
            _MockPendingTransactionsBloc();
        final InfiniteListState<AccountBlock> populatedPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[pendingBlock],
              hasReachedMax: true,
            );
        when(() => mockPending.state).thenReturn(populatedPending);
        whenListen(
          mockPending,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: populatedPending,
        );

        final ShellNavigationController shellNav = ShellNavigationController();
        addTearDown(shellNav.dispose);

        await tester.pumpWidget(
          Provider<ShellNavigationController>.value(
            value: shellNav,
            child: wrapWithShellProviders(
              MobileAppShell(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onLockPressed: () {},
                onRefreshRequested: () async {},
                onChangeAutoLockTime: () async {},
                mobilePrivacyScreenService: MobilePrivacyScreenService(
                  capabilities: const RuntimePlatformCapabilities.ios(),
                  applyNativeFlag: ({required bool enabled}) async {},
                ),
              ),
              pending: mockPending,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Wallet tab pending card exposes Receive button & toggle.
        final Finder walletReceiveBtn = find.byKey(
          Key('mobile_wallet_receive_pending_$pendingHash'),
        );
        await tester.scrollUntilVisible(
          walletReceiveBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(walletReceiveBtn);
        await tester.pumpAndSettle();
        expect(walletReceiveBtn, findsOneWidget);
        expect(
          find.byKey(const Key('mobile_pending_auto_receive_toggle')),
          findsOneWidget,
        );
        await tester.tap(walletReceiveBtn);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(receivedHashes, <Hash>[pendingHash]);

        // 2. Activity tab syncs All Addresses toggle with shell nav
        //    and exposes manual Receive button on Pending tab.
        await tester.tap(find.byKey(const Key('mobile_nav_activity')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_activity_scope_all_option')),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(shellNav.dashboardAllAddressesFilter.value, isTrue);

        await tester.tap(find.text('Pending'));
        await tester.pumpAndSettle();
        final Finder activityReceiveBtn = find.byKey(
          Key('mobile_activity_receive_pending_$pendingHash'),
        );
        expect(activityReceiveBtn, findsOneWidget);
        await tester.tap(activityReceiveBtn);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(receivedHashes, <Hash>[pendingHash, pendingHash]);
      },
    );

    testWidgets(
      'retained Settings and Wallet tabs stay synchronized when toggling '
      'auto-receive from either tab',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
        await fakePrefs.put(kAutoReceiveKey, true);
        sharedPrefsService = fakePrefs;

        final _MockPendingTransactionsBloc mockPending =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => mockPending.state).thenReturn(emptyPending);
        whenListen(
          mockPending,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        await tester.pumpWidget(
          wrapWithShellProviders(
            MobileAppShell(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              onLockPressed: () {},
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
              mobilePrivacyScreenService: MobilePrivacyScreenService(
                capabilities: const RuntimePlatformCapabilities.ios(),
                applyNativeFlag: ({required bool enabled}) async {},
              ),
            ),
            pending: mockPending,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open Settings first so IndexedStack mounts and retains it.
        await tester.tap(find.byKey(const Key('mobile_nav_settings')));
        await tester.pumpAndSettle();

        final Finder settingsSwitch = find.byKey(
          const Key('mobile_settings_auto_receive_switch'),
        );
        await tester.scrollUntilVisible(
          settingsSwitch,
          200,
          scrollable: find
              .descendant(
                of: find.byType(MobileSettingsTab),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(settingsSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(settingsSwitch).value, isTrue);

        // 2. Return to Wallet and disable auto-receive via the pending card.
        await tester.tap(find.byKey(const Key('mobile_nav_wallet')));
        await tester.pumpAndSettle();

        final Finder walletToggle = find.byKey(
          const Key('mobile_pending_auto_receive_toggle'),
        );
        await tester.scrollUntilVisible(
          walletToggle,
          200,
          scrollable: find
              .descendant(
                of: find.byType(MobileWalletTab),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(walletToggle);
        await tester.pumpAndSettle();
        await tester.tap(walletToggle);
        await tester.pumpAndSettle();
        expect(fakePrefs.get(kAutoReceiveKey), isFalse);

        // 3. Reopen retained Settings and verify the switch reflects disabled.
        await tester.tap(find.byKey(const Key('mobile_nav_settings')));
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(settingsSwitch).value, isFalse);

        // 4. Re-enable in Settings and verify Wallet's pending toggle updates.
        await tester.tap(settingsSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(settingsSwitch).value, isTrue);
        expect(fakePrefs.get(kAutoReceiveKey), isTrue);

        await tester.tap(find.byKey(const Key('mobile_nav_wallet')));
        await tester.pumpAndSettle();
        expect(find.text('Auto-receive on'), findsOneWidget);
      },
    );
  });
}
