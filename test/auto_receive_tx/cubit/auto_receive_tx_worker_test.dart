import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations_en.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _CustomAutoReceiveL10n extends AppLocalizationsEn {
  _CustomAutoReceiveL10n() : super('en');

  @override
  String get receiveTransactionFailed => '[L10N] Receive failed';

  @override
  String failedToReceiveTransaction(String error) =>
      '[L10N] Failed details: $error';

  @override
  String transactionReceivedOnAddress(String address) =>
      '[L10N] Received on $address';

  @override
  String transactionHashWithValue(String hash) => '[L10N] Hash: $hash';

  @override
  String get walletNotUnlocked => '[L10N] Wallet locked';
}

class _MockZenon extends Mock implements Zenon {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _FakeHash extends Fake implements Hash {}

class _FakeAccountBlockTemplate extends Fake implements AccountBlockTemplate {}

class _FakeAddress extends Fake implements Address {}

final Address _testAddress = Address.parse(
  'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
);

AccountBlock _buildAccountBlock(String toAddressString) {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': 2,
    'hash': emptyHash.toString(),
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 1,
    },
    'address': _testAddress.toString(),
    'toAddress': toAddressString,
    'amount': '0',
    'tokenStandard': znnZts.toString(),
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': '',
    'fusedPlasma': 0,
    'difficulty': 0,
    'nonce': '',
    'basePlasma': 0,
    'usedPlasma': 0,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'pairedAccountBlock': null,
    'confirmationDetail': null,
  });
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeHash());
    registerFallbackValue(_FakeAccountBlockTemplate());
    registerFallbackValue(_FakeAddress());
  });

  group('AutoReceiveTxWorker', () {
    late _MockZenon mockZenon;
    late _MockStatsApi mockStatsApi;
    late _MockLedgerApi mockLedgerApi;
    late _MockAccountBlockUtils mockAccountBlockUtils;
    late bool autoReceiveEnabled;
    late bool htlcUnlocking;
    late int refreshPendingCalls;
    late int txReceivedCalls;

    final Hash hash1 = Hash.parse(
      '1111111111111111111111111111111111111111111111111111111111111111',
    );
    final Hash hash2 = Hash.parse(
      '2222222222222222222222222222222222222222222222222222222222222222',
    );
    final AccountBlock testBlock = _buildAccountBlock(_testAddress.toString());
    final AccountBlockTemplate testTemplate = AccountBlockTemplate.receive(
      hash1,
    );

    AutoReceiveTxWorker buildWorker({
      void Function(WalletNotification notification)? onNotification,
      AppLocalizations Function()? l10nProvider,
    }) {
      return AutoReceiveTxWorker(
        zenonProvider: () => mockZenon,
        accountBlockUtilsProvider: () => mockAccountBlockUtils,
        isAutoReceiveEnabled: () => autoReceiveEnabled,
        isHtlcAutoUnlocking: () => htlcUnlocking,
        onRefreshPendingTransactions: () => refreshPendingCalls += 1,
        onTransactionReceived: () => txReceivedCalls += 1,
        addressLabelResolver: (String address) => 'Address 1',
        onNotification: onNotification,
        l10nProvider: l10nProvider,
      );
    }

    setUp(() {
      mockZenon = _MockZenon();
      mockStatsApi = _MockStatsApi();
      mockLedgerApi = _MockLedgerApi();
      mockAccountBlockUtils = _MockAccountBlockUtils();
      autoReceiveEnabled = true;
      htlcUnlocking = false;
      refreshPendingCalls = 0;
      txReceivedCalls = 0;

      when(() => mockZenon.stats).thenReturn(mockStatsApi);
      when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
      when(() => mockStatsApi.syncInfo()).thenAnswer(
        (_) async => SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncDone.index,
          'currentHeight': 100,
          'targetHeight': 100,
        }),
      );
      when(
        () => mockLedgerApi.getAccountBlockByHash(any()),
      ).thenAnswer((_) async => testBlock);
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) async => testTemplate);
    });

    test('initial state is idle with empty pool', () {
      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      expect(worker.state, const AutoReceiveTxState());
      expect(worker.pool, isEmpty);
      expect(worker.running, isFalse);
    });

    test(
      'addHash enqueues unique hashes when synced and ignores duplicates',
      () async {
        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        await worker.addHash(hash1);
        await worker.addHash(hash1);

        expect(worker.pool, <Hash>[hash1]);
        expect(refreshPendingCalls, 1);
        expect(worker.state.pendingCount, 1);
      },
    );

    test('addHash does not enqueue when node is not synced', () async {
      when(() => mockStatsApi.syncInfo()).thenAnswer(
        (_) async => SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncing.index,
          'currentHeight': 10,
          'targetHeight': 1000,
        }),
      );

      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      await worker.addHash(hash1);

      expect(worker.pool, isEmpty);
      expect(refreshPendingCalls, 0);
    });

    test('clearPool removes queued hashes and updates pendingCount', () async {
      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      await worker.addHash(hash1);
      expect(worker.pool, hasLength(1));

      worker.clearPool();
      expect(worker.pool, isEmpty);
      expect(worker.state.pendingCount, 0);
    });

    test(
      'pool returns an unmodifiable view that cannot be mutated directly',
      () async {
        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        await worker.addHash(hash1);

        expect(() => worker.pool.add(hash2), throwsUnsupportedError);
        expect(() => worker.pool.clear(), throwsUnsupportedError);
        expect(() => worker.pool.remove(hash1), throwsUnsupportedError);
        expect(worker.pool, <Hash>[hash1]);
        expect(worker.state.pendingCount, 1);
      },
    );

    test('autoReceive clears pool when disabled', () async {
      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      await worker.addHash(hash1);
      autoReceiveEnabled = false;

      await worker.autoReceive();

      expect(worker.pool, isEmpty);
      verifyNever(() => mockLedgerApi.getAccountBlockByHash(any()));
    });

    test(
      'autoReceive defers without clearing pool during HTLC auto-unlock',
      () async {
        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        await worker.addHash(hash1);
        htlcUnlocking = true;

        await worker.autoReceive();

        expect(worker.pool, <Hash>[hash1]);
        verifyNever(() => mockLedgerApi.getAccountBlockByHash(any()));
      },
    );

    test(
      'autoReceive drains multiple hashes sequentially and emits notifications',
      () async {
        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        final List<WalletNotification> notifications = <WalletNotification>[];
        final StreamSubscription<AutoReceiveTxState> sub = worker.stream.listen(
          (AutoReceiveTxState state) {
            if (state.lastNotification != null) {
              notifications.add(state.lastNotification!);
            }
          },
        );
        addTearDown(sub.cancel);

        await worker.addHash(hash1);
        await worker.addHash(hash2);

        await worker.autoReceive();
        await Future<void>.delayed(Duration.zero);

        expect(worker.pool, isEmpty);
        expect(worker.running, isFalse);
        // Coalesced balance/tx refresh fires once when the active batch drains.
        expect(txReceivedCalls, 1);
        expect(notifications, hasLength(2));
        expect(
          notifications.every(
            (WalletNotification n) =>
                n.type == NotificationType.paymentReceived,
          ),
          isTrue,
        );
        expect(notifications.first.title, 'Transaction received on Address 1');
      },
    );

    test(
      'autoReceive removes already-received head hash and drains next hash',
      () async {
        int attempts = 0;
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) async {
          attempts += 1;
          if (attempts == 1) {
            throw RpcException(
              -32000,
              'account-block from-block already received',
            );
          }
          return testTemplate;
        });

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        final List<WalletNotification> notifications = <WalletNotification>[];
        final StreamSubscription<AutoReceiveTxState> sub = worker.stream.listen(
          (AutoReceiveTxState state) {
            if (state.lastNotification != null) {
              notifications.add(state.lastNotification!);
            }
          },
        );
        addTearDown(sub.cancel);

        await worker.addHash(hash1);
        await worker.addHash(hash2);

        await worker.autoReceive();
        await Future<void>.delayed(Duration.zero);

        expect(worker.pool, isEmpty);
        expect(txReceivedCalls, 1);
        expect(notifications, hasLength(2));
        expect(notifications[0].type, NotificationType.error);
        expect(notifications[1].type, NotificationType.paymentReceived);
      },
    );

    test('autoReceive stops draining on non-duplicate RPC error', () async {
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenThrow(RpcException(-32000, 'insufficient plasma'));

      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      await worker.addHash(hash1);
      await worker.addHash(hash2);

      await worker.autoReceive();

      expect(worker.pool, <Hash>[hash1, hash2]);
      expect(worker.running, isFalse);
      expect(txReceivedCalls, 0);
    });

    test(
      'autoReceiveTransactionHash receives block and guards re-entrancy',
      () async {
        final Completer<AccountBlockTemplate> completer =
            Completer<AccountBlockTemplate>();
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) => completer.future);

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        final Future<AccountBlockTemplate?> first = worker
            .autoReceiveTransactionHash(hash1);
        await Future<void>.delayed(Duration.zero);

        final AccountBlockTemplate? concurrent = await worker
            .autoReceiveTransactionHash(hash2);
        expect(concurrent, isNull);

        completer.complete(testTemplate);
        final AccountBlockTemplate? result = await first;

        expect(result, testTemplate);
        expect(worker.running, isFalse);
        expect(txReceivedCalls, 1);
      },
    );

    test(
      'autoReceiveTransactionHash returns a stale success without refreshing '
      'the replacement wallet',
      () async {
        final Completer<AccountBlockTemplate> completer =
            Completer<AccountBlockTemplate>();
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) => completer.future);

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);
        final Future<AccountBlockTemplate?> receive = worker
            .autoReceiveTransactionHash(hash1);
        await Future<void>.delayed(Duration.zero);

        InitUtils.invalidateWalletSessionGeneration();
        worker.clearPool();
        completer.complete(testTemplate);
        final AccountBlockTemplate? result = await receive;

        expect(result, testTemplate);
        expect(txReceivedCalls, 0);
      },
    );

    for (final bool closeWorker in <bool>[false, true]) {
      test(
        'autoReceiveTransactionHash blocks send when '
        '${closeWorker ? 'closed' : 'wallet changes'} during lookup',
        () async {
          final Completer<AccountBlock> lookup = Completer<AccountBlock>();
          final Completer<void> lookupStarted = Completer<void>();
          int sendCalls = 0;
          when(
            () => mockLedgerApi.getAccountBlockByHash(any()),
          ).thenAnswer((_) {
            if (!lookupStarted.isCompleted) lookupStarted.complete();
            return lookup.future;
          });
          when(
            () => mockAccountBlockUtils.createAccountBlock(
              any(),
              any(),
              address: any(named: 'address'),
              waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
            ),
          ).thenAnswer((_) {
            sendCalls += 1;
            return Future<AccountBlockTemplate>.value(testTemplate);
          });

          final AutoReceiveTxWorker worker = buildWorker();
          addTearDown(worker.close);
          final Future<AccountBlockTemplate?> receive = worker
              .autoReceiveTransactionHash(hash1);
          await lookupStarted.future.timeout(const Duration(seconds: 5));
          if (closeWorker) {
            await worker.close();
          } else {
            InitUtils.invalidateWalletSessionGeneration();
          }
          lookup.complete(testBlock);

          expect(await receive, isNull);
          expect(sendCalls, 0);
          expect(txReceivedCalls, 0);
        },
      );
    }

    test(
      'autoReceiveTransactionHash returns null and notifies on RpcException',
      () async {
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenThrow(RpcException(-32000, 'rpc failed'));

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        final List<WalletNotification> notifications = <WalletNotification>[];
        final StreamSubscription<AutoReceiveTxState> sub = worker.stream.listen(
          (AutoReceiveTxState state) {
            if (state.lastNotification != null) {
              notifications.add(state.lastNotification!);
            }
          },
        );
        addTearDown(sub.cancel);

        final AccountBlockTemplate? result = await worker
            .autoReceiveTransactionHash(hash1);
        await Future<void>.delayed(Duration.zero);

        expect(result, isNull);
        expect(worker.running, isFalse);
        expect(notifications, hasLength(1));
        expect(notifications.single.type, NotificationType.error);
      },
    );

    test(
      'autoReceive forwards notifications to NotificationsBloc even with no '
      'stream subscribers (e.g. during onboarding before MainAppContainer)',
      () async {
        final _MockNotificationsBloc mockNotificationsBloc =
            _MockNotificationsBloc();
        final List<WalletNotification?> forwarded = <WalletNotification?>[];
        when(() => mockNotificationsBloc.addNotification(any())).thenAnswer((
          Invocation invocation,
        ) async {
          forwarded.add(
            invocation.positionalArguments.first as WalletNotification?,
          );
        });

        sl.registerSingleton<NotificationsBloc>(mockNotificationsBloc);
        addTearDown(sl.unregister<NotificationsBloc>);

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        await worker.addHash(hash1);
        await worker.autoReceive();

        expect(forwarded, hasLength(1));
        expect(forwarded.single?.type, NotificationType.paymentReceived);
        expect(forwarded.single?.title, 'Transaction received on Address 1');
      },
    );

    test(
      'autoReceive completes and emits state even if onNotification throws',
      () async {
        final AutoReceiveTxWorker worker = buildWorker(
          onNotification: (_) => throw StateError('notification sink failed'),
        );
        addTearDown(worker.close);

        final List<AutoReceiveTxState> emitted = <AutoReceiveTxState>[];
        final StreamSubscription<AutoReceiveTxState> sub = worker.stream.listen(
          emitted.add,
        );
        addTearDown(sub.cancel);

        await worker.addHash(hash1);
        await worker.autoReceive();
        await Future<void>.delayed(Duration.zero);

        expect(worker.pool, isEmpty);
        expect(worker.running, isFalse);
        expect(
          emitted.where((AutoReceiveTxState s) => s.lastNotification != null),
          hasLength(1),
        );
      },
    );

    test('localizes success and error notifications via injected l10nProvider '
        'without BuildContext', () async {
      final List<WalletNotification> captured = <WalletNotification>[];
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: captured.add,
        l10nProvider: _CustomAutoReceiveL10n.new,
      );
      addTearDown(worker.close);

      await worker.addHash(hash1);
      await worker.autoReceive();

      expect(captured, hasLength(1));
      expect(captured.single.type, NotificationType.paymentReceived);
      expect(captured.single.title, '[L10N] Received on Address 1');
      expect(captured.single.details, '[L10N] Hash: ${testTemplate.hash}');

      captured.clear();
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenThrow(LocalizedSyriusException(SyriusErrorCode.walletNotUnlocked));

      await worker.addHash(hash2);
      await worker.autoReceive();

      expect(captured, hasLength(1));
      expect(captured.single.type, NotificationType.error);
      expect(captured.single.title, '[L10N] Receive failed');
      expect(
        captured.single.details,
        '[L10N] Failed details: [L10N] Wallet locked',
      );
    });

    test('autoReceive drops foreign addressNotInWalletList hash at head and '
        'continues receiving subsequent valid hashes', () async {
      int attempts = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) async {
        attempts += 1;
        if (attempts == 1) {
          throw LocalizedSyriusException.addressNotInWalletList(
            address: 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
          );
        }
        return testTemplate;
      });

      final List<WalletNotification> notifications = <WalletNotification>[];
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: notifications.add,
      );
      addTearDown(worker.close);

      await worker.addHash(hash1);
      await worker.addHash(hash2);
      expect(worker.pool, <Hash>[hash1, hash2]);

      await worker.autoReceive();

      expect(worker.pool, isEmpty);
      expect(worker.state.pendingCount, 0);
      expect(worker.running, isFalse);
      expect(attempts, 2);
      expect(txReceivedCalls, 1);
      expect(notifications, hasLength(1));
      expect(notifications.single.type, NotificationType.paymentReceived);
    });

    test('addHash discards stale in-flight work if clearPool runs during await '
        'so Wallet A cannot repopulate Wallet B cleared pool', () async {
      final Completer<SyncInfo> staleSyncCompleter = Completer<SyncInfo>();
      bool firstCall = true;
      when(() => mockStatsApi.syncInfo()).thenAnswer((_) {
        if (firstCall) {
          firstCall = false;
          return staleSyncCompleter.future;
        }
        return Future<SyncInfo>.value(
          SyncInfo.fromJson(<String, dynamic>{
            'state': SyncState.syncDone.index,
            'currentHeight': 100,
            'targetHeight': 100,
          }),
        );
      });

      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      // Start Wallet A addHash(hash1), paused awaiting syncInfo().
      final Future<void> staleAddFuture = worker.addHash(hash1);
      await Future<void>.delayed(Duration.zero);

      // Wallet switches -> clearPool() increments pool generation.
      worker.clearPool();
      expect(worker.pool, isEmpty);

      // Wallet A's syncInfo() finally resolves -> stale hash1 MUST be
      // discarded and must not repopulate the cleared pool.
      staleSyncCompleter.complete(
        SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncDone.index,
          'currentHeight': 100,
          'targetHeight': 100,
        }),
      );
      await staleAddFuture;

      expect(worker.pool, isEmpty);
      expect(worker.state.pendingCount, 0);
      expect(refreshPendingCalls, 0);

      // Subsequent addHash(hash2) for Wallet B enqueues normally.
      await worker.addHash(hash2);
      expect(worker.pool, <Hash>[hash2]);
      expect(worker.state.pendingCount, 1);
      expect(refreshPendingCalls, 1);
    });

    test(
      'autoReceive aborts stale receive iteration when clearPool runs during '
      'getAccountBlockByHash await',
      () async {
        final Completer<AccountBlock?> blockCompleter =
            Completer<AccountBlock?>();
        when(
          () => mockLedgerApi.getAccountBlockByHash(hash1),
        ).thenAnswer((_) => blockCompleter.future);

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        worker.enqueueForTesting(hash1);
        final Future<void> drainFuture = worker.autoReceive();
        await Future<void>.delayed(Duration.zero);

        // Wallet switch clears pool while Wallet A block fetch is in flight,
        // then Wallet B enqueues hash2.
        worker
          ..clearPool()
          ..enqueueForTesting(hash2);

        blockCompleter.complete(testBlock);
        await drainFuture;

        // Wallet A's stale block must NOT be signed/broadcast and must NOT
        // remove Wallet B's hash2.
        verifyNever(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        );
        expect(worker.pool, <Hash>[hash2]);
        expect(worker.running, isFalse);
      },
    );

    test('addHash routes stats.syncInfo through NodeSyncMonitor when backed by '
        'the same Zenon client', () async {
      final NodeSyncMonitor syncMonitor = NodeSyncMonitor(zenon: mockZenon);
      final AutoReceiveTxWorker worker = AutoReceiveTxWorker(
        zenonProvider: () => mockZenon,
        syncMonitorProvider: () => syncMonitor,
        accountBlockUtilsProvider: () => mockAccountBlockUtils,
        isAutoReceiveEnabled: () => autoReceiveEnabled,
        isHtlcAutoUnlocking: () => htlcUnlocking,
        onRefreshPendingTransactions: () => refreshPendingCalls += 1,
        onTransactionReceived: () => txReceivedCalls += 1,
        addressLabelResolver: (String address) => 'Address 1',
      );
      addTearDown(worker.close);

      await Future.wait<void>(<Future<void>>[
        worker.addHash(hash1),
        worker.addHash(hash2),
      ]);

      expect(worker.pool, hasLength(2));
      verify(() => mockStatsApi.syncInfo()).called(1);
    });

    test(
      'addHash sets hasDroppedHashesWhileUnsynced when node is unsynced',
      () async {
        when(() => mockStatsApi.syncInfo()).thenAnswer(
          (_) async => SyncInfo.fromJson(<String, dynamic>{
            'state': SyncState.syncing.index,
            'currentHeight': 0,
            'targetHeight': 0,
          }),
        );
        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);

        expect(worker.hasDroppedHashesWhileUnsynced, isFalse);
        await worker.addHash(hash1);
        expect(worker.pool, isEmpty);
        expect(worker.hasDroppedHashesWhileUnsynced, isTrue);

        worker.clearDroppedHashesWhileUnsynced();
        expect(worker.hasDroppedHashesWhileUnsynced, isFalse);
      },
    );

    testWidgets(
      'autoReceive fires trailing-debounced UI refresh mid-batch during slow '
      'PoW receives without waiting for entire pool to drain',
      (WidgetTester tester) async {
        final Completer<AccountBlockTemplate> secondReceiveCompleter =
            Completer<AccountBlockTemplate>();
        int receiveCalls = 0;
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) {
          receiveCalls += 1;
          if (receiveCalls == 1) {
            return Future<AccountBlockTemplate>.value(testTemplate);
          }
          return secondReceiveCompleter.future;
        });

        final AutoReceiveTxWorker worker = AutoReceiveTxWorker(
          zenonProvider: () => mockZenon,
          accountBlockUtilsProvider: () => mockAccountBlockUtils,
          isAutoReceiveEnabled: () => autoReceiveEnabled,
          isHtlcAutoUnlocking: () => htlcUnlocking,
          onRefreshPendingTransactions: () => refreshPendingCalls += 1,
          onTransactionReceived: () => txReceivedCalls += 1,
          addressLabelResolver: (String address) => 'Address 1',
        );
        addTearDown(worker.close);

        worker
          ..enqueueForTesting(hash1)
          ..enqueueForTesting(hash2);

        final Future<void> drainFuture = worker.autoReceive();
        await tester.pump();
        // Block 1 finished; Block 2 is still waiting on PoW.
        expect(receiveCalls, 2);
        expect(txReceivedCalls, 0);

        // Trailing debounce fires mid-batch while Block 2 is still in PoW!
        await tester.pump(const Duration(milliseconds: 400));
        expect(txReceivedCalls, 1);

        // Completing Block 2 flushes its refresh on loop exit.
        secondReceiveCompleter.complete(testTemplate);
        await drainFuture;
        expect(txReceivedCalls, 2);
      },
    );

    test('autoReceive drops a late receive refresh after the wallet session '
        'changes', () async {
      final Completer<AccountBlockTemplate> receiveCompleter =
          Completer<AccountBlockTemplate>();
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) => receiveCompleter.future);

      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);
      worker.enqueueForTesting(hash1);

      final Future<void> drainFuture = worker.autoReceive();
      await Future<void>.delayed(Duration.zero);
      InitUtils.invalidateWalletSessionGeneration();
      worker.clearPool();
      receiveCompleter.complete(testTemplate);
      await drainFuture;

      expect(txReceivedCalls, 0);
    });

    testWidgets(
      'autoReceive cancels a pending debounce refresh when the wallet session '
      'changes',
      (WidgetTester tester) async {
        final Completer<AccountBlockTemplate> secondReceiveCompleter =
            Completer<AccountBlockTemplate>();
        int receiveCalls = 0;
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) {
          receiveCalls += 1;
          if (receiveCalls == 1) {
            return Future<AccountBlockTemplate>.value(testTemplate);
          }
          return secondReceiveCompleter.future;
        });

        final AutoReceiveTxWorker worker = buildWorker();
        addTearDown(worker.close);
        worker
          ..enqueueForTesting(hash1)
          ..enqueueForTesting(hash2);

        final Future<void> drainFuture = worker.autoReceive();
        await tester.pump();
        expect(receiveCalls, 2);
        expect(txReceivedCalls, 0);

        InitUtils.invalidateWalletSessionGeneration();
        worker.clearPool();
        await tester.pump(const Duration(milliseconds: 400));
        secondReceiveCompleter.complete(testTemplate);
        await drainFuture;

        expect(txReceivedCalls, 0);
      },
    );

    test(
      'autoReceiveTransactionHash drops a stale RpcException notification',
      () async {
        final Completer<AccountBlockTemplate> receiveCompleter =
            Completer<AccountBlockTemplate>();
        final Completer<void> receiveStarted = Completer<void>();
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) {
          if (!receiveStarted.isCompleted) receiveStarted.complete();
          return receiveCompleter.future;
        });
        final List<WalletNotification> notifications = <WalletNotification>[];
        final AutoReceiveTxWorker worker = buildWorker(
          onNotification: notifications.add,
        );
        addTearDown(worker.close);

        final Future<AccountBlockTemplate?> receive = worker
            .autoReceiveTransactionHash(hash1);
        await receiveStarted.future.timeout(const Duration(seconds: 5));
        InitUtils.invalidateWalletSessionGeneration();
        receiveCompleter.completeError(
          RpcException(-32000, 'stale rpc failure'),
        );

        expect(await receive, isNull);
        expect(notifications, isEmpty);
        expect(txReceivedCalls, 0);
      },
    );

    test('autoReceiveTransactionHash does not localize an RpcException after '
        'close', () async {
      final Completer<AccountBlockTemplate> receiveCompleter =
          Completer<AccountBlockTemplate>();
      final Completer<void> receiveStarted = Completer<void>();
      int l10nCalls = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        if (!receiveStarted.isCompleted) receiveStarted.complete();
        return receiveCompleter.future;
      });
      final AutoReceiveTxWorker worker = buildWorker(
        l10nProvider: () {
          l10nCalls += 1;
          return AppLocalizationsEn();
        },
      );

      final Future<AccountBlockTemplate?> receive = worker
          .autoReceiveTransactionHash(hash1);
      await receiveStarted.future.timeout(const Duration(seconds: 5));
      await worker.close();
      receiveCompleter.completeError(
        RpcException(-32000, 'closed rpc failure'),
      );

      expect(await receive, isNull);
      expect(l10nCalls, 0);
    });

    test('autoReceive stops before a stale success notification or another '
        'pool entry', () async {
      final Completer<AccountBlockTemplate> firstReceive =
          Completer<AccountBlockTemplate>();
      final Completer<void> firstReceiveStarted = Completer<void>();
      int receiveCalls = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        receiveCalls += 1;
        if (receiveCalls == 1) {
          if (!firstReceiveStarted.isCompleted) firstReceiveStarted.complete();
          return firstReceive.future;
        }
        return Future<AccountBlockTemplate>.value(testTemplate);
      });
      final List<WalletNotification> notifications = <WalletNotification>[];
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: notifications.add,
      );
      addTearDown(worker.close);
      worker
        ..enqueueForTesting(hash1)
        ..enqueueForTesting(hash2);

      final Future<void> drain = worker.autoReceive();
      await firstReceiveStarted.future.timeout(const Duration(seconds: 5));
      InitUtils.invalidateWalletSessionGeneration();
      firstReceive.complete(testTemplate);
      await drain.timeout(const Duration(seconds: 5));

      expect(receiveCalls, 1);
      expect(notifications, isEmpty);
      expect(txReceivedCalls, 0);
      expect(worker.pool, <Hash>[hash2]);
    });

    test('autoReceive keeps a stale error diagnostic without notifying',
        () async {
      final Completer<AccountBlockTemplate> receive =
          Completer<AccountBlockTemplate>();
      final Completer<void> receiveStarted = Completer<void>();
      final RpcException failure = RpcException(-32000, 'retry later');
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        if (!receiveStarted.isCompleted) receiveStarted.complete();
        return receive.future;
      });
      final List<WalletNotification> notifications = <WalletNotification>[];
      final List<LogRecord> records = <LogRecord>[];
      final Level previousLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      final StreamSubscription<LogRecord> logSub = Logger.root.onRecord.listen(
        records.add,
      );
      addTearDown(() async {
        Logger.root.level = previousLevel;
        await logSub.cancel();
      });
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: notifications.add,
      );
      addTearDown(worker.close);
      worker.enqueueForTesting(hash1);

      final Future<void> drain = worker.autoReceive();
      await receiveStarted.future.timeout(const Duration(seconds: 5));
      InitUtils.invalidateWalletSessionGeneration();
      receive.completeError(failure);
      await drain.timeout(const Duration(seconds: 5));

      expect(notifications, isEmpty);
      expect(worker.pool, <Hash>[hash1]);
      expect(
        records.any(
          (LogRecord record) =>
              record.loggerName == 'AutoReceiveTxWorker' &&
              record.error == failure,
        ),
        isTrue,
      );
    });

    test('autoReceive stops before a stale RpcException notification or '
        'another pool entry', () async {
      final Completer<AccountBlockTemplate> firstReceive =
          Completer<AccountBlockTemplate>();
      final Completer<void> firstReceiveStarted = Completer<void>();
      int receiveCalls = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        receiveCalls += 1;
        if (receiveCalls == 1) {
          if (!firstReceiveStarted.isCompleted) firstReceiveStarted.complete();
          return firstReceive.future;
        }
        return Future<AccountBlockTemplate>.value(testTemplate);
      });
      final List<WalletNotification> notifications = <WalletNotification>[];
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: notifications.add,
      );
      addTearDown(worker.close);
      worker
        ..enqueueForTesting(hash1)
        ..enqueueForTesting(hash2);

      final Future<void> drain = worker.autoReceive();
      await firstReceiveStarted.future.timeout(const Duration(seconds: 5));
      InitUtils.invalidateWalletSessionGeneration();
      firstReceive.completeError(
        RpcException(-32000, 'account-block from-block already received'),
      );
      await drain.timeout(const Duration(seconds: 5));

      expect(receiveCalls, 1);
      expect(notifications, isEmpty);
      expect(txReceivedCalls, 0);
      expect(worker.pool, <Hash>[hash1, hash2]);
    });

    test('autoReceive stops before a stale Object error can drain another '
        'pool entry', () async {
      final Completer<AccountBlockTemplate> firstReceive =
          Completer<AccountBlockTemplate>();
      final Completer<void> firstReceiveStarted = Completer<void>();
      int receiveCalls = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        receiveCalls += 1;
        if (receiveCalls == 1) {
          if (!firstReceiveStarted.isCompleted) firstReceiveStarted.complete();
          return firstReceive.future;
        }
        return Future<AccountBlockTemplate>.value(testTemplate);
      });
      final List<WalletNotification> notifications = <WalletNotification>[];
      final AutoReceiveTxWorker worker = buildWorker(
        onNotification: notifications.add,
      );
      addTearDown(worker.close);
      worker
        ..enqueueForTesting(hash1)
        ..enqueueForTesting(hash2);

      final Future<void> drain = worker.autoReceive();
      await firstReceiveStarted.future.timeout(const Duration(seconds: 5));
      InitUtils.invalidateWalletSessionGeneration();
      firstReceive.completeError(
        LocalizedSyriusException.addressNotInWalletList(
          address: 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
        ),
      );
      await drain.timeout(const Duration(seconds: 5));

      expect(receiveCalls, 1);
      expect(notifications, isEmpty);
      expect(txReceivedCalls, 0);
      expect(worker.pool, <Hash>[hash1, hash2]);
    });

    test('autoReceive still fires onTransactionReceived when clearPool runs '
        'mid-batch after a block was already received', () async {
      final Completer<AccountBlockTemplate> secondBlockCompleter =
          Completer<AccountBlockTemplate>();
      int receiveCalls = 0;
      when(
        () => mockAccountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) {
        receiveCalls += 1;
        if (receiveCalls == 1) {
          return Future<AccountBlockTemplate>.value(testTemplate);
        }
        return secondBlockCompleter.future;
      });

      final AutoReceiveTxWorker worker = buildWorker();
      addTearDown(worker.close);

      worker
        ..enqueueForTesting(hash1)
        ..enqueueForTesting(hash2);

      final Future<void> drainFuture = worker.autoReceive();
      await Future<void>.delayed(Duration.zero);
      expect(receiveCalls, 2);

      // clearPool() runs mid-batch while Block 2 is in flight after Block 1
      // already succeeded.
      worker.clearPool();
      secondBlockCompleter.complete(testTemplate);
      await drainFuture;

      // UI refresh MUST NOT be suppressed by `_poolGeneration` mismatch!
      expect(txReceivedCalls, 1);
    });
  });
}
