import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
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
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockDelegationStatsBloc
    extends MockBloc<FetchEvent, FetchState<DelegationInfo>>
    implements DelegationStatsBloc {}

class _MockPlasmaStatsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PlasmaInfoWrapper>>
    implements PlasmaStatsBloc {}

class _MockStakesBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<StakeEntry>>
    implements StakesBloc {}

class _MockUncollectedStakingRewardsBloc
    extends MockBloc<FetchEvent, FetchState<UncollectedReward>>
    implements UncollectedStakingRewardsBloc {}

class _MockCancelStakeBloc extends MockBloc<CancelStakeEvent, CancelStakeState>
    implements CancelStakeBloc {}

class _FakePillarInfoList extends Fake implements PillarInfoList {
  _FakePillarInfoList({required this.count, required this.list});

  @override
  final int count;

  @override
  final List<PillarInfo> list;
}

class _MockPillarsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PillarInfo>>
    implements PillarsBloc {}

class _MockUncollectedPillarRewardsBloc
    extends MockBloc<FetchEvent, FetchState<UncollectedReward>>
    implements UncollectedPillarRewardsBloc {}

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

void main() {
  const String addressA = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String addressB = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockEmbeddedApi mockEmbeddedApi;
  late _MockStakeApi mockStakeApi;
  late _MockPillarApi mockPillarApi;
  late _MockPlasmaApi mockPlasmaApi;
  late StreamController<bool> wsRestartController;

  late MultipleBalanceBloc balanceBloc;
  late _MockDelegationStatsBloc mockDelegationStatsBloc;
  late _MockPlasmaStatsBloc mockPlasmaStatsBloc;
  late _MockSendTransactionBloc mockSendBloc;
  late SelectedAddressNotifier selectedAddressNotifier;

  late Zenon? previousZenon;
  late String? previousSelectedAddress;

  PillarInfo makePillar(int index) {
    return PillarInfo.fromJson(<String, dynamic>{
      'name': 'Pillar-$index',
      'rank': index,
      'type': 1,
      'ownerAddress': addressA,
      'producerAddress': addressA,
      'withdrawAddress': addressA,
      'giveMomentumRewardPercentage': 10,
      'giveDelegateRewardPercentage': 80,
      'isRevocable': true,
      'revokeCooldown': 0,
      'revokeTimestamp': 0,
      'currentStats': const <String, dynamic>{
        'producedMomentums': 100,
        'expectedMomentums': 100,
      },
      'weight': '1500000000000',
    });
  }

  StakeEntry makeStake({
    required String owner,
    required int expirationTimestamp,
    required int amountZnn,
    required String idSuffix,
  }) {
    final String hex = idSuffix.padLeft(64, '0');
    return StakeEntry(
      amount: BigInt.from(amountZnn) * BigInt.from(100000000),
      weightedAmount: BigInt.from(amountZnn) * BigInt.from(100000000),
      startTimestamp: expirationTimestamp - 2592000,
      expirationTimestamp: expirationTimestamp,
      address: Address.parse(owner),
      id: Hash.parse(hex),
    );
  }

  FusionEntryWrapper makeFusion({
    required String beneficiary,
    required int amountQsr,
    required String idSuffix,
    bool isRevocable = true,
  }) {
    final String hex = idSuffix.padLeft(64, '0');
    return FusionEntryWrapper(
      fusionEntry: FusionEntry(
        qsrAmount: BigInt.from(amountQsr) * BigInt.from(100000000),
        beneficiary: Address.parse(beneficiary),
        expirationHeight: 1000,
        id: Hash.parse(hex),
      ),
      isRevocable: isRevocable,
    );
  }

  setUpAll(() {
    registerFallbackValue(Address.parse(addressA));
    registerFallbackValue(BigInt.zero);
    registerFallbackValue(const InfiniteListMoreRequested());
    registerFallbackValue(const InfiniteListRefreshRequested());
    registerFallbackValue(FetchRequestData(address: Address.parse(addressA)));
    registerFallbackValue(
      SendTransactionInitiateFromBlock(
        block: AccountBlockTemplate.send(
          Address.parse(addressA),
          znnZts,
          BigInt.zero,
        ),
        fromAddress: addressA,
        reasonForGeneratingPlasma: 'test',
      ),
    );
  });

  setUp(() async {
    previousZenon = zenon;
    previousSelectedAddress = kSelectedAddress;

    wsRestartController = StreamController<bool>.broadcast();
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockEmbeddedApi = _MockEmbeddedApi();
    mockStakeApi = _MockStakeApi();
    mockPillarApi = _MockPillarApi();
    mockPlasmaApi = _MockPlasmaApi();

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
        blockCount: 1,
        balanceInfoList: <BalanceInfoListItem>[
          BalanceInfoListItem(
            token: kZnnCoin,
            balance: BigInt.from(5000000000),
          ),
          BalanceInfoListItem(
            token: kQsrCoin,
            balance: BigInt.from(5000000000),
          ),
        ],
      );
    });
    when(() => mockStakeApi.stake(any(), any())).thenReturn(
      AccountBlockTemplate.send(
        Address.parse(addressA),
        znnZts,
        BigInt.from(100000000),
      ),
    );
    when(() => mockStakeApi.collectReward()).thenReturn(
      AccountBlockTemplate.send(Address.parse(addressA), znnZts, BigInt.zero),
    );
    when(() => mockPillarApi.collectReward()).thenReturn(
      AccountBlockTemplate.send(Address.parse(addressA), znnZts, BigInt.zero),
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
        'address': addressA,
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
      (_) async => PillarInfoList.fromJson(const <String, dynamic>{
        'count': 0,
        'list': <dynamic>[],
      }),
    );
    when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
      (_) async => UncollectedReward.fromJson(const <String, dynamic>{
        'address': addressA,
        'znnAmount': '0',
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
      (_) async => FusionEntryList.fromJson(const <String, dynamic>{
        'qsrAmount': '0',
        'count': 0,
        'list': <dynamic>[],
      }),
    );
    when(() => mockLedgerApi.getFrontierMomentum()).thenAnswer(
      (_) async => Momentum.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': 1234,
        'timestamp': 1700000000,
        'data': '',
        'content': <dynamic>[],
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'producer': addressA,
      }),
    );

    zenon = mockZenon;
    kSelectedAddress = addressA;

    await sl.reset();
    sl.registerSingleton<AppUiPreferencesNotifier>(AppUiPreferencesNotifier());
    final _MockWeb3WalletService mockWalletConnect = _MockWeb3WalletService();
    when(
      () => mockWalletConnect.emitAddressChangeEvent(any()),
    ).thenAnswer((_) async {});
    sl.registerSingleton<IWeb3WalletService>(mockWalletConnect);
    selectedAddressNotifier = SelectedAddressNotifier();

    balanceBloc = MultipleBalanceBloc(
      zenon: mockZenon,
    )..add(const MultipleBalanceFetch(addresses: <String>[addressA, addressB]));

    mockDelegationStatsBloc = _MockDelegationStatsBloc();
    when(
      () => mockDelegationStatsBloc.state,
    ).thenReturn(const FetchInitial<DelegationInfo>());
    when(() => mockDelegationStatsBloc.loadedAddress).thenReturn(null);
    whenListen(
      mockDelegationStatsBloc,
      const Stream<FetchState<DelegationInfo>>.empty(),
      initialState: const FetchInitial<DelegationInfo>(),
    );

    mockPlasmaStatsBloc = _MockPlasmaStatsBloc();
    when(
      () => mockPlasmaStatsBloc.state,
    ).thenReturn(const InfiniteListState<PlasmaInfoWrapper>.initial());
    whenListen(
      mockPlasmaStatsBloc,
      const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
      initialState: const InfiniteListState<PlasmaInfoWrapper>.initial(),
    );

    mockSendBloc = _MockSendTransactionBloc();
    when(() => mockSendBloc.state).thenReturn(const SendTransactionState());
    whenListen(
      mockSendBloc,
      const Stream<SendTransactionState>.empty(),
      initialState: const SendTransactionState(),
    );
  });

  tearDown(() async {
    await balanceBloc.close();
    await wsRestartController.close();
    selectedAddressNotifier.dispose();
    zenon = previousZenon;
    kSelectedAddress = previousSelectedAddress;
    await sl.reset();
  });

  Widget wrapTab(Widget tab) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
          value: sl<AppUiPreferencesNotifier>(),
        ),
        ChangeNotifierProvider<SelectedAddressNotifier>.value(
          value: selectedAddressNotifier,
        ),
        BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
        BlocProvider<DelegationStatsBloc>.value(value: mockDelegationStatsBloc),
        BlocProvider<PlasmaStatsBloc>.value(value: mockPlasmaStatsBloc),
        BlocProvider<SendTransactionBloc>.value(value: mockSendBloc),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: tab),
      ),
    );
  }

  group('MobileEarnTab pagination, cross-section refresh, scoping, expiry', () {
    testWidgets(
      'dispatches InfiniteListMoreRequested on scroll and See more for '
      'Staking, Pillars, and Plasma lists',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ValueNotifier<bool> stakesLoadingMore = ValueNotifier<bool>(
          false,
        );
        final ValueNotifier<bool> pillarsLoadingMore = ValueNotifier<bool>(
          false,
        );
        final ValueNotifier<bool> plasmaLoadingMore = ValueNotifier<bool>(
          false,
        );
        addTearDown(() {
          stakesLoadingMore.dispose();
          pillarsLoadingMore.dispose();
          plasmaLoadingMore.dispose();
        });

        final _MockStakesBloc mockStakes = _MockStakesBloc();
        final List<StakeEntry> stakeItems = List<StakeEntry>.generate(
          15,
          (int i) => makeStake(
            owner: addressA,
            expirationTimestamp: 2000000000 + i * 1000,
            amountZnn: i + 1,
            idSuffix: (i + 1).toRadixString(16),
          ),
        );
        final InfiniteListState<StakeEntry> stakesState =
            InfiniteListState<StakeEntry>(
              data: stakeItems,
              status: InfiniteListStatus.success,
            );
        when(() => mockStakes.state).thenReturn(stakesState);
        when(() => mockStakes.totalStakedAmount).thenReturn(null);
        when(
          () => mockStakes.isLoadingMoreListenable,
        ).thenReturn(stakesLoadingMore);
        whenListen(
          mockStakes,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
          initialState: stakesState,
        );

        final _MockPillarsBloc mockPillars = _MockPillarsBloc();
        final List<PillarInfo> pillarItems = List<PillarInfo>.generate(
          15,
          makePillar,
        );
        final InfiniteListState<PillarInfo> pillarsState =
            InfiniteListState<PillarInfo>(
              data: pillarItems,
              status: InfiniteListStatus.success,
            );
        when(() => mockPillars.state).thenReturn(pillarsState);
        when(
          () => mockPillars.isLoadingMoreListenable,
        ).thenReturn(pillarsLoadingMore);
        whenListen(
          mockPillars,
          const Stream<InfiniteListState<PillarInfo>>.empty(),
          initialState: pillarsState,
        );

        final _MockFusedPlasmaBloc mockPlasma = _MockFusedPlasmaBloc();
        final List<FusionEntryWrapper> fusionItems =
            List<FusionEntryWrapper>.generate(
              15,
              (int i) => makeFusion(
                beneficiary: addressA,
                amountQsr: 10 + i,
                idSuffix: (i + 100).toRadixString(16),
              ),
            );
        final InfiniteListState<FusionEntryWrapper> plasmaState =
            InfiniteListState<FusionEntryWrapper>(
              data: fusionItems,
              status: InfiniteListStatus.success,
            );
        when(() => mockPlasma.state).thenReturn(plasmaState);
        when(
          () => mockPlasma.isLoadingMoreListenable,
        ).thenReturn(plasmaLoadingMore);
        whenListen(
          mockPlasma,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
          initialState: plasmaState,
        );

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              stakesBloc: mockStakes,
              pillarsBloc: mockPillars,
              fusedPlasmaBloc: mockPlasma,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Staking: scroll to bottom -> dispatches InfiniteListMoreRequested.
        await tester.drag(find.byType(ListView), const Offset(0, -1600));
        await tester.pumpAndSettle();
        verify(
          () => mockStakes.add(
            InfiniteListMoreRequested(address: Address.parse(addressA)),
          ),
        ).called(1);

        // Tap See more button on Staking -> forces another page request.
        await tester.ensureVisible(
          find.byKey(const Key('mobile_staking_load_more_button')),
        );
        await tester.tap(
          find.byKey(const Key('mobile_staking_load_more_button')),
        );
        await tester.pump();
        verify(
          () => mockStakes.add(
            InfiniteListMoreRequested(address: Address.parse(addressA)),
          ),
        ).called(1);

        // 2. Pillars: switch segment, scroll to bottom, tap See more.
        await tester.tap(find.text('Pillars'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -1600));
        await tester.pumpAndSettle();
        verify(
          () => mockPillars.add(const InfiniteListMoreRequested()),
        ).called(1);
        await tester.ensureVisible(
          find.byKey(const Key('mobile_pillars_load_more_button')),
        );
        await tester.tap(
          find.byKey(const Key('mobile_pillars_load_more_button')),
        );
        await tester.pump();
        verify(
          () => mockPillars.add(const InfiniteListMoreRequested()),
        ).called(1);

        // 3. Plasma: switch segment, scroll to bottom, tap See more.
        await tester.tap(find.text('Plasma'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -1600));
        await tester.pumpAndSettle();
        verify(
          () => mockPlasma.add(
            InfiniteListMoreRequested(address: Address.parse(addressA)),
          ),
        ).called(1);
        await tester.ensureVisible(
          find.byKey(const Key('mobile_plasma_load_more_button')),
        );
        await tester.tap(
          find.byKey(const Key('mobile_plasma_load_more_button')),
        );
        await tester.pump();
        verify(
          () => mockPlasma.add(
            InfiniteListMoreRequested(address: Address.parse(addressA)),
          ),
        ).called(1);
      },
    );

    testWidgets(
      'hoisted listeners refresh Earn BLoCs even after switching sections '
      'mid-operation',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockStakesBloc mockStakes = _MockStakesBloc();
        final _MockUncollectedStakingRewardsBloc mockStakingRewards =
            _MockUncollectedStakingRewardsBloc();
        final _MockUncollectedPillarRewardsBloc mockPillarRewards =
            _MockUncollectedPillarRewardsBloc();
        final _MockFusedPlasmaBloc mockFusedPlasma = _MockFusedPlasmaBloc();

        when(
          () => mockStakes.state,
        ).thenReturn(const InfiniteListState<StakeEntry>.initial());
        when(() => mockStakes.totalStakedAmount).thenReturn(null);
        whenListen(
          mockStakes,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
          initialState: const InfiniteListState<StakeEntry>.initial(),
        );

        when(
          () => mockStakingRewards.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        when(() => mockStakingRewards.loadedAddress).thenReturn(null);
        whenListen(
          mockStakingRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
          initialState: const FetchInitial<UncollectedReward>(),
        );

        when(
          () => mockPillarRewards.state,
        ).thenReturn(const FetchInitial<UncollectedReward>());
        when(() => mockPillarRewards.loadedAddress).thenReturn(null);
        whenListen(
          mockPillarRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
          initialState: const FetchInitial<UncollectedReward>(),
        );

        when(
          () => mockFusedPlasma.state,
        ).thenReturn(const InfiniteListState<FusionEntryWrapper>.initial());
        whenListen(
          mockFusedPlasma,
          const Stream<InfiniteListState<FusionEntryWrapper>>.empty(),
          initialState: const InfiniteListState<FusionEntryWrapper>.initial(),
        );

        final StreamController<CancelStakeState> cancelStakeController =
            StreamController<CancelStakeState>.broadcast();
        final StreamController<DelegationState> delegationController =
            StreamController<DelegationState>.broadcast();
        final StreamController<UndelegateState> undelegateController =
            StreamController<UndelegateState>.broadcast();
        final StreamController<FusePlasmaState> fuseController =
            StreamController<FusePlasmaState>.broadcast();
        final StreamController<CancelPlasmaState> cancelPlasmaController =
            StreamController<CancelPlasmaState>.broadcast();
        addTearDown(() async {
          await cancelStakeController.close();
          await delegationController.close();
          await undelegateController.close();
          await fuseController.close();
          await cancelPlasmaController.close();
        });

        final _MockCancelStakeBloc mockCancelStake = _MockCancelStakeBloc();
        when(
          () => mockCancelStake.state,
        ).thenReturn(const CancelStakeInitial());
        whenListen(
          mockCancelStake,
          cancelStakeController.stream,
          initialState: const CancelStakeInitial(),
        );

        final _MockDelegationBloc mockDelegation = _MockDelegationBloc();
        when(() => mockDelegation.state).thenReturn(const DelegationInitial());
        whenListen(
          mockDelegation,
          delegationController.stream,
          initialState: const DelegationInitial(),
        );

        final _MockUndelegateBloc mockUndelegate = _MockUndelegateBloc();
        when(() => mockUndelegate.state).thenReturn(const UndelegateInitial());
        whenListen(
          mockUndelegate,
          undelegateController.stream,
          initialState: const UndelegateInitial(),
        );

        final _MockFusePlasmaBloc mockFuse = _MockFusePlasmaBloc();
        when(() => mockFuse.state).thenReturn(const FusePlasmaInitial());
        whenListen(
          mockFuse,
          fuseController.stream,
          initialState: const FusePlasmaInitial(),
        );

        final _MockCancelPlasmaBloc mockCancelPlasma = _MockCancelPlasmaBloc();
        when(
          () => mockCancelPlasma.state,
        ).thenReturn(const CancelPlasmaInitial());
        whenListen(
          mockCancelPlasma,
          cancelPlasmaController.stream,
          initialState: const CancelPlasmaInitial(),
        );

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              initialSection: MobileEarnSection.plasma,
              stakesBloc: mockStakes,
              uncollectedStakingRewardsBloc: mockStakingRewards,
              cancelStakeBloc: mockCancelStake,
              uncollectedPillarRewardsBloc: mockPillarRewards,
              delegationBloc: mockDelegation,
              undelegateBloc: mockUndelegate,
              fusedPlasmaBloc: mockFusedPlasma,
              fusePlasmaBloc: mockFuse,
              cancelPlasmaBloc: mockCancelPlasma,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // While viewing Plasma, CancelStakeDone & DelegationDone &
        // UndelegateDone MUST still refresh Stakes/Rewards/DelegationStats!
        cancelStakeController.add(const CancelStakeDone());
        delegationController.add(const DelegationDone());
        undelegateController.add(const UndelegateDone());
        await tester.pump();

        verify(
          () => mockStakes.add(
            InfiniteListRefreshRequested(address: Address.parse(addressA)),
          ),
        ).called(1);
        verify(
          () => mockStakingRewards.add(
            FetchRequestData(address: Address.parse(addressA)),
          ),
        ).called(1);
        verify(
          () => mockDelegationStatsBloc.add(
            FetchRequestData(address: Address.parse(addressA)),
          ),
        ).called(2);

        // Switch to Staking, then complete FusePlasma & CancelPlasma ->
        // MUST still refresh FusedPlasmaBloc and PlasmaStatsBloc!
        await tester.tap(find.text('Staking'));
        await tester.pumpAndSettle();

        fuseController.add(
          FusePlasmaDone(
            accountBlock: AccountBlockTemplate.send(
              Address.parse(addressA),
              qsrZts,
              BigInt.from(1000000000),
            ),
          ),
        );
        cancelPlasmaController.add(const CancelPlasmaDone());
        await tester.pump();

        verify(
          () => mockFusedPlasma.add(
            InfiniteListRefreshRequested(address: Address.parse(addressA)),
          ),
        ).called(2);
        verify(
          () => mockPlasmaStatsBloc.add(const InfiniteListRefreshRequested()),
        ).called(2);
      },
    );

    testWidgets(
      'keeps stake draft input open when staking reward collection succeeds, '
      'and clears draft only when stake creation succeeds',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StreamController<SendTransactionState> sendController =
            StreamController<SendTransactionState>.broadcast();
        addTearDown(sendController.close);
        whenListen(
          mockSendBloc,
          sendController.stream,
          initialState: const SendTransactionState(),
        );

        final _MockUncollectedStakingRewardsBloc mockStakingRewards =
            _MockUncollectedStakingRewardsBloc();
        final FetchPopulated<UncollectedReward> populatedRewards =
            FetchPopulated<UncollectedReward>(
              data: UncollectedReward.fromJson(const <String, dynamic>{
                'address': addressA,
                'znnAmount': '0',
                'qsrAmount': '250000000',
              }),
            );
        when(() => mockStakingRewards.state).thenReturn(populatedRewards);
        when(() => mockStakingRewards.loadedAddress).thenReturn(null);
        whenListen(
          mockStakingRewards,
          const Stream<FetchState<UncollectedReward>>.empty(),
          initialState: populatedRewards,
        );

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              uncollectedStakingRewardsBloc: mockStakingRewards,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open create-stake drawer and type a draft amount.
        await tester.tap(find.byKey(const Key('mobile_open_stake_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_stake_amount_field')),
          '15',
        );
        await tester.pumpAndSettle();

        // Trigger Collect staking rewards and emit success.
        await tester.tap(
          find.byKey(const Key('mobile_staking_collect_button')),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.loading),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pumpAndSettle();

        // Draft input and drawer must be preserved!
        expect(
          find.byKey(const Key('mobile_stake_amount_field')),
          findsOneWidget,
        );
        final TextField field = tester.widget<TextField>(
          find.byKey(const Key('mobile_stake_amount_field')),
        );
        expect(field.controller?.text, '15');

        // Now submit the stake itself and confirm.
        await tester.tap(
          find.byKey(const Key('mobile_staking_create_submit_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes'));
        await tester.pumpAndSettle();

        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.loading),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pumpAndSettle();

        // Stake creation succeeded -> drawer closes and draft resets.
        expect(
          find.byKey(const Key('mobile_stake_amount_field')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'scopes Earn BLoCs and entries to active address on account switch',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StakeEntry stakeA = makeStake(
          owner: addressA,
          expirationTimestamp: 2000000000,
          amountZnn: 42,
          idSuffix: 'a1',
        );
        final StakeEntry stakeB = makeStake(
          owner: addressB,
          expirationTimestamp: 2000000000,
          amountZnn: 99,
          idSuffix: 'b2',
        );

        when(
          () => mockStakeApi.getEntriesByAddress(
            Address.parse(addressA),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => StakeList(
            totalAmount: stakeA.amount,
            totalWeightedAmount: stakeA.weightedAmount,
            count: 1,
            list: <StakeEntry>[stakeA],
          ),
        );
        when(
          () => mockStakeApi.getEntriesByAddress(
            Address.parse(addressB),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => StakeList(
            totalAmount: stakeB.amount,
            totalWeightedAmount: stakeB.weightedAmount,
            count: 1,
            list: <StakeEntry>[stakeB],
          ),
        );

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('42 ZNN'), findsOneWidget);
        expect(find.text('99 ZNN'), findsNothing);

        // Switch active address to B -> Earn must re-key & load B's stakes
        // without leaking A's cached entries!
        kSelectedAddress = addressB;
        selectedAddressNotifier.changeSelectedAddress(addressB);
        await tester.pumpAndSettle();

        expect(find.text('42 ZNN'), findsNothing);
        expect(find.text('99 ZNN'), findsOneWidget);

        // Switch back to A -> Earn re-keys & reloads A's entries cleanly.
        kSelectedAddress = addressA;
        selectedAddressNotifier.changeSelectedAddress(addressA);
        await tester.pumpAndSettle();

        expect(find.text('42 ZNN'), findsOneWidget);
        expect(find.text('99 ZNN'), findsNothing);
      },
    );

    testWidgets(
      're-evaluates stake cancellation eligibility automatically when '
      'expiration timestamp passes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        DateTime fakeNow = DateTime.fromMillisecondsSinceEpoch(
          1700000000 * 1000,
        );
        final StakeEntry expiringStake = makeStake(
          owner: addressA,
          expirationTimestamp: 1700000005, // 5 seconds after fakeNow
          amountZnn: 25,
          idSuffix: 'ee',
        );

        final _MockStakesBloc mockStakes = _MockStakesBloc();
        final InfiniteListState<StakeEntry> stakesState =
            InfiniteListState<StakeEntry>(
              data: <StakeEntry>[expiringStake],
              status: InfiniteListStatus.success,
              hasReachedMax: true,
            );
        when(() => mockStakes.state).thenReturn(stakesState);
        when(
          () => mockStakes.totalStakedAmount,
        ).thenReturn(expiringStake.amount);
        whenListen(
          mockStakes,
          const Stream<InfiniteListState<StakeEntry>>.empty(),
          initialState: stakesState,
        );

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              stakesBloc: mockStakes,
              nowProvider: () => fakeNow,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder cancelButton = find.byKey(
          Key('mobile_cancel_stake_${expiringStake.id}'),
        );
        expect(cancelButton, findsNothing);

        // Advance clock past expirationTimestamp and pump past the timer.
        fakeNow = DateTime.fromMillisecondsSinceEpoch(1700000006 * 1000);
        await tester.pump(const Duration(seconds: 6));
        await tester.pump();

        expect(cancelButton, findsOneWidget);
        expect(find.text('Unlocked'), findsOneWidget);
      },
    );

    testWidgets(
      'loads every pillar in one request and estimates APR straight away',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<PillarInfo> network = List<PillarInfo>.generate(
          30,
          makePillar,
        );
        when(
          () => mockPillarApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation call) async {
          final int pageIndex = call.namedArguments[#pageIndex] as int;
          final int pageSize = call.namedArguments[#pageSize] as int;
          return _FakePillarInfoList(
            count: network.length,
            list: network
                .skip(pageIndex * pageSize)
                .take(pageSize)
                .toList(growable: false),
          );
        });

        await tester.pumpWidget(
          wrapTab(
            MobileEarnTab(
              initialSection: MobileEarnSection.pillars,
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        verify(
          () => mockPillarApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).called(1);
        expect(find.textContaining('· — ·'), findsNothing);
        expect(find.textContaining(RegExp(r'\d% · \d+\.\d% ·')), findsWidgets);

        // Search reaches a pillar far beyond the first ten.
        await tester.enterText(
          find.byKey(const Key('mobile_pillars_search_field')),
          'Pillar-29',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_pillar_row_Pillar-29')),
          findsOneWidget,
        );
      },
    );
  });
}
