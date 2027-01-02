import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/failure_exception.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockZenon extends Mock implements Zenon {}

class MockWsClient extends Mock implements WsClient {}

class RestartedStreamWsClient extends MockWsClient {
  RestartedStreamWsClient(this._restartedStream);

  final Stream<bool> _restartedStream;

  @override
  Stream<bool> get restartedStream => _restartedStream;
}

class MockLedger extends Mock implements LedgerApi {}

class FakeAddress extends Fake implements Address {}

class RecordingMultipleBalanceBloc extends MultipleBalanceBloc {
  RecordingMultipleBalanceBloc({required super.zenon});

  final List<MultipleBalanceEvent> observedEvents = <MultipleBalanceEvent>[];

  @override
  void onEvent(MultipleBalanceEvent event) {
    observedEvents.add(event);
    super.onEvent(event);
  }
}

class CloseResetMultipleBalanceBloc extends MultipleBalanceBloc {
  CloseResetMultipleBalanceBloc({required super.zenon});

  Future<void>? resetDuringClose;

  @override
  void add(MultipleBalanceEvent event) {
    // Withhold the private reset so only close()'s final pending-reset drain
    // can complete the future created during subscription cancellation.
    if (event is! MultipleBalanceFetch) return;
    super.add(event);
  }

  @override
  Future<void> cancelStreamSubscription() async {
    resetDuringClose = resetForWalletReset();
    await super.cancelStreamSubscription();
  }
}

void main() {
  registerFallbackValue(FakeAddress());

  group('MultipleBalanceBloc', () {
    late MockZenon mockZenon;
    late MockLedger mockLedger;
    late MockWsClient mockWsClient;
    late MultipleBalanceBloc bloc;
    late String testAddress;
    late BalanceInfoListItem balanceInfoListItem;
    late AccountInfo accountInfo;
    late FailureException exception;

    setUp(() {
      mockZenon = MockZenon();
      mockLedger = MockLedger();
      mockWsClient = MockWsClient();
      testAddress = emptyAddress.toString();
      exception = FailureException();

      balanceInfoListItem = BalanceInfoListItem(
        token: kZnnCoin,
        balance: BigInt.from(5),
      );

      accountInfo = AccountInfo(
        address: emptyAddress.toString(),
        blockCount: 1,
        balanceInfoList: <BalanceInfoListItem>[balanceInfoListItem],
      );

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(
        () => mockLedger.getAccountInfoByAddress(any()),
      ).thenAnswer((_) async => accountInfo);
      bloc = MultipleBalanceBloc(
        zenon: mockZenon,
      );
    });

    tearDown(() {
      unawaited(bloc.close());
    });

    test('failure equality', () {
      final MultipleBalanceState failure = MultipleBalanceState(
        status: MultipleBalanceStatus.failure,
        error: exception,
      );

      expect(
        failure,
        MultipleBalanceState(
          status: MultipleBalanceStatus.failure,
          error: FailureException(),
        ),
      );
    });

    test('initial state is correct', () {
      expect(bloc.state.status, MultipleBalanceStatus.initial);
    });

    blocTest<MultipleBalanceBloc, MultipleBalanceState>(
      'emits [loading, success] with data on successful fetch',
      build: () => bloc,
      act: (MultipleBalanceBloc bloc) => bloc.add(
        MultipleBalanceFetch(
          addresses: <String>[emptyAddress.toString()],
        ),
      ),
      expect: () => <MultipleBalanceState>[
        const MultipleBalanceState(status: MultipleBalanceStatus.loading),
        MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{testAddress: accountInfo},
        ),
      ],
    );

    blocTest<MultipleBalanceBloc, MultipleBalanceState>(
      'emits [loading, failure] when fetching balances fails',
      setUp: () {
        when(
          () => mockLedger.getAccountInfoByAddress(any()),
        ).thenThrow(exception);
      },
      build: () => bloc,
      act: (MultipleBalanceBloc bloc) => bloc.add(
        MultipleBalanceFetch(
          addresses: <String>[emptyAddress.toString()],
        ),
      ),
      expect: () => <MultipleBalanceState>[
        const MultipleBalanceState(status: MultipleBalanceStatus.loading),
        MultipleBalanceState(
          status: MultipleBalanceStatus.failure,
          error: exception,
        ),
      ],
    );

    test(
      'keeps loading active until the latest overlapping fetch completes and '
      'discards stale responses',
      () async {
        final Completer<AccountInfo> firstFetch = Completer<AccountInfo>();
        final Completer<AccountInfo> secondFetch = Completer<AccountInfo>();
        final AccountInfo freshAccountInfo = AccountInfo(
          address: emptyAddress.toString(),
          blockCount: 2,
          balanceInfoList: <BalanceInfoListItem>[
            BalanceInfoListItem(token: kZnnCoin, balance: BigInt.from(42)),
          ],
        );

        int callCount = 0;
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer((_) {
          callCount++;
          return callCount == 1 ? firstFetch.future : secondFetch.future;
        });

        final List<MultipleBalanceState> states = <MultipleBalanceState>[];
        final StreamSubscription<MultipleBalanceState> sub = bloc.stream.listen(
          states.add,
        );
        addTearDown(sub.cancel);

        bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.status, MultipleBalanceStatus.loading);

        // Start a second fetch while the first is still pending.
        bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
        await Future<void>.delayed(Duration.zero);

        // Completing the superseded first fetch must not clear loading or emit
        // stale balances.
        firstFetch.complete(accountInfo);
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.status, MultipleBalanceStatus.loading);

        // Completing the latest fetch emits success with fresh data.
        final Future<MultipleBalanceState> doneFuture = bloc.stream
            .firstWhere(
              (MultipleBalanceState s) =>
                  s.status == MultipleBalanceStatus.success,
            )
            .timeout(const Duration(seconds: 5));
        secondFetch.complete(freshAccountInfo);
        final MultipleBalanceState done = await doneFuture;

        expect(done.data?[testAddress]?.blockCount, 2);
        expect(
          states
              .where(
                (MultipleBalanceState s) =>
                    s.status == MultipleBalanceStatus.success,
              )
              .length,
          1,
        );
      },
    );
    test('retries failed balances once a node connects, and leaves loaded '
        'balances alone', () async {
      final List<String?> previousAddresses = List<String?>.of(
        kDefaultAddressList,
      );
      kDefaultAddressList = <String?>[testAddress];
      addTearDown(() => kDefaultAddressList = previousAddresses);
      int fetchCount = 0;
      when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer((
        _,
      ) async {
        fetchCount++;
        if (fetchCount == 1) {
          throw Exception('No connection to the full node');
        }
        return accountInfo;
      });
      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      await pumpEventQueue();
      expect(bloc.state.status, MultipleBalanceStatus.failure);

      NodeUtils.notifyNodeConnectedForTesting();
      await pumpEventQueue();
      expect(bloc.state.status, MultipleBalanceStatus.success);
      expect(bloc.state.data, <String, AccountInfo>{testAddress: accountInfo});
      expect(fetchCount, 2);

      NodeUtils.notifyNodeConnectedForTesting();
      await pumpEventQueue();
      expect(fetchCount, 2);
    });
    test('wallet reset suppresses WebSocket refreshes until a non-empty '
        'balance fetch', () async {
      final Zenon? previousZenon = zenon;
      final List<String?> previousAddresses = List<String?>.of(
        kDefaultAddressList,
      );
      final StreamController<bool> restarts =
          StreamController<bool>.broadcast();
      mockWsClient = RestartedStreamWsClient(restarts.stream);
      zenon = mockZenon;
      // RefreshBlocMixin resolves restartedStream through this top-level
      // client.
      when(() => zenon?.wsClient).thenReturn(mockWsClient);
      kDefaultAddressList = <String?>[testAddress];
      addTearDown(() async {
        zenon = previousZenon;
        kDefaultAddressList = previousAddresses;
        await restarts.close();
      });

      await bloc.close();
      bloc = MultipleBalanceBloc(zenon: mockZenon);
      int fetchCount = 0;
      final Completer<void> restartedFetch = Completer<void>();
      when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer((
        _,
      ) async {
        fetchCount++;
        if (fetchCount == 3 && !restartedFetch.isCompleted) {
          restartedFetch.complete();
        }
        return accountInfo;
      });

      final Future<MultipleBalanceState> initiallyLoaded = bloc.stream
          .firstWhere(
            (MultipleBalanceState state) =>
                state.status == MultipleBalanceStatus.success,
          );
      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      final MultipleBalanceState initialState = await initiallyLoaded.timeout(
        const Duration(seconds: 5),
      );
      expect(initialState.data, <String, AccountInfo>{
        testAddress: accountInfo,
      });
      expect(initialState.data, isNotEmpty);
      expect(fetchCount, 1);

      await bloc.resetForWalletReset();
      expect(bloc.state, const MultipleBalanceState());
      expect(bloc.state.data, isNull);
      final Future<MultipleBalanceState> cleared = bloc.stream.firstWhere(
        (MultipleBalanceState state) =>
            state.status == MultipleBalanceStatus.success,
      );
      bloc.add(const MultipleBalanceFetch(addresses: <String>[]));
      final MultipleBalanceState clearedState = await cleared.timeout(
        const Duration(seconds: 5),
      );
      expect(clearedState.data, isEmpty);
      expect(fetchCount, 1);

      restarts.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(fetchCount, 1);

      final Future<MultipleBalanceState> loaded = bloc.stream.firstWhere(
        (MultipleBalanceState state) =>
            state.status == MultipleBalanceStatus.success,
      );
      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      await loaded.timeout(const Duration(seconds: 5));
      expect(fetchCount, 2);

      restarts.add(true);
      await restartedFetch.future.timeout(const Duration(seconds: 5));
      expect(fetchCount, 3);
    });

    test(
      'wallet reset discards late balances and allows a fresh fetch',
      () async {
        final Completer<AccountInfo> oldFetch = Completer<AccountInfo>();
        final AccountInfo freshAccountInfo = AccountInfo(
          address: emptyAddress.toString(),
          blockCount: 2,
          balanceInfoList: <BalanceInfoListItem>[
            BalanceInfoListItem(token: kZnnCoin, balance: BigInt.from(42)),
          ],
        );
        int callCount = 0;
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer((_) {
          callCount++;
          return callCount == 1
              ? oldFetch.future
              : Future<AccountInfo>.value(freshAccountInfo);
        });

        bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.status, MultipleBalanceStatus.loading);

        await bloc.resetForWalletReset();
        expect(bloc.state, const MultipleBalanceState());

        oldFetch.complete(accountInfo);
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state, const MultipleBalanceState());

        final Future<MultipleBalanceState> fresh = bloc.stream.firstWhere(
          (MultipleBalanceState state) =>
              state.status == MultipleBalanceStatus.success,
        );
        bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
        final MultipleBalanceState freshState = await fresh.timeout(
          const Duration(seconds: 5),
        );
        expect(freshState.data?[testAddress]?.blockCount, 2);
      },
    );

    test(
      'canonical balance fetch events are freshly copied on every add',
      () async {
        final RecordingMultipleBalanceBloc recordingBloc =
            RecordingMultipleBalanceBloc(zenon: mockZenon);
        addTearDown(recordingBloc.close);
        const MultipleBalanceFetch canonicalFetch = MultipleBalanceFetch(
          addresses: <String>[],
        );

        recordingBloc.add(canonicalFetch);
        await recordingBloc.resetForWalletReset();
        recordingBloc.add(canonicalFetch);

        final List<MultipleBalanceFetch> observed = recordingBloc.observedEvents
            .whereType<MultipleBalanceFetch>()
            .toList();
        expect(observed, hasLength(2));
        expect(identical(observed[0], canonicalFetch), isFalse);
        expect(identical(observed[1], canonicalFetch), isFalse);
        expect(identical(observed[0], observed[1]), isFalse);
        expect(observed[0].addresses, isEmpty);
        expect(observed[1].addresses, isEmpty);
      },
    );

    test(
      'close completes a reset enqueued while cancelling subscriptions',
      () async {
        final CloseResetMultipleBalanceBloc closeBloc =
            CloseResetMultipleBalanceBloc(zenon: mockZenon);

        await closeBloc.close().timeout(const Duration(seconds: 5));
        final Future<void>? reset = closeBloc.resetDuringClose;
        expect(reset, isNotNull);
        await reset!.timeout(const Duration(milliseconds: 200));
        expect(closeBloc.isClosed, isTrue);
      },
    );

    test('reset rejects a buffered pre-reset balance fetch', () async {
      final List<Completer<AccountInfo>> responses =
          List<Completer<AccountInfo>>.generate(
            3,
            (_) => Completer<AccountInfo>(),
          );
      final List<Completer<void>> started = List<Completer<void>>.generate(
        3,
        (_) => Completer<void>(),
      );
      int fetchCount = 0;
      bool resetCompleted = false;
      final List<int> lateStarts = <int>[];
      when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer((_) {
        final int index = fetchCount;
        fetchCount++;
        if (resetCompleted) lateStarts.add(index);
        if (index < started.length && !started[index].isCompleted) {
          started[index].complete();
        }
        return index < responses.length
            ? responses[index].future
            : Future<AccountInfo>.value(accountInfo);
      });

      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      await started[0].future.timeout(const Duration(seconds: 5));
      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      final Future<void> reset = bloc.resetForWalletReset();
      // C is enqueued before reset completes and must retain the old epoch.
      bloc.add(MultipleBalanceFetch(addresses: <String>[testAddress]));
      await reset;
      resetCompleted = true;
      for (int i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      for (final Completer<AccountInfo> response in responses) {
        if (!response.isCompleted) response.complete(accountInfo);
      }
      for (int i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(lateStarts, isEmpty);
      expect(bloc.state, const MultipleBalanceState());
    });
  });
}
