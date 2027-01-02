import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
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
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockPlasmaStatsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PlasmaInfoWrapper>>
    implements PlasmaStatsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockUncollectedPillarRewardsBloc
    extends MockBloc<FetchEvent, FetchState<UncollectedReward>>
    implements UncollectedPillarRewardsBloc {}

class _MockUncollectedSentinelRewardsBloc
    extends MockBloc<FetchEvent, FetchState<UncollectedReward>>
    implements UncollectedSentinelRewardsBloc {}

class _MockUncollectedStakingRewardsBloc
    extends MockBloc<FetchEvent, FetchState<UncollectedReward>>
    implements UncollectedStakingRewardsBloc {}

class _MockStakingRewardsHistoryBloc
    extends MockBloc<FetchEvent, FetchState<RewardHistoryList>>
    implements StakingRewardsHistoryBloc {}

class _MockPillarRewardsHistoryBloc
    extends MockBloc<FetchEvent, FetchState<RewardHistoryList>>
    implements PillarRewardsHistoryBloc {}

class _MockStakesBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<StakeEntry>>
    implements StakesBloc {}

class _MockCancelStakeBloc
    extends MockBloc<CancelStakeEvent, CancelStakeState>
    implements CancelStakeBloc {}

class _MockPillarsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PillarInfo>>
    implements PillarsBloc {}

class _MockDelegationStatsBloc
    extends MockBloc<FetchEvent, FetchState<DelegationInfo>>
    implements DelegationStatsBloc {}

class _MockDelegationBloc extends MockBloc<DelegationEvent, DelegationState>
    implements DelegationBloc {}

class _MockUndelegateBloc extends MockBloc<UndelegateEvent, UndelegateState>
    implements UndelegateBloc {}

class _MockFusedPlasmaBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<FusionEntryWrapper>>
    implements FusedPlasmaBloc {}

class _MockFusePlasmaBloc extends MockBloc<FusePlasmaEvent, FusePlasmaState>
    implements FusePlasmaBloc {}

class _MockCancelPlasmaBloc
    extends MockBloc<CancelPlasmaEvent, CancelPlasmaState>
    implements CancelPlasmaBloc {}

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

class _MockPeersBloc extends MockBloc<PeersEvent, PeersState>
    implements PeersBloc {}

class _MockAutoReceiveTxWorker extends MockCubit<AutoReceiveTxState>
    implements AutoReceiveTxWorker {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockSplashBloc extends MockBloc<SplashEvent, SplashState>
    implements SplashBloc {}

class _MockWalletFile extends Mock implements WalletFile {}

class _MockResetWalletCubit extends MockCubit<ResetWalletState>
    implements ResetWalletCubit {}

class _InMemoryNotificationsRepo implements NotificationsRepository {
  final List<WalletNotification> added = <WalletNotification>[];

  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = kNotificationsEntriesLimit,
  }) async {
    added.add(notification);
  }

  @override
  Future<void> clearAllNotifications() async {}

  @override
  Future<void> deleteNotification(dynamic key) async {}

  @override
  Future<List<StoredWalletNotification>> loadNotifications({
    int limit = kNotificationsResultLimit,
  }) async => const <StoredWalletNotification>[];

  @override
  Stream<void> watchChanges() => const Stream<void>.empty();
}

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

class _SelectiveFailSharedPrefsService extends _FakeSharedPrefsService {
  final Set<String> failOnPutKeys = <String>{};
  bool failAllPuts = false;
  bool Function(String key, dynamic value)? shouldFailPut;

  @override
  Future<void> put(String key, dynamic value) async {
    if (failAllPuts ||
        failOnPutKeys.contains(key) ||
        (shouldFailPut?.call(key, value) ?? false)) {
      throw StateError('Simulated prefs failure for $key');
    }
    await super.put(key, value);
  }
}

class _FakeMobileAuthService implements MobileAuthService {
  final List<String?> clearedWalletPaths = <String?>[];
  Error? clearStoredCredentialError;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {
    clearedWalletPaths.add(walletPath);
    if (clearStoredCredentialError != null) {
      throw clearStoredCredentialError!;
    }
  }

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

Widget _wrapApp(
  Widget child, {
  List<SingleChildWidget> providers = const <SingleChildWidget>[],
}) {
  final Widget app = MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
  if (providers.isEmpty) {
    return app;
  }
  return MultiProvider(providers: providers, child: app);
}

AccountBlock _makeBlock({
  required String from,
  required String to,
  required BigInt amount,
  required int blockType,
  required Hash hash,
  int timestampSec = 0,
  List<int> data = const <int>[],
  Token? token,
}) {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': blockType,
    'hash': hash.toString(),
    'previousHash': emptyHash.toString(),
    'height': 2,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 100,
    },
    'address': from,
    'toAddress': to,
    'amount': amount.toString(),
    'tokenStandard': (token ?? kZnnCoin).tokenStandard.toString(),
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': data.isEmpty ? '' : BytesUtils.bytesToBase64(data),
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': (token ?? kZnnCoin).toJson(),
    if (timestampSec > 0)
      'confirmationDetail': <String, dynamic>{
        'numConfirmations': 10,
        'momentumHeight': 101,
        'momentumHash': emptyHash.toString(),
        'momentumTimestamp': timestampSec,
      },
  });
}

void main() {
  const String addr1 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
  const String addr2 = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
  const String lookalikeAddr = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';

  late Zenon? prevZenon;
  late String? prevSelectedAddress;
  late List<String?> prevAddressList;
  late SharedPrefsService? prevPrefs;
  late PlatformCapabilities? prevCaps;
  late Map<String, String> prevLabels;

  setUpAll(() {
    registerFallbackValue(Address.parse(addr1));
    registerFallbackValue(emptyHash);
    registerFallbackValue(
      SendTransactionInitiate(
        fromAddress: addr1,
        toAddress: addr2,
        amount: BigInt.one,
        token: kZnnCoin,
      ),
    );
    registerFallbackValue(
      const NodeManagementEditNodeRequested(
        oldNode: 'wss://a:35998',
        newNode: 'wss://b:35998',
        emptyErrorMessage: '',
        tooLongErrorMessage: '',
        duplicateErrorMessage: '',
        errorTitle: '',
      ),
    );
    registerFallbackValue(
      FusePlasmaRequested(
        beneficiaryAddress: addr1,
        amount: BigInt.one,
      ),
    );
    registerFallbackValue(CancelStakeRequested(stakeHash: emptyHash));
    registerFallbackValue(CancelPlasmaRequested(plasmaHash: emptyHash));
    registerFallbackValue(UndelegateRequested(address: Address.parse(addr1)));
    registerFallbackValue(
      DelegationRequested(
        address: Address.parse(addr1),
        pillarName: 'Alpha',
      ),
    );
    registerFallbackValue(const PeersRequested(reset: true));
    registerFallbackValue(const InfiniteListRefreshRequested());
  });

  setUp(() async {
    prevZenon = zenon;
    prevSelectedAddress = kSelectedAddress;
    prevAddressList = List<String?>.of(kDefaultAddressList);
    prevPrefs = sharedPrefsService;
    prevLabels = Map<String, String>.of(kAddressLabelMap);
    prevCaps = sl.isRegistered<PlatformCapabilities>()
        ? sl<PlatformCapabilities>()
        : null;

    sharedPrefsService = _FakeSharedPrefsService();
    kSelectedAddress = addr1;
    kDefaultAddressList = <String?>[addr1, addr2];
    kAddressLabelMap = <String, String>{addr1: 'Address 1', addr2: 'Address 2'};

    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    sl.registerSingleton<PlatformCapabilities>(
      const RuntimePlatformCapabilities.ios(),
    );
  });

  tearDown(() async {
    zenon = prevZenon;
    kSelectedAddress = prevSelectedAddress;
    kDefaultAddressList = prevAddressList;
    sharedPrefsService = prevPrefs;
    kAddressLabelMap = prevLabels;
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    if (prevCaps != null) {
      sl.registerSingleton<PlatformCapabilities>(prevCaps!);
    }
  });

  group('PR 2 — Contacts CRUD & Picker', () {
    testWidgets(
      'adds, edits, picks, and deletes contacts via MobileContactsSection',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: MobileContactsSection(),
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
            ],
          ),
        );

        // Add contact
        await tester.tap(find.byKey(const Key('mobile_contacts_add_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_contact_name_field')),
          'Alice',
        );
        await tester.enterText(
          find.byKey(const Key('mobile_contact_address_field')),
          addr2,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('mobile_contact_save_button')));
        await tester.pumpAndSettle();

        expect(prefs.contactLabelFor(addr2), 'Alice');
        expect(find.text('Alice'), findsOneWidget);

        // Edit contact
        await tester.tap(find.byKey(const Key('mobile_contact_edit_$addr2')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_contact_name_field')),
          'Alice Vault',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('mobile_contact_save_button')));
        await tester.pumpAndSettle();
        expect(prefs.contactLabelFor(addr2), 'Alice Vault');

        // Delete contact with confirmation
        await tester.tap(find.byKey(const Key('mobile_contact_delete_$addr2')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete').last);
        await tester.pumpAndSettle();
        expect(prefs.contactLabelFor(addr2), isNull);
      },
    );
  });

  group('PR 2 — Home/Wallet Parity & Lazy FetchBloc Guard', () {
    testWidgets(
      'MobileWalletTab renders Bend plasma tiers, fiat USD values, InFlightTx '
      'banner, and aggregated To Collect card without eager FetchBloc init',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        )..showFiatValues = true;
        addTearDown(prefs.dispose);
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);

        final FiatPriceService fiatService = FiatPriceService(
          fetcher: () async => FiatPriceSnapshot(
            updatedAt: DateTime(2026, 12, 27),
            znnUsd: 2.5,
            qsrUsd: 0.1,
          ),
        );
        addTearDown(fiatService.dispose);
        await fiatService.refresh(force: true);

        final InFlightTxTracker tracker = InFlightTxTracker()
          ..trackSending(fromAddress: addr1, label: 'Sending 5 ZNN');

        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        final MultipleBalanceState balState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            addr1: AccountInfo(
              address: addr1,
              blockCount: 2,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(1000000000), // 10 ZNN = $25
                ),
                BalanceInfoListItem(
                  token: kQsrCoin,
                  balance: BigInt.from(5000000000), // 50 QSR = $5
                ),
              ],
            ),
          },
        );
        when(() => balBloc.state).thenReturn(balState);
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final _MockPlasmaStatsBloc plasmaBloc = _MockPlasmaStatsBloc();
        final InfiniteListState<PlasmaInfoWrapper> avgPlasmaState =
            InfiniteListState<PlasmaInfoWrapper>(
              status: InfiniteListStatus.success,
              data: <PlasmaInfoWrapper>[
                PlasmaInfoWrapper(
                  address: addr1,
                  plasmaInfo: PlasmaInfo(
                    currentPlasma: 189000, // Exact AVG threshold (not HIGH!)
                    maxPlasma: 252000,
                    qsrAmount: BigInt.from(9000000000),
                  ),
                ),
              ],
              hasReachedMax: true,
            );
        when(() => plasmaBloc.state).thenReturn(avgPlasmaState);
        whenListen(
          plasmaBloc,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );

        final _MockUncollectedPillarRewardsBloc pillarRewards =
            _MockUncollectedPillarRewardsBloc();
        final _MockUncollectedSentinelRewardsBloc sentinelRewards =
            _MockUncollectedSentinelRewardsBloc();
        final _MockUncollectedStakingRewardsBloc stakingRewards =
            _MockUncollectedStakingRewardsBloc();
        when(
          () => pillarRewards.loadedAddress,
        ).thenReturn(Address.parse(addr1));
        when(() => pillarRewards.state).thenReturn(
          FetchPopulated<UncollectedReward>(
            data: UncollectedReward.fromJson(const <String, dynamic>{
              'address': addr1,
              'znnAmount': '300000000',
              'qsrAmount': '0',
            }),
          ),
        );
        whenListen(
          pillarRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        when(
          () => sentinelRewards.loadedAddress,
        ).thenReturn(Address.parse(addr1));
        when(() => sentinelRewards.state).thenReturn(
          const FetchInitial<UncollectedReward>(),
        );
        whenListen(
          sentinelRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        when(
          () => stakingRewards.loadedAddress,
        ).thenReturn(Address.parse(addr1));
        when(() => stakingRewards.state).thenReturn(
          FetchPopulated<UncollectedReward>(
            data: UncollectedReward.fromJson(const <String, dynamic>{
              'address': addr1,
              'znnAmount': '0',
              'qsrAmount': '700000000',
            }),
          ),
        );
        whenListen(
          stakingRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );

        bool lazyHistoryCreated = false;
        late BuildContext capturedCtx;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext ctx) {
                  capturedCtx = ctx;
                  return MobileWalletTab(
                    network: WalletNetwork.zenon(
                      rpcUrl: 'wss://my.hc1node.com:35998',
                    ),
                    onSendPressed: () {},
                    onReceivePressed: () {},
                    onScanQrPressed: () {},
                    onPlasmaPressed: () {},
                    onRefreshRequested: () async {},
                  );
                },
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<FiatPriceService>.value(
                value: fiatService,
              ),
              ChangeNotifierProvider<InFlightTxTracker>.value(value: tracker),
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              BlocProvider<PlasmaStatsBloc>.value(value: plasmaBloc),
              BlocProvider<UncollectedPillarRewardsBloc>.value(
                value: pillarRewards,
              ),
              BlocProvider<UncollectedSentinelRewardsBloc>.value(
                value: sentinelRewards,
              ),
              BlocProvider<UncollectedStakingRewardsBloc>.value(
                value: stakingRewards,
              ),
              BlocProvider<StakingRewardsHistoryBloc>(
                create: (_) {
                  lazyHistoryCreated = true;
                  return _MockStakingRewardsHistoryBloc();
                },
              ),
            ],
          ),
        );
        await tester.pump();

        // Bend classifyPlasmaTier(189000) == PlasmaTier.average -> AVG.
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('mobile_wallet_plasma_level_label')),
              )
              .data,
          'AVG',
        );
        // Hero fiat value ($25 + $5 = ~$30.00)
        expect(
          find.byKey(const Key('mobile_wallet_hero_fiat_value')),
          findsOneWidget,
        );
        expect(find.textContaining('30.00'), findsOneWidget);
        // Active InFlightTx banner
        expect(
          find.byKey(const Key('mobile_wallet_in_flight_card')),
          findsOneWidget,
        );
        expect(find.text('Sending 5 ZNN'), findsOneWidget);
        // Aggregated To Collect card
        expect(
          find.byKey(const Key('mobile_wallet_to_collect_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_wallet_collect_all_button')),
          findsOneWidget,
        );

        // refreshMobileAddressScopedBlocs must NOT eagerly instantiate lazy
        // StakingRewardsHistoryBloc!
        refreshMobileAddressScopedBlocs(capturedCtx, addr2);
        expect(lazyHistoryCreated, isFalse);
        tracker.dispose();
      },
    );
  });

  group('PR 2 — Send, Receive & Activity Parity', () {
    testWidgets(
      'MobileSendScreen supports recents, syncing guard, dust timestamp on '
      'lookalike warning, rich confirm modal, and InFlightTxTracker',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        )..showFiatValues = true;
        addTearDown(prefs.dispose);
        await prefs.saveContact(addr1, 'Alice');
        await prefs.recordRecipientUsed(addr2);

        final FiatPriceService fiat = FiatPriceService(
          fetcher: () async => FiatPriceSnapshot(
            updatedAt: DateTime(2026, 12, 27),
            znnUsd: 4,
          ),
        );
        addTearDown(fiat.dispose);
        await fiat.refresh(force: true);

        final InFlightTxTracker tracker = InFlightTxTracker();

        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        final MultipleBalanceState balState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            addr1: AccountInfo(
              address: addr1,
              blockCount: 2,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(5000000000),
                ),
              ],
            ),
          },
        );
        when(() => balBloc.state).thenReturn(balState);
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());

        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        final int dustTsSec =
            DateTime.now()
                .subtract(const Duration(minutes: 5))
                .millisecondsSinceEpoch ~/
            1000;
        final InfiniteListState<AccountBlock> historyState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                _makeBlock(
                  from: lookalikeAddr,
                  to: addr1,
                  amount: BigInt.from(1000), // dust <= 0.01 ZNN
                  blockType: BlockTypeEnum.userReceive.index,
                  hash: Hash.digest(<int>[9, 9]),
                  timestampSec: dustTsSec,
                ),
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(historyState);
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        final StreamController<NodeSyncStatusState> syncCtrl =
            StreamController<NodeSyncStatusState>.broadcast();
        addTearDown(syncCtrl.close);
        final NodeSyncStatusState syncingState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncing,
            SyncInfo.fromJson(<String, dynamic>{
              'state': SyncState.syncing.index,
              'currentHeight': 100,
              'targetHeight': 250,
            }),
          ),
        );
        when(() => syncCubit.state).thenReturn(syncingState);
        whenListen(syncCubit, syncCtrl.stream, initialState: syncingState);

        await tester.pumpWidget(
          _wrapApp(
            MobileSendScreen(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<FiatPriceService>.value(value: fiat),
              ChangeNotifierProvider<InFlightTxTracker>.value(value: tracker),
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Syncing guard banner visible and blocks submit.
        expect(
          find.byKey(const Key('mobile_send_syncing_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_send_recent_recipients')),
          findsOneWidget,
        );

        // Lookalike warning shows dust timestamp!
        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          lookalikeAddr,
        );
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsOneWidget,
        );
        expect(find.textContaining('5 min'), findsOneWidget);

        // Tap recent chip fills addr2 & clears lookalike warning.
        await tester.tap(
          find.byKey(const Key('mobile_send_recent_chip_$addr2')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsNothing,
        );

        // Enter amount shows fiat USD estimate ($10.00 for 2.5 ZNN).
        await tester.enterText(
          find.byKey(const Key('mobile_send_amount_field')),
          '2.5',
        );
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_send_fiat_estimate')),
          findsOneWidget,
        );
        expect(find.textContaining('10.00'), findsOneWidget);

        // Finish sync -> submit opens confirmation modal & tracks in-flight.
        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(<String, dynamic>{
              'state': SyncState.syncDone.index,
              'currentHeight': 250,
              'targetHeight': 250,
            }),
          ),
        );
        when(() => syncCubit.state).thenReturn(syncedState);
        syncCtrl.add(syncedState);
        await tester.pumpAndSettle();

        final Finder submitBtn = find.byKey(
          const Key('mobile_send_submit_button'),
        );
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('dialog_yes_button')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('dialog_yes_button')),
        );
        await tester.pumpAndSettle();

        expect(tracker.activeTransactions.length, 1);
        verify(() => sendBloc.add(any())).called(1);
        tracker.dispose();
      },
    );

    testWidgets(
      'MobileReceiveSheet switches address and builds payment-request QR URI',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? sharedText;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileReceiveSheet(
                address: addr1,
                onShareText: (String text) async => sharedText = text,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_receive_address_dropdown')),
          findsOneWidget,
        );

        // Expand payment request section & enter amount
        await tester.tap(
          find.byKey(const Key('mobile_receive_request_toggle')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_receive_request_amount_field')),
          '1.5',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_receive_copy_link_button')),
          findsOneWidget,
        );
        final Finder shareBtn = find.byKey(
          const Key('mobile_receive_share_button'),
        );
        await tester.ensureVisible(shareBtn);
        await tester.tap(shareBtn);
        await tester.pumpAndSettle();
        expect(
          sharedText,
          'znn:$addr1?zts=${kZnnCoin.tokenStandard}&amount=150000000',
        );
      },
    );

    testWidgets(
      'MobileActivityTab decodes embedded ABI contract blocks, shows relative '
      'timestamps, and picks per-address scope',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);

        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        final Uint8List stakeData = Uint8List.fromList(
          Definitions.stake.encodeFunction(
            'Stake',
            <Object>[BigInt.from(6 * 30 * 86400)],
          ),
        );
        final int tsSec =
            DateTime.now()
                .subtract(const Duration(hours: 2))
                .millisecondsSinceEpoch ~/
            1000;
        final InfiniteListState<AccountBlock> populated =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                _makeBlock(
                  from: addr1,
                  to: stakeAddress.toString(),
                  amount: BigInt.from(100000000),
                  blockType: BlockTypeEnum.userSend.index,
                  hash: Hash.digest(<int>[7, 7]),
                  timestampSec: tsSec,
                  data: stakeData,
                ),
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(populated);
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );
        when(() => pendingBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileActivityTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onRefreshRequested: () async {},
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // ABI decoded Stake(6 months) + 2h relative timestamp!
        expect(find.text('Staked'), findsOneWidget);
        expect(find.textContaining('6 months'), findsOneWidget);
        expect(find.textContaining('2 h'), findsOneWidget);

        // Open details sheet -> timestamp visible.
        await tester.tap(find.text('Staked'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_activity_detail_timestamp')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.text('Transaction details'))).pop();
        await tester.pumpAndSettle();

        // Open address scope sheet -> pick addr2 explicitly.
        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_activity_scope_addr_$addr2')),
        );
        await tester.pumpAndSettle();
        verify(
          () => latestBloc.add(
            InfiniteListRefreshRequested(address: Address.parse(addr2)),
          ),
        ).called(1);
      },
    );
  });

  group('PR 2 — Earn (Staking / Pillars / Plasma) Parity', () {
    testWidgets(
      'MobileEarnTab renders charts, Pillar metrics/sort/ZNN guard, Plasma '
      'integer-QSR/beneficiary/MAX/batch-cancel, and confirmations',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockPlasmaApi mockPlasma = _MockPlasmaApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.plasma).thenReturn(mockPlasma);
        zenon = mockZenon;

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);

        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        // Low ZNN (< 1 ZNN) to test delegation balance guard, plus 25.5 QSR
        // to test whole-QSR MAX truncation!
        final MultipleBalanceState balState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            addr1: AccountInfo(
              address: addr1,
              blockCount: 1,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(50000000), // 0.5 ZNN
                ),
                BalanceInfoListItem(
                  token: kQsrCoin,
                  balance: BigInt.from(2550000000), // 25.5 QSR
                ),
              ],
            ),
          },
        );
        when(() => balBloc.state).thenReturn(balState);
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());

        final _MockStakesBloc stakesBloc = _MockStakesBloc();
        when(() => stakesBloc.totalStakedAmount).thenReturn(BigInt.zero);
        when(() => stakesBloc.state).thenReturn(
          const InfiniteListState<StakeEntry>(
            status: InfiniteListStatus.success,
            data: <StakeEntry>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          stakesBloc,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
        );

        final _MockUncollectedStakingRewardsBloc uncolStake =
            _MockUncollectedStakingRewardsBloc();
        when(() => uncolStake.loadedAddress).thenReturn(Address.parse(addr1));
        when(() => uncolStake.state).thenReturn(
          const FetchInitial<UncollectedReward>(),
        );
        whenListen(
          uncolStake,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );

        final _MockStakingRewardsHistoryBloc stakeChart =
            _MockStakingRewardsHistoryBloc();
        final RewardHistoryList sampleHistory = RewardHistoryList.fromJson(
          const <String, dynamic>{
            'count': 2,
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'epoch': 10,
                'znnAmount': '200000000',
                'qsrAmount': '500000000',
              },
              <String, dynamic>{
                'epoch': 9,
                'znnAmount': '150000000',
                'qsrAmount': '400000000',
              },
            ],
          },
        );
        when(() => stakeChart.state).thenReturn(
          FetchPopulated<RewardHistoryList>(data: sampleHistory),
        );
        whenListen(
          stakeChart,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );

        final _MockPillarRewardsHistoryBloc pillarChart =
            _MockPillarRewardsHistoryBloc();
        when(() => pillarChart.state).thenReturn(
          FetchPopulated<RewardHistoryList>(data: sampleHistory),
        );
        whenListen(
          pillarChart,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );

        final _MockCancelStakeBloc cancelStake = _MockCancelStakeBloc();
        when(() => cancelStake.state).thenReturn(const CancelStakeInitial());
        whenListen(cancelStake, const Stream<CancelStakeState>.empty());

        final _MockPillarsBloc pillarsBloc = _MockPillarsBloc();
        final PillarInfo p1 = PillarInfo.fromJson(const <String, dynamic>{
          'name': 'AlphaPillar',
          'rank': 0,
          'ownerAddress': addr1,
          'producerAddress': addr2,
          'withdrawAddress': addr1,
          'giveMomentumRewardPercentage': 20,
          'giveDelegateRewardPercentage': 80,
          'isRevocable': true,
          'revokeCooldown': 0,
          'revokeTimestamp': 0,
          'currentStats': <String, dynamic>{
            'producedMomentums': 95,
            'expectedMomentums': 100,
          },
          'weight': '5000000000000',
        });
        when(() => pillarsBloc.state).thenReturn(
          InfiniteListState<PillarInfo>(
            status: InfiniteListStatus.success,
            data: <PillarInfo>[p1],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pillarsBloc,
          const Stream<InfiniteListState<PillarInfo>>.empty(),
        );

        final _MockUncollectedPillarRewardsBloc uncolPillar =
            _MockUncollectedPillarRewardsBloc();
        when(() => uncolPillar.loadedAddress).thenReturn(Address.parse(addr1));
        when(() => uncolPillar.state).thenReturn(
          const FetchInitial<UncollectedReward>(),
        );
        whenListen(
          uncolPillar,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );

        final _MockDelegationStatsBloc delStats = _MockDelegationStatsBloc();
        when(() => delStats.loadedAddress).thenReturn(Address.parse(addr1));
        when(() => delStats.state).thenReturn(
          const FetchInitial<DelegationInfo>(),
        );
        whenListen(delStats, const Stream<FetchState<DelegationInfo>>.empty());

        final _MockDelegationBloc delBloc = _MockDelegationBloc();
        when(() => delBloc.state).thenReturn(const DelegationInitial());
        whenListen(delBloc, const Stream<DelegationState>.empty());

        final _MockUndelegateBloc undelBloc = _MockUndelegateBloc();
        when(() => undelBloc.state).thenReturn(const UndelegateInitial());
        whenListen(undelBloc, const Stream<UndelegateState>.empty());

        final _MockFusedPlasmaBloc fusedBloc = _MockFusedPlasmaBloc();
        when(() => fusedBloc.lastMomentumHeight).thenReturn(500);
        final Hash f1 = Hash.digest(<int>[1, 1]);
        final Hash f2 = Hash.digest(<int>[2, 2]);
        when(() => fusedBloc.state).thenReturn(
          InfiniteListState<FusionEntryWrapper>(
            status: InfiniteListStatus.success,
            data: <FusionEntryWrapper>[
              FusionEntryWrapper(
                fusionEntry: FusionEntry(
                  qsrAmount: BigInt.from(1000000000),
                  beneficiary: Address.parse(addr1),
                  expirationHeight: 100,
                  id: f1,
                ),
                isRevocable: true,
              ),
              FusionEntryWrapper(
                fusionEntry: FusionEntry(
                  qsrAmount: BigInt.from(1500000000),
                  beneficiary: Address.parse(addr2),
                  expirationHeight: 120,
                  id: f2,
                ),
                isRevocable: true,
              ),
            ],
            hasReachedMax: true,
          ),
        );
        whenListen(
          fusedBloc,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
        );

        final _MockFusePlasmaBloc fuseBloc = _MockFusePlasmaBloc();
        when(() => fuseBloc.state).thenReturn(const FusePlasmaInitial());
        whenListen(fuseBloc, const Stream<FusePlasmaState>.empty());

        final _MockCancelPlasmaBloc cancelPlasma = _MockCancelPlasmaBloc();
        when(() => cancelPlasma.state).thenReturn(const CancelPlasmaInitial());
        whenListen(cancelPlasma, const Stream<CancelPlasmaState>.empty());

        final _MockPlasmaStatsBloc plasmaStats = _MockPlasmaStatsBloc();
        when(() => plasmaStats.state).thenReturn(
          const InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          plasmaStats,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                stakesBloc: stakesBloc,
                uncollectedStakingRewardsBloc: uncolStake,
                stakingRewardsHistoryBloc: stakeChart,
                cancelStakeBloc: cancelStake,
                pillarsBloc: pillarsBloc,
                uncollectedPillarRewardsBloc: uncolPillar,
                pillarRewardsHistoryBloc: pillarChart,
                delegationBloc: delBloc,
                undelegateBloc: undelBloc,
                fusedPlasmaBloc: fusedBloc,
                fusePlasmaBloc: fuseBloc,
                cancelPlasmaBloc: cancelPlasma,
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<DelegationStatsBloc>.value(value: delStats),
              BlocProvider<PlasmaStatsBloc>.value(value: plasmaStats),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // 1. Staking chart + create-stake inline available & unlock date.
        expect(
          find.byKey(const Key('mobile_staking_rewards_chart')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('mobile_open_stake_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_stake_available_znn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_stake_unlock_date')),
          findsOneWidget,
        );

        // 2. Pillars chart, metrics, sort, and ZNN balance guard (< 1 ZNN).
        await tester.tap(find.text('Pillars'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_pillar_rewards_chart')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_pillars_sort_control')),
          findsOneWidget,
        );
        expect(find.textContaining('95%'), findsOneWidget);
        final SyriusPillButton delegateBtn = tester.widget<SyriusPillButton>(
          find.byKey(const Key('mobile_delegate_pillar_AlphaPillar')),
        );
        expect(
          delegateBtn.onPressed,
          isNull,
          reason: 'Must disable Delegate when ZNN balance is below 1 ZNN',
        );

        // Search by producer address finds AlphaPillar!
        await tester.enterText(
          find.byKey(const Key('mobile_pillars_search_field')),
          addr2.substring(0, 12),
        );
        await tester.pump();
        expect(find.text('AlphaPillar'), findsOneWidget);

        // 3. Plasma: MAX truncates 25.5 -> 25, fractional QSR rejected, batch
        //    cancel checkboxes appear.
        await tester.tap(find.text('Plasma'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('mobile_open_fuse_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_fuse_beneficiary_dropdown')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('mobile_fuse_amount_field')),
          '10.5',
        );
        await tester.pump();
        expect(find.textContaining('whole number'), findsOneWidget);

        await tester.tap(find.byKey(const Key('mobile_fuse_max_button')));
        await tester.pump();
        final TextField fuseField = tester.widget<TextField>(
          find.byKey(const Key('mobile_fuse_amount_field')),
        );
        expect(fuseField.controller!.text, '25');

        // Batch cancel checkbox reveals "Cancel 1 fuse" button!
        final Finder check1 = find.byKey(Key('mobile_select_plasma_$f1'));
        await tester.scrollUntilVisible(
          check1,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(check1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_plasma_batch_cancel_button')),
          findsOneWidget,
        );
      },
    );
  });

  group('PR 2 — Settings, Node, WalletConnect & Shared Viewport Polish', () {
    for (final String control in <String>['switch', 'attempt limit']) {
      testWidgets('MobileSettingsTab shows the stored auto-erase state when a '
          'first choice made with the $control fails to save', (
        WidgetTester tester,
      ) async {
        final bool? previousEnabled = kAutoEraseWalletEnabled;
        final double? previousLimit = kAutoEraseWalletLimit;
        addTearDown(() {
          kAutoEraseWalletEnabled = previousEnabled;
          kAutoEraseWalletLimit = previousLimit;
        });
        final _SelectiveFailSharedPrefsService failingPrefs =
            _SelectiveFailSharedPrefsService();
        sharedPrefsService = failingPrefs;
        final NotificationsBloc notifications = NotificationsBloc(
          repository: _InMemoryNotificationsRepo(),
        );
        if (sl.isRegistered<NotificationsBloc>()) {
          final NotificationsBloc previous = sl<NotificationsBloc>();
          await sl.unregister<NotificationsBloc>();
          addTearDown(() => sl.registerSingleton<NotificationsBloc>(previous));
        }
        sl.registerSingleton<NotificationsBloc>(notifications);
        addTearDown(() => sl.unregister<NotificationsBloc>());
        kAutoEraseWalletEnabled = null;
        kAutoEraseWalletLimit = null;
        final WalletBackupStore store = WalletBackupStore(
          walletPathProvider: () => '/wallets/unbacked',
        );
        await store.markCreatedUnbacked();
        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          derivedAddressesProvider: () => const <String>[],
        );
        addTearDown(backupCubit.close);
        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: _FakeMobileAuthService(),
                mobilePrivacyScreenService: MobilePrivacyScreenService(
                  capabilities: const RuntimePlatformCapabilities.ios(),
                  applyNativeFlag: ({required bool enabled}) async {},
                ),
                listWalletFiles: () async => const <WalletFileEntry>[],
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<WalletBackupStatusCubit>.value(value: backupCubit),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final Finder autoErase = find.byKey(
          const Key('mobile_settings_auto_erase_switch'),
        );
        bool isOn() => tester.widget<SwitchListTile>(autoErase).value;
        await tester.scrollUntilVisible(
          autoErase,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final Finder target = control == 'switch'
            ? autoErase
            : find.descendant(
                of: find.byKey(
                  const Key('mobile_settings_auto_erase_attempts_control'),
                ),
                matching: find.text('5'),
              );

        Future<void> expectFailedSave({
          required bool Function(String key, dynamic value) failsWhen,
          required bool storedAsOn,
        }) async {
          failingPrefs.shouldFailPut = failsWhen;
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(
            notifications.state.activeNotification?.type,
            NotificationType.error,
          );
          expect(isOn(), storedAsOn);

          // What a restart loads must match what the switch shows.
          InitUtils.setAutoEraseWalletNumAttemptsForTesting();
          expect(kAutoEraseWalletEnabled ?? false, storedAsOn);
        }

        // One write fails and undoing the save works.
        for (final String failingKey in <String>[
          kAutoEraseEnabledKey,
          kAutoEraseNumAttemptsKey,
        ]) {
          await expectFailedSave(
            failsWhen: (String key, dynamic value) =>
                key == failingKey && value != null,
            storedAsOn: false,
          );
        }

        // Storage stops working, so undoing the save fails too.
        for (final int workingWrites in <int>[0, 1]) {
          int writes = 0;
          await expectFailedSave(
            failsWhen: (String key, dynamic value) => writes++ >= workingWrites,
            storedAsOn: workingWrites > 0,
          );
        }
      });
    }

    testWidgets(
      'MobileSettingsTab keeps auto-erase off until the wallet is backed up',
      (WidgetTester tester) async {
        final bool? previousEnabled = kAutoEraseWalletEnabled;
        final double? previousLimit = kAutoEraseWalletLimit;
        addTearDown(() {
          kAutoEraseWalletEnabled = previousEnabled;
          kAutoEraseWalletLimit = previousLimit;
        });
        kAutoEraseWalletEnabled = null;
        kAutoEraseWalletLimit = null;
        final WalletBackupStore store = WalletBackupStore(
          walletPathProvider: () => '/wallets/unbacked',
        );
        await store.markCreatedUnbacked();
        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          derivedAddressesProvider: () => const <String>[],
        );
        addTearDown(backupCubit.close);
        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: _FakeMobileAuthService(),
                mobilePrivacyScreenService: MobilePrivacyScreenService(
                  capabilities: const RuntimePlatformCapabilities.ios(),
                  applyNativeFlag: ({required bool enabled}) async {},
                ),
                listWalletFiles: () async => const <WalletFileEntry>[],
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<WalletBackupStatusCubit>.value(value: backupCubit),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final Finder autoErase = find.byKey(
          const Key('mobile_settings_auto_erase_switch'),
        );
        bool isOn() => tester.widget<SwitchListTile>(autoErase).value;
        await tester.scrollUntilVisible(
          autoErase,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(isOn(), isFalse);
        expect(find.text('Off until this wallet is backed up'), findsOneWidget);

        await backupCubit.markBackedUp();
        await tester.pumpAndSettle();
        expect(isOn(), isTrue);
        expect(
          find.text('Erase after 3 failed password attempts'),
          findsOneWidget,
        );
        expect(sharedPrefsService!.get(kAutoEraseEnabledKey), isNull);

        await tester.tap(autoErase);
        await tester.pumpAndSettle();
        expect(isOn(), isFalse);
        expect(find.text('Off until this wallet is backed up'), findsNothing);
        expect(sharedPrefsService!.get(kAutoEraseEnabledKey), isFalse);
      },
    );

    testWidgets(
      'MobileSettingsTab exposes Display controls, Auto-erase picker, Contacts '
      'tile, Delete cache, and About details/licences',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
          loadImmediately: false,
        );
        addTearDown(prefs.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: _FakeMobileAuthService(),
                mobilePrivacyScreenService: MobilePrivacyScreenService(
                  capabilities: const RuntimePlatformCapabilities.ios(),
                  applyNativeFlag: ({required bool enabled}) async {},
                ),
                listWalletFiles: () async => const <WalletFileEntry>[],
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: prefs,
              ),
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Auto-erase attempt picker
        final Finder attemptsCtrl = find.byKey(
          const Key('mobile_settings_auto_erase_attempts_control'),
        );
        await tester.scrollUntilVisible(
          attemptsCtrl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(attemptsCtrl, findsOneWidget);
        // Auto-erase lines up with the auto-lock control below it.
        final Finder autoLockCtrl = find.byKey(
          const Key('mobile_settings_auto_lock_control'),
        );
        await tester.scrollUntilVisible(
          autoLockCtrl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          tester.getTopLeft(attemptsCtrl).dx,
          tester.getTopLeft(autoLockCtrl).dx,
        );

        // Contacts & Delete cache tiles
        final Finder contactsTile = find.byKey(
          const Key('mobile_settings_contacts_tile'),
        );
        await tester.scrollUntilVisible(
          contactsTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(contactsTile, findsOneWidget);
        final Finder deleteCacheTile = find.byKey(
          const Key('mobile_settings_delete_cache_tile'),
        );
        await tester.scrollUntilVisible(
          deleteCacheTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(deleteCacheTile, findsOneWidget);

        // Fiat switch, Text size, Explorer
        final Finder fiatSwitch = find.byKey(
          const Key('mobile_settings_fiat_switch'),
        );
        await tester.scrollUntilVisible(
          fiatSwitch,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(fiatSwitch);
        await tester.pumpAndSettle();
        expect(prefs.showFiatValues, isTrue);

        final Finder textSizeCtrl = find.byKey(
          const Key('mobile_settings_text_size_control'),
        );
        await tester.scrollUntilVisible(
          textSizeCtrl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(textSizeCtrl, findsOneWidget);

        final Finder explorerCtrl = find.byKey(
          const Key('mobile_settings_explorer_control'),
        );
        await tester.scrollUntilVisible(
          explorerCtrl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(explorerCtrl, findsOneWidget);

        // About version + This device + Licences
        final Finder versionText = find.byKey(
          const Key('mobile_about_version_text'),
        );
        await tester.scrollUntilVisible(
          versionText,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Syrius $kWalletVersion'), findsOneWidget);
        // Tests run without the SYRIUS_GIT_* defines, so there is no commit to
        // show and no stray separator either.
        expect(
          find.byKey(const Key('mobile_about_commit_text')),
          findsNothing,
        );
        final Finder licencesTile = find.byKey(
          const Key('mobile_settings_licences_tile'),
        );
        await tester.scrollUntilVisible(
          licencesTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(licencesTile, findsOneWidget);

        // Privacy policy + Support open the Syrius website.
        const MethodChannel urlLauncher = MethodChannel(
          'plugins.flutter.io/url_launcher',
        );
        final List<Object?> openedUrls = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          urlLauncher,
          (MethodCall call) async {
            if (call.method == 'launch') {
              openedUrls.add((call.arguments as Map<Object?, Object?>)['url']);
            }
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            urlLauncher,
            null,
          ),
        );
        for (final String tileKey in <String>[
          'mobile_settings_privacy_policy_tile',
          'mobile_settings_support_tile',
        ]) {
          final Finder tile = find.byKey(Key(tileKey));
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
        }
        expect(openedUrls, <String>[
          'https://syriuswallet.com/privacy',
          'https://syriuswallet.com/support',
        ]);
      },
    );

    testWidgets(
      'MobileNodeManagementScreen renders probe latency/offline status, custom '
      'node edit dialog, and collapsible Peers card',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String node1 = 'wss://my.hc1node.com:35998';
        const String customNode = 'wss://custom.node:35998';
        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        const NodeManagementState state = NodeManagementState(
          nodes: <String>[node1, customNode],
          selectedNode: node1,
          confirmedNode: node1,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
        );
        when(() => bloc.state).thenReturn(state);
        whenListen(bloc, const Stream<NodeManagementState>.empty());
        when(() => bloc.isDefaultNode(node1)).thenReturn(true);
        when(() => bloc.isDefaultNode(customNode)).thenReturn(false);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);

        final _MockPeersBloc peersBloc = _MockPeersBloc();
        when(() => peersBloc.state).thenReturn(
          PeersPopulated(
            peers: <Peer>[
              Peer.fromJson(const <String, dynamic>{
                'publicKey': 'pk-1',
                'ip': '10.0.0.1',
              }),
            ],
          ),
        );
        whenListen(peersBloc, const Stream<PeersState>.empty());

        await tester.pumpWidget(
          _wrapApp(
            MobileNodeManagementScreen(
              bloc: bloc,
              peersBloc: peersBloc,
              probeNode: (String node) async => node == node1
                  ? const MobileNodeProbeResult(
                      reachable: true,
                      latencyMs: 42,
                      chainId: 1,
                    )
                  : const MobileNodeProbeResult(reachable: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('42 ms'), findsOneWidget);
        expect(find.textContaining('Offline'), findsOneWidget);

        // Edit custom node dispatches NodeManagementEditNodeRequested
        await tester.tap(find.byKey(const Key('mobile_edit_node_1')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_edit_node_field')),
          'wss://updated.node:35998',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('mobile_edit_node_save_button')));
        await tester.pumpAndSettle();
        verify(
          () => bloc.add(
            any(
              that: isA<NodeManagementEditNodeRequested>().having(
                (NodeManagementEditNodeRequested e) => e.newNode,
                'newNode',
                'wss://updated.node:35998',
              ),
            ),
          ),
        ).called(1);

        // Expand Peers card
        final Finder peersToggle = find.byKey(
          const Key('mobile_node_peers_toggle'),
        );
        await tester.scrollUntilVisible(
          peersToggle,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(peersToggle);
        await tester.pumpAndSettle();
        expect(find.text('10.0.0.1'), findsOneWidget);
      },
    );

    testWidgets(
      'MobileWalletConnectScreen sanitizes metadata and shows session address '
      'and expiry',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockWeb3WalletService wc = _MockWeb3WalletService();
        final ValueNotifier<bool> falseFlag = ValueNotifier<bool>(false);
        addTearDown(falseFlag.dispose);
        final SessionData session = SessionData(
          topic: 'topic1',
          pairingTopic: 'p1',
          relay: Relay('irn'),
          expiry: DateTime(2027, 6, 15).millisecondsSinceEpoch ~/ 1000,
          acknowledged: true,
          controller: 'ctrl',
          namespaces: <String, Namespace>{
            'zenon': const Namespace(
              accounts: <String>['zenon:1:$addr1'],
              methods: <String>['znn_send'],
              events: <String>[],
            ),
          },
          self: const ConnectionMetadata(
            publicKey: 'pk',
            metadata: PairingMetadata(
              name: 'Syrius',
              description: 'Wallet',
              url: 'https://zenon.network',
            ),
          ),
          peer: const ConnectionMetadata(
            publicKey: 'pk2',
            metadata: PairingMetadata(
              name: '  null  ',
              description: 'Test',
              url: '  https://dapp.example  ',
            ),
          ),
        );
        final ValueNotifier<List<PairingInfo>> pairingsNotifier =
            ValueNotifier<List<PairingInfo>>(const <PairingInfo>[]);
        final ValueNotifier<List<SessionData>> sessionsNotifier =
            ValueNotifier<List<SessionData>>(<SessionData>[session]);
        addTearDown(pairingsNotifier.dispose);
        addTearDown(sessionsNotifier.dispose);
        when(() => wc.pairings).thenReturn(pairingsNotifier);
        when(() => wc.sessions).thenReturn(sessionsNotifier);
        when(() => wc.isUsingInsecureFallbackStorage).thenReturn(falseFlag);
        when(() => wc.hasPendingKeychainKeyDeletion).thenReturn(falseFlag);
        when(() => wc.hasPausedLegacyKeychainImport).thenReturn(falseFlag);
        when(wc.getActiveSessions).thenReturn(<String, SessionData>{
          'topic1': session,
        });
        when(
          wc.getPendingSessionRequests,
        ).thenReturn(const <String, SessionRequest>{});
        when(
          wc.getPendingSessionProposals,
        ).thenReturn(const <String, ProposalData>{});

        await tester.pumpWidget(
          _wrapApp(MobileWalletConnectScreen(web3WalletService: wc)),
        );
        await tester.pumpAndSettle();

        expect(find.text('topic1'), findsOneWidget);
        expect(find.text('https://dapp.example'), findsOneWidget);
        expect(find.textContaining('Address 1'), findsOneWidget);
        expect(find.textContaining('15 Jun 2027'), findsOneWidget);
      },
    );

    testWidgets(
      'Shared mobile copy & compact viewport polish: SplashScreen, '
      'ImportWalletSeedChoiceScreen, ResetWalletScreen, and LockTabChild',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. SplashScreen uses mobile "Tap to skip" copy.
        final _MockSplashBloc splashBloc = _MockSplashBloc();
        when(() => splashBloc.state).thenReturn(const SplashInitial());
        whenListen(splashBloc, const Stream<SplashState>.empty());
        await tester.pumpWidget(
          _wrapApp(
            SplashScreen(
              splashBloc: splashBloc,
              compositionFuture: Completer<LottieComposition>().future,
              initApp: (_) async {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Tap to skip'), findsOneWidget);

        // 2. ImportWalletSeedChoiceScreen uses mobile select-file copy.
        await tester.pumpWidget(_wrapApp(const ImportWalletSeedChoiceScreen()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Type your seed, or select a wallet file'),
          findsOneWidget,
        );

        // 3. ResetWalletScreen renders stacked seed inputs with zero overflow
        //    at 375x667.
        final _MockResetWalletCubit resetCubit = _MockResetWalletCubit();
        when(() => resetCubit.state).thenReturn(const ResetWalletInitial());
        whenListen(resetCubit, const Stream<ResetWalletState>.empty());
        await tester.pumpWidget(
          _wrapApp(
            ResetWalletScreen(
              cubit: resetCubit,
              requireSeedCheck: true,
              hasOtherWallets: true,
              walletDisplayName: 'Main',
              loadSeedWords: () async => List<String>.filled(12, 'abandon'),
              seedCheckIndexes: const <int>[0, 5, 11],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('from this device'), findsOneWidget);
        expect(find.byKey(const Key('reset_seed_word_1')), findsOneWidget);
        expect(find.byKey(const Key('reset_seed_word_12')), findsOneWidget);

        // 4. LockTabChild skips GitHub release checks on mobile and has zero
        //    overflow at 375x667.
        final _MockWalletFile walletFile = _MockWalletFile();
        final WalletUnlockBloc unlockBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => walletFile,
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/mobile_wallet_keystore.json',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => false,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 5,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
        );
        bool releaseFetcherCalled = false;
        final ReleaseUpdateService updateService = ReleaseUpdateService(
          fetcher: (String _) async {
            releaseFetcherCalled = true;
            return null;
          },
        );
        addTearDown(updateService.dispose);
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: LockTabChild(
                (_) async {},
                () {},
                unlockBloc: unlockBloc,
                releaseUpdateService: updateService,
                mobileAuthService: _FakeMobileAuthService(),
                discoverWallets: () async => const <WalletFileMetadata>[],
                listWalletFiles: () async => const <WalletFileEntry>[],
                splashCompositionFuture: Completer<LottieComposition>().future,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(releaseFetcherCalled, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        bool closed = false;
        unawaited(unlockBloc.close().whenComplete(() => closed = true));
        for (int i = 0; i < 10 && !closed; i++) {
          await tester.pump();
        }
      },
    );
  });

  group('PR 2 — CodeRabbit review regression coverage', () {
    testWidgets(
      'MobileAppShell provides and fetches uncollected rewards for Wallet To '
      'Collect card, refreshes on address switch, and repeats Plasma shortcut',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final StreamController<bool> wsRestartCtrl =
            StreamController<bool>.broadcast();
        addTearDown(wsRestartCtrl.close);
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => wsRestartCtrl.stream);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockSentinelApi mockSentinel = _MockSentinelApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        final _MockPlasmaApi mockPlasma = _MockPlasmaApi();
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.sentinel).thenReturn(mockSentinel);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(() => mockEmbedded.plasma).thenReturn(mockPlasma);
        when(
          () => mockPillar.getUncollectedReward(any()),
        ).thenAnswer((Invocation inv) async {
          final Address a = inv.positionalArguments.first as Address;
          return UncollectedReward.fromJson(<String, dynamic>{
            'address': a.toString(),
            'znnAmount': a.toString() == addr1 ? '250000000' : '500000000',
            'qsrAmount': '0',
          });
        });
        when(
          () => mockSentinel.getUncollectedReward(any()),
        ).thenAnswer((Invocation inv) async {
          final Address a = inv.positionalArguments.first as Address;
          return UncollectedReward.fromJson(<String, dynamic>{
            'address': a.toString(),
            'znnAmount': '0',
            'qsrAmount': '0',
          });
        });
        when(
          () => mockStake.getUncollectedReward(any()),
        ).thenAnswer((Invocation inv) async {
          final Address a = inv.positionalArguments.first as Address;
          return UncollectedReward.fromJson(<String, dynamic>{
            'address': a.toString(),
            'znnAmount': '0',
            'qsrAmount': '100000000',
          });
        });
        when(
          () => mockStake.getEntriesByAddress(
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
        when(
          () => mockPillar.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => PillarInfoList.fromJson(const <String, dynamic>{
            'count': 0,
            'list': <dynamic>[],
          }),
        );
        when(
          () => mockPlasma.getEntriesByAddress(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => FusionEntryList.fromJson(const <String, dynamic>{
            'qsrAmount': '0',
            'count': 0,
            'list': <dynamic>[],
          }),
        );
        when(() => mockPlasma.get(any())).thenAnswer(
          (_) async => PlasmaInfo(
            currentPlasma: 42000,
            maxPlasma: 100000,
            qsrAmount: BigInt.zero,
          ),
        );
        zenon = mockZenon;

        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        when(() => balBloc.state).thenReturn(
          MultipleBalanceState(
            status: MultipleBalanceStatus.success,
            data: <String, AccountInfo>{
              addr1: AccountInfo(
                address: addr1,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(1000000000),
                  ),
                ],
              ),
              addr2: AccountInfo(
                address: addr2,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(2000000000),
                  ),
                ],
              ),
            },
          ),
        );
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        when(() => pendingBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final _MockPlasmaStatsBloc plasmaStatsBloc = _MockPlasmaStatsBloc();
        when(() => plasmaStatsBloc.state).thenReturn(
          const InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          plasmaStatsBloc,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );

        final _MockDelegationStatsBloc delStatsBloc =
            _MockDelegationStatsBloc();
        when(() => delStatsBloc.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => delStatsBloc.state,
        ).thenReturn(const FetchInitial<DelegationInfo>());
        whenListen(
          delStatsBloc,
          const Stream<FetchState<DelegationInfo>>.empty(),
        );

        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        when(() => syncCubit.state).thenReturn(
          NodeSyncStatusState(
            status: TimerStatus.success,
            data: Pair<SyncState, SyncInfo>(
              SyncState.syncDone,
              SyncInfo.fromJson(<String, dynamic>{
                'state': SyncState.syncDone.index,
                'currentHeight': 100,
                'targetHeight': 100,
              }),
            ),
          ),
        );
        whenListen(syncCubit, const Stream<NodeSyncStatusState>.empty());

        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
        when(
          () => mockWc.emitAddressChangeEvent(any()),
        ).thenAnswer((_) async {});
        when(mockWc.getPendingSessionRequests).thenReturn(
          const <String, SessionRequest>{},
        );
        when(mockWc.getPendingSessionProposals).thenReturn(
          const <String, ProposalData>{},
        );
        final bool hadWc = sl.isRegistered<IWeb3WalletService>();
        final IWeb3WalletService? prevWc = hadWc
            ? sl<IWeb3WalletService>()
            : null;
        if (hadWc) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(mockWc);
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (prevWc != null) {
            sl.registerSingleton<IWeb3WalletService>(prevWc);
          }
        });

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());

        await tester.pumpWidget(
          _wrapApp(
            MobileAppShell(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              onLockPressed: () {},
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
            ),
            providers: <SingleChildWidget>[
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              BlocProvider<PlasmaStatsBloc>.value(value: plasmaStatsBloc),
              BlocProvider<DelegationStatsBloc>.value(value: delStatsBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Wallet To Collect card appears automatically with 2.5 ZNN and 1 QSR.
        expect(
          find.byKey(const Key('mobile_wallet_to_collect_card')),
          findsOneWidget,
        );
        expect(find.textContaining('2.5 ZNN'), findsOneWidget);
        expect(find.textContaining('1 QSR'), findsOneWidget);

        // Switching selected address refreshes uncollected rewards for addr2.
        addrNotifier.changeSelectedAddress(addr2);
        await tester.pumpAndSettle();
        expect(find.textContaining('5 ZNN'), findsOneWidget);

        // Repeated Plasma shortcut resets Earn back to Plasma even after user
        // navigated to Staking inside Earn.
        await tester.tap(find.text('PLASMA'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_open_fuse_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Staking'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_open_stake_button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('mobile_nav_wallet')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('PLASMA'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_open_fuse_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'MobileActivityTab preserves scoped address on pull-to-refresh',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        when(() => pendingBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        String? receivedScopedAddress;
        await tester.pumpWidget(
          _wrapApp(
            MobileActivityTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              onRefreshRequested: () async {},
              onScopedRefreshRequested: (String? scoped) async {
                receivedScopedAddress = scoped;
              },
            ),
            providers: <SingleChildWidget>[
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Scope Activity to addr2 while kSelectedAddress remains addr1.
        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_activity_scope_addr_$addr2')),
        );
        await tester.pumpAndSettle();

        final RefreshIndicator indicator = tester.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        await indicator.onRefresh();
        await tester.pumpAndSettle();

        expect(receivedScopedAddress, addr2);
      },
    );

    testWidgets(
      'MobileEarnTab hides reward history charts for foreign loadedAddress and '
      'refreshes Plasma fusions when batch cancel finishes after leaving tab',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final StreamController<bool> wsRestartCtrl =
            StreamController<bool>.broadcast();
        addTearDown(wsRestartCtrl.close);
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => wsRestartCtrl.stream);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockPlasmaApi mockPlasma = _MockPlasmaApi();
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.plasma).thenReturn(mockPlasma);
        zenon = mockZenon;

        final RewardHistoryList sampleHistory = RewardHistoryList.fromJson(
          const <String, dynamic>{
            'count': 1,
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'epoch': 10,
                'znnAmount': '100000000',
                'qsrAmount': '200000000',
              },
            ],
          },
        );

        final _MockStakesBloc stakesBloc = _MockStakesBloc();
        when(() => stakesBloc.totalStakedAmount).thenReturn(BigInt.zero);
        when(() => stakesBloc.state).thenReturn(
          const InfiniteListState<StakeEntry>(
            status: InfiniteListStatus.success,
            data: <StakeEntry>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          stakesBloc,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
        );

        final _MockUncollectedStakingRewardsBloc uncolStake =
            _MockUncollectedStakingRewardsBloc();
        when(() => uncolStake.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => uncolStake.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolStake,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );

        final _MockStakingRewardsHistoryBloc stakeHist =
            _MockStakingRewardsHistoryBloc();
        // Foreign loadedAddress (addr2) while active address is addr1!
        when(() => stakeHist.loadedAddress).thenReturn(Address.parse(addr2));
        when(
          () => stakeHist.state,
        ).thenReturn(FetchPopulated<RewardHistoryList>(data: sampleHistory));
        whenListen(
          stakeHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );

        final _MockPillarRewardsHistoryBloc pillarHist =
            _MockPillarRewardsHistoryBloc();
        when(() => pillarHist.loadedAddress).thenReturn(Address.parse(addr2));
        when(
          () => pillarHist.state,
        ).thenReturn(FetchPopulated<RewardHistoryList>(data: sampleHistory));
        whenListen(
          pillarHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );

        final _MockCancelStakeBloc cancelStakeBloc = _MockCancelStakeBloc();
        when(
          () => cancelStakeBloc.state,
        ).thenReturn(const CancelStakeInitial());
        whenListen(cancelStakeBloc, const Stream<CancelStakeState>.empty());

        final _MockPillarsBloc pillarsBloc = _MockPillarsBloc();
        when(() => pillarsBloc.state).thenReturn(
          const InfiniteListState<PillarInfo>(
            status: InfiniteListStatus.success,
            data: <PillarInfo>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pillarsBloc,
          const Stream<InfiniteListState<PillarInfo>>.empty(),
        );

        final _MockUncollectedPillarRewardsBloc uncolPillar =
            _MockUncollectedPillarRewardsBloc();
        when(() => uncolPillar.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => uncolPillar.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolPillar,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );

        final _MockDelegationStatsBloc delStats = _MockDelegationStatsBloc();
        when(() => delStats.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => delStats.state,
        ).thenReturn(const FetchInitial<DelegationInfo>());
        whenListen(delStats, const Stream<FetchState<DelegationInfo>>.empty());

        final _MockDelegationBloc delBloc = _MockDelegationBloc();
        when(() => delBloc.state).thenReturn(const DelegationInitial());
        whenListen(delBloc, const Stream<DelegationState>.empty());

        final _MockUndelegateBloc undelBloc = _MockUndelegateBloc();
        when(() => undelBloc.state).thenReturn(const UndelegateInitial());
        whenListen(undelBloc, const Stream<UndelegateState>.empty());

        final Hash fusionId = Hash.digest(
          Uint8List.fromList(List<int>.filled(32, 9)),
        );
        final Hash fusionId2 = Hash.digest(
          Uint8List.fromList(List<int>.filled(32, 10)),
        );
        final _MockFusedPlasmaBloc fusedPlasmaBloc = _MockFusedPlasmaBloc();
        when(() => fusedPlasmaBloc.state).thenReturn(
          InfiniteListState<FusionEntryWrapper>(
            status: InfiniteListStatus.success,
            data: <FusionEntryWrapper>[
              FusionEntryWrapper(
                fusionEntry: FusionEntry.fromJson(<String, dynamic>{
                  'qsrAmount': '1000000000',
                  'beneficiary': addr1,
                  'expirationHeight': 1,
                  'id': fusionId.toString(),
                }),
                isRevocable: true,
              ),
              FusionEntryWrapper(
                fusionEntry: FusionEntry.fromJson(<String, dynamic>{
                  'qsrAmount': '1000000000',
                  'beneficiary': addr1,
                  'expirationHeight': 2,
                  'id': fusionId2.toString(),
                }),
                isRevocable: true,
              ),
            ],
            hasReachedMax: true,
          ),
        );
        whenListen(
          fusedPlasmaBloc,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
        );

        final _MockFusePlasmaBloc fuseBloc = _MockFusePlasmaBloc();
        when(() => fuseBloc.state).thenReturn(const FusePlasmaInitial());
        whenListen(fuseBloc, const Stream<FusePlasmaState>.empty());

        final StreamController<CancelPlasmaState> cancelCtrl =
            StreamController<CancelPlasmaState>.broadcast(sync: true);
        addTearDown(cancelCtrl.close);
        final _MockCancelPlasmaBloc cancelPlasmaBloc = _MockCancelPlasmaBloc();
        when(() => cancelPlasmaBloc.state).thenReturn(
          const CancelPlasmaInitial(),
        );
        whenListen(cancelPlasmaBloc, cancelCtrl.stream);

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());

        final _MockPlasmaStatsBloc plasmaStatsBloc = _MockPlasmaStatsBloc();
        when(() => plasmaStatsBloc.state).thenReturn(
          const InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          plasmaStatsBloc,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );

        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                stakesBloc: stakesBloc,
                uncollectedStakingRewardsBloc: uncolStake,
                stakingRewardsHistoryBloc: stakeHist,
                cancelStakeBloc: cancelStakeBloc,
                pillarsBloc: pillarsBloc,
                uncollectedPillarRewardsBloc: uncolPillar,
                pillarRewardsHistoryBloc: pillarHist,
                delegationBloc: delBloc,
                undelegateBloc: undelBloc,
                fusedPlasmaBloc: fusedPlasmaBloc,
                fusePlasmaBloc: fuseBloc,
                cancelPlasmaBloc: cancelPlasmaBloc,
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<DelegationStatsBloc>.value(value: delStats),
              BlocProvider<PlasmaStatsBloc>.value(value: plasmaStatsBloc),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Staking chart suppressed because history loadedAddress != addr1.
        expect(
          find.byKey(const Key('mobile_staking_rewards_chart')),
          findsNothing,
        );

        // Pillar chart also suppressed for foreign loadedAddress.
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Pillars'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_pillar_rewards_chart')),
          findsNothing,
        );

        // Start batch cancel on Plasma, switch to Staking mid-flight, then emit
        // CancelPlasmaDone and verify FusedPlasmaBloc still refreshes.
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Plasma'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('mobile_select_plasma_$fusionId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_plasma_batch_cancel_button')),
        );
        await tester.pumpAndSettle();
        // Confirm modal
        await tester.tap(find.textContaining('Cancel 1 fuse').last);
        await tester.pump(const Duration(milliseconds: 300));
        verify(
          () => cancelPlasmaBloc.add(
            any(
              that: isA<CancelPlasmaRequested>().having(
                (CancelPlasmaRequested e) => e.plasmaHash,
                'plasmaHash',
                fusionId,
              ),
            ),
          ),
        ).called(1);

        // Leave Plasma section while batch cancel is in flight.
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Staking'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        cancelCtrl.add(const CancelPlasmaDone());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();

        verify(
          () => fusedPlasmaBloc.add(
            any(
              that: isA<InfiniteListRefreshRequested>().having(
                (InfiniteListRefreshRequested e) => e.address,
                'address',
                Address.parse(addr1),
              ),
            ),
          ),
        ).called(1);
      },
    );

    testWidgets(
      'MobileNodeManagementScreen probes initial nodes once and displays '
      'editNodeError inline',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String node1 = 'wss://my.hc1node.com:35998';
        const String customNode = 'wss://custom.node:35998';
        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        const NodeManagementState state = NodeManagementState(
          nodes: <String>[node1, customNode],
          selectedNode: node1,
          confirmedNode: node1,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
          editNodeError: 'Node already exists',
          editNodeErrorTarget: customNode,
        );
        when(() => bloc.state).thenReturn(state);
        whenListen(bloc, const Stream<NodeManagementState>.empty());
        when(() => bloc.isDefaultNode(node1)).thenReturn(true);
        when(() => bloc.isDefaultNode(customNode)).thenReturn(false);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);

        final Map<String, int> probeCounts = <String, int>{};
        await tester.pumpWidget(
          _wrapApp(
            MobileNodeManagementScreen(
              bloc: bloc,
              probeNode: (String node) async {
                probeCounts[node] = (probeCounts[node] ?? 0) + 1;
                return const MobileNodeProbeResult(
                  reachable: true,
                  latencyMs: 25,
                  chainId: 1,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(probeCounts[node1], 1);
        expect(probeCounts[customNode], 1);
        expect(
          find.byKey(const Key('mobile_node_edit_error_1')),
          findsOneWidget,
        );
        expect(find.text('Node already exists'), findsOneWidget);
      },
    );

    testWidgets(
      'MobileReceiveSheet encodes resolved fallback token when switching to an '
      'address that does not hold the selected ZTS token',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Token customToken = Token(
          'Custom',
          'CST',
          'custom.example',
          BigInt.from(1000000),
          6,
          Address.parse(addr1),
          TokenStandard.fromBytes(Uint8List.fromList(List<int>.filled(10, 7))),
          BigInt.from(1000000),
          true,
          true,
          false,
        );
        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        when(() => balBloc.state).thenReturn(
          MultipleBalanceState(
            status: MultipleBalanceStatus.success,
            data: <String, AccountInfo>{
              addr1: AccountInfo(
                address: addr1,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(100000000),
                  ),
                  BalanceInfoListItem(
                    token: customToken,
                    balance: BigInt.from(5000000),
                  ),
                ],
              ),
              addr2: AccountInfo(
                address: addr2,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(100000000),
                  ),
                ],
              ),
            },
          ),
        );
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        String? sharedPayload;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileReceiveSheet(
                address: addr1,
                onShareText: (String text) async => sharedPayload = text,
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Enable payment request, select CST on addr1, enter amount 2.
        await tester.tap(
          find.byKey(const Key('mobile_receive_request_toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_receive_request_token_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('CST').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_receive_request_amount_field')),
          '2',
        );
        await tester.pumpAndSettle();

        // Switch to addr2 (which does not hold CST) -> falls back to ZNN (8
        // decimals) for both display and QR/Share payload.
        await tester.tap(
          find.byKey(const Key('mobile_receive_address_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Address 2').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('mobile_receive_share_button')));
        await tester.pumpAndSettle();

        expect(
          sharedPayload,
          'znn:$addr2?zts=${kZnnCoin.tokenStandard}&amount=200000000',
        );
      },
    );

    testWidgets(
      'MobileSendScreen immediately updates lookalike warning when contacts '
      'change in AppUiPreferencesNotifier',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        when(() => balBloc.state).thenReturn(
          MultipleBalanceState(
            status: MultipleBalanceStatus.success,
            data: <String, AccountInfo>{
              addr1: AccountInfo(
                address: addr1,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: kZnnCoin,
                    balance: BigInt.from(500000000),
                  ),
                ],
              ),
            },
          ),
        );
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());

        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        // Use a valid Zenon address whose first/last characters match a newly
        // added contact, but not addr1/addr2.
        const String contactAddr = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';
        kDefaultAddressList = <String?>[addr2];
        kSelectedAddress = addr2;
        kAddressLabelMap = <String, String>{addr2: 'Address 2'};

        await tester.pumpWidget(
          _wrapApp(
            MobileSendScreen(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              initialRecipient: addr1,
            ),
            providers: <SingleChildWidget>[
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Initially no contact matches addr1 as a lookalike.
        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsNothing,
        );

        // Adding a lookalike contact immediately surfaces the warning.
        await uiPrefs.saveContact(contactAddr, 'Alice');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'MobileSettingsTab rolls back kAutoEraseNumAttemptsKey on partial write '
      'failure and recovers wallet rename on metadata migration failure',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _SelectiveFailSharedPrefsService prefs =
            _SelectiveFailSharedPrefsService();
        prefs.store[kAutoEraseNumAttemptsKey] = 5.0;
        prefs.store[kAutoEraseEnabledKey] = true;
        prefs.failOnPutKeys.add(kAutoEraseEnabledKey);
        sharedPrefsService = prefs;
        kAutoEraseWalletLimit = 5.0;
        kAutoEraseWalletEnabled = true;

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'mobile_rename_rollback_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final File activeWallet = File(p.join(tempDir.path, 'Active'))
          ..writeAsStringSync('{}');
        final File otherWallet = File(p.join(tempDir.path, 'Other'))
          ..writeAsStringSync('{}');
        final String? prevWalletPath = kWalletPath;
        kWalletPath = activeWallet.path;
        addTearDown(() => kWalletPath = prevWalletPath);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final bool hadNotif = sl.isRegistered<NotificationsBloc>();
        final NotificationsBloc? prevNotif = hadNotif
            ? sl<NotificationsBloc>()
            : null;
        final NotificationsBloc tempNotif = NotificationsBloc(
          repository: _InMemoryNotificationsRepo(),
        );
        if (hadNotif) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(tempNotif);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await tempNotif.close();
          if (prevNotif != null) {
            sl.registerSingleton<NotificationsBloc>(prevNotif);
          }
        });

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: _FakeMobileAuthService(),
                listWalletFiles: () async => <WalletFileEntry>[
                  WalletFileEntry(
                    path: activeWallet.path,
                    fileName: 'Active',
                    displayName: 'Active',
                    baseAddress: addr1,
                    isHardwareWallet: false,
                  ),
                  WalletFileEntry(
                    path: otherWallet.path,
                    fileName: 'Other',
                    displayName: 'Other',
                    baseAddress: addr2,
                    isHardwareWallet: false,
                  ),
                ],
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tap attempt limit "10" while kAutoEraseEnabledKey write fails ->
        //    persisted kAutoEraseNumAttemptsKey rolls back to 5.0.
        final Finder attemptsCtrl = find.byKey(
          const Key('mobile_settings_auto_erase_attempts_control'),
        );
        await tester.scrollUntilVisible(
          attemptsCtrl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
          find.descendant(of: attemptsCtrl, matching: find.text('10')),
        );
        await tester.pumpAndSettle();
        expect(prefs.store[kAutoEraseNumAttemptsKey], 5.0);
        expect(kAutoEraseWalletLimit, 5.0);

        // 2. Rename Other wallet when metadata migration fails -> file rolls
        //    back to Other, and retrying once prefs recover succeeds cleanly.
        prefs.failOnPutKeys.clear();
        final String? otherFailedKey = unlockFailedAttemptsStorageKey(
          otherWallet.path,
        );
        expect(otherFailedKey, isNotNull);
        prefs.store[otherFailedKey!] = 2;
        prefs.failAllPuts = true;

        final Finder manageWalletsTile = find.byKey(
          const Key('mobile_settings_manage_wallets_tile'),
        );
        await tester.scrollUntilVisible(
          manageWalletsTile,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(manageWalletsTile);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('mobile_wallet_rename_Other')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_wallet_rename_field')),
          'Renamed',
        );
        await tester.pump();
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        // Error surfaced and file was rolled back to Other on metadata
        // migration failure.
        expect(find.textContaining('Simulated prefs failure'), findsOneWidget);
        expect(otherWallet.existsSync(), isTrue);
        expect(File(p.join(tempDir.path, 'Renamed')).existsSync(), isFalse);

        // Re-enable prefs and retry -> rename + metadata migration succeed.
        prefs.failAllPuts = false;
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        final String renamedPath = p.join(tempDir.path, 'Renamed');
        expect(File(renamedPath).existsSync(), isTrue);
        expect(otherWallet.existsSync(), isFalse);
        expect(
          prefs.store[unlockFailedAttemptsStorageKey(renamedPath)],
          2,
        );
      },
    );

    testWidgets(
      'MobileReceiveSheet rejects excess fractional digits and withholds QR '
      'payment payload until exactly representable',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Token zeroDecimalToken = Token(
          'NFT',
          'NFT',
          'nft.example',
          BigInt.from(100),
          0,
          Address.parse(addr1),
          TokenStandard.fromBytes(Uint8List.fromList(List<int>.filled(10, 8))),
          BigInt.from(100),
          true,
          true,
          false,
        );
        final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
        when(() => balBloc.state).thenReturn(
          MultipleBalanceState(
            status: MultipleBalanceStatus.success,
            data: <String, AccountInfo>{
              addr1: AccountInfo(
                address: addr1,
                blockCount: 1,
                balanceInfoList: <BalanceInfoListItem>[
                  BalanceInfoListItem(
                    token: zeroDecimalToken,
                    balance: BigInt.from(5),
                  ),
                ],
              ),
            },
          ),
        );
        whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

        String? sharedPayload;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileReceiveSheet(
                address: addr1,
                onShareText: (String text) async => sharedPayload = text,
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('mobile_receive_request_toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_receive_request_token_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('NFT').last);
        await tester.pumpAndSettle();

        // Entering 1.9 for a 0-decimal token shows error and withholds URI.
        await tester.enterText(
          find.byKey(const Key('mobile_receive_request_amount_field')),
          '1.9',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('whole number'), findsOneWidget);
        await tester.tap(find.byKey(const Key('mobile_receive_share_button')));
        await tester.pumpAndSettle();
        expect(sharedPayload, addr1);

        // Valid whole number 2 produces exact znn: payment URI (compatible with
        // parseMobileQrPayload even when token symbols start with digits).
        await tester.enterText(
          find.byKey(const Key('mobile_receive_request_amount_field')),
          '2',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('mobile_receive_share_button')));
        await tester.pumpAndSettle();
        expect(
          sharedPayload,
          'znn:$addr1?zts=${zeroDecimalToken.tokenStandard}&amount=2',
        );
        final MobileQrScanResult? parsed = parseMobileQrPayload(sharedPayload);
        expect(parsed, isA<MobileQrPayment>());
        final MobileQrPayment payment = parsed! as MobileQrPayment;
        expect(payment.amount, BigInt.from(2));
        expect(
          payment.tokenStandard,
          zeroDecimalToken.tokenStandard.toString(),
        );
      },
    );

    testWidgets(
      'MobileEarnTab hides reward history charts when hideBalances is enabled '
      'and MobileNodeManagementScreen provides default PeersBloc when zenon '
      'is initialized',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final StreamController<bool> wsCtrl =
            StreamController<bool>.broadcast();
        addTearDown(wsCtrl.close);
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => wsCtrl.stream);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        zenon = mockZenon;

        // 1. MobileNodeManagementScreen without explicit peersBloc still
        //    renders the collapsible Peers card using route-owned PeersBloc.
        const String node1 = 'wss://my.hc1node.com:35998';
        final _MockNodeManagementBloc nodeBloc = _MockNodeManagementBloc();
        when(() => nodeBloc.state).thenReturn(
          const NodeManagementState(
            nodes: <String>[node1],
            selectedNode: node1,
            confirmedNode: node1,
            clientChainId: 1,
            connectedNodeChainId: 1,
            autoReceive: true,
          ),
        );
        whenListen(nodeBloc, const Stream<NodeManagementState>.empty());
        when(() => nodeBloc.isDefaultNode(node1)).thenReturn(true);
        when(() => nodeBloc.isCommunityNode(any())).thenReturn(false);

        await tester.pumpWidget(
          _wrapApp(
            MobileNodeManagementScreen(
              bloc: nodeBloc,
              probeNode: (_) async => const MobileNodeProbeResult(
                reachable: true,
                latencyMs: 20,
                chainId: 1,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final Finder peersToggle = find.byKey(
          const Key('mobile_node_peers_toggle'),
        );
        await tester.scrollUntilVisible(
          peersToggle,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(peersToggle, findsOneWidget);

        // 2. MobileEarnTab hides Staking & Pillar reward charts in privacy
        //    mode.
        final RewardHistoryList history = RewardHistoryList.fromJson(
          const <String, dynamic>{
            'count': 1,
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'epoch': 10,
                'znnAmount': '100000000',
                'qsrAmount': '200000000',
              },
            ],
          },
        );
        final _MockStakesBloc stakesBloc = _MockStakesBloc();
        when(() => stakesBloc.totalStakedAmount).thenReturn(BigInt.zero);
        when(() => stakesBloc.state).thenReturn(
          const InfiniteListState<StakeEntry>(
            status: InfiniteListStatus.success,
            data: <StakeEntry>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          stakesBloc,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
        );
        final _MockUncollectedStakingRewardsBloc uncolStake =
            _MockUncollectedStakingRewardsBloc();
        when(() => uncolStake.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => uncolStake.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolStake,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        final _MockStakingRewardsHistoryBloc stakeHist =
            _MockStakingRewardsHistoryBloc();
        when(() => stakeHist.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => stakeHist.state,
        ).thenReturn(FetchPopulated<RewardHistoryList>(data: history));
        whenListen(
          stakeHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );
        final _MockPillarRewardsHistoryBloc pillarHist =
            _MockPillarRewardsHistoryBloc();
        when(() => pillarHist.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => pillarHist.state,
        ).thenReturn(FetchPopulated<RewardHistoryList>(data: history));
        whenListen(
          pillarHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );
        final _MockCancelStakeBloc cancelStake = _MockCancelStakeBloc();
        when(() => cancelStake.state).thenReturn(const CancelStakeInitial());
        whenListen(cancelStake, const Stream<CancelStakeState>.empty());
        final _MockPillarsBloc pillarsBloc = _MockPillarsBloc();
        when(() => pillarsBloc.state).thenReturn(
          const InfiniteListState<PillarInfo>(
            status: InfiniteListStatus.success,
            data: <PillarInfo>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pillarsBloc,
          const Stream<InfiniteListState<PillarInfo>>.empty(),
        );
        final _MockUncollectedPillarRewardsBloc uncolPillar =
            _MockUncollectedPillarRewardsBloc();
        when(() => uncolPillar.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => uncolPillar.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolPillar,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        final _MockDelegationStatsBloc delStats = _MockDelegationStatsBloc();
        when(() => delStats.loadedAddress).thenReturn(Address.parse(addr1));
        when(
          () => delStats.state,
        ).thenReturn(const FetchInitial<DelegationInfo>());
        whenListen(delStats, const Stream<FetchState<DelegationInfo>>.empty());
        final _MockDelegationBloc delBloc = _MockDelegationBloc();
        when(() => delBloc.state).thenReturn(const DelegationInitial());
        whenListen(delBloc, const Stream<DelegationState>.empty());
        final _MockUndelegateBloc undelBloc = _MockUndelegateBloc();
        when(() => undelBloc.state).thenReturn(const UndelegateInitial());
        whenListen(undelBloc, const Stream<UndelegateState>.empty());
        final _MockFusedPlasmaBloc fusedBloc = _MockFusedPlasmaBloc();
        when(() => fusedBloc.state).thenReturn(
          const InfiniteListState<FusionEntryWrapper>(
            status: InfiniteListStatus.success,
            data: <FusionEntryWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          fusedBloc,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
        );
        final _MockFusePlasmaBloc fuseBloc = _MockFusePlasmaBloc();
        when(() => fuseBloc.state).thenReturn(const FusePlasmaInitial());
        whenListen(fuseBloc, const Stream<FusePlasmaState>.empty());
        final _MockCancelPlasmaBloc cancelPlasma = _MockCancelPlasmaBloc();
        when(() => cancelPlasma.state).thenReturn(const CancelPlasmaInitial());
        whenListen(cancelPlasma, const Stream<CancelPlasmaState>.empty());
        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());
        final _MockPlasmaStatsBloc plasmaStats = _MockPlasmaStatsBloc();
        when(() => plasmaStats.state).thenReturn(
          const InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          plasmaStats,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        uiPrefs.toggleHideBalances();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileEarnTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                stakesBloc: stakesBloc,
                uncollectedStakingRewardsBloc: uncolStake,
                stakingRewardsHistoryBloc: stakeHist,
                cancelStakeBloc: cancelStake,
                pillarsBloc: pillarsBloc,
                uncollectedPillarRewardsBloc: uncolPillar,
                pillarRewardsHistoryBloc: pillarHist,
                delegationBloc: delBloc,
                undelegateBloc: undelBloc,
                fusedPlasmaBloc: fusedBloc,
                fusePlasmaBloc: fuseBloc,
                cancelPlasmaBloc: cancelPlasma,
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<DelegationStatsBloc>.value(value: delStats),
              BlocProvider<PlasmaStatsBloc>.value(value: plasmaStats),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_staking_rewards_chart')),
          findsNothing,
        );
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Pillars'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_pillar_rewards_chart')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'MobileActivityTab isolates custom address scope from shared Wallet '
      'PendingTransactionsBloc and LatestTransactionsBloc when zenon is ready',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final StreamController<bool> wsCtrl =
            StreamController<bool>.broadcast();
        addTearDown(wsCtrl.close);
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => wsCtrl.stream);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(
          () => mockLedger.getAccountBlocksByPage(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
        );
        when(
          () => mockLedger.getUnreceivedBlocksByAddress(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
        );
        zenon = mockZenon;

        final _MockLatestTransactionsBloc sharedLatest =
            _MockLatestTransactionsBloc();
        when(() => sharedLatest.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          sharedLatest,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );
        final _MockPendingTransactionsBloc sharedPending =
            _MockPendingTransactionsBloc();
        when(() => sharedPending.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          sharedPending,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileActivityTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onRefreshRequested: () async {},
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<LatestTransactionsBloc>.value(value: sharedLatest),
              BlocProvider<PendingTransactionsBloc>.value(value: sharedPending),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Scope Activity to addr2 while kSelectedAddress is addr1 -> isolated
        // BLoCs query addr2 without mutating shared Wallet BLoCs.
        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_activity_scope_addr_$addr2')),
        );
        await tester.pumpAndSettle();

        verifyNever(() => sharedLatest.add(any()));
        verifyNever(() => sharedPending.add(any()));
      },
    );

    testWidgets(
      'MobileActivityTab labels Undelegate calls as Undelegated and refreshes '
      'isolated scoped lists after background AutoReceiveTxWorker completes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockAutoReceiveTxWorker worker = _MockAutoReceiveTxWorker();
        final StreamController<AutoReceiveTxState> workerStates =
            StreamController<AutoReceiveTxState>.broadcast();
        addTearDown(workerStates.close);
        when(() => worker.running).thenReturn(false);
        when(() => worker.state).thenReturn(const AutoReceiveTxState());
        when(() => worker.stream).thenAnswer((_) => workerStates.stream);
        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        sl.registerSingleton<AutoReceiveTxWorker>(worker);
        addTearDown(() async {
          if (sl.isRegistered<AutoReceiveTxWorker>()) {
            await sl.unregister<AutoReceiveTxWorker>();
          }
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final StreamController<bool> wsCtrl =
            StreamController<bool>.broadcast();
        addTearDown(wsCtrl.close);
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => wsCtrl.stream);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        int addr2LatestCalls = 0;
        int addr2PendingCalls = 0;
        when(
          () => mockLedger.getAccountBlocksByPage(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation inv) async {
          if (inv.positionalArguments.first.toString() == addr2) {
            addr2LatestCalls += 1;
          }
          return AccountBlockList(count: 0, list: <AccountBlock>[]);
        });
        when(
          () => mockLedger.getUnreceivedBlocksByAddress(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation inv) async {
          if (inv.positionalArguments.first.toString() == addr2) {
            addr2PendingCalls += 1;
          }
          return AccountBlockList(count: 0, list: <AccountBlock>[]);
        });
        zenon = mockZenon;

        final List<int> undelegateData = Definitions.pillar.encodeFunction(
          'Undelegate',
          const <Object>[],
        );
        final AccountBlock undelegateBlock = AccountBlock.fromJson(
          <String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'blockType': BlockTypeEnum.userSend.index,
            'hash': Hash.digest(
              Uint8List.fromList(<int>[7, 7, 7]),
            ).toString(),
            'previousHash': emptyHash.toString(),
            'height': 12,
            'momentumAcknowledged': <String, dynamic>{
              'hash': emptyHash.toString(),
              'height': 112,
            },
            'address': addr1,
            'toAddress': pillarAddress.toString(),
            'amount': '0',
            'tokenStandard': znnTokenStandard,
            'fromBlockHash': emptyHash.toString(),
            'descendantBlocks': const <dynamic>[],
            'data': base64Encode(undelegateData),
            'fusedPlasma': 21000,
            'difficulty': 0,
            'nonce': '0000000000000000',
            'basePlasma': 21000,
            'usedPlasma': 21000,
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'token': kZnnCoin.toJson(),
          },
        );

        final _MockLatestTransactionsBloc sharedLatest =
            _MockLatestTransactionsBloc();
        when(() => sharedLatest.state).thenReturn(
          InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[undelegateBlock],
            hasReachedMax: true,
          ),
        );
        whenListen(
          sharedLatest,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );
        final _MockPendingTransactionsBloc sharedPending =
            _MockPendingTransactionsBloc();
        when(() => sharedPending.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          sharedPending,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
        );

        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileActivityTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onRefreshRequested: () async {},
              ),
            ),
            providers: <SingleChildWidget>[
              BlocProvider<LatestTransactionsBloc>.value(value: sharedLatest),
              BlocProvider<PendingTransactionsBloc>.value(value: sharedPending),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Undelegated'), findsOneWidget);
        expect(find.text('Delegated'), findsNothing);

        // Scope Activity to addr2, then emit a background auto-receive
        // completion -> isolated addr2 blocs refresh automatically.
        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_activity_scope_addr_$addr2')),
        );
        await tester.pumpAndSettle();
        final int latestBefore = addr2LatestCalls;
        final int pendingBefore = addr2PendingCalls;

        workerStates.add(const AutoReceiveTxState(isRunning: true));
        await tester.pump();
        workerStates.add(
          const AutoReceiveTxState(notificationSequence: 1),
        );
        await tester.pumpAndSettle();

        expect(addr2LatestCalls, greaterThan(latestBefore));
        expect(addr2PendingCalls, greaterThan(pendingBefore));
      },
    );

    testWidgets(
      'MobileNodeManagementScreen rejects probe results for removed nodes and '
      'retries PeersRequested when expanding from PeersFailure',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String nodeA = 'wss://my.hc1node.com:35998';
        const String nodeB = 'wss://custom.example.org:35998';
        final StreamController<NodeManagementState> nodeStates =
            StreamController<NodeManagementState>.broadcast();
        addTearDown(nodeStates.close);

        NodeManagementState currentNodeState = const NodeManagementState(
          nodes: <String>[nodeA, nodeB],
          selectedNode: nodeA,
          confirmedNode: nodeA,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
        );
        final _MockNodeManagementBloc nodeBloc = _MockNodeManagementBloc();
        when(() => nodeBloc.state).thenAnswer((_) => currentNodeState);
        when(() => nodeBloc.stream).thenAnswer((_) => nodeStates.stream);
        when(() => nodeBloc.isDefaultNode(nodeA)).thenReturn(true);
        when(() => nodeBloc.isDefaultNode(nodeB)).thenReturn(false);
        when(() => nodeBloc.isCommunityNode(any())).thenReturn(false);

        final _MockPeersBloc peersBloc = _MockPeersBloc();
        when(() => peersBloc.state).thenReturn(
          PeersFailure(exception: SyriusException('Network error')),
        );
        whenListen(peersBloc, const Stream<PeersState>.empty());

        final Completer<MobileNodeProbeResult> staleNodeBProbe =
            Completer<MobileNodeProbeResult>();
        int nodeBProbes = 0;

        await tester.pumpWidget(
          _wrapApp(
            MobileNodeManagementScreen(
              bloc: nodeBloc,
              peersBloc: peersBloc,
              probeNode: (String url) async {
                if (url == nodeA) {
                  return const MobileNodeProbeResult(
                    reachable: true,
                    latencyMs: 25,
                    chainId: 1,
                  );
                }
                nodeBProbes += 1;
                if (nodeBProbes == 1) {
                  return await staleNodeBProbe.future;
                }
                return const MobileNodeProbeResult(
                  reachable: true,
                  latencyMs: 77,
                  chainId: 1,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(nodeBProbes, 1);

        // Remove nodeB while its first probe is still in flight.
        currentNodeState = const NodeManagementState(
          nodes: <String>[nodeA],
          selectedNode: nodeA,
          confirmedNode: nodeA,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
        );
        nodeStates.add(currentNodeState);
        await tester.pumpAndSettle();

        // Stale probe completes after removal -> ignored; re-adding nodeB
        // triggers a fresh probe instead of keeping stale cached state.
        staleNodeBProbe.complete(
          const MobileNodeProbeResult(
            reachable: true,
            latencyMs: 999,
            chainId: 1,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('999 ms'), findsNothing);

        currentNodeState = const NodeManagementState(
          nodes: <String>[nodeA, nodeB],
          selectedNode: nodeA,
          confirmedNode: nodeA,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
        );
        nodeStates.add(currentNodeState);
        await tester.pumpAndSettle();
        expect(nodeBProbes, 2);
        expect(find.textContaining('77 ms'), findsOneWidget);

        // Expanding Peers card from PeersFailure retries PeersRequested.
        final Finder peersToggle = find.byKey(
          const Key('mobile_node_peers_toggle'),
        );
        await tester.ensureVisible(peersToggle);
        await tester.tap(peersToggle);
        await tester.pumpAndSettle();
        verify(
          () => peersBloc.add(const PeersRequested(reset: true)),
        ).called(1);
      },
    );

    testWidgets(
      'MobileEarnTab right-aligns short reward history spots on 7-day axis, '
      'updates Pillar detail sheet Delegate button live, and refreshes on '
      'network change',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        zenon = mockZenon;

        final _MockStakesBloc stakesBloc = _MockStakesBloc();
        when(() => stakesBloc.state).thenReturn(
          const InfiniteListState<StakeEntry>(
            status: InfiniteListStatus.success,
            data: <StakeEntry>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          stakesBloc,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
        );
        final _MockUncollectedStakingRewardsBloc uncolStake =
            _MockUncollectedStakingRewardsBloc();
        when(
          () => uncolStake.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolStake,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        final _MockStakingRewardsHistoryBloc stakeHist =
            _MockStakingRewardsHistoryBloc();
        when(() => stakeHist.loadedAddress).thenReturn(Address.parse(addr1));
        when(() => stakeHist.state).thenReturn(
          FetchPopulated<RewardHistoryList>(
            data: RewardHistoryList.fromJson(const <String, dynamic>{
              'count': 2,
              'list': <Map<String, dynamic>>[
                <String, dynamic>{
                  'epoch': 10,
                  'znnAmount': '0',
                  'qsrAmount': '300000000',
                },
                <String, dynamic>{
                  'epoch': 9,
                  'znnAmount': '0',
                  'qsrAmount': '200000000',
                },
              ],
            }),
          ),
        );
        whenListen(
          stakeHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );
        final _MockCancelStakeBloc cancelStake = _MockCancelStakeBloc();
        when(() => cancelStake.state).thenReturn(const CancelStakeInitial());
        whenListen(cancelStake, const Stream<CancelStakeState>.empty());

        final PillarInfo pillar = PillarInfo.fromJson(const <String, dynamic>{
          'name': 'AlphaPillar',
          'rank': 0,
          'type': 1,
          'ownerAddress': addr1,
          'producerAddress': addr1,
          'withdrawAddress': addr1,
          'giveMomentumRewardPercentage': 50,
          'giveDelegateRewardPercentage': 50,
          'isRevocable': false,
          'revokeCooldown': 0,
          'revokeTimestamp': 0,
          'currentStats': <String, dynamic>{
            'producedMomentums': 100,
            'expectedMomentums': 100,
          },
          'weight': '1000000000000',
        });
        final _MockPillarsBloc pillarsBloc = _MockPillarsBloc();
        when(() => pillarsBloc.state).thenReturn(
          InfiniteListState<PillarInfo>(
            status: InfiniteListStatus.success,
            data: <PillarInfo>[pillar],
            hasReachedMax: true,
          ),
        );
        whenListen(
          pillarsBloc,
          const Stream<InfiniteListState<PillarInfo>>.empty(),
        );
        final _MockUncollectedPillarRewardsBloc uncolPillar =
            _MockUncollectedPillarRewardsBloc();
        when(
          () => uncolPillar.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        whenListen(
          uncolPillar,
          const Stream<FetchState<UncollectedReward>>.empty(),
        );
        final _MockPillarRewardsHistoryBloc pillarHist =
            _MockPillarRewardsHistoryBloc();
        when(
          () => pillarHist.state,
        ).thenReturn(const FetchInitial<RewardHistoryList>());
        whenListen(
          pillarHist,
          const Stream<FetchState<RewardHistoryList>>.empty(),
        );
        final _MockDelegationStatsBloc delStats = _MockDelegationStatsBloc();
        when(
          () => delStats.state,
        ).thenReturn(const FetchInitial<DelegationInfo>());
        whenListen(delStats, const Stream<FetchState<DelegationInfo>>.empty());

        final StreamController<DelegationState> delStream =
            StreamController<DelegationState>.broadcast();
        addTearDown(delStream.close);
        DelegationState currentDelState = const DelegationLoading();
        final _MockDelegationBloc delBloc = _MockDelegationBloc();
        when(() => delBloc.state).thenAnswer((_) => currentDelState);
        when(() => delBloc.stream).thenAnswer((_) => delStream.stream);

        final _MockUndelegateBloc undelBloc = _MockUndelegateBloc();
        when(() => undelBloc.state).thenReturn(const UndelegateInitial());
        whenListen(undelBloc, const Stream<UndelegateState>.empty());
        final _MockFusedPlasmaBloc fusedBloc = _MockFusedPlasmaBloc();
        when(() => fusedBloc.state).thenReturn(
          const InfiniteListState<FusionEntryWrapper>(
            status: InfiniteListStatus.success,
            data: <FusionEntryWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          fusedBloc,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
        );
        final _MockFusePlasmaBloc fuseBloc = _MockFusePlasmaBloc();
        when(() => fuseBloc.state).thenReturn(const FusePlasmaInitial());
        whenListen(fuseBloc, const Stream<FusePlasmaState>.empty());
        final _MockCancelPlasmaBloc cancelPlasma = _MockCancelPlasmaBloc();
        when(() => cancelPlasma.state).thenReturn(const CancelPlasmaInitial());
        whenListen(cancelPlasma, const Stream<CancelPlasmaState>.empty());
        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen(sendBloc, const Stream<SendTransactionState>.empty());
        final _MockPlasmaStatsBloc plasmaStats = _MockPlasmaStatsBloc();
        when(() => plasmaStats.state).thenReturn(
          const InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[],
            hasReachedMax: true,
          ),
        );
        whenListen(
          plasmaStats,
          const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
        );
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(addrNotifier.dispose);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        Widget buildEarn(WalletNetwork net) => _wrapApp(
          Scaffold(
            body: MobileEarnTab(
              network: net,
              stakesBloc: stakesBloc,
              uncollectedStakingRewardsBloc: uncolStake,
              stakingRewardsHistoryBloc: stakeHist,
              cancelStakeBloc: cancelStake,
              pillarsBloc: pillarsBloc,
              uncollectedPillarRewardsBloc: uncolPillar,
              pillarRewardsHistoryBloc: pillarHist,
              delegationBloc: delBloc,
              undelegateBloc: undelBloc,
              fusedPlasmaBloc: fusedBloc,
              fusePlasmaBloc: fuseBloc,
              cancelPlasmaBloc: cancelPlasma,
            ),
          ),
          providers: <SingleChildWidget>[
            BlocProvider<SendTransactionBloc>.value(value: sendBloc),
            BlocProvider<DelegationStatsBloc>.value(value: delStats),
            BlocProvider<PlasmaStatsBloc>.value(value: plasmaStats),
            ChangeNotifierProvider<SelectedAddressNotifier>.value(
              value: addrNotifier,
            ),
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: uiPrefs,
            ),
          ],
        );

        await tester.pumpWidget(
          buildEarn(WalletNetwork.zenon(rpcUrl: 'wss://node1.example:35998')),
        );
        await tester.pumpAndSettle();

        // 1. Short 2-epoch history aligns to trailing x=5 and x=6 on 7-day
        //    axis.
        final StandardChart chart = tester.widget<StandardChart>(
          find.byType(StandardChart),
        );
        expect(
          chart.lineBarsData.single.spots.map((FlSpot s) => s.x).toList(),
          <double>[5, 6],
        );

        // 2. Switching network refreshes network-scoped Earn BLoCs.
        await tester.pumpWidget(
          buildEarn(
            WalletNetwork.zenon(
              rpcUrl: 'wss://node2.example:35998',
              chainIdentifier: 3,
            ),
          ),
        );
        await tester.pumpAndSettle();
        verify(
          () => stakesBloc.add(
            InfiniteListRefreshRequested(address: Address.parse(addr1)),
          ),
        ).called(1);
        verify(
          () => pillarsBloc.add(const InfiniteListRefreshRequested()),
        ).called(1);

        // 3. Open Pillar detail sheet while DelegationLoading -> Delegate
        //    button disabled, then reactively enables when loading finishes.
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('mobile_earn_segment_control')),
            matching: find.text('Pillars'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('mobile_pillar_row_AlphaPillar')),
        );
        await tester.pumpAndSettle();

        final Finder delegateBtn = find.byKey(
          const Key('mobile_pillar_sheet_delegate_AlphaPillar'),
        );
        expect(delegateBtn, findsOneWidget);
        expect(
          tester.widget<SyriusGradientButton>(delegateBtn).onPressed,
          isNull,
        );

        currentDelState = const DelegationInitial();
        delStream.add(currentDelState);
        await tester.pump();
        await tester.pump();
        expect(
          tester.widget<SyriusGradientButton>(delegateBtn).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'MobileSettingsTab rename retry to a different target clears '
      'intermediate backup metadata and keeps cleanup retryable on failure',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_rename_retry_backup_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final String activePath = p.join(tempDir.path, 'Active');
        final String pathA = p.join(tempDir.path, 'WalletA');
        final String pathB = p.join(tempDir.path, 'WalletB');
        final String pathC = p.join(tempDir.path, 'WalletC');
        File(activePath).writeAsStringSync('{}');
        File(pathA).writeAsStringSync('{"wallet":"A"}');
        final String? prevWalletPath = kWalletPath;
        kWalletPath = activePath;
        addTearDown(() => kWalletPath = prevWalletPath);

        final String backupKeyA = walletBackupStatusStorageKey(pathA)!;
        final String backupKeyB = walletBackupStatusStorageKey(pathB)!;
        final String backupKeyC = walletBackupStatusStorageKey(pathC)!;
        final String failedKeyA = unlockFailedAttemptsStorageKey(pathA)!;
        const String backupPayload =
            '{"status":"backedUp","updatedAtMillis":1700000000000}';

        final _SelectiveFailSharedPrefsService prefs =
            _SelectiveFailSharedPrefsService();
        prefs.store[failedKeyA] = 2;
        prefs.store[backupKeyA] = backupPayload;
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = prefs;
        addTearDown(() => sharedPrefsService = previousPrefs);

        final bool hadNotif = sl.isRegistered<NotificationsBloc>();
        final NotificationsBloc? prevNotif = hadNotif
            ? sl<NotificationsBloc>()
            : null;
        final NotificationsBloc tempNotif = NotificationsBloc(
          repository: _InMemoryNotificationsRepo(),
        );
        if (hadNotif) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(tempNotif);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await tempNotif.close();
          if (prevNotif != null) {
            sl.registerSingleton<NotificationsBloc>(prevNotif);
          }
        });

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final _FakeMobileAuthService authService = _FakeMobileAuthService();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: authService,
                listWalletFiles: () async => <WalletFileEntry>[
                  WalletFileEntry(
                    path: activePath,
                    fileName: 'Active',
                    displayName: 'Active',
                    baseAddress: addr1,
                    isHardwareWallet: false,
                  ),
                  WalletFileEntry(
                    path: pathA,
                    fileName: 'WalletA',
                    displayName: 'WalletA',
                    baseAddress: addr2,
                    isHardwareWallet: false,
                  ),
                ],
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final Finder manageWallets = find.byKey(
          const Key('mobile_settings_manage_wallets_tile'),
        );
        await tester.scrollUntilVisible(
          manageWallets,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(manageWallets);
        await tester.pumpAndSettle();
        await tester.tap(manageWallets);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('mobile_wallet_rename_WalletA')));
        await tester.pumpAndSettle();

        // Attempt 1: A -> B writes backupKeyB, then fails deleting failedKeyA
        // AND fails reverting backupKeyB -> file remains at B with stale
        // backup metadata on B.
        prefs.shouldFailPut = (String key, dynamic value) =>
            value == null && (key == failedKeyA || key == backupKeyB);
        await tester.enterText(
          find.byKey(const Key('mobile_wallet_rename_field')),
          'WalletB',
        );
        await tester.pump();
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(File(pathB).existsSync(), isTrue);
        expect(File(pathA).existsSync(), isFalse);
        expect(prefs.store[backupKeyB], backupPayload);

        // Attempt 2: Retry with different target C. Migration A -> C succeeds,
        // then intermediate backup cleanup for B throws transiently -> dialog
        // stays open so cleanup can be retried while C's file & metadata stay
        // intact.
        prefs.shouldFailPut = (String key, dynamic value) =>
            value == null && key == backupKeyB;
        await tester.enterText(
          find.byKey(const Key('mobile_wallet_rename_field')),
          'WalletC',
        );
        await tester.pump();
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(File(pathC).existsSync(), isTrue);
        expect(prefs.store[backupKeyC], backupPayload);
        expect(
          find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          findsOneWidget,
        );

        // Attempt 3: Cleanup retry succeeds -> B's stale backup is removed,
        // C's backup stays intact, and dialog closes cleanly.
        prefs.shouldFailPut = null;
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(prefs.get(backupKeyA), isNull);
        expect(prefs.get(backupKeyB), isNull);
        expect(prefs.get(unlockFailedAttemptsStorageKey(pathB)!), isNull);
        expect(prefs.get(backupKeyC), backupPayload);
        expect(
          authService.clearedWalletPaths,
          containsAll(<String>[pathA, pathB]),
        );
        expect(authService.clearedWalletPaths, isNot(contains(pathC)));
        expect(
          find.byKey(const Key('mobile_wallet_rename_confirm_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'MobileSettingsTab clears stored biometric credential when removing an '
      'inactive wallet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_remove_wallet_bio_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final String activePath = p.join(tempDir.path, 'Active');
        File(activePath).writeAsStringSync('{}');
        late final String removePath;
        await tester.runAsync(() async {
          final KeyStoreWalletFile created = await KeyStoreWalletFile.create(
            'abstract affair idle position alien fluid board ordinary exist '
            'afraid chapter wood wood guide sun walnut crew perfect place '
            'firm poverty model side million',
            'RemovePass1!',
            name: 'ToRemove',
            walletDirectory: tempDir,
          );
          removePath = created.walletPath;
          await created.close();
        });
        expect(File(removePath).existsSync(), isTrue);

        final String? prevWalletPath = kWalletPath;
        kWalletPath = activePath;
        addTearDown(() => kWalletPath = prevWalletPath);

        final _SelectiveFailSharedPrefsService prefs =
            _SelectiveFailSharedPrefsService();
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = prefs;
        addTearDown(() => sharedPrefsService = previousPrefs);

        final bool hadNotif = sl.isRegistered<NotificationsBloc>();
        final NotificationsBloc? prevNotif = hadNotif
            ? sl<NotificationsBloc>()
            : null;
        final NotificationsBloc tempNotif = NotificationsBloc(
          repository: _InMemoryNotificationsRepo(),
        );
        if (hadNotif) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(tempNotif);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await tempNotif.close();
          if (prevNotif != null) {
            sl.registerSingleton<NotificationsBloc>(prevNotif);
          }
        });

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final _FakeMobileAuthService authService = _FakeMobileAuthService();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: authService,
                listWalletFiles: () async => <WalletFileEntry>[
                  WalletFileEntry(
                    path: activePath,
                    fileName: 'Active',
                    displayName: 'Active',
                    baseAddress: addr1,
                    isHardwareWallet: false,
                  ),
                  WalletFileEntry(
                    path: removePath,
                    fileName: 'ToRemove',
                    displayName: 'ToRemove',
                    baseAddress: addr2,
                    isHardwareWallet: false,
                  ),
                ],
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final Finder manageWallets = find.byKey(
          const Key('mobile_settings_manage_wallets_tile'),
        );
        await tester.scrollUntilVisible(
          manageWallets,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(manageWallets);
        await tester.pumpAndSettle();
        await tester.tap(manageWallets);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('mobile_wallet_remove_ToRemove')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).last, 'RemovePass1!');
        await tester.pump();
        await tester.tap(find.text('Remove wallet'));
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (!File(removePath).existsSync() &&
              authService.clearedWalletPaths.contains(removePath)) {
            break;
          }
        }
        await tester.pump(const Duration(milliseconds: 300));

        expect(File(removePath).existsSync(), isFalse);
        expect(authService.clearedWalletPaths, contains(removePath));
      },
    );

    testWidgets(
      'MobileSettingsTab reports biometric cleanup errors when removing an '
      'inactive wallet while still finishing local wallet cleanup',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_remove_wallet_bio_err_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final String activePath = p.join(tempDir.path, 'Active');
        File(activePath).writeAsStringSync('{}');
        late final String removePath;
        await tester.runAsync(() async {
          final KeyStoreWalletFile created = await KeyStoreWalletFile.create(
            'abstract affair idle position alien fluid board ordinary exist '
            'afraid chapter wood wood guide sun walnut crew perfect place '
            'firm poverty model side million',
            'RemovePass1!',
            name: 'BioErrorWallet',
            walletDirectory: tempDir,
          );
          removePath = created.walletPath;
          await created.close();
        });

        final String? prevWalletPath = kWalletPath;
        kWalletPath = activePath;
        addTearDown(() => kWalletPath = prevWalletPath);

        final _SelectiveFailSharedPrefsService prefs =
            _SelectiveFailSharedPrefsService();
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = prefs;
        addTearDown(() => sharedPrefsService = previousPrefs);

        final String? failedKey = unlockFailedAttemptsStorageKey(removePath);
        await prefs.put(failedKey!, 2);

        final bool hadNotif = sl.isRegistered<NotificationsBloc>();
        final NotificationsBloc? prevNotif = hadNotif
            ? sl<NotificationsBloc>()
            : null;
        final _InMemoryNotificationsRepo notifRepo =
            _InMemoryNotificationsRepo();
        final NotificationsBloc tempNotif = NotificationsBloc(
          repository: notifRepo,
        );
        if (hadNotif) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(tempNotif);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await tempNotif.close();
          if (prevNotif != null) {
            sl.registerSingleton<NotificationsBloc>(prevNotif);
          }
        });

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        final TextScalingNotifier scaleNotifier = TextScalingNotifier();
        addTearDown(scaleNotifier.dispose);
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        addTearDown(themeNotifier.dispose);
        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..clearStoredCredentialError = StateError('os keystore delete error');

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MobileSettingsTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onChangeAutoLockTime: () async {},
                mobileAuthService: authService,
                listWalletFiles: () async => <WalletFileEntry>[
                  WalletFileEntry(
                    path: activePath,
                    fileName: 'Active',
                    displayName: 'Active',
                    baseAddress: addr1,
                    isHardwareWallet: false,
                  ),
                  WalletFileEntry(
                    path: removePath,
                    fileName: 'BioErrorWallet',
                    displayName: 'BioErrorWallet',
                    baseAddress: addr2,
                    isHardwareWallet: false,
                  ),
                ],
              ),
            ),
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: scaleNotifier,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final Finder manageWallets = find.byKey(
          const Key('mobile_settings_manage_wallets_tile'),
        );
        await tester.scrollUntilVisible(
          manageWallets,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(manageWallets);
        await tester.pumpAndSettle();
        await tester.tap(manageWallets);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('mobile_wallet_remove_BioErrorWallet')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).last, 'RemovePass1!');
        await tester.pump();
        await tester.tap(find.text('Remove wallet'));
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (tempNotif.state.revision > 0 && prefs.get(failedKey) == null) {
            break;
          }
        }
        await tester.pump(const Duration(milliseconds: 300));

        expect(File(removePath).existsSync(), isFalse);
        expect(authService.clearedWalletPaths, contains(removePath));
        expect(prefs.get(failedKey), isNull);
        expect(tempNotif.state.revision, greaterThan(0));
        expect(notifRepo.added, isNotEmpty);
        expect(
          notifRepo.added.last.details ?? '',
          contains('os keystore delete error'),
        );
      },
    );
  });
}
