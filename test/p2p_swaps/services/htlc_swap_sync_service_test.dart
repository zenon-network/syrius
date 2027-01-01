import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_database.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class MockHtlcSwapRepository extends Mock implements HtlcSwapRepository {}

class MockHtlcSwapAutoUnlockService extends Mock
    implements HtlcSwapAutoUnlockService {}

class MockZenon extends Mock implements Zenon {}

class MockWsClient extends Mock implements WsClient {}

class MockLedgerApi extends Mock implements LedgerApi {}

class MockHtlcSwap extends Mock implements HtlcSwap {}

void main() {
  setUpAll(() {
    registerFallbackValue(<P2pSwapState>[]);
    registerFallbackValue(<HtlcSwap>[]);
  });

  group('HtlcSwapSyncService', () {
    late MockHtlcSwapRepository swapRepository;
    late MockHtlcSwapAutoUnlockService autoUnlockService;
    late MockZenon zenon;
    late HtlcSwapSyncService handler;

    setUp(() {
      swapRepository = MockHtlcSwapRepository();
      autoUnlockService = MockHtlcSwapAutoUnlockService();
      zenon = MockZenon();
      handler = HtlcSwapSyncService(
        swapRepository: swapRepository,
        autoUnlockService: autoUnlockService,
        zenon: zenon,
      );
    });

    test('reports an active incoming swap', () async {
      final MockHtlcSwap incomingSwap = MockHtlcSwap();
      when(() => incomingSwap.direction).thenReturn(P2pSwapDirection.incoming);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) async => <HtlcSwap>[incomingSwap]);

      expect(await handler.hasActiveIncomingSwaps(), isTrue);

      verify(() => swapRepository.getSwapsByState(any())).called(1);
    });

    test('ignores active outgoing swaps', () async {
      final MockHtlcSwap outgoingSwap = MockHtlcSwap();
      when(() => outgoingSwap.direction).thenReturn(P2pSwapDirection.outgoing);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) async => <HtlcSwap>[outgoingSwap]);

      expect(await handler.hasActiveIncomingSwaps(), isFalse);
    });

    test(
      'returns false and sanitizes logs when hasActiveIncomingSwaps fails',
      () async {
        const String secretPreimage = 'deadbeefcafebabe0123456789abcdef';
        when(() => swapRepository.getSwapsByState(any())).thenThrow(
          const FormatException(
            'Unterminated string',
            '{"preimage":"$secretPreimage',
          ),
        );

        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> subscription = Logger.root.onRecord
            .listen((LogRecord record) {
              if (record.loggerName == 'HtlcSwapsHandler') {
                logs.add(record);
              }
            });
        addTearDown(subscription.cancel);

        expect(await handler.hasActiveIncomingSwaps(), isFalse);
        expect(logs, hasLength(1));
        expect(logs.single.message, contains('FormatException'));
        expect(logs.single.message, isNot(contains(secretPreimage)));
        expect(
          logs.single.error?.toString() ?? '',
          isNot(contains(secretPreimage)),
        );
      },
    );

    test('does not start another run while already running', () async {
      final MockWsClient wsClient = MockWsClient();
      final Completer<List<HtlcSwap>> activeSwaps = Completer<List<HtlcSwap>>();
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) => activeSwaps.future);

      handler
        ..start()
        ..start();

      verify(() => swapRepository.getSwapsByState(any())).called(1);

      final Future<void> stopFuture = handler.stop();
      activeSwaps.complete(<HtlcSwap>[]);
      await stopFuture;
    });

    testWidgets('stop waits for the current run and prevents rescheduling', (
      WidgetTester tester,
    ) async {
      final MockWsClient wsClient = MockWsClient();
      final Completer<List<HtlcSwap>> activeSwaps = Completer<List<HtlcSwap>>();
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) => activeSwaps.future);

      handler.start();
      bool stopped = false;
      final Future<void> stopFuture = handler.stop().then((_) {
        stopped = true;
      });

      await tester.pump();
      expect(stopped, isFalse);

      activeSwaps.complete(<HtlcSwap>[]);
      await stopFuture;
      expect(stopped, isTrue);

      await tester.pump(const Duration(seconds: 5));
      verify(() => swapRepository.getSwapsByState(any())).called(1);
    });

    test('does not poll while the injected client is closed', () async {
      final MockWsClient wsClient = MockWsClient();
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) async => <HtlcSwap>[]);

      handler.start();
      await handler.stop();

      verify(() => zenon.wsClient).called(1);
      verifyNever(() => autoUnlockService.unlockNext(any()));
    });

    test('passes eligible incoming swaps to auto-unlock', () async {
      final MockWsClient wsClient = MockWsClient();
      final MockLedgerApi ledgerApi = MockLedgerApi();
      final MockHtlcSwap incomingSwap = MockHtlcSwap();
      when(() => incomingSwap.direction).thenReturn(P2pSwapDirection.incoming);
      when(() => incomingSwap.preimage).thenReturn('preimage');
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(false);
      when(() => zenon.ledger).thenReturn(ledgerApi);
      when(
        () => ledgerApi.getFrontierAccountBlock(htlcAddress),
      ).thenAnswer((_) async => null);
      when(
        () => swapRepository.getLastCheckedHtlcBlockHeight(),
      ).thenAnswer((_) async => 0);
      when(() => swapRepository.getSwapsByState(any())).thenAnswer((
        Invocation invocation,
      ) {
        final List<P2pSwapState> states =
            invocation.positionalArguments.single as List<P2pSwapState>;
        if (states.length == 3 || states.contains(P2pSwapState.reclaimable)) {
          return Future<List<HtlcSwap>>.value(<HtlcSwap>[incomingSwap]);
        }
        return Future<List<HtlcSwap>>.value(<HtlcSwap>[]);
      });
      when(() => autoUnlockService.unlockNext(any())).thenAnswer((_) async {});

      handler.start();
      await handler.stop();

      final Iterable<HtlcSwap> candidates =
          verify(
                () => autoUnlockService.unlockNext(captureAny()),
              ).captured.single
              as Iterable<HtlcSwap>;
      expect(candidates, <HtlcSwap>[incomingSwap]);
    });

    test('a stalled desktop wakelock does not block sync or stop', () async {
      final MockWsClient wsClient = MockWsClient();
      final MockLedgerApi ledgerApi = MockLedgerApi();
      final MockHtlcSwap incomingSwap = MockHtlcSwap();
      final Completer<void> wakelock = Completer<void>();
      final Completer<void> wakelockStarted = Completer<void>();
      int wakelockCalls = 0;
      when(() => incomingSwap.direction).thenReturn(P2pSwapDirection.incoming);
      when(() => incomingSwap.preimage).thenReturn('preimage');
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(false);
      when(() => zenon.ledger).thenReturn(ledgerApi);
      when(
        () => ledgerApi.getFrontierAccountBlock(htlcAddress),
      ).thenAnswer((_) async => null);
      when(() => swapRepository.getLastCheckedHtlcBlockHeight()).thenAnswer(
        (_) async => 0,
      );
      when(() => swapRepository.getSwapsByState(any())).thenAnswer((
        Invocation invocation,
      ) {
        final List<P2pSwapState> states =
            invocation.positionalArguments.single as List<P2pSwapState>;
        if (states.length == 2 &&
            !states.contains(P2pSwapState.reclaimable)) {
          return Future<List<HtlcSwap>>.value(<HtlcSwap>[]);
        }
        return Future<List<HtlcSwap>>.value(<HtlcSwap>[incomingSwap]);
      });
      when(() => autoUnlockService.unlockNext(any())).thenAnswer((_) async {});
      handler = HtlcSwapSyncService(
        swapRepository: swapRepository,
        autoUnlockService: autoUnlockService,
        zenon: zenon,
        wakelockEnabler: () {
          wakelockCalls += 1;
          wakelockStarted.complete();
          return wakelock.future;
        },
      );

      try {
        handler.start();
        await wakelockStarted.future.timeout(const Duration(seconds: 1));
        await handler.stop().timeout(const Duration(seconds: 1));

        expect(wakelockCalls, 1);
        final Iterable<HtlcSwap> candidates =
            verify(
                  () => autoUnlockService.unlockNext(captureAny()),
                ).captured.single
                as Iterable<HtlcSwap>;
        expect(candidates, <HtlcSwap>[incomingSwap]);
      } finally {
        if (!wakelock.isCompleted) {
          wakelock.complete();
        }
        // Also drain the old blocking implementation after the red control.
        await handler.stop();
      }
    });

    test('does not start a second wakelock request while one is in '
        'flight', () async {
      final MockWsClient wsClient = MockWsClient();
      final MockHtlcSwap incomingSwap = MockHtlcSwap();
      final Completer<void> wakelock = Completer<void>();
      int wakelockCalls = 0;
      when(() => incomingSwap.direction).thenReturn(P2pSwapDirection.incoming);
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) async => <HtlcSwap>[incomingSwap]);
      handler = HtlcSwapSyncService(
        swapRepository: swapRepository,
        autoUnlockService: autoUnlockService,
        zenon: zenon,
        wakelockEnabler: () {
          wakelockCalls += 1;
          return wakelock.future;
        },
      )..start();
      addTearDown(handler.stop);

      for (int cycle = 0; cycle < 3; cycle++) {
        await handler.syncNow();
        await pumpEventQueue();
      }
      expect(wakelockCalls, 1);

      // Once the pending request settles, the next cycle may ask again.
      wakelock.complete();
      await pumpEventQueue();
      await handler.syncNow();
      await pumpEventQueue();
      expect(wakelockCalls, 2);
    });

    test('does not enable the wakelock when the active-swap query resolves '
        'after stop', () async {
      final MockWsClient wsClient = MockWsClient();
      final MockHtlcSwap incomingSwap = MockHtlcSwap();
      final Completer<void> queryStarted = Completer<void>();
      final Completer<List<HtlcSwap>> activeSwaps = Completer<List<HtlcSwap>>();
      int wakelockCalls = 0;
      when(() => incomingSwap.direction).thenReturn(P2pSwapDirection.incoming);
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(() => swapRepository.getSwapsByState(any())).thenAnswer((
        Invocation invocation,
      ) {
        final List<P2pSwapState> states =
            invocation.positionalArguments.single as List<P2pSwapState>;
        if (states.length == 1) {
          queryStarted.complete();
          return activeSwaps.future;
        }
        return Future<List<HtlcSwap>>.value(<HtlcSwap>[incomingSwap]);
      });
      handler = HtlcSwapSyncService(
        swapRepository: swapRepository,
        autoUnlockService: autoUnlockService,
        zenon: zenon,
        wakelockEnabler: () async {
          wakelockCalls += 1;
        },
      )..start();

      await queryStarted.future.timeout(const Duration(seconds: 1));
      await handler.stop().timeout(const Duration(seconds: 1));
      activeSwaps.complete(<HtlcSwap>[incomingSwap]);
      await pumpEventQueue();

      expect(wakelockCalls, 0);
    });

    test('does not log secret preimages on storage failure', () async {
      const String secretPreimage = 'sync-secret-preimage-abcdef012345';
      final MockWsClient wsClient = MockWsClient();
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(false);
      when(() => swapRepository.getSwapsByState(any())).thenThrow(
        SqliteException(
          extendedResultCode: 13,
          message: 'disk full',
          causingStatement: 'INSERT INTO htlc_swaps VALUES (?)',
          parametersToStatement: <Object?>[secretPreimage],
        ),
      );

      final List<LogRecord> logs = <LogRecord>[];
      final StreamSubscription<LogRecord> subscription = Logger.root.onRecord
          .listen(logs.add);
      addTearDown(subscription.cancel);

      handler.start();
      await handler.stop();

      expect(logs, isNotEmpty);
      for (final LogRecord record in logs) {
        expect(record.message, isNot(contains(secretPreimage)));
        expect(record.error?.toString() ?? '', isNot(contains(secretPreimage)));
        expect(
          record.stackTrace?.toString() ?? '',
          isNot(contains(secretPreimage)),
        );
      }
    });

    test('exposes isRunning accurately across start and stop', () async {
      final MockWsClient wsClient = MockWsClient();
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(true);
      when(
        () => swapRepository.getSwapsByState(any()),
      ).thenAnswer((_) async => <HtlcSwap>[]);

      expect(handler.isRunning, isFalse);
      handler.start();
      expect(handler.isRunning, isTrue);
      await handler.stop();
      expect(handler.isRunning, isFalse);
    });

    test('blocks HTLC scanning while a wipe-generation checkpoint reset fails '
        'and self-heals once atomic generation reset succeeds', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      final int gen = await EmbeddedNodeStorage.incrementChainWipeGeneration(
        73404,
        prefs: prefs,
      );
      expect(gen, 1);

      final MockWsClient wsClient = MockWsClient();
      final MockLedgerApi ledgerApi = MockLedgerApi();
      final MockHtlcSwap unresolvedSwap = MockHtlcSwap();
      when(
        () => unresolvedSwap.direction,
      ).thenReturn(P2pSwapDirection.outgoing);
      when(() => unresolvedSwap.preimage).thenReturn(null);
      when(() => zenon.wsClient).thenReturn(wsClient);
      when(wsClient.isClosed).thenReturn(false);
      when(() => zenon.ledger).thenReturn(ledgerApi);
      when(
        () => ledgerApi.getFrontierAccountBlock(htlcAddress),
      ).thenAnswer((_) async => null);
      when(
        () => swapRepository.getLastCheckedHtlcBlockHeight(),
      ).thenAnswer((_) async => 500);
      when(() => swapRepository.getSwapsByState(any())).thenAnswer((
        Invocation invocation,
      ) {
        final List<P2pSwapState> states =
            invocation.positionalArguments.single as List<P2pSwapState>;
        if (states.length == 3) {
          return Future<List<HtlcSwap>>.value(<HtlcSwap>[unresolvedSwap]);
        }
        return Future<List<HtlcSwap>>.value(<HtlcSwap>[]);
      });
      when(() => autoUnlockService.unlockNext(any())).thenAnswer((_) async {});

      int appliedGen = 0;
      bool failReset = true;
      when(
        () => swapRepository.getLastAppliedHtlcWipeGeneration(chainId: 73404),
      ).thenAnswer((_) async => appliedGen);
      when(
        () => swapRepository.resetLastCheckedHtlcBlockHeightForGeneration(
          chainId: 73404,
          wipeGeneration: 1,
        ),
      ).thenAnswer((_) async {
        if (failReset) {
          throw StateError('swap db locked');
        }
        appliedGen = 1;
      });

      final HtlcSwapSyncService guarded = HtlcSwapSyncService(
        swapRepository: swapRepository,
        autoUnlockService: autoUnlockService,
        zenon: zenon,
        prefsService: prefs,
        chainIdProvider: () => 73404,
      )..start();

      // First tick: reset throws -> MUST skip HTLC scanning and keep gen
      // unapplied.
      await guarded.stop();

      verify(
        () => swapRepository.resetLastCheckedHtlcBlockHeightForGeneration(
          chainId: 73404,
          wipeGeneration: 1,
        ),
      ).called(1);
      verifyNever(() => ledgerApi.getFrontierAccountBlock(any()));
      verifyNever(() => swapRepository.getLastCheckedHtlcBlockHeight());
      expect(
        EmbeddedNodeStorage.getChainWipeGeneration(73404, prefs: prefs),
        1,
      );

      // Second tick: reset succeeds -> records applied generation and resumes
      // scan, while keeping global wipe generation intact for other wallets!
      failReset = false;
      guarded.start();
      await guarded.stop();

      verify(
        () => swapRepository.resetLastCheckedHtlcBlockHeightForGeneration(
          chainId: 73404,
          wipeGeneration: 1,
        ),
      ).called(1);
      verify(() => ledgerApi.getFrontierAccountBlock(htlcAddress)).called(1);
      verify(() => swapRepository.getLastCheckedHtlcBlockHeight()).called(1);
      expect(
        EmbeddedNodeStorage.getChainWipeGeneration(73404, prefs: prefs),
        1,
      );

      // Third tick: already applied -> does NOT reset again.
      guarded.start();
      await guarded.stop();
      verifyNever(
        () => swapRepository.resetLastCheckedHtlcBlockHeightForGeneration(
          chainId: 73404,
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      );
    });

    test(
      'resets Wallet B checkpoint independently when Chain 1 was wiped while '
      'Wallet A was open (separate per-wallet Drift DBs)',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'htlc_multi_wallet_wipe_gen_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        final HtlcSwapLocalStorageApi walletAApi = HtlcSwapLocalStorageApi(
          databaseFile: File(path.join(tempDir.path, 'wallet_a.sqlite')),
          openConnection: (File _, List<int> _) async =>
              HtlcSwapsDatabase(NativeDatabase.memory()),
        );
        final HtlcSwapLocalStorageApi walletBApi = HtlcSwapLocalStorageApi(
          databaseFile: File(path.join(tempDir.path, 'wallet_b.sqlite')),
          openConnection: (File _, List<int> _) async =>
              HtlcSwapsDatabase(NativeDatabase.memory()),
        );
        await walletAApi.open(List<int>.filled(32, 1));
        await walletBApi.open(List<int>.filled(32, 2));
        addTearDown(() async {
          await walletAApi.close();
          await walletBApi.close();
        });

        final HtlcSwapRepository repoA = HtlcSwapRepository(
          chainIdProvider: () => 1,
          dataProvider: walletAApi,
        );
        final HtlcSwapRepository repoB = HtlcSwapRepository(
          chainIdProvider: () => 1,
          dataProvider: walletBApi,
        );

        final int farFuture =
            DateTime.now().millisecondsSinceEpoch ~/ 1000 + 36000;
        HtlcSwap makeSwap(String id) => HtlcSwap(
          hashLock: 'hash-lock-$id',
          initialHtlcId: 'initial-htlc-$id',
          initialHtlcExpirationTime: farFuture,
          hashType: htlcHashTypeSha3,
          id: id,
          chainId: 1,
          type: P2pSwapType.native,
          direction: P2pSwapDirection.outgoing,
          selfAddress: 'z1self',
          counterpartyAddress: 'z1counterparty',
          fromAmount: BigInt.from(100),
          fromToken: kZnnCoin,
          fromChain: P2pSwapChain.nom,
          toChain: P2pSwapChain.nom,
          startTime: 1,
          state: P2pSwapState.active,
          toAmount: BigInt.from(200),
          toToken: kQsrCoin,
        );

        // Both Wallet A and Wallet B previously scanned up to height 500 on
        // Chain 1 (wipeGeneration = 0).
        await repoA.storeSwap(makeSwap('swap-a'));
        await repoA.storeLastCheckedHtlcBlockHeight(500, chainId: 1);
        await repoB.storeSwap(makeSwap('swap-b'));
        await repoB.storeLastCheckedHtlcBlockHeight(500, chainId: 1);

        // Chain 1 is wiped while Wallet A is open: generation increments to 1
        // and Wallet A resets its own checkpoint to (0, gen=1).
        final int wipeGen =
            await EmbeddedNodeStorage.incrementChainWipeGeneration(
              1,
              prefs: prefs,
            );
        expect(wipeGen, 1);
        await repoA.resetLastCheckedHtlcBlockHeightForGeneration(
          chainId: 1,
          wipeGeneration: wipeGen,
        );
        expect(await repoA.getLastCheckedHtlcBlockHeight(), 0);
        expect(await repoA.getLastAppliedHtlcWipeGeneration(chainId: 1), 1);

        // Wallet A advances normally to height 25 -> must keep wipeGen = 1!
        await repoA.storeLastCheckedHtlcBlockHeight(25, chainId: 1);
        expect(await repoA.getLastCheckedHtlcBlockHeight(), 25);
        expect(await repoA.getLastAppliedHtlcWipeGeneration(chainId: 1), 1);

        // Later, Wallet B opens with stale height 500 & appliedGeneration = 0!
        expect(await repoB.getLastCheckedHtlcBlockHeight(), 500);
        expect(await repoB.getLastAppliedHtlcWipeGeneration(chainId: 1), 0);

        final MockWsClient wsClient = MockWsClient();
        final MockLedgerApi ledgerApi = MockLedgerApi();
        when(() => zenon.wsClient).thenReturn(wsClient);
        when(wsClient.isClosed).thenReturn(false);
        when(() => zenon.ledger).thenReturn(ledgerApi);
        int? heightObservedAtFrontierCheck;
        when(() => ledgerApi.getFrontierAccountBlock(htlcAddress)).thenAnswer((
          _,
        ) async {
          heightObservedAtFrontierCheck = await repoB
              .getLastCheckedHtlcBlockHeight();
          return null;
        });
        when(
          () => autoUnlockService.unlockNext(any()),
        ).thenAnswer((_) async {});

        final HtlcSwapSyncService walletBSync = HtlcSwapSyncService(
          swapRepository: repoB,
          autoUnlockService: autoUnlockService,
          zenon: zenon,
          prefsService: prefs,
          chainIdProvider: () => 1,
        )..start();
        await walletBSync.stop();

        // Wallet B MUST have been reset to (0, gen=1) BEFORE scanning!
        expect(heightObservedAtFrontierCheck, 0);
        expect(await repoB.getLastCheckedHtlcBlockHeight(), 0);
        expect(await repoB.getLastAppliedHtlcWipeGeneration(chainId: 1), 1);
      },
    );

    testWidgets(
      'backs off to 60s safety poll when chain ID is known and 0 unresolved '
      'swaps exist, and wakes immediately on notifySwapsChanged',
      (WidgetTester tester) async {
        final MockWsClient wsClient = MockWsClient();
        final MockLedgerApi ledgerApi = MockLedgerApi();
        final MockHtlcSwap activeSwap = MockHtlcSwap();
        when(() => activeSwap.direction).thenReturn(P2pSwapDirection.outgoing);
        when(() => activeSwap.preimage).thenReturn(null);
        when(() => zenon.wsClient).thenReturn(wsClient);
        when(wsClient.isClosed).thenReturn(false);
        when(() => zenon.ledger).thenReturn(ledgerApi);
        when(
          () => ledgerApi.getFrontierAccountBlock(htlcAddress),
        ).thenAnswer((_) async => null);
        when(
          () => swapRepository.getLastCheckedHtlcBlockHeight(),
        ).thenAnswer((_) async => 0);
        when(
          () => autoUnlockService.unlockNext(any()),
        ).thenAnswer((_) async {});

        bool hasSwap = false;
        int unresolvedQueries = 0;
        when(() => swapRepository.getSwapsByState(any())).thenAnswer((
          Invocation invocation,
        ) async {
          final List<P2pSwapState> states =
              invocation.positionalArguments.single as List<P2pSwapState>;
          if (states.length == 3) {
            unresolvedQueries += 1;
            return hasSwap ? <HtlcSwap>[activeSwap] : <HtlcSwap>[];
          }
          return <HtlcSwap>[];
        });

        final HtlcSwapSyncService scopedHandler = HtlcSwapSyncService(
          swapRepository: swapRepository,
          autoUnlockService: autoUnlockService,
          zenon: zenon,
          chainIdProvider: () => 1,
        )..start();
        await tester.pump();
        expect(unresolvedQueries, 1);
        expect(scopedHandler.hasScheduledPollTimer, isFalse);
        expect(scopedHandler.isIdleBackstopScheduled, isTrue);

        // No 5s queries during 59s idle; 1 safety backstop query at 60s.
        await tester.pump(const Duration(seconds: 59));
        expect(unresolvedQueries, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(unresolvedQueries, 2);
        expect(scopedHandler.isIdleBackstopScheduled, isTrue);

        // New swap arrives -> notifySwapsChanged wakes sync and arms 5s timer.
        hasSwap = true;
        scopedHandler.notifySwapsChanged();
        await tester.pump();
        expect(unresolvedQueries, 3);
        expect(scopedHandler.hasScheduledPollTimer, isTrue);
        expect(scopedHandler.isIdleBackstopScheduled, isFalse);

        // Once swap resolves (0 unresolved again), returns to 60s backstop.
        hasSwap = false;
        await tester.pump(const Duration(seconds: 5));
        expect(unresolvedQueries, 4);
        expect(scopedHandler.hasScheduledPollTimer, isFalse);
        expect(scopedHandler.isIdleBackstopScheduled, isTrue);

        await tester.pump(const Duration(seconds: 30));
        expect(unresolvedQueries, 4);

        await scopedHandler.stop();
      },
    );

    testWidgets(
      'never goes idle while kNodeChainId is null and wakes immediately on '
      'null -> 1 chain transition to process active incoming swaps',
      (WidgetTester tester) async {
        final int? previousNodeChainId = kNodeChainId;
        addTearDown(() {
          kNodeChainId = previousNodeChainId;
          NodeUtils.setConnectedNodeChainId(previousNodeChainId);
        });

        kNodeChainId = null;
        NodeUtils.setConnectedNodeChainId(null);

        final MockWsClient wsClient = MockWsClient();
        final MockLedgerApi ledgerApi = MockLedgerApi();
        final MockHtlcSwap incomingSwap = MockHtlcSwap();
        when(
          () => incomingSwap.direction,
        ).thenReturn(P2pSwapDirection.incoming);
        when(() => incomingSwap.preimage).thenReturn('preimage');
        when(() => zenon.wsClient).thenReturn(wsClient);
        when(wsClient.isClosed).thenReturn(false);
        when(() => zenon.ledger).thenReturn(ledgerApi);
        when(
          () => ledgerApi.getFrontierAccountBlock(htlcAddress),
        ).thenAnswer((_) async => null);
        when(
          () => swapRepository.getLastCheckedHtlcBlockHeight(),
        ).thenAnswer((_) async => 0);
        when(
          () => autoUnlockService.unlockNext(any()),
        ).thenAnswer((_) async {});

        // Mirror HtlcSwapRepository: returns [] while kNodeChainId == null,
        // and returns the stored active incoming swap once kNodeChainId == 1.
        int unresolvedQueries = 0;
        when(() => swapRepository.getSwapsByState(any())).thenAnswer((
          Invocation invocation,
        ) async {
          final List<P2pSwapState> states =
              invocation.positionalArguments.single as List<P2pSwapState>;
          if (states.length == 3) {
            unresolvedQueries += 1;
          }
          if (kNodeChainId == null) {
            return <HtlcSwap>[];
          }
          if (states.length == 3 || states.contains(P2pSwapState.reclaimable)) {
            return <HtlcSwap>[incomingSwap];
          }
          return <HtlcSwap>[];
        });

        handler.start();
        await tester.pump();
        expect(unresolvedQueries, 1);
        // Must stay on 5s active polling while kNodeChainId == null.
        expect(handler.hasScheduledPollTimer, isTrue);
        expect(handler.isIdleBackstopScheduled, isFalse);

        // Transition kNodeChainId null -> 1 via NodeUtils (even though
        // getChainIdentifier() was already 1!). Must wake immediately.
        NodeUtils.setConnectedNodeChainId(1);
        await tester.pump();
        expect(unresolvedQueries, 2);
        verify(() => autoUnlockService.unlockNext(any())).called(1);
        expect(handler.hasScheduledPollTimer, isTrue);

        await handler.stop();
      },
    );

    testWidgets(
      'serializes overlapping stop() and start() without concurrent runs or '
      'leaked timers',
      (WidgetTester tester) async {
        final MockWsClient wsClient = MockWsClient();
        when(() => zenon.wsClient).thenReturn(wsClient);
        when(wsClient.isClosed).thenReturn(true);

        final Completer<List<HtlcSwap>> firstRun = Completer<List<HtlcSwap>>();
        int activeConcurrentRuns = 0;
        int maxConcurrentRuns = 0;
        int totalRuns = 0;
        when(() => swapRepository.getSwapsByState(any())).thenAnswer((_) async {
          totalRuns += 1;
          activeConcurrentRuns += 1;
          if (activeConcurrentRuns > maxConcurrentRuns) {
            maxConcurrentRuns = activeConcurrentRuns;
          }
          try {
            if (totalRuns == 1) {
              return await firstRun.future;
            }
            return <HtlcSwap>[];
          } finally {
            activeConcurrentRuns -= 1;
          }
        });

        final HtlcSwapSyncService scopedHandler = HtlcSwapSyncService(
          swapRepository: swapRepository,
          autoUnlockService: autoUnlockService,
          zenon: zenon,
          chainIdProvider: () => 1,
        )..start();
        await tester.pump();
        expect(totalRuns, 1);

        // Call stop() without awaiting, then immediately start() while run 1
        // is still in flight.
        final Future<void> stopFuture = scopedHandler.stop();
        scopedHandler.start();
        await tester.pump();
        expect(totalRuns, 1);

        // Completing run 1 drains stopFuture and triggers run 2 sequentially.
        firstRun.complete(<HtlcSwap>[]);
        await stopFuture;
        await tester.pump();

        expect(totalRuns, 2);
        expect(maxConcurrentRuns, 1);
        expect(scopedHandler.isRunning, isTrue);
        expect(scopedHandler.isIdleBackstopScheduled, isTrue);

        await scopedHandler.stop();
      },
    );
  });
}
