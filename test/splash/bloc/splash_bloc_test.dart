import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations_en.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/infinite_list/infinite_list_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _FailingRestoreSharedPrefsService extends SharedPrefsService {
  @override
  Future<void> checkIfBoxIsOpen() async {}

  @override
  Future<void> put(String key, dynamic value) async {
    throw StateError('restore write failure');
  }
}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockZenon extends Mock implements Zenon {}

class _MockLedger extends Mock implements LedgerApi {}

class _MockWsClient extends Mock implements WsClient {}

class _MockSubscribeApi extends Mock implements SubscribeApi {}

class _MockMomentum extends Mock implements Momentum {}

class _MockAccountBlock extends Mock implements AccountBlock {}

class _MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class _MockAutoReceiveTxWorker extends Mock implements AutoReceiveTxWorker {}

class _MockWalletFile extends Mock implements WalletFile {}

class _MockHtlcSwapLocalStorageApi extends Mock
    implements HtlcSwapLocalStorageApi {}

class _MockHtlcSwapSyncService extends Mock implements HtlcSwapSyncService {}

class _FakeAddress extends Fake implements Address {}

class _FakeHash extends Fake implements Hash {}

class _FakeAccountBlockTemplate extends Fake implements AccountBlockTemplate {}

class _InMemorySharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  Future<void> checkIfBoxIsOpen() async {}

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeAddress());
    registerFallbackValue(_FakeHash());
    registerFallbackValue(_FakeAccountBlockTemplate());
  });

  group('SplashBloc', () {
    late List<String> callLog;
    late String? walletPath;
    late String? selectedNode;

    SplashBloc buildBloc({bool useDefaultSharedWalletStateReset = false}) {
      return SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        clearSharedWalletState: useDefaultSharedWalletStateReset
            ? null
            : () async => callLog.add('clearSharedWalletState'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        deleteCacheBox: (String boxName) async =>
            callLog.add('deleteCacheBox:$boxName'),
        deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
        deleteHtlcDatabase: () async => callLog.add('deleteHtlcDatabase'),
        deleteLegacyHtlcBoxes: () async => callLog.add('deleteLegacyHtlcBoxes'),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        readWalletFileEntry: (_) async => null,
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
        exitApp: () => callLog.add('exitApp'),
      );
    }

    setUp(() {
      callLog = <String>[];
      walletPath = null;
      selectedNode = null;
    });

    test('initial state is SplashInitial', () {
      final SplashBloc bloc = buildBloc();
      addTearDown(bloc.close);

      expect(bloc.state, const SplashInitial());
    });

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to accessWallet when no wallet path exists',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.accessWallet),
      ],
      verify: (_) => expect(callLog, <String>['initApp']),
    );

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to home when wallet path and selected node exist',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = kEmbeddedNode;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to nodeManagement when wallet exists without node',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = null;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.nodeManagement),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'development flow navigates directly to home when wallet path exists',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = null;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.development,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'deleteCache flow preserves user labels, contacts, favorites, HTLC '
      'database, and keystore, deletes cache-only boxes, and exits',
      setUp: () {
        walletPath = '/tmp/wallet';
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.deleteCache,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashCacheDeleted(),
      ],
      verify: (_) {
        expect(callLog, <String>[
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'closeHive',
          for (final String box in kCacheOnlyBoxesToBeDeleted)
            'deleteCacheBox:$box',
          'exitApp',
        ]);
        expect(callLog, isNot(contains('deleteCacheBox:$kAddressLabelsBox')));
        expect(callLog, isNot(contains('deleteCacheBox:$kFavoriteTokensBox')));
        expect(callLog, isNot(contains('deleteCacheBox:$kSharedPrefsBox')));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'deleteCache flow on mobile restarts via initApp instead of calling '
      'exitApp',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = 'wss://my.hc1node.com:35998';
      },
      build: () => SplashBloc(
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletFileExists: (_) => true,
        teardownWalletSession: () async => callLog.add('teardownWalletSession'),
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        clearSharedWalletState: () async =>
            callLog.add('clearSharedWalletState'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        reopenSharedPrefs: () async => callLog.add('reopenSharedPrefs'),
        deleteCacheBox: (String boxName) async =>
            callLog.add('deleteCacheBox:$boxName'),
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
        exitApp: () => callLog.add('exitApp'),
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.deleteCache,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
      verify: (_) {
        expect(callLog, <String>[
          'teardownWalletSession',
          'setWalletInitIncomplete',
          'clearLastNotification',
          'stopWebSocketClient',
          'clearAutoReceivePool',
          'clearSharedWalletState',
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'closeHive',
          for (final String box in kCacheOnlyBoxesToBeDeleted)
            'deleteCacheBox:$box',
          'reopenSharedPrefs',
          'initApp',
        ]);
        expect(callLog, isNot(contains('exitApp')));
      },
    );

    test(
      'deleteCache flow on mobile tears down open wallet file, WalletConnect '
      'session, and HTLC storage via InitUtils.teardownWalletSession before '
      'restarting to Lock',
      () async {
        final WalletFile? previousWalletFile = kWalletFile;
        final bool previousWalletInitCompleted = kWalletInitCompleted;
        final bool hadWc = sl.isRegistered<IWeb3WalletService>();
        final IWeb3WalletService? prevWc = hadWc
            ? sl<IWeb3WalletService>()
            : null;
        final bool hadSwapStorage = sl.isRegistered<HtlcSwapLocalStorageApi>();
        final HtlcSwapLocalStorageApi? prevSwapStorage = hadSwapStorage
            ? sl<HtlcSwapLocalStorageApi>()
            : null;
        final bool hadSwapSync = sl.isRegistered<HtlcSwapSyncService>();
        final HtlcSwapSyncService? prevSwapSync = hadSwapSync
            ? sl<HtlcSwapSyncService>()
            : null;

        final _MockWalletFile openWalletFile = _MockWalletFile();
        when(openWalletFile.close).thenAnswer((_) async {});
        final _MockWeb3WalletService wc = _MockWeb3WalletService();
        when(wc.lockWalletSession).thenAnswer((_) async {});
        final _MockHtlcSwapLocalStorageApi swapStorage =
            _MockHtlcSwapLocalStorageApi();
        when(
          () => swapStorage.close(
            clearActiveFile: any(named: 'clearActiveFile'),
          ),
        ).thenAnswer((_) async {});
        final _MockHtlcSwapSyncService swapSync = _MockHtlcSwapSyncService();
        when(swapSync.stop).thenAnswer((_) async {});

        if (hadWc) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(wc);
        if (hadSwapStorage) {
          await sl.unregister<HtlcSwapLocalStorageApi>();
        }
        sl.registerSingleton<HtlcSwapLocalStorageApi>(swapStorage);
        if (hadSwapSync) {
          await sl.unregister<HtlcSwapSyncService>();
        }
        sl.registerSingleton<HtlcSwapSyncService>(swapSync);

        kWalletFile = openWalletFile;
        kWalletInitCompleted = true;

        addTearDown(() async {
          kWalletFile = previousWalletFile;
          kWalletInitCompleted = previousWalletInitCompleted;
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (prevWc != null) {
            sl.registerSingleton<IWeb3WalletService>(prevWc);
          }
          if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
            await sl.unregister<HtlcSwapLocalStorageApi>();
          }
          if (prevSwapStorage != null) {
            sl.registerSingleton<HtlcSwapLocalStorageApi>(prevSwapStorage);
          }
          if (sl.isRegistered<HtlcSwapSyncService>()) {
            await sl.unregister<HtlcSwapSyncService>();
          }
          if (prevSwapSync != null) {
            sl.registerSingleton<HtlcSwapSyncService>(prevSwapSync);
          }
        });

        bool exitCalled = false;
        bool initAppSawClosedWallet = false;
        final SplashBloc bloc = SplashBloc(
          capabilities: const RuntimePlatformCapabilities.ios(),
          walletFileExists: (_) => true,
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          clearSharedWalletState: () async {},
          closeHive: () async {},
          reopenSharedPrefs: () async {},
          deleteCacheBox: (_) async {},
          getWalletPath: () => '/app/wallets/main_wallet',
          getSelectedNode: () => 'wss://my.hc1node.com:35998',
          exitApp: () => exitCalled = true,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(
            flow: SplashFlow.deleteCache,
            initApp: () async {
              initAppSawClosedWallet =
                  kWalletFile == null && !kWalletInitCompleted;
            },
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(const <SplashState>[
            SplashInProgress(),
            SplashNavigateTo(SplashDestination.home),
          ]),
        );

        expect(kWalletFile, isNull);
        expect(kWalletInitCompleted, isFalse);
        expect(initAppSawClosedWallet, isTrue);
        expect(exitCalled, isFalse);
        verify(openWalletFile.close).called(1);
        verify(wc.lockWalletSession).called(1);
        verify(swapSync.stop).called(greaterThanOrEqualTo(1));
        verify(
          () => swapStorage.close(clearActiveFile: true),
        ).called(greaterThanOrEqualTo(1));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'resetWallet flow executes full reset sequence in exact order and '
      'navigates to accessWallet',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = kEmbeddedNode;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.accessWallet),
      ],
      verify: (_) {
        expect(callLog, <String>[
          'setWalletInitIncomplete',
          'clearLastNotification',
          'stopWebSocketClient',
          'clearAutoReceivePool',
          'clearSharedWalletState',
          'closeAndDeleteWalletFile',
          'deleteKeyStoreBox',
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'closeHive',
          for (final String box in kCacheBoxesToBeDeleted)
            'deleteCacheBox:$box',
          'deleteHtlcDatabase',
          'deleteLegacyHtlcBoxes',
          'deleteWeb3Cache',
          'initApp',
        ]);
      },
    );

    test('resetWallet awaits WebSocket session reset before clearing the '
        'auto-receive pool', () async {
      final Completer<void> stopStarted = Completer<void>();
      final Completer<void> finishStop = Completer<void>();
      final SplashBloc bloc = SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () async {
          callLog.add('stopWebSocketClient:started');
          stopStarted.complete();
          await finishStop.future;
          callLog.add('stopWebSocketClient:finished');
        },
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        clearSharedWalletState: () async =>
            callLog.add('clearSharedWalletState'),
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
        closeHive: () async {},
        deleteCacheBox: (_) async {},
        deleteWeb3Cache: () async {},
        deleteHtlcDatabase: () async {},
        deleteLegacyHtlcBoxes: () async {},
        deleteKeyStoreBox: () async {},
        closeAndDeleteWalletFile: () async {},
        discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
        getWalletPath: () => null,
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);
      addTearDown(() {
        if (!finishStop.isCompleted) finishStop.complete();
      });
      final Future<SplashState> navigated = bloc.stream.firstWhere(
        (SplashState state) => state is SplashNavigateTo,
      );

      bloc.add(
        SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
      );
      await stopStarted.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      expect(callLog, isNot(contains('clearAutoReceivePool')));

      finishStop.complete();
      await navigated.timeout(const Duration(seconds: 5));
      final int stopStartedIndex = callLog.indexOf(
        'stopWebSocketClient:started',
      );
      final int stopFinishedIndex = callLog.indexOf(
        'stopWebSocketClient:finished',
      );
      final int clearPoolIndex = callLog.indexOf('clearAutoReceivePool');
      expect(stopStartedIndex, greaterThanOrEqualTo(0));
      expect(stopFinishedIndex, greaterThan(stopStartedIndex));
      expect(clearPoolIndex, greaterThan(stopFinishedIndex));
    });

    test('default wallet reset fences stale WebSocket events and unreceived '
        'RPC completions from AutoReceiveTxWorker.addHash', () async {
      final Zenon? originalZenon = zenon;
      final String? originalNode = kCurrentNode;
      final int? originalNodeChainId = kNodeChainId;
      final WalletFile? originalWalletFile = kWalletFile;
      final bool originalInitCompleted = kWalletInitCompleted;
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final List<String?> originalAddresses = List<String?>.of(
        kDefaultAddressList,
      );
      final AutoReceiveTxWorker? previousWorker =
          sl.isRegistered<AutoReceiveTxWorker>()
          ? sl<AutoReceiveTxWorker>()
          : null;

      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockLedger mockLedger = _MockLedger();
      final _MockSubscribeApi mockSubscribe = _MockSubscribeApi();
      final _MockMomentum mockMomentum = _MockMomentum();
      final _MockAutoReceiveTxWorker mockWorker = _MockAutoReceiveTxWorker();
      final _MockAccountBlock staleBlock = _MockAccountBlock();
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      await prefs.put(kAutoReceiveKey, true);
      final Hash staleHash = Hash.parse(
        '3333333333333333333333333333333333333333333333333333333333333333',
      );
      final String oldAddress = emptyAddress.toString();
      void Function(Stream<Map<String, dynamic>?>)? connectedCallback;
      final StreamController<Map<String, dynamic>?> broadcaster =
          StreamController<Map<String, dynamic>?>.broadcast();

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(() => mockZenon.subscribe).thenReturn(mockSubscribe);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(() => mockWs.url).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(() => mockWs.addOnConnectionEstablishedCallback(any())).thenAnswer((
        Invocation invocation,
      ) {
        connectedCallback =
            invocation.positionalArguments.single
                as void Function(Stream<Map<String, dynamic>?>);
      });
      when(() => mockMomentum.chainIdentifier).thenReturn(1);
      when(
        mockLedger.getFrontierMomentum,
      ).thenAnswer((_) async => mockMomentum);
      when(mockSubscribe.toMomentums).thenAnswer((_) async => 'momentum');
      when(
        mockSubscribe.toAllAccountBlocks,
      ).thenAnswer((_) async => 'accounts');
      when(() => mockLedger.getUnreceivedBlocksByAddress(any())).thenAnswer(
        (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
      );
      when(() => staleBlock.hash).thenReturn(staleHash);
      when(() => mockWorker.addHash(any())).thenAnswer((_) async {});

      if (previousWorker != null) {
        await sl.unregister<AutoReceiveTxWorker>();
      }
      sl.registerSingleton<AutoReceiveTxWorker>(mockWorker);
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = mockZenon;
      kCurrentNode = null;
      sharedPrefsService = prefs;
      kDefaultAddressList = <String?>[oldAddress];
      kWalletFile = null;
      kWalletInitCompleted = true;
      addTearDown(() async {
        await broadcaster.close();
        NodeUtils.resetWebSocketCallbackStateForTesting();
        if (sl.isRegistered<AutoReceiveTxWorker>() &&
            identical(sl<AutoReceiveTxWorker>(), mockWorker)) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        if (previousWorker != null) {
          sl.registerSingleton<AutoReceiveTxWorker>(previousWorker);
        }
        zenon = originalZenon;
        kCurrentNode = originalNode;
        kNodeChainId = originalNodeChainId;
        kWalletFile = originalWalletFile;
        kWalletInitCompleted = originalInitCompleted;
        sharedPrefsService = originalPrefs;
        kDefaultAddressList = originalAddresses;
        NodeUtils.notifyNodeStateChanged();
      });

      await NodeUtils.addOnWebSocketConnectedCallback();
      expect(connectedCallback, isNotNull);
      connectedCallback!(broadcaster.stream);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      clearInteractions(mockWorker);

      final Completer<AccountBlockList> staleResponse =
          Completer<AccountBlockList>();
      when(
        () => mockLedger.getUnreceivedBlocksByAddress(any()),
      ).thenAnswer((_) => staleResponse.future);
      final Future<void> staleRpc =
          NodeUtils.getUnreceivedTransactionsByAddress(emptyAddress);
      await Future<void>.delayed(Duration.zero);
      final int generationBeforeReset = NodeUtils.webSocketSessionGeneration;

      // Deliberately leave stopWebSocketClient at its production default.
      final SplashBloc bloc = SplashBloc(
        setWalletInitIncomplete: () {},
        clearLastNotification: () async {},
        clearAutoReceivePool: () {},
        clearSharedWalletState: () async {},
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
        closeHive: () async {},
        deleteCacheBox: (_) async {},
        deleteWeb3Cache: () async {},
        deleteHtlcDatabase: () async {},
        deleteLegacyHtlcBoxes: () async {},
        deleteKeyStoreBox: () async {},
        closeAndDeleteWalletFile: () async {},
        discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
        getWalletPath: () => null,
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);
      final Future<SplashState> navigated = bloc.stream.firstWhere(
        (SplashState state) => state is SplashNavigateTo,
      );
      bloc.add(
        SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
      );
      await navigated.timeout(const Duration(seconds: 5));

      broadcaster.add(<String, dynamic>{
        'method': 'ledger.subscription',
        'params': <String, dynamic>{
          'result': <Map<String, dynamic>>[
            <String, dynamic>{
              'hash': staleHash.toString(),
              'toAddress': oldAddress,
              'address': oldAddress,
              'blockType': 2,
              'height': 1,
            },
          ],
        },
      });
      staleResponse.complete(
        AccountBlockList(count: 1, list: <AccountBlock>[staleBlock]),
      );
      await staleRpc.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      verifyNever(() => mockWorker.addHash(any()));
      expect(
        NodeUtils.webSocketSessionGeneration,
        greaterThan(generationBeforeReset),
      );
    });

    test('default auto-receive clear cancels a pending refresh timer even when '
        'the pool is already empty', () async {
      const Duration refreshDebounce = Duration(hours: 1);
      Timer? refreshTimer;
      await runZoned<Future<void>>(
        () async {
          final _MockZenon mockZenon = _MockZenon();
          final _MockLedger mockLedger = _MockLedger();
          final _MockAccountBlockUtils accountBlockUtils =
              _MockAccountBlockUtils();
          final _MockAccountBlock block = _MockAccountBlock();
          final Hash hash1 = Hash.parse(
            '1111111111111111111111111111111111111111111111111111111111111111',
          );
          final Hash hash2 = Hash.parse(
            '2222222222222222222222222222222222222222222222222222222222222222',
          );
          final AccountBlockTemplate template = AccountBlockTemplate.receive(
            hash1,
          );
          final Completer<AccountBlockTemplate> secondReceive =
              Completer<AccountBlockTemplate>();
          final Completer<void> secondReceiveStarted = Completer<void>();
          int receiveCalls = 0;
          int transactionReceivedCalls = 0;

          when(() => mockZenon.ledger).thenReturn(mockLedger);
          when(() => block.toAddress).thenReturn(emptyAddress);
          when(
            () => mockLedger.getAccountBlockByHash(any()),
          ).thenAnswer((_) async => block);
          when(
            () => accountBlockUtils.createAccountBlock(
              any(),
              any(),
              address: any(named: 'address'),
              waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
            ),
          ).thenAnswer((_) {
            receiveCalls += 1;
            if (receiveCalls == 1) {
              return Future<AccountBlockTemplate>.value(template);
            }
            if (!secondReceiveStarted.isCompleted) {
              secondReceiveStarted.complete();
            }
            return secondReceive.future;
          });

          final AutoReceiveTxWorker worker = AutoReceiveTxWorker(
            zenonProvider: () => mockZenon,
            accountBlockUtilsProvider: () => accountBlockUtils,
            isAutoReceiveEnabled: () => true,
            isHtlcAutoUnlocking: () => false,
            onRefreshPendingTransactions: () {},
            onTransactionReceived: () => transactionReceivedCalls += 1,
            addressLabelResolver: (_) => 'Address 1',
            onNotification: (_) {},
            l10nProvider: AppLocalizationsEn.new,
            refreshDebounce: refreshDebounce,
          );
          final AutoReceiveTxWorker? previousWorker =
              sl.isRegistered<AutoReceiveTxWorker>()
              ? sl<AutoReceiveTxWorker>()
              : null;
          if (previousWorker != null) {
            await sl.unregister<AutoReceiveTxWorker>();
          }
          sl.registerSingleton<AutoReceiveTxWorker>(worker);
          addTearDown(() async {
            await worker.close();
            if (sl.isRegistered<AutoReceiveTxWorker>() &&
                identical(sl<AutoReceiveTxWorker>(), worker)) {
              await sl.unregister<AutoReceiveTxWorker>();
            }
            if (previousWorker != null) {
              sl.registerSingleton<AutoReceiveTxWorker>(previousWorker);
            }
          });

          worker
            ..enqueueForTesting(hash1)
            ..enqueueForTesting(hash2);
          final Future<void> drain = worker.autoReceive();
          await secondReceiveStarted.future.timeout(const Duration(seconds: 5));
          final Timer? pendingTimer = refreshTimer;
          expect(pendingTimer, isNotNull);
          expect(pendingTimer!.isActive, isTrue);

          // Empty the pool without changing the wallet session. This leaves the
          // same-session trailing refresh pending for the reset path to cancel.
          worker.clearPool();
          expect(worker.pool, isEmpty);
          expect(pendingTimer.isActive, isTrue);

          final SplashBloc bloc = SplashBloc(
            setWalletInitIncomplete:
                InitUtils.invalidateWalletSessionGeneration,
            clearLastNotification: () async {},
            stopWebSocketClient: () {},
            // clearAutoReceivePool deliberately uses its production default.
            clearSharedWalletState: () async {},
            stopHtlcSwapSync: () async {},
            closeHtlcSwapStorage: () async {},
            closeHive: () async {},
            deleteCacheBox: (_) async {},
            deleteWeb3Cache: () async {},
            deleteHtlcDatabase: () async {},
            deleteLegacyHtlcBoxes: () async {},
            deleteKeyStoreBox: () async {},
            closeAndDeleteWalletFile: () async {},
            discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
            getWalletPath: () => null,
            getSelectedNode: () => null,
          );
          addTearDown(bloc.close);
          final Future<SplashState> navigated = bloc.stream.firstWhere(
            (SplashState state) => state is SplashNavigateTo,
          );
          bloc.add(
            SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
          );
          await navigated.timeout(const Duration(seconds: 5));

          expect(worker.pool, isEmpty);
          expect(pendingTimer.isActive, isFalse);
          secondReceive.complete(template);
          await drain.timeout(const Duration(seconds: 5));
          expect(transactionReceivedCalls, 0);
        },
        zoneSpecification: ZoneSpecification(
          createTimer:
              (
                Zone self,
                ZoneDelegate parent,
                Zone zone,
                Duration duration,
                void Function() callback,
              ) {
                final Timer timer = parent.createTimer(
                  zone,
                  duration,
                  callback,
                );
                if (duration == refreshDebounce) {
                  refreshTimer = timer;
                }
                return timer;
              },
        ),
      );
    });

    test('full wallet reset clears singleton transaction and balance state '
        'before initApp', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockLedger mockLedger = _MockLedger();
      final _MockWsClient mockWsClient = _MockWsClient();
      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(
        () => mockWsClient.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());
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

      final LatestTransactionsBloc? previousLatest =
          sl.isRegistered<LatestTransactionsBloc>()
          ? sl<LatestTransactionsBloc>()
          : null;
      final PendingTransactionsBloc? previousPending =
          sl.isRegistered<PendingTransactionsBloc>()
          ? sl<PendingTransactionsBloc>()
          : null;
      final MultipleBalanceBloc? previousBalances =
          sl.isRegistered<MultipleBalanceBloc>()
          ? sl<MultipleBalanceBloc>()
          : null;
      if (previousLatest != null) {
        await sl.unregister<LatestTransactionsBloc>();
      }
      if (previousPending != null) {
        await sl.unregister<PendingTransactionsBloc>();
      }
      if (previousBalances != null) {
        await sl.unregister<MultipleBalanceBloc>();
      }

      final LatestTransactionsBloc latest = LatestTransactionsBloc(
        zenon: mockZenon,
      );
      final PendingTransactionsBloc pending = PendingTransactionsBloc(
        zenon: mockZenon,
      );
      final MultipleBalanceBloc balances = MultipleBalanceBloc(
        zenon: mockZenon,
      );
      sl
        ..registerSingleton<LatestTransactionsBloc>(latest)
        ..registerSingleton<PendingTransactionsBloc>(pending)
        ..registerSingleton<MultipleBalanceBloc>(balances);
      addTearDown(() async {
        if (sl.isRegistered<LatestTransactionsBloc>()) {
          await sl.unregister<LatestTransactionsBloc>();
        }
        if (sl.isRegistered<PendingTransactionsBloc>()) {
          await sl.unregister<PendingTransactionsBloc>();
        }
        if (sl.isRegistered<MultipleBalanceBloc>()) {
          await sl.unregister<MultipleBalanceBloc>();
        }
        await latest.close();
        await pending.close();
        await balances.close();
        if (previousLatest != null) {
          sl.registerSingleton<LatestTransactionsBloc>(previousLatest);
        }
        if (previousPending != null) {
          sl.registerSingleton<PendingTransactionsBloc>(previousPending);
        }
        if (previousBalances != null) {
          sl.registerSingleton<MultipleBalanceBloc>(previousBalances);
        }
      });

      final Future<InfiniteListState<AccountBlock>> latestLoaded = latest.stream
          .firstWhere(
            (InfiniteListState<AccountBlock> state) =>
                state.status == InfiniteListStatus.success,
          );
      latest.add(InfiniteListRequested(address: emptyAddress));
      await latestLoaded.timeout(const Duration(seconds: 5));
      final Future<InfiniteListState<AccountBlock>> pendingLoaded = pending
          .stream
          .firstWhere(
            (InfiniteListState<AccountBlock> state) =>
                state.status == InfiniteListStatus.success,
          );
      pending.add(InfiniteListRequested(address: emptyAddress));
      await pendingLoaded.timeout(const Duration(seconds: 5));
      final Future<MultipleBalanceState> balancesLoaded = balances.stream
          .firstWhere(
            (MultipleBalanceState state) =>
                state.status == MultipleBalanceStatus.success,
          );
      balances.add(const MultipleBalanceFetch(addresses: <String>[]));
      await balancesLoaded.timeout(const Duration(seconds: 5));

      final SplashBloc splash = buildBloc(
        useDefaultSharedWalletStateReset: true,
      );
      addTearDown(splash.close);
      final List<Object> statesAtInit = <Object>[];
      final Future<SplashState> navigated = splash.stream.firstWhere(
        (SplashState state) => state is SplashNavigateTo,
      );
      splash.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async {
            callLog.add('initApp');
            statesAtInit.addAll(<Object>[
              latest.state,
              pending.state,
              balances.state,
            ]);
          },
        ),
      );
      await navigated.timeout(const Duration(seconds: 5));

      expect(statesAtInit, hasLength(3));
      expect(statesAtInit[0], const InfiniteListState<AccountBlock>.initial());
      expect(statesAtInit[1], const InfiniteListState<AccountBlock>.initial());
      expect(statesAtInit[2], const MultipleBalanceState());
      expect(latest.state, const InfiniteListState<AccountBlock>.initial());
      expect(pending.state, const InfiniteListState<AccountBlock>.initial());
      expect(balances.state, const MultipleBalanceState());
      expect(latest.isLoadingListenable.value, isFalse);
      expect(pending.isLoadingListenable.value, isFalse);
      expect(latest.isLoadingMoreListenable.value, isFalse);
      expect(pending.isLoadingMoreListenable.value, isFalse);
    });

    blocTest<SplashBloc, SplashState>(
      'deletes wallet keystore first (fail-closed) before deleteWeb3Cache '
      'throws and still emits SplashFailure(failedWhileClearing: true)',
      build: () => SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        clearSharedWalletState: () async =>
            callLog.add('clearSharedWalletState'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        deleteCacheBox: (String box) async =>
            callLog.add('deleteCacheBox:$box'),
        deleteHtlcDatabase: () async => callLog.add('deleteHtlcDatabase'),
        deleteLegacyHtlcBoxes: () async => callLog.add('deleteLegacyHtlcBoxes'),
        clearBiometricCredential: () async =>
            callLog.add('clearBiometricCredential'),
        deleteWeb3Cache: () => Future<void>.error(StateError('wc reset hung')),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async =>
            callLog.add('closeAndDeleteWalletFile'),
        getWalletPath: () => walletPath,
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>()
            .having(
              (SplashFailure s) => s.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            )
            .having(
              (SplashFailure s) => s.error.toString(),
              'error',
              contains('wc reset hung'),
            ),
      ],
      verify: (_) {
        expect(callLog, contains('closeAndDeleteWalletFile'));
        expect(callLog, contains('deleteKeyStoreBox'));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'emits SplashFailure(failedWhileClearing: false) when initApp throws '
      'after clearing finishes in resetWallet',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () => Future<void>.error(Exception('post-reset init boom')),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>().having(
          (SplashFailure s) => s.failedWhileClearing,
          'failedWhileClearing',
          isFalse,
        ),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'emits SplashFailure when initialization throws',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () => Future<void>.error(Exception('init boom')),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>().having(
          (SplashFailure s) => s.error.toString(),
          'error',
          contains('init boom'),
        ),
      ],
    );

    test('drops duplicate SplashStarted events while running', () async {
      int initCalls = 0;
      final Completer<void> completer = Completer<void>();
      final SplashBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(
          SplashStarted(
            flow: SplashFlow.normal,
            initApp: () {
              initCalls += 1;
              return completer.future;
            },
          ),
        )
        ..add(
          SplashStarted(
            flow: SplashFlow.normal,
            initApp: () async {
              initCalls += 1;
            },
          ),
        );

      await Future<void>.delayed(Duration.zero);
      completer.complete();
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(initCalls, 1);
    });

    test(
      'resetWallet keeps an unbacked Wallet A marked unbacked and preserves '
      'its failed-attempt counter when deleting the wallet file fails',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'splash_wallet_delete_fail_preserve_unbacked_',
        );
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        final String? previousWalletPath = kWalletPath;
        Hive.init(tempDir.path);
        addTearDown(() async {
          await Hive.close();
          sharedPrefsService = previousPrefs;
          kWalletPath = previousWalletPath;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        sharedPrefsService = await SharedPrefsService.getInstance();
        final String walletAPath = path.join(tempDir.path, 'wallet_a');
        File(walletAPath).writeAsStringSync('{}');
        final WalletBackupStore backupStore = WalletBackupStore();
        await backupStore.markCreatedUnbacked(walletPath: walletAPath);
        await WalletUnlockBloc.saveFailedAttemptsForWallet(walletAPath, 3);
        kWalletPath = walletAPath;

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
          clearLastNotification: () async =>
              callLog.add('clearLastNotification'),
          stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
          clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
          deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
          deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
          closeAndDeleteWalletFile: () =>
              Future<void>.error(const FileSystemException('file locked')),
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getWalletPath: () => kWalletPath,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(
            flow: SplashFlow.resetWallet,
            initApp: () async => callLog.add('initApp'),
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<SplashInProgress>(),
            isA<SplashFailure>()
                .having(
                  (SplashFailure s) => s.failedWhileClearing,
                  'failedWhileClearing',
                  isTrue,
                )
                .having(
                  (SplashFailure s) => s.error.toString(),
                  'error',
                  contains('file locked'),
                ),
          ]),
        );

        expect(callLog, isNot(contains('deleteKeyStoreBox')));
        expect(File(walletAPath).existsSync(), isTrue);
        expect(backupStore.read(walletPath: walletAPath)?.isBackedUp, isFalse);
        expect(WalletUnlockBloc.readFailedAttemptsForWallet(walletAPath), 3);
      },
    );

    test('resetWallet waits for in-flight walletFile.access before deleting '
        'keystore file and never releases mutex prematurely', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'splash_reset_wallet_lock_',
      );
      final WalletFile? previousWalletFile = kWalletFile;
      final String? previousWalletPath = kWalletPath;
      addTearDown(() {
        kWalletFile = previousWalletFile;
        kWalletPath = previousWalletPath;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final String tempWalletPath = path.join(tempDir.path, 'keystore');
      final KeyStore keyStore = await KeyStore.newRandom();
      final Address baseAddress = await (await keyStore.getAccount())
          .getAddress();
      await WalletFile.write(
        tempWalletPath,
        'reset-pass-123',
        HEX.decode(keyStore.entropy),
        metadata: <String, dynamic>{
          baseAddressKey: baseAddress.toString(),
          walletTypeKey: keyStoreWalletType,
        },
      );
      final KeyStoreWalletFile activeWallet = await KeyStoreWalletFile.decrypt(
        tempWalletPath,
        'reset-pass-123',
      );

      kWalletFile = activeWallet;
      kWalletPath = tempWalletPath;

      final Completer<void> accessEntered = Completer<void>();
      final Completer<void> releaseAccess = Completer<void>();
      bool queuedEntered = false;

      final Future<String?> activeOp = activeWallet.access<String?>((
        Wallet wallet,
      ) async {
        accessEntered.complete();
        await releaseAccess.future;
        return (wallet as KeyStore).mnemonic;
      });
      await accessEntered.future;

      final Future<void> queuedOp = activeWallet.access<void>((_) async {
        queuedEntered = true;
      });
      final Future<void> queuedRejection = expectLater(
        queuedOp,
        throwsA(isA<WalletException>()),
      );

      final SplashBloc bloc = SplashBloc(
        setWalletInitIncomplete: () {},
        clearLastNotification: () async {},
        stopWebSocketClient: () {},
        clearAutoReceivePool: () {},
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
        closeHive: () async {},
        deleteCacheBox: (_) async {},
        deleteWeb3Cache: () async {},
        deleteHtlcDatabase: () async {},
        deleteLegacyHtlcBoxes: () async {},
        deleteKeyStoreBox: () async {},
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);

      bloc.add(
        SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Reset has invalidated and cleared kWalletFile, but must still be
      // waiting on the active access() before deleting the keystore file.
      expect(kWalletFile, isNull);
      expect(activeWallet.isClosed, isTrue);
      expect(activeWallet.isOpen, isTrue);
      expect(queuedEntered, isFalse);
      expect(File(tempWalletPath).existsSync(), isTrue);

      releaseAccess.complete();
      expect(await activeOp, keyStore.mnemonic);
      await queuedRejection;
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(queuedEntered, isFalse);
      expect(activeWallet.isOpen, isFalse);
      expect(kWalletPath, isNull);
      expect(File(tempWalletPath).existsSync(), isFalse);
    });

    test(
      'resetWallet preserves other wallets per-wallet backup status, failed '
      'attempts, derived addresses, and default address across kSharedPrefsBox '
      'deletion while clearing target wallet records and global settings',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'splash_reset_preserve_other_wallets_',
        );
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        final WalletFile? previousWalletFile = kWalletFile;
        final String? previousWalletPath = kWalletPath;
        final int? previousFailedAttempts = kNumFailedUnlockAttempts;
        Hive.init(tempDir.path);
        addTearDown(() async {
          await Hive.close();
          sharedPrefsService = previousPrefs;
          kWalletFile = previousWalletFile;
          kWalletPath = previousWalletPath;
          kNumFailedUnlockAttempts = previousFailedAttempts;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        sharedPrefsService = await SharedPrefsService.getInstance();

        final KeyStore ksA = await KeyStore.newRandom();
        final KeyStore ksB = await KeyStore.newRandom();
        final String baseA = (await (await ksA.getAccount()).getAddress())
            .toString();
        final String baseB = (await (await ksB.getAccount()).getAddress())
            .toString();
        final String secondaryB = (await (await ksB.getAccount(
          1,
        )).getAddress()).toString();

        final String walletAPath = path.join(tempDir.path, 'wallet_a');
        final String walletBPath = path.join(tempDir.path, 'wallet_b');
        await WalletFile.write(
          walletAPath,
          'PassA123!',
          HEX.decode(ksA.entropy),
          metadata: <String, dynamic>{
            baseAddressKey: baseA,
            walletTypeKey: keyStoreWalletType,
          },
        );
        await WalletFile.write(
          walletBPath,
          'PassB123!',
          HEX.decode(ksB.entropy),
          metadata: <String, dynamic>{
            baseAddressKey: baseB,
            walletTypeKey: keyStoreWalletType,
          },
        );

        final WalletBackupStore backupStore = WalletBackupStore();
        await backupStore.markCreatedUnbacked(walletPath: walletAPath);
        await backupStore.markCreatedUnbacked(walletPath: walletBPath);
        await WalletUnlockBloc.saveFailedAttemptsForWallet(walletAPath, 2);
        await WalletUnlockBloc.saveFailedAttemptsForWallet(walletBPath, 1);
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletAddressesStorageKey(baseA),
          jsonEncode(<String>[baseA]),
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletDefaultAddressStorageKey(baseA),
          baseA,
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletAddressesStorageKey(baseB),
          jsonEncode(<String>[baseB, secondaryB]),
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletDefaultAddressStorageKey(baseB),
          secondaryB,
        );
        await sharedPrefsService!.put(
          kSelectedNodeKey,
          'wss://node.zenonhub.io:35998',
        );
        await sharedPrefsService!.put(
          DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
            walletAPath,
          ),
          true,
        );
        await sharedPrefsService!.put(
          DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
            walletBPath,
          ),
          true,
        );
        final Box<dynamic> labelsBox = await Hive.openBox<dynamic>(
          kAddressLabelsBox,
        );
        await labelsBox.put(baseA, 'Wallet A Primary');
        await labelsBox.put(baseB, 'Wallet B Primary');
        await labelsBox.put(secondaryB, 'Wallet B Savings');

        kWalletPath = walletAPath;
        kWalletFile = null;
        String? deletedHtlcBaseAddress;

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          deleteWeb3Cache: () async {},
          deleteHtlcDatabaseForWallet: (String? baseAddr) async {
            deletedHtlcBaseAddress = baseAddr;
          },
          deleteLegacyHtlcBoxes: () async {},
          clearBiometricCredential: () async {},
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(
            flow: SplashFlow.resetWallet,
            initApp: () async {
              await sharedPrefsService!.checkIfBoxIsOpen();
            },
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );

        // C1: plaintext baseAddress of Wallet A was passed for swap DB delete.
        expect(deletedHtlcBaseAddress, baseA);
        expect(File(walletAPath).existsSync(), isFalse);
        expect(File(walletBPath).existsSync(), isTrue);

        // Target Wallet A records and global settings are wiped.
        expect(backupStore.read(walletPath: walletAPath), isNull);
        expect(
          sharedPrefsService!.get(unlockFailedAttemptsStorageKey(walletAPath)!),
          isNull,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletAddressesStorageKey(baseA),
          ),
          isNull,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletDefaultAddressStorageKey(baseA),
          ),
          isNull,
        );
        expect(sharedPrefsService!.get(kSelectedNodeKey), isNull);
        expect(
          sharedPrefsService!.get(
            DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
              walletAPath,
            ),
          ),
          isNull,
        );

        // Surviving Wallet B records remain completely intact!
        expect(backupStore.read(walletPath: walletBPath)?.isBackedUp, isFalse);
        expect(
          sharedPrefsService!.get(
            DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
              walletBPath,
            ),
          ),
          isTrue,
        );
        expect(
          sharedPrefsService!.get(unlockFailedAttemptsStorageKey(walletBPath)!),
          1,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletAddressesStorageKey(baseB),
          ),
          jsonEncode(<String>[baseB, secondaryB]),
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletDefaultAddressStorageKey(baseB),
          ),
          secondaryB,
        );
        final Box<dynamic> restoredLabelsBox = await Hive.openBox<dynamic>(
          kAddressLabelsBox,
        );
        expect(restoredLabelsBox.get(baseA), isNull);
        expect(restoredLabelsBox.get(baseB), 'Wallet B Primary');
        expect(restoredLabelsBox.get(secondaryB), 'Wallet B Savings');
      },
    );

    test(
      'resetWallet emits SplashFailure when restoring surviving wallet '
      'preferences fails instead of completing reset with lost records',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'splash_reset_restore_failure_',
        );
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        final String? previousWalletPath = kWalletPath;
        Hive.init(tempDir.path);
        addTearDown(() async {
          await Hive.close();
          sharedPrefsService = previousPrefs;
          kWalletPath = previousWalletPath;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final SharedPrefsService realPrefs =
            (await SharedPrefsService.getInstance())!;
        final String walletAPath = path.join(tempDir.path, 'wallet_a');
        final String walletBPath = path.join(tempDir.path, 'wallet_b');
        File(walletAPath).writeAsStringSync('{}');
        File(walletBPath).writeAsStringSync('{}');

        await WalletBackupStore(
          prefsService: realPrefs,
        ).markCreatedUnbacked(walletPath: walletAPath);
        await WalletBackupStore(
          prefsService: realPrefs,
        ).markCreatedUnbacked(walletPath: walletBPath);

        // Inject a SharedPrefsService whose put() fails during restore.
        sharedPrefsService = _FailingRestoreSharedPrefsService();
        kWalletPath = walletAPath;

        bool deletedWalletFile = false;
        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          deleteWeb3Cache: () async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          clearBiometricCredential: () async {},
          closeAndDeleteWalletFile: () async {
            deletedWalletFile = true;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<SplashInProgress>(),
            isA<SplashFailure>()
                .having(
                  (SplashFailure s) => s.failedWhileClearing,
                  'failedWhileClearing',
                  isTrue,
                )
                .having(
                  (SplashFailure s) => s.error.toString(),
                  'error',
                  contains('restore write failure'),
                ),
          ]),
        );
        expect(deletedWalletFile, isTrue);
      },
    );

    blocTest<SplashBloc, SplashState>(
      'resetWallet in multi-wallet setup removes only the active wallet, '
      'preserves shared boxes, selects a remaining wallet, and routes to Lock '
      '(SplashDestination.home) (M2)',
      setUp: () {
        walletPath = '/tmp/wallets/WalletA';
        selectedNode = kEmbeddedNode;
      },
      build: () => SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        clearSharedWalletState: () async =>
            callLog.add('clearSharedWalletState'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        deleteCacheBox: (String boxName) async =>
            callLog.add('deleteCacheBox:$boxName'),
        deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
        deleteHtlcDatabase: () async => callLog.add('deleteHtlcDatabase'),
        deleteLegacyHtlcBoxes: () async => callLog.add('deleteLegacyHtlcBoxes'),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        discoverRemainingWallets: (String deleting) async {
          expect(deleting, '/tmp/wallets/WalletA');
          return const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/WalletB',
              displayName: 'WalletB',
              walletType: keyStoreWalletType,
              baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
            ),
          ];
        },
        peekWalletBaseAddress: (String p) async {
          expect(p, '/tmp/wallets/WalletA');
          return 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        },
        deleteSingleWalletHtlcDatabase: (String baseAddr) async =>
            callLog.add('deleteSingleWalletHtlcDatabase:$baseAddr'),
        deleteSingleWalletAddresses: (String baseAddr) async =>
            callLog.add('deleteSingleWalletAddresses:$baseAddr'),
        clearSingleWalletFailedAttempts: (String p) async =>
            callLog.add('clearSingleWalletFailedAttempts:$p'),
        selectRemainingWallet: (String nextPath) async {
          callLog.add('selectRemainingWallet:$nextPath');
          walletPath = nextPath;
        },
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
        exitApp: () => callLog.add('exitApp'),
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
      verify: (_) {
        const String addrA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        expect(walletPath, '/tmp/wallets/WalletB');
        expect(callLog, <String>[
          'setWalletInitIncomplete',
          'clearLastNotification',
          'stopWebSocketClient',
          'clearAutoReceivePool',
          'clearSharedWalletState',
          'closeAndDeleteWalletFile',
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'deleteSingleWalletHtlcDatabase:$addrA',
          'deleteSingleWalletAddresses:$addrA',
          'clearSingleWalletFailedAttempts:/tmp/wallets/WalletA',
          'selectRemainingWallet:/tmp/wallets/WalletB',
          'initApp',
        ]);
        expect(callLog, isNot(contains('deleteKeyStoreBox')));
        expect(callLog, isNot(contains('deleteHtlcDatabase')));
        expect(
          callLog,
          isNot(contains('deleteCacheBox:$kRecipientAddressBox')),
        );
        expect(callLog, isNot(contains('deleteCacheBox:$kSharedPrefsBox')));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'resetWallet preserves per-wallet swap DB and addresses when another '
      'remaining wallet shares the same baseAddress (Major 3 Probe 2)',
      setUp: () {
        walletPath = '/tmp/wallets/CopyOne';
        selectedNode = kEmbeddedNode;
      },
      build: () => SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        discoverRemainingWallets: (String deleting) async {
          expect(deleting, '/tmp/wallets/CopyOne');
          return const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/CopyTwo',
              displayName: 'CopyTwo',
              walletType: keyStoreWalletType,
              baseAddress: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
            ),
          ];
        },
        peekWalletBaseAddress: (String p) async =>
            'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
        deleteSingleWalletHtlcDatabase: (String baseAddr) async =>
            callLog.add('deleteSingleWalletHtlcDatabase:$baseAddr'),
        deleteSingleWalletAddresses: (String baseAddr) async =>
            callLog.add('deleteSingleWalletAddresses:$baseAddr'),
        clearSingleWalletFailedAttempts: (String p) async =>
            callLog.add('clearSingleWalletFailedAttempts:$p'),
        selectRemainingWallet: (String nextPath) async {
          callLog.add('selectRemainingWallet:$nextPath');
          walletPath = nextPath;
        },
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
      verify: (_) {
        const String shared = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        expect(walletPath, '/tmp/wallets/CopyTwo');
        expect(
          callLog,
          isNot(contains('deleteSingleWalletHtlcDatabase:$shared')),
        );
        expect(callLog, isNot(contains('deleteSingleWalletAddresses:$shared')));
        expect(
          callLog,
          contains('clearSingleWalletFailedAttempts:/tmp/wallets/CopyOne'),
        );
        expect(callLog, contains('selectRemainingWallet:/tmp/wallets/CopyTwo'));
      },
    );

    test(
      'resetWallet retry preserves multi-wallet scope after WalletA file '
      'deletion fails mid-cleanup without wiping global cache or WalletB',
      () async {
        walletPath = '/tmp/wallets/WalletA';
        selectedNode = kEmbeddedNode;
        bool failNextAttemptClear = true;

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
          clearLastNotification: () async =>
              callLog.add('clearLastNotification'),
          stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
          clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
          stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
          closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
          closeHive: () async => callLog.add('closeHive'),
          deleteCacheBox: (String box) async =>
              callLog.add('deleteCacheBox:$box'),
          deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
          deleteHtlcDatabase: () async => callLog.add('deleteHtlcDatabase'),
          deleteLegacyHtlcBoxes: () async =>
              callLog.add('deleteLegacyHtlcBoxes'),
          deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
          closeAndDeleteWalletFile: () async {
            callLog.add('closeAndDeleteWalletFile');
            walletPath = null;
          },
          discoverRemainingWallets: (String deleting) async {
            callLog.add('discoverRemainingWallets:$deleting');
            return const <WalletFileMetadata>[
              WalletFileMetadata(
                walletPath: '/tmp/wallets/WalletB',
                displayName: 'WalletB',
                walletType: keyStoreWalletType,
                baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
              ),
            ];
          },
          peekWalletBaseAddress: (String p) async {
            callLog.add('peekWalletBaseAddress:$p');
            return 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
          },
          deleteSingleWalletHtlcDatabase: (String baseAddr) async =>
              callLog.add('deleteSingleWalletHtlcDatabase:$baseAddr'),
          deleteSingleWalletAddresses: (String baseAddr) async =>
              callLog.add('deleteSingleWalletAddresses:$baseAddr'),
          clearSingleWalletFailedAttempts: (String p) async {
            callLog.add('clearSingleWalletFailedAttempts:$p');
            if (failNextAttemptClear) {
              failNextAttemptClear = false;
              throw StateError('transient prefs write error');
            }
          },
          selectRemainingWallet: (String nextPath) async {
            callLog.add('selectRemainingWallet:$nextPath');
            walletPath = nextPath;
          },
          getWalletPath: () => walletPath,
          getSelectedNode: () => selectedNode,
        );
        addTearDown(bloc.close);

        // First attempt: deletes WalletA file (setting kWalletPath = null),
        // then fails while clearing failed attempts.
        bloc.add(
          SplashStarted(
            flow: SplashFlow.resetWallet,
            initApp: () async => callLog.add('initApp'),
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SplashFailure>().having(
              (SplashFailure s) => s.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ),
        );
        expect(walletPath, isNull);

        // Retry: MUST resume single-wallet cleanup and select WalletB — NEVER
        // fall through to global cache/DB deletion!
        bloc.add(
          SplashStarted(
            flow: SplashFlow.resetWallet,
            initApp: () async => callLog.add('initApp'),
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.home)),
        );

        expect(walletPath, '/tmp/wallets/WalletB');
        expect(
          callLog.where((String s) => s == 'closeAndDeleteWalletFile'),
          hasLength(1),
        );
        expect(
          callLog.where(
            (String s) =>
                s ==
                'deleteSingleWalletHtlcDatabase:'
                    'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          ),
          hasLength(1),
        );
        expect(
          callLog.where(
            (String s) =>
                s ==
                'deleteSingleWalletAddresses:'
                    'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          ),
          hasLength(1),
        );
        expect(callLog, contains('selectRemainingWallet:/tmp/wallets/WalletB'));
        expect(callLog, contains('initApp'));
        expect(callLog, isNot(contains('deleteWeb3Cache')));
        expect(callLog, isNot(contains('deleteHtlcDatabase')));
        expect(callLog, isNot(contains('deleteLegacyHtlcBoxes')));
        expect(callLog, isNot(contains('deleteKeyStoreBox')));
        expect(callLog, isNot(contains('closeHive')));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'resetWallet defers base-scoped swap DB and address cleanup when a '
      'remaining legacy wallet has null baseAddress',
      setUp: () {
        walletPath = '/tmp/wallets/WalletA';
        selectedNode = kEmbeddedNode;
      },
      build: () => SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        discoverRemainingWallets: (String deleting) async =>
            const <WalletFileMetadata>[
              WalletFileMetadata(
                walletPath: '/tmp/wallets/LegacyWallet',
                displayName: 'LegacyWallet',
                walletType: keyStoreWalletType,
              ),
            ],
        peekWalletBaseAddress: (String p) async =>
            'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
        deleteSingleWalletHtlcDatabase: (String baseAddr) async =>
            callLog.add('deleteSingleWalletHtlcDatabase:$baseAddr'),
        deleteSingleWalletAddresses: (String baseAddr) async =>
            callLog.add('deleteSingleWalletAddresses:$baseAddr'),
        clearSingleWalletFailedAttempts: (String p) async =>
            callLog.add('clearSingleWalletFailedAttempts:$p'),
        selectRemainingWallet: (String nextPath) async {
          callLog.add('selectRemainingWallet:$nextPath');
          walletPath = nextPath;
        },
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
      verify: (_) {
        const String addrA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        expect(walletPath, '/tmp/wallets/LegacyWallet');
        expect(callLog, contains('closeAndDeleteWalletFile'));
        expect(
          callLog,
          isNot(contains('deleteSingleWalletHtlcDatabase:$addrA')),
        );
        expect(callLog, isNot(contains('deleteSingleWalletAddresses:$addrA')));
        expect(
          callLog,
          contains('clearSingleWalletFailedAttempts:/tmp/wallets/WalletA'),
        );
        expect(
          callLog,
          contains('selectRemainingWallet:/tmp/wallets/LegacyWallet'),
        );
      },
    );

    test('full reset retry preserves targetBaseAddress and deletingPath after '
        'cache deletion fails so other wallets swap DBs are never purged and '
        'target biometric credential is cleared', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'splash_full_reset_retry_',
      );
      final HtlcSwapLocalStorageApi? previousSwapApi =
          sl.isRegistered<HtlcSwapLocalStorageApi>()
          ? sl<HtlcSwapLocalStorageApi>()
          : null;
      addTearDown(() async {
        if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
          await sl.unregister<HtlcSwapLocalStorageApi>();
        }
        if (previousSwapApi != null) {
          sl.registerSingleton<HtlcSwapLocalStorageApi>(previousSwapApi);
        }
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final HtlcSwapLocalStorageApi swapApi = HtlcSwapLocalStorageApi(
        cacheDirectory: tempDir,
      );
      if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
        await sl.unregister<HtlcSwapLocalStorageApi>();
      }
      sl.registerSingleton<HtlcSwapLocalStorageApi>(swapApi);

      const String baseA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
      const String baseB = 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl';
      final File dbA = HtlcSwapLocalStorageApi.databaseFileForWallet(
        baseA,
        cacheDirectory: tempDir,
      )..writeAsStringSync('wallet-a-swaps');
      final File dbB = HtlcSwapLocalStorageApi.databaseFileForWallet(
        baseB,
        cacheDirectory: tempDir,
      )..writeAsStringSync('wallet-b-swaps');

      walletPath = '/tmp/wallets/wallet_a';
      bool failCacheDeleteOnce = true;
      final List<String?> clearedBiometricPaths = <String?>[];

      final SplashBloc bloc = SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        deleteCacheBox: (String box) async {
          if (failCacheDeleteOnce) {
            failCacheDeleteOnce = false;
            throw StateError('transient cache box failure');
          }
          callLog.add('deleteCacheBox:$box');
        },
        deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
        deleteLegacyHtlcBoxes: () async => callLog.add('deleteLegacyHtlcBoxes'),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        clearBiometricCredentialForWallet: (String? deletedPath) async {
          clearedBiometricPaths.add(deletedPath);
        },
        readWalletFileEntry: (String p) async {
          expect(p, '/tmp/wallets/wallet_a');
          return WalletFileEntry(
            path: p,
            fileName: 'wallet_a',
            displayName: 'wallet_a',
            isHardwareWallet: false,
            baseAddress: baseA,
          );
        },
        discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
        getWalletPath: () => walletPath,
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);

      // First attempt deletes keystore (setting walletPath = null) then fails
      // during cache cleanup.
      bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<SplashFailure>().having(
            (SplashFailure s) => s.failedWhileClearing,
            'failedWhileClearing',
            isTrue,
          ),
        ),
      );
      expect(walletPath, isNull);
      expect(dbA.existsSync(), isTrue);
      expect(dbB.existsSync(), isTrue);

      // Retry completes cleanup using the original baseA and wallet_a path:
      // deletes dbA only, preserves dbB, and clears wallet_a's credential!
      bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      );
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(dbA.existsSync(), isFalse);
      expect(dbB.existsSync(), isTrue);
      expect(clearedBiometricPaths, <String?>['/tmp/wallets/wallet_a']);
      expect(
        callLog.where((String s) => s == 'closeAndDeleteWalletFile'),
        hasLength(1),
      );
    });

    test(
      'full reset with null walletPath does not purge orphaned per-wallet swap '
      'DBs when another wallet remains on disk',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'splash_null_path_preserve_db_',
        );
        final HtlcSwapLocalStorageApi? previousSwapApi =
            sl.isRegistered<HtlcSwapLocalStorageApi>()
            ? sl<HtlcSwapLocalStorageApi>()
            : null;
        addTearDown(() async {
          if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
            await sl.unregister<HtlcSwapLocalStorageApi>();
          }
          if (previousSwapApi != null) {
            sl.registerSingleton<HtlcSwapLocalStorageApi>(previousSwapApi);
          }
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final HtlcSwapLocalStorageApi swapApi = HtlcSwapLocalStorageApi(
          cacheDirectory: tempDir,
        );
        if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
          await sl.unregister<HtlcSwapLocalStorageApi>();
        }
        sl.registerSingleton<HtlcSwapLocalStorageApi>(swapApi);

        const String baseB = 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl';
        final File dbB = HtlcSwapLocalStorageApi.databaseFileForWallet(
          baseB,
          cacheDirectory: tempDir,
        )..writeAsStringSync('wallet-b-swaps');

        walletPath = null;
        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteWeb3Cache: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {},
          clearBiometricCredentialForWallet: (_) async {},
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/wallet_b',
              displayName: 'wallet_b',
              walletType: keyStoreWalletType,
              baseAddress: baseB,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );

        expect(dbB.existsSync(), isTrue);
      },
    );

    test(
      'single-wallet reset clears deleted wallet scoped biometric credential '
      'using captured deletingPath after keystore deletion nulls walletPath',
      () async {
        walletPath = '/tmp/wallets/WalletA';
        selectedNode = kEmbeddedNode;
        final List<String?> clearedBiometricPaths = <String?>[];

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeAndDeleteWalletFile: () async {
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (String? deletedPath) async {
            expect(walletPath, '/tmp/wallets/WalletB');
            clearedBiometricPaths.add(deletedPath);
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/WalletB',
              displayName: 'WalletB',
              walletType: keyStoreWalletType,
              baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
            ),
          ],
          peekWalletBaseAddress: (_) async =>
              'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String nextPath) async {
            walletPath = nextPath;
          },
          getWalletPath: () => walletPath,
          getSelectedNode: () => selectedNode,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.home)),
        );

        expect(clearedBiometricPaths, <String?>['/tmp/wallets/WalletA']);
        expect(walletPath, '/tmp/wallets/WalletB');
      },
    );

    test(
      'resetWallet authorizes purgeAllWalletStores only when verified no '
      'wallets survive, deleteWalletStore when targeted, and lockWalletSession '
      'when target is unknown with surviving wallets',
      () async {
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        Future<_MockWeb3WalletService> installMockWc() async {
          final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
          when(
            () => mockWc.deleteWalletStore(
              any(),
              cacheDirectory: any(named: 'cacheDirectory'),
              purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
              skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
            ),
          ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
          when(
            () => mockWc.purgeAllWalletStores(
              cacheDirectory: any(named: 'cacheDirectory'),
            ),
          ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
          when(mockWc.lockWalletSession).thenAnswer((_) async {});
          when(mockWc.disconnectEverything).thenAnswer((_) async {});
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          sl.registerSingleton<IWeb3WalletService>(mockWc);
          return mockWc;
        }

        // Case 1: null walletPath + another wallet survives -> only lock,
        // NEVER purgeAllWalletStores or disconnectEverything.
        final _MockWeb3WalletService wcPreserve = await installMockWc();
        walletPath = null;
        final SplashBloc preserveBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {},
          clearBiometricCredentialForWallet: (_) async {},
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/wallet_b',
              displayName: 'wallet_b',
              walletType: keyStoreWalletType,
              baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(preserveBloc.close);
        preserveBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          preserveBloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );
        verify(wcPreserve.lockWalletSession).called(1);
        verifyNever(
          () => wcPreserve.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        );
        verifyNever(wcPreserve.disconnectEverything);

        // Case 2: null walletPath + verified zero remaining wallets ->
        // explicitly authorizes purgeAllWalletStores().
        final _MockWeb3WalletService wcPurgeAll = await installMockWc();
        walletPath = null;
        final SplashBloc purgeAllBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {},
          clearBiometricCredentialForWallet: (_) async {},
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(purgeAllBloc.close);
        purgeAllBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          purgeAllBloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );
        verify(wcPurgeAll.purgeAllWalletStores).called(1);
        verifyNever(wcPurgeAll.lockWalletSession);

        // Case 3: targeted base address known -> calls deleteWalletStore(baseA)
        // without global purgeAllWalletStores().
        const String baseA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        final _MockWeb3WalletService wcTargeted = await installMockWc();
        walletPath = '/tmp/wallets/wallet_a';
        final SplashBloc targetedBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          readWalletFileEntry: (String p) async => WalletFileEntry(
            path: p,
            fileName: 'wallet_a',
            displayName: 'wallet_a',
            isHardwareWallet: false,
            baseAddress: baseA,
          ),
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(targetedBloc.close);
        targetedBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          targetedBloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );
        verify(() => wcTargeted.deleteWalletStore(baseA)).called(1);
        verifyNever(
          () => wcTargeted.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        );
      },
    );

    test(
      'full reset and single-wallet reset capture legacy WalletConnect owner '
      'before clearing kWalletPath/prefs and retain ownership across deferred '
      'same-address deletions',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final String? originalWalletPath = kWalletPath;
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          sharedPrefsService = originalPrefs;
          kWalletPath = originalWalletPath;
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        Future<_MockWeb3WalletService> installMockWc() async {
          final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
          when(mockWc.lockWalletSession).thenAnswer((_) async {});
          when(
            () => mockWc.purgeAllWalletStores(
              cacheDirectory: any(named: 'cacheDirectory'),
            ),
          ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
          when(
            () => mockWc.deleteWalletStore(
              any(),
              cacheDirectory: any(named: 'cacheDirectory'),
              purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
              skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
            ),
          ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          sl.registerSingleton<IWeb3WalletService>(mockWc);
          return mockWc;
        }

        const String baseA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        const String walletAPath = '/tmp/wallets/legacy_owner_a';
        const String walletBPath = '/tmp/wallets/same_base_b';
        const String walletOtherPath = '/tmp/wallets/other_wallet';
        const String baseOther = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';

        // 1. Full reset: closeAndDeleteWalletFile clears kWalletPath and
        // deleteCacheBox wipes sharedPrefsService BEFORE _deleteWeb3Data runs,
        // yet deleteWalletStore MUST still get purgeLegacyLoginKeychain: true.
        final _MockWeb3WalletService wcFull = await installMockWc();
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          walletAPath,
        );
        kWalletPath = walletAPath;
        walletPath = walletAPath;
        final SplashBloc fullBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {
            prefs.store.clear();
          },
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          readWalletFileEntry: (String p) async => WalletFileEntry(
            path: p,
            fileName: 'legacy_owner_a',
            displayName: 'legacy_owner_a',
            isHardwareWallet: false,
            baseAddress: baseA,
          ),
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(fullBloc.close);
        fullBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          fullBloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );
        verify(
          () => wcFull.deleteWalletStore(baseA, purgeLegacyLoginKeychain: true),
        ).called(1);

        // 2. Single-wallet reset (non-deferred): closeAndDeleteWalletFile
        // clears kWalletPath before _defaultDeleteSingleWalletWeb3Store runs,
        // yet deleteWalletStore MUST still get purgeLegacyLoginKeychain: true.
        final _MockWeb3WalletService wcSingle = await installMockWc();
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          walletAPath,
        );
        kWalletPath = walletAPath;
        walletPath = walletAPath;
        final SplashBloc singleBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          peekWalletBaseAddress: (_) async => baseA,
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String next) async {
            kWalletPath = next;
            walletPath = next;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: walletOtherPath,
              displayName: 'other_wallet',
              walletType: keyStoreWalletType,
              baseAddress: baseOther,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(singleBloc.close);
        singleBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          singleBloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        verify(
          () =>
              wcSingle.deleteWalletStore(baseA, purgeLegacyLoginKeychain: true),
        ).called(1);
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
          isNull,
        );

        // 3. Single-wallet reset deferred by a sibling wallet sharing baseA:
        // removing walletAPath retains baseA ownership so removing walletBPath
        // next still passes purgeLegacyLoginKeychain: true.
        final _MockWeb3WalletService wcDeferred = await installMockWc();
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          walletAPath,
        );
        kWalletPath = walletAPath;
        walletPath = walletAPath;
        final SplashBloc deferredFirstBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          peekWalletBaseAddress: (_) async => baseA,
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String next) async {
            kWalletPath = next;
            walletPath = next;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: walletBPath,
              displayName: 'same_base_b',
              walletType: keyStoreWalletType,
              baseAddress: baseA,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(deferredFirstBloc.close);
        deferredFirstBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          deferredFirstBloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        verifyNever(
          () => wcDeferred.deleteWalletStore(
            any(),
            cacheDirectory: any(named: 'cacheDirectory'),
            purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
          ),
        );
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
          baseA,
        );

        // Now delete walletBPath (no same-base sibling remains): MUST pass
        // purgeLegacyLoginKeychain: true and clear both owner markers.
        final SplashBloc deferredSecondBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          peekWalletBaseAddress: (_) async => baseA,
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String next) async {
            kWalletPath = next;
            walletPath = next;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: walletOtherPath,
              displayName: 'other_wallet',
              walletType: keyStoreWalletType,
              baseAddress: baseOther,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(deferredSecondBloc.close);
        deferredSecondBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          deferredSecondBloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        verify(
          () => wcDeferred.deleteWalletStore(
            baseA,
            purgeLegacyLoginKeychain: true,
          ),
        ).called(1);
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
          isNull,
        );
      },
    );

    test(
      'single-wallet reset retries without repeating local store deletion '
      'after inMemoryRetryOnly, keeps legacy owner until durable, and retries '
      'local unlink failures',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final String? originalWalletPath = kWalletPath;
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          sharedPrefsService = originalPrefs;
          kWalletPath = originalWalletPath;
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        const String baseA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        const String baseOther = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        const String walletAPath = '/tmp/wallets/retry_legacy_a';
        const String walletOtherPath = '/tmp/wallets/retry_other';

        // 1. Local `.enc` unlink failure propagates FileSystemException so
        // Splash keeps reset retryable and retries full deleteWalletStore
        // (skipLocalStoreDeletion: false).
        final _MockWeb3WalletService wcUnlink = _MockWeb3WalletService();
        int unlinkAttempts = 0;
        when(
          () => wcUnlink.deleteWalletStore(
            any(),
            cacheDirectory: any(named: 'cacheDirectory'),
            purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
            skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
          ),
        ).thenAnswer((_) async {
          unlinkAttempts++;
          if (unlinkAttempts == 1) {
            throw const FileSystemException('unlink denied');
          }
          return LegacyWalletConnectCleanupStatus.completed;
        });
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(wcUnlink);
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          walletAPath,
        );
        kWalletPath = walletAPath;
        walletPath = walletAPath;

        final SplashBloc unlinkBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          peekWalletBaseAddress: (_) async => baseA,
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String next) async {
            kWalletPath = next;
            walletPath = next;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: walletOtherPath,
              displayName: 'retry_other',
              walletType: keyStoreWalletType,
              baseAddress: baseOther,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(unlinkBloc.close);

        unlinkBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          unlinkBloc.stream,
          emitsThrough(
            isA<SplashFailure>().having(
              (SplashFailure f) => f.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ),
        );
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
          walletAPath,
        );

        unlinkBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          unlinkBloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        verify(
          () => wcUnlink.deleteWalletStore(
            baseA,
            purgeLegacyLoginKeychain: true,
          ),
        ).called(2);
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
          isNull,
        );

        // 2. inMemoryRetryOnly retains base-address ownership (clearing the
        // deleted path) and keeps reset retryable; retry passes
        // skipLocalStoreDeletion: true and clears ownership once
        // durableRetryRecorded is returned.
        final _MockWeb3WalletService wcInMem = _MockWeb3WalletService();
        int inMemAttempts = 0;
        when(
          () => wcInMem.deleteWalletStore(
            any(),
            cacheDirectory: any(named: 'cacheDirectory'),
            purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
            skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
          ),
        ).thenAnswer((_) async {
          inMemAttempts++;
          if (inMemAttempts == 1) {
            return LegacyWalletConnectCleanupStatus.inMemoryRetryOnly;
          }
          return LegacyWalletConnectCleanupStatus.durableRetryRecorded;
        });
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(wcInMem);
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          walletAPath,
        );
        kWalletPath = walletAPath;
        walletPath = walletAPath;

        final SplashBloc inMemBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            kWalletPath = null;
            walletPath = null;
          },
          clearBiometricCredentialForWallet: (_) async {},
          peekWalletBaseAddress: (_) async => baseA,
          deleteSingleWalletHtlcDatabase: (_) async {},
          deleteSingleWalletAddresses: (_) async {},
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String next) async {
            kWalletPath = next;
            walletPath = next;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: walletOtherPath,
              displayName: 'retry_other',
              walletType: keyStoreWalletType,
              baseAddress: baseOther,
            ),
          ],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(inMemBloc.close);

        inMemBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          inMemBloc.stream,
          emitsThrough(
            isA<SplashFailure>().having(
              (SplashFailure f) => f.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ),
        );
        // Deleted path cleared, base address retained until retry is durable.
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
          isNull,
        );
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
          baseA,
        );

        // Retry MUST pass skipLocalStoreDeletion: true and clear owner markers
        // once durableRetryRecorded is returned.
        inMemBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          inMemBloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        verify(
          () => wcInMem.deleteWalletStore(
            baseA,
            purgeLegacyLoginKeychain: true,
            skipLocalStoreDeletion: true,
          ),
        ).called(1);
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
          isNull,
        );
      },
    );

    test(
      'full reset keeps reset pending when purgeAllWalletStores returns '
      'inMemoryRetryOnly and completes once retry records durable retry',
      () async {
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        final _MockWeb3WalletService wcFull = _MockWeb3WalletService();
        int purgeAllCalls = 0;
        when(
          () => wcFull.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        ).thenAnswer((_) async {
          purgeAllCalls++;
          return purgeAllCalls == 1
              ? LegacyWalletConnectCleanupStatus.inMemoryRetryOnly
              : LegacyWalletConnectCleanupStatus.durableRetryRecorded;
        });
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(wcFull);

        walletPath = null;
        final SplashBloc fullBloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {},
          clearBiometricCredentialForWallet: (_) async {},
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          getWalletPath: () => walletPath,
          getSelectedNode: () => null,
        );
        addTearDown(fullBloc.close);

        fullBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          fullBloc.stream,
          emitsThrough(
            isA<SplashFailure>().having(
              (SplashFailure f) => f.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ),
        );
        expect(purgeAllCalls, 1);

        // Retry completes once purgeAllWalletStores reports
        // durableRetryRecorded.
        fullBloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          fullBloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );
        expect(purgeAllCalls, 2);
      },
    );

    test(
      'resetWallet erases keystore immediately when survivor discovery throws, '
      'never runs global purge or cache wipe while survivors are unknown, and '
      'completes single-wallet cleanup cleanly on retry',
      () async {
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        const String walletAPath = '/tmp/wallets/WalletA';
        const String walletBPath = '/tmp/wallets/WalletB';
        const String baseA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String baseB = 'z1qq9n7fpaowgyudcp3m63hq37uddc0000000000';

        final _MockWeb3WalletService wc = _MockWeb3WalletService();
        when(
          () => wc.deleteWalletStore(
            any(),
            cacheDirectory: any(named: 'cacheDirectory'),
            purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
            skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
          ),
        ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
        when(
          () => wc.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
        when(wc.lockWalletSession).thenAnswer((_) async {});
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(wc);

        bool failDiscovery = true;
        int keystoreDeleteCalls = 0;
        int cacheBoxDeleteCalls = 0;
        int htlcGlobalDeleteCalls = 0;
        final List<String> deletedSingleHtlc = <String>[];
        final List<String> deletedSingleAddresses = <String>[];
        String? selectedRemaining;
        String? currentWalletPath = walletAPath;

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {
            cacheBoxDeleteCalls++;
          },
          deleteHtlcDatabase: () async {
            htlcGlobalDeleteCalls++;
          },
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            keystoreDeleteCalls++;
          },
          clearBiometricCredentialForWallet: (_) async {},
          clearWalletBackupStatus: () async {},
          peekWalletBaseAddress: (String p) async =>
              p == walletAPath ? baseA : null,
          discoverRemainingWallets: (_) async {
            if (failDiscovery) {
              throw const FileSystemException(
                'simulated directory listing error',
              );
            }
            return const <WalletFileMetadata>[
              WalletFileMetadata(
                walletPath: walletBPath,
                displayName: 'WalletB',
                walletType: keyStoreWalletType,
                baseAddress: baseB,
              ),
            ];
          },
          deleteSingleWalletHtlcDatabase: (String addr) async {
            deletedSingleHtlc.add(addr);
          },
          deleteSingleWalletAddresses: (String addr) async {
            deletedSingleAddresses.add(addr);
          },
          clearSingleWalletFailedAttempts: (_) async {},
          selectRemainingWallet: (String nextPath) async {
            selectedRemaining = nextPath;
            currentWalletPath = nextPath;
          },
          getWalletPath: () => currentWalletPath,
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        // Attempt 1: discovery fails -> selected keystore MUST STILL be erased
        // immediately (preserving auto-erase), while global purge/cache wipe
        // MUST NOT run because survivors are unknown.
        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SplashFailure>().having(
              (SplashFailure f) => f.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ),
        );
        expect(keystoreDeleteCalls, 1);
        expect(cacheBoxDeleteCalls, 0);
        expect(htlcGlobalDeleteCalls, 0);
        verifyNever(
          () => wc.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        );

        // Attempt 2: discovery recovers and reveals surviving WalletB -> does
        // not re-delete WalletA's file, cleans only WalletA's scoped stores,
        // selects WalletB, and routes to lock screen.
        failDiscovery = false;
        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            const SplashNavigateTo(SplashDestination.nodeManagement),
          ),
        );
        expect(keystoreDeleteCalls, 1);
        expect(cacheBoxDeleteCalls, 0);
        expect(htlcGlobalDeleteCalls, 0);
        expect(deletedSingleHtlc, <String>[baseA]);
        expect(deletedSingleAddresses, <String>[baseA]);
        expect(selectedRemaining, walletBPath);
        verify(() => wc.deleteWalletStore(baseA)).called(1);
        verifyNever(
          () => wc.purgeAllWalletStores(
            cacheDirectory: any(named: 'cacheDirectory'),
          ),
        );
      },
    );

    test(
      'single-wallet reset finishes local cleanup and selects surviving wallet '
      'before biometric deletion throws, then retries only biometric deletion',
      () async {
        String? currentWalletPath = '/tmp/wallets/WalletA';
        int deleteHtlcCalls = 0;
        int deleteAddressesCalls = 0;
        int clearFailedAttemptsCalls = 0;
        int selectRemainingCalls = 0;
        int biometricAttempts = 0;
        final List<String?> clearedBiometricPaths = <String?>[];

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          clearSharedWalletState: () async {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeAndDeleteWalletFile: () async {
            currentWalletPath = null;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[
            WalletFileMetadata(
              walletPath: '/tmp/wallets/WalletB',
              displayName: 'WalletB',
              walletType: keyStoreWalletType,
              baseAddress: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
            ),
          ],
          peekWalletBaseAddress: (_) async =>
              'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          deleteSingleWalletHtlcDatabase: (_) async {
            deleteHtlcCalls += 1;
          },
          deleteSingleWalletAddresses: (_) async {
            deleteAddressesCalls += 1;
          },
          clearSingleWalletFailedAttempts: (_) async {
            clearFailedAttemptsCalls += 1;
          },
          selectRemainingWallet: (String nextPath) async {
            selectRemainingCalls += 1;
            currentWalletPath = nextPath;
          },
          clearBiometricCredentialForWallet: (String? deletedPath) async {
            biometricAttempts += 1;
            clearedBiometricPaths.add(deletedPath);
            if (biometricAttempts == 1) {
              throw StateError('user cancelled biometric prompt');
            }
          },
          getWalletPath: () => currentWalletPath,
          getSelectedNode: () => kEmbeddedNode,
        );
        addTearDown(bloc.close);

        // Attempt 1: local cleanup and surviving wallet selection complete
        // even though biometric deletion throws.
        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<SplashInProgress>(),
            isA<SplashFailure>().having(
              (SplashFailure f) => f.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ]),
        );

        expect(currentWalletPath, '/tmp/wallets/WalletB');
        expect(deleteHtlcCalls, 1);
        expect(deleteAddressesCalls, 1);
        expect(clearFailedAttemptsCalls, 1);
        expect(selectRemainingCalls, 1);
        expect(clearedBiometricPaths, <String?>['/tmp/wallets/WalletA']);

        // Attempt 2: retry runs only biometric deletion without repeating
        // already completed steps.
        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsInOrder(const <SplashState>[
            SplashInProgress(),
            SplashNavigateTo(SplashDestination.home),
          ]),
        );

        expect(biometricAttempts, 2);
        expect(deleteHtlcCalls, 1);
        expect(deleteAddressesCalls, 1);
        expect(clearFailedAttemptsCalls, 1);
        expect(selectRemainingCalls, 1);
        expect(clearedBiometricPaths, <String?>[
          '/tmp/wallets/WalletA',
          '/tmp/wallets/WalletA',
        ]);
      },
    );
  });
}
