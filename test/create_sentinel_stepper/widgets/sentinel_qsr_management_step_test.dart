import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSentinelDepositQsrBloc
    extends MockBloc<SentinelDepositQsrEvent, SentinelDepositQsrState>
    implements SentinelDepositQsrBloc {}

class _MockSentinelWithdrawQsrBloc
    extends MockBloc<SentinelWithdrawQsrEvent, SentinelWithdrawQsrState>
    implements SentinelWithdrawQsrBloc {}

class _FakeAddress extends Fake implements Address {}

AccountInfo _buildAccountInfo({
  required String address,
  required BigInt qsrBalance,
}) {
  return AccountInfo.fromJson(<String, dynamic>{
    'address': address,
    'accountHeight': 1,
    'balanceInfoMap': <String, dynamic>{
      kQsrCoin.tokenStandard.toString(): <String, dynamic>{
        'token': kQsrCoin.toJson(),
        'balance': qsrBalance.toString(),
      },
    },
  });
}

class _Harness {
  _Harness({
    required this.mockSentinelApi,
    required this.mockBalanceBloc,
    required this.depositBloc,
    required this.withdrawBloc,
    required this.depositController,
    required this.withdrawController,
    required this.qsrInfoBloc,
    required this.addressController,
    required this.qsrAmountController,
    required this.accountInfo,
  });

  final _MockSentinelApi mockSentinelApi;
  final _MockMultipleBalanceBloc mockBalanceBloc;
  final _MockSentinelDepositQsrBloc depositBloc;
  final _MockSentinelWithdrawQsrBloc withdrawBloc;
  final StreamController<SentinelDepositQsrState> depositController;
  final StreamController<SentinelWithdrawQsrState> withdrawController;
  final CreateSentinelQsrInfoBloc qsrInfoBloc;
  final TextEditingController addressController;
  final TextEditingController qsrAmountController;
  final AccountInfo accountInfo;

  Widget buildApp({
    Duration postTxPollInterval = const Duration(milliseconds: 50),
    int maxPostTxPollAttempts = 10,
  }) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: MultiBlocProvider(
            providers: <SingleChildWidget>[
              BlocProvider<CreateSentinelQsrInfoBloc>.value(value: qsrInfoBloc),
              BlocProvider<SentinelDepositQsrBloc>.value(value: depositBloc),
              BlocProvider<SentinelWithdrawQsrBloc>.value(value: withdrawBloc),
            ],
            child: SentinelQsrManagementStep(
              accountInfo: accountInfo,
              addressController: addressController,
              qsrAmountController: qsrAmountController,
              onNextPressed: () {},
              postTxPollInterval: postTxPollInterval,
              maxPostTxPollAttempts: maxPostTxPollAttempts,
            ),
          ),
        ),
      ),
    );
  }
}

Future<_Harness> _createHarness({
  required String selfAddress,
  required BigInt cost,
  Duration requestTimeout = const Duration(seconds: 15),
}) async {
  final _MockZenon mockZenon = _MockZenon();
  final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
  final _MockSentinelApi mockSentinelApi = _MockSentinelApi();
  final _MockMultipleBalanceBloc mockBalanceBloc = _MockMultipleBalanceBloc();
  final _MockSentinelDepositQsrBloc depositBloc = _MockSentinelDepositQsrBloc();
  final _MockSentinelWithdrawQsrBloc withdrawBloc =
      _MockSentinelWithdrawQsrBloc();
  final StreamController<SentinelDepositQsrState> depositController =
      StreamController<SentinelDepositQsrState>.broadcast();
  final StreamController<SentinelWithdrawQsrState> withdrawController =
      StreamController<SentinelWithdrawQsrState>.broadcast();
  final TextEditingController addressController = TextEditingController(
    text: selfAddress,
  );
  final TextEditingController qsrAmountController = TextEditingController();
  final AccountInfo accountInfo = _buildAccountInfo(
    address: selfAddress,
    qsrBalance: cost * BigInt.two,
  );

  final List<String?> prevAddresses = List<String?>.from(kDefaultAddressList);
  kDefaultAddressList
    ..clear()
    ..add(selfAddress);

  MultipleBalanceBloc? prevBalanceBloc;
  if (app.sl.isRegistered<MultipleBalanceBloc>()) {
    prevBalanceBloc = app.sl.get<MultipleBalanceBloc>();
    await app.sl.unregister<MultipleBalanceBloc>();
  }
  app.sl.registerSingleton<MultipleBalanceBloc>(mockBalanceBloc);

  when(() => mockZenon.embedded).thenReturn(mockEmbedded);
  when(() => mockEmbedded.sentinel).thenReturn(mockSentinelApi);
  when(() => mockBalanceBloc.state).thenReturn(const MultipleBalanceState());
  whenListen<SentinelDepositQsrState>(
    depositBloc,
    depositController.stream,
    initialState: const SentinelDepositQsrInitial(),
  );
  whenListen<SentinelWithdrawQsrState>(
    withdrawBloc,
    withdrawController.stream,
    initialState: const SentinelWithdrawQsrInitial(),
  );

  final CreateSentinelQsrInfoBloc qsrInfoBloc = CreateSentinelQsrInfoBloc(
    zenon: mockZenon,
    requestTimeout: requestTimeout,
  );

  addTearDown(() async {
    await depositController.close();
    await withdrawController.close();
    await qsrInfoBloc.close();
    addressController.dispose();
    qsrAmountController.dispose();
    kDefaultAddressList
      ..clear()
      ..addAll(prevAddresses);
    if (app.sl.isRegistered<MultipleBalanceBloc>()) {
      await app.sl.unregister<MultipleBalanceBloc>();
    }
    if (prevBalanceBloc != null) {
      app.sl.registerSingleton<MultipleBalanceBloc>(prevBalanceBloc);
    }
  });

  return _Harness(
    mockSentinelApi: mockSentinelApi,
    mockBalanceBloc: mockBalanceBloc,
    depositBloc: depositBloc,
    withdrawBloc: withdrawBloc,
    depositController: depositController,
    withdrawController: withdrawController,
    qsrInfoBloc: qsrInfoBloc,
    addressController: addressController,
    qsrAmountController: qsrAmountController,
    accountInfo: accountInfo,
  );
}

void main() {
  initHydratedStorage();

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
    registerFallbackValue(const MultipleBalanceFetch(addresses: <String>[]));
  });

  group('SentinelQsrManagementStep post-transaction polling', () {
    const Duration pollInterval = Duration(milliseconds: 50);
    final String selfAddress = emptyAddress.toString();
    final BigInt cost = sentinelRegisterQsrAmount;
    final BigInt qsrUnit = BigInt.from(10).pow(coinDecimals);

    testWidgets(
      'recovers from slow-momentum deposit when initial refresh is stale '
      'and stops polling once confirmed',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        BigInt depositedQsr = BigInt.zero;
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(depositedQsr);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();

        expect(fetchCalls, 1);
        expect(
          find.byKey(const Key('sentinel_qsr_deposit_button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sentinel_qsr_next_button')), findsNothing);

        // User taps Deposit; SentinelDepositQsrBloc emits Done while RPC still
        // returns deposit == 0 (Equatable deduplicates the initial refresh).
        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();
        verify(
          () => h.depositBloc.add(
            SentinelDepositQsrRequested(address: emptyAddress, amount: cost),
          ),
        ).called(1);

        h.depositController.add(const SentinelDepositQsrDone());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 2);
        expect(find.byKey(const Key('sentinel_qsr_next_button')), findsNothing);
        verifyNever(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        );

        // First follow-up poll still observes stale deposit == 0.
        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(find.byKey(const Key('sentinel_qsr_next_button')), findsNothing);
        verifyNever(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        );

        // Next momentum confirms the full deposit; follow-up poll detects it.
        depositedQsr = cost;
        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 4);
        expect(
          find.byKey(const Key('sentinel_qsr_next_button')),
          findsOneWidget,
        );
        verify(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        ).called(1);

        // Polling must stop cleanly with no further RPCs or pending timers.
        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(fetchCalls, 4);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'stops polling after slow-momentum partial deposit reaches target '
      'even when slot cost is not yet covered',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        final BigInt partialAmount = BigInt.from(10000) * qsrUnit;
        BigInt depositedQsr = BigInt.zero;
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(depositedQsr);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('sentinel_qsr_amount_field')),
          '10000',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();
        verify(
          () => h.depositBloc.add(
            SentinelDepositQsrRequested(
              address: emptyAddress,
              amount: partialAmount,
            ),
          ),
        ).called(1);

        h.depositController.add(const SentinelDepositQsrDone());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 2);

        depositedQsr = partialAmount;
        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(find.byKey(const Key('sentinel_qsr_next_button')), findsNothing);
        expect(find.textContaining('10000'), findsWidgets);

        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'bounds follow-up retries to maxPostTxPollAttempts when unconfirmed',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(BigInt.zero);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp(maxPostTxPollAttempts: 3));
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 1);

        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();
        h.depositController.add(const SentinelDepositQsrDone());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 2);

        for (int i = 0; i < 6; i++) {
          await tester.pump(pollInterval);
          await tester.pump();
        }
        // 1 initial + 1 immediate refresh + 3 bounded follow-up attempts.
        expect(fetchCalls, 5);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancels active follow-up timer cleanly when disposed mid-poll',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(BigInt.zero);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp(maxPostTxPollAttempts: 40));
        await tester.pump();
        await tester.pump();

        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();
        h.depositController.add(const SentinelDepositQsrDone());
        await tester.pump();
        await tester.pump();
        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 3);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(pollInterval * 10);
        expect(fetchCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'recovers from slow-momentum withdrawal until deposit reaches zero',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        BigInt depositedQsr = cost;
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(depositedQsr);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();

        expect(fetchCalls, 1);
        expect(
          find.byKey(const Key('sentinel_qsr_next_button')),
          findsOneWidget,
        );

        await tester.tap(find.text('Withdraw'));
        await tester.pump();
        verify(
          () => h.withdrawBloc.add(
            SentinelWithdrawQsrRequested(address: emptyAddress),
          ),
        ).called(1);

        // Immediate refresh still sees stale cost; Equatable deduplicates it.
        h.withdrawController.add(const SentinelWithdrawQsrPopulated());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 2);
        expect(
          find.byKey(const Key('sentinel_qsr_next_button')),
          findsOneWidget,
        );

        // Next follow-up poll sees deposit == 0 and stops polling.
        depositedQsr = BigInt.zero;
        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(find.byKey(const Key('sentinel_qsr_next_button')), findsNothing);
        expect(
          find.byKey(const Key('sentinel_qsr_deposit_button')),
          findsOneWidget,
        );

        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'refreshes MultipleBalanceBloc when confirmation arrives on the first '
      'refresh without waiting for a follow-up poll',
      (WidgetTester tester) async {
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        BigInt depositedQsr = BigInt.zero;
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          return Future<BigInt>.value(depositedQsr);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 1);

        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();

        depositedQsr = cost;
        h.depositController.add(
          SentinelDepositQsrDone(expectedDepositedQsr: cost),
        );
        await tester.pump();
        await tester.pump();

        expect(fetchCalls, 2);
        expect(
          find.byKey(const Key('sentinel_qsr_next_button')),
          findsOneWidget,
        );
        verify(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        ).called(1);

        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(fetchCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'uses expectedDepositedQsr from Done state and ignores stale QSR info '
      'loaded for another address',
      (WidgetTester tester) async {
        final Address otherAddress = Address.parse(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        );
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
        );
        final BigInt staleOtherDeposit = BigInt.from(30000) * qsrUnit;
        final BigInt partialAmount = BigInt.from(10000) * qsrUnit;
        BigInt selfDeposit = BigInt.zero;
        int selfFetchCalls = 0;

        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((
          Invocation invocation,
        ) {
          final Address requested =
              invocation.positionalArguments.first as Address;
          if (requested == otherAddress) {
            return Future<BigInt>.value(staleOtherDeposit);
          }
          selfFetchCalls += 1;
          return Future<BigInt>.value(selfDeposit);
        });

        // Pre-populate bloc with another address's non-zero deposit.
        h.qsrInfoBloc.add(FetchRequestData(address: otherAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();
        expect(h.qsrInfoBloc.loadedAddress, otherAddress);
        expect(selfFetchCalls, 0);

        await tester.enterText(
          find.byKey(const Key('sentinel_qsr_amount_field')),
          '10000',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();

        // Deposit completes with authoritative expectedDepositedQsr = 10000
        // (lower than otherAddress's stale 30000, so polling must NOT stop on
        // the stale state, nor compute 30000 + 10000 = 40000).
        h.depositController.add(
          SentinelDepositQsrDone(expectedDepositedQsr: partialAmount),
        );
        await tester.pump();
        await tester.pump();
        expect(selfFetchCalls, 1);
        expect(h.qsrInfoBloc.loadedAddress, emptyAddress);
        verifyNever(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        );

        selfDeposit = partialAmount;
        await tester.pump(pollInterval);
        await tester.pump();
        expect(selfFetchCalls, 2);
        verify(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        ).called(1);

        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(selfFetchCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'retries and recovers after a stalled QSR info poll times out',
      (WidgetTester tester) async {
        const Duration requestTimeout = Duration(milliseconds: 40);
        final _Harness h = await _createHarness(
          selfAddress: selfAddress,
          cost: cost,
          requestTimeout: requestTimeout,
        );
        final Completer<BigInt> stalledRefresh = Completer<BigInt>();
        BigInt depositedQsr = BigInt.zero;
        int fetchCalls = 0;
        when(() => h.mockSentinelApi.getDepositedQsr(any())).thenAnswer((_) {
          fetchCalls += 1;
          if (fetchCalls == 2) {
            return stalledRefresh.future;
          }
          return Future<BigInt>.value(depositedQsr);
        });

        h.qsrInfoBloc.add(FetchRequestData(address: emptyAddress));
        await tester.pumpWidget(h.buildApp());
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 1);

        await tester.tap(find.byKey(const Key('sentinel_qsr_deposit_button')));
        await tester.pump();
        h.depositController.add(
          SentinelDepositQsrDone(expectedDepositedQsr: cost),
        );
        await tester.pump();
        await tester.pump();
        expect(fetchCalls, 2);
        expect(h.qsrInfoBloc.isLoadingListenable.value, isTrue);

        // Let the stalled RPC time out so isLoadingListenable resets to false,
        // then let the next poll tick retry and observe the confirmed deposit.
        depositedQsr = cost;
        await tester.pump(requestTimeout);
        await tester.pump();
        expect(h.qsrInfoBloc.isLoadingListenable.value, isFalse);

        await tester.pump(pollInterval);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(
          find.byKey(const Key('sentinel_qsr_next_button')),
          findsOneWidget,
        );
        verify(
          () => h.mockBalanceBloc.add(any(that: isA<MultipleBalanceFetch>())),
        ).called(1);

        await tester.pump(pollInterval * 5);
        await tester.pump();
        expect(fetchCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
