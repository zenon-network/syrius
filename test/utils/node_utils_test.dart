import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/wakelock_coordinator.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../helpers/embedded_node_genesis_helper.dart';
import '../helpers/fake_wakelock.dart';

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  Future<void> Function(String key, dynamic value)? onPut;

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    if (onPut != null) {
      await onPut!(key, value);
    }
    store[key] = value;
  }
}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockMomentum extends Mock implements Momentum {}

class _MockWebSocket extends Mock implements WebSocket {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _FakeWalletNotification extends Fake implements WalletNotification {}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeWalletNotification());
    registerFallbackValue(emptyAddress);
  });

  group('NodeUtils WebSocket retry loop & session isolation', () {
    late Zenon? originalZenon;
    late String? originalCurrentNode;
    late int? originalNodeChainId;
    late bool originalEmbeddedNodeRunning;
    late int originalClientChainId;

    setUp(() {
      originalZenon = zenon;
      originalCurrentNode = kCurrentNode;
      originalNodeChainId = kNodeChainId;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      originalClientChainId = getChainIdentifier();
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      kCurrentNode = originalCurrentNode;
      kNodeChainId = originalNodeChainId;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
      setChainIdentifier(chainIdentifier: originalClientChainId);
      NodeUtils.notifyNodeStateChanged();
    });

    test('initWebSocketClient never invokes uncancellable retry: true and '
        'stops retrying as soon as kCurrentNode changes', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final List<String> retryFalseUrls = <String>[];

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.isClosed).thenReturn(true);
      when(() => mockWs.initialize(any(), retry: false)).thenAnswer((
        Invocation inv,
      ) async {
        retryFalseUrls.add(inv.positionalArguments.first as String);
        return false;
      });
      when(() => mockWs.initialize(any())).thenAnswer((_) async => false);

      zenon = mockZenon;
      kCurrentNode = kEmbeddedNode;
      NodeUtils.debugLocalhostProbeForTesting = (_) async =>
          const NodeChainProbeResult.unreachable();
      NodeUtils.wsRetryDelay = const Duration(milliseconds: 15);

      await NodeUtils.initWebSocketClient();
      expect(NodeUtils.isRetryLoopActiveForTesting, isTrue);
      expect(retryFalseUrls, <String>[kLocalhostDefaultNodeUrl]);

      // Allow at least one cancellable retry attempt for embedded node.
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(retryFalseUrls.length, greaterThanOrEqualTo(2));

      // Switch active node to a remote testnet node; old embedded loop MUST
      // stop immediately and never poll ws://127.0.0.1:35998 again.
      NodeUtils.setCurrentNode('wss://rpc.testnet.zenon.info:443');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      final int countAfterSwitch = retryFalseUrls.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(retryFalseUrls.length, countAfterSwitch);
      expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);
      verifyNever(() => mockWs.initialize(any()));
    });

    test('initWebSocketClient retry loop stops immediately on '
        'resetWebSocketSession', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      int attempts = 0;

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.isClosed).thenReturn(true);
      when(() => mockWs.initialize(any(), retry: false)).thenAnswer((_) async {
        attempts += 1;
        return false;
      });

      zenon = mockZenon;
      kCurrentNode = kEmbeddedNode;
      NodeUtils.debugLocalhostProbeForTesting = (_) async =>
          const NodeChainProbeResult.unreachable();
      NodeUtils.wsRetryDelay = const Duration(milliseconds: 20);

      await NodeUtils.initWebSocketClient();
      expect(attempts, 1);
      expect(NodeUtils.isRetryLoopActiveForTesting, isTrue);

      await NodeUtils.resetWebSocketSession();
      expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(attempts, 1);
    });

    test('initWebSocketClient stops stale socket if in-flight retry completes '
        'after node switched', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final Completer<bool> secondAttempt = Completer<bool>();
      int attempts = 0;

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.isClosed).thenReturn(true);
      when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
      when(() => mockWs.initialize(any(), retry: false)).thenAnswer((_) {
        attempts += 1;
        if (attempts == 1) {
          return Future<bool>.value(false);
        }
        return secondAttempt.future;
      });

      zenon = mockZenon;
      kCurrentNode = kEmbeddedNode;
      NodeUtils.debugLocalhostProbeForTesting = (_) async =>
          const NodeChainProbeResult.unreachable();
      NodeUtils.wsRetryDelay = const Duration(milliseconds: 10);

      await NodeUtils.initWebSocketClient();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(attempts, 2);

      // Switch to remote node while attempt #2 for embedded node is in flight.
      NodeUtils.setCurrentNode('wss://rpc.testnet.zenon.info:443');
      secondAttempt.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      verify(mockWs.stop).called(1);
      expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);
    });

    test('establishConnectionToNode stops a currently running WebSocket client '
        'before initializing the new URL', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(mockWs.stop).thenReturn(null);
      when(
        () => mockWs.initialize('wss://new.node:35998', retry: false),
      ).thenAnswer((_) async => true);

      zenon = mockZenon;
      final bool connected = await NodeUtils.establishConnectionToNode(
        'wss://new.node:35998',
      );

      expect(connected, isTrue);
      verifyInOrder(<Object? Function()>[
        mockWs.stop,
        () => mockWs.initialize('wss://new.node:35998', retry: false),
      ]);
    });

    test('connectionStateListenable notifies immediately on node, node chain '
        'ID, and client chain ID updates', () {
      final List<NodeConnectionSnapshot> snapshots = <NodeConnectionSnapshot>[];
      void listener() {
        snapshots.add(NodeUtils.connectionStateListenable.value);
      }

      NodeUtils.connectionStateListenable.addListener(listener);
      addTearDown(
        () => NodeUtils.connectionStateListenable.removeListener(listener),
      );

      NodeUtils.setCurrentNode('wss://rpc.testnet.zenon.info:443');
      NodeUtils.setConnectedNodeChainId(73404);
      setChainIdentifier(chainIdentifier: 73404);
      NodeUtils.notifyNodeStateChanged();

      expect(snapshots.length, 3);
      expect(snapshots[0].currentNode, 'wss://rpc.testnet.zenon.info:443');
      expect(snapshots[1].connectedNodeChainId, 73404);
      expect(snapshots[2].clientChainId, 73404);
    });

    test(
      'setCurrentNodeAndChainId publishes node and chain ID atomically in a '
      'single snapshot without emitting a mixed (newNode, oldChainId) state',
      () {
        NodeUtils.setCurrentNodeAndChainId(
          'wss://node-a.example:35998',
          connectedNodeChainId: 1,
        );

        final List<NodeConnectionSnapshot> snapshots =
            <NodeConnectionSnapshot>[];
        void listener() {
          snapshots.add(NodeUtils.connectionStateListenable.value);
        }

        NodeUtils.connectionStateListenable.addListener(listener);
        addTearDown(
          () => NodeUtils.connectionStateListenable.removeListener(listener),
        );

        // Verified switch: transitions atomically from (node-a, 1) to
        // (node-b, 73404).
        NodeUtils.setCurrentNodeAndChainId(
          'wss://node-b.example:35998',
          connectedNodeChainId: 73404,
        );
        expect(snapshots.length, 1);
        expect(snapshots.single.currentNode, 'wss://node-b.example:35998');
        expect(snapshots.single.connectedNodeChainId, 73404);

        // Unverified switch: clears chain ID atomically instead of carrying
        // 73404.
        NodeUtils.setCurrentNodeAndChainId('wss://node-c.example:35998');
        expect(snapshots.length, 2);
        expect(snapshots.last.currentNode, 'wss://node-c.example:35998');
        expect(snapshots.last.connectedNodeChainId, isNull);

        // Opt-out via updateChainId: false preserves connectedNodeChainId.
        NodeUtils.setConnectedNodeChainId(42);
        snapshots.clear();
        NodeUtils.setCurrentNodeAndChainId(
          'wss://node-d.example:35998',
          updateChainId: false,
        );
        expect(snapshots.length, 1);
        expect(snapshots.single.currentNode, 'wss://node-d.example:35998');
        expect(snapshots.single.connectedNodeChainId, 42);
      },
    );

    test(
      'establishConnectionToNode serializes overlapping dials so a slow stale '
      'dial for node A can never overwrite node B',
      () async {
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final Completer<bool> dialACompleter = Completer<bool>();
        final Completer<bool> dialAStarted = Completer<bool>();
        final Completer<bool> dialBStarted = Completer<bool>();
        final List<String> events = <String>[];
        String? activeUrl;
        WebsocketStatus wsStatus = WebsocketStatus.stopped;

        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(mockWs.status).thenAnswer((_) => wsStatus);
        when(
          mockWs.isClosed,
        ).thenAnswer((_) => wsStatus != WebsocketStatus.running);
        when(() => mockWs.url).thenAnswer((_) => activeUrl);
        when(mockWs.stop).thenAnswer((_) {
          events.add('stop:$activeUrl:$wsStatus');
          if (wsStatus == WebsocketStatus.running) {
            wsStatus = WebsocketStatus.stopped;
            activeUrl = null;
          }
        });
        when(() => mockWs.initialize(any(), retry: false)).thenAnswer((
          Invocation inv,
        ) async {
          final String url = inv.positionalArguments.first as String;
          events.add('dial_start:$url');
          wsStatus = WebsocketStatus.connecting;
          if (url == 'wss://node-a.example:35998') {
            if (!dialAStarted.isCompleted) {
              dialAStarted.complete(true);
            }
            final bool ok = await dialACompleter.future;
            if (ok) {
              wsStatus = WebsocketStatus.running;
              activeUrl = url;
            }
            events.add('dial_end:$url:$ok');
            return ok;
          }
          if (!dialBStarted.isCompleted) {
            dialBStarted.complete(true);
          }
          wsStatus = WebsocketStatus.running;
          activeUrl = url;
          events.add('dial_end:$url:true');
          return true;
        });

        zenon = mockZenon;

        // 1. Slow dial A starts.
        final Future<bool> dialAFuture = NodeUtils.establishConnectionToNode(
          'wss://node-a.example:35998',
        );
        await dialAStarted.future.timeout(const Duration(seconds: 5));

        // 2. While A is connecting, resetWebSocketSession invalidates A and
        //    queues an intermediate switch to B, then immediately invalidates B
        //    and switches to C.
        await NodeUtils.resetWebSocketSession();
        final Future<bool> dialBFuture = NodeUtils.establishConnectionToNode(
          'wss://node-b.example:35998',
        );
        await NodeUtils.resetWebSocketSession();
        final Future<bool> dialCFuture = NodeUtils.establishConnectionToNode(
          'wss://node-c.example:35998',
        );
        await Future<void>.delayed(Duration.zero);

        // Neither B nor C may invoke wsClient.initialize while A is still open.
        expect(
          events.where((String e) => e.startsWith('dial_start:')),
          <String>['dial_start:wss://node-a.example:35998'],
        );

        // 3. Slow dial A completes successfully, must be torn down immediately,
        //    stale B must be skipped without ever dialing, and C must connect.
        dialACompleter.complete(true);
        final bool aResult = await dialAFuture;
        final bool bResult = await dialBFuture;
        final bool cResult = await dialCFuture;

        expect(aResult, isFalse);
        expect(bResult, isFalse);
        expect(cResult, isTrue);
        expect(activeUrl, 'wss://node-c.example:35998');
        expect(
          NodeUtils.isWebSocketConnectedToNode('wss://node-c.example:35998'),
          isTrue,
        );
        expect(
          NodeUtils.isWebSocketConnectedToNode('wss://node-a.example:35998'),
          isFalse,
        );
        expect(
          events,
          isNot(contains('dial_start:wss://node-b.example:35998')),
        );
        expect(
          events.indexOf(
            'stop:wss://node-a.example:35998:WebsocketStatus.running',
          ),
          lessThan(events.indexOf('dial_start:wss://node-c.example:35998')),
        );
      },
    );

    test(
      'tryGetNodeChainIdentifier returns null on RPC error without fabricating '
      '1 while still accepting live chain ID 1',
      () async {
        final _MockZenon mockZenon = _MockZenon();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockMomentum mockMomentum = _MockMomentum();

        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockMomentum.chainIdentifier).thenReturn(1);
        zenon = mockZenon;

        when(mockLedger.getFrontierMomentum).thenThrow(StateError('rpc down'));
        expect(await NodeUtils.tryGetNodeChainIdentifier(), isNull);
        expect(await NodeUtils.getNodeChainIdentifier(), 1);

        when(
          mockLedger.getFrontierMomentum,
        ).thenAnswer((_) async => mockMomentum);
        expect(await NodeUtils.tryGetNodeChainIdentifier(), 1);
      },
    );
  });

  group('NodeUtils.closeEmbeddedNode', () {
    late String? originalCurrentNode;
    late bool originalEmbeddedNodeRunning;
    late bool hadNotificationsBloc;
    late NotificationsBloc? previousNotificationsBloc;

    setUp(() async {
      originalCurrentNode = kCurrentNode;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      hadNotificationsBloc = sl.isRegistered<NotificationsBloc>();
      previousNotificationsBloc = hadNotificationsBloc
          ? sl<NotificationsBloc>()
          : null;
      if (hadNotificationsBloc) {
        await sl.unregister<NotificationsBloc>();
      }
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() async {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      kCurrentNode = originalCurrentNode;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
      if (sl.isRegistered<NotificationsBloc>()) {
        await sl.unregister<NotificationsBloc>();
      }
      if (hadNotificationsBloc && previousNotificationsBloc != null) {
        sl.registerSingleton<NotificationsBloc>(previousNotificationsBloc!);
      }
    });

    test('stops embedded node even when kCurrentNode is a remote node and '
        'posts non-shutdown notification copy', () async {
      final _MockNotificationsBloc notifications = _MockNotificationsBloc();
      final List<WalletNotification> recorded = <WalletNotification>[];
      when(() => notifications.addNotification(any())).thenAnswer((
        Invocation inv,
      ) async {
        recorded.add(inv.positionalArguments.first as WalletNotification);
      });
      sl.registerSingleton<NotificationsBloc>(notifications);

      final StreamController<dynamic> stoppedController =
          StreamController<dynamic>.broadcast();
      addTearDown(stoppedController.close);

      kCurrentNode = 'wss://rpc.testnet.zenon.info:443';
      kEmbeddedNodeRunning = true;
      int stopCalls = 0;

      await NodeUtils.closeEmbeddedNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        wakelock: fakeWakelock(),
        embeddedStoppedStream: stoppedController.stream,
        stopNode: () {
          stopCalls += 1;
          scheduleMicrotask(() => stoppedController.add(null));
          return true;
        },
      );

      expect(stopCalls, 1);
      expect(kEmbeddedNodeRunning, isFalse);
      expect(recorded.length, 1);
      expect(recorded.single.title, 'Waiting for Embedded Node to stop');
      expect(recorded.single.details, 'The Embedded Node is stopping');
      expect(recorded.single.details, isNot(contains('app will close')));
    });

    test(
      'uses app-shutdown notification copy when isAppShutdown is true',
      () async {
        final _MockNotificationsBloc notifications = _MockNotificationsBloc();
        final List<WalletNotification> recorded = <WalletNotification>[];
        when(() => notifications.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          recorded.add(inv.positionalArguments.first as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(notifications);

        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(stoppedController.close);

        kCurrentNode = kEmbeddedNode;
        kEmbeddedNodeRunning = true;

        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          isAppShutdown: true,
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () {
            scheduleMicrotask(() => stoppedController.add(null));
            return true;
          },
        );

        expect(kEmbeddedNodeRunning, isFalse);
        expect(recorded.length, 1);
        expect(
          recorded.single.details,
          'The app will close after the Embedded Node has been stopped',
        );
      },
    );

    test('cancels broadcast stream subscription so stopping twice never '
        'throws StateError or leaks listeners', () async {
      final StreamController<dynamic> stoppedController =
          StreamController<dynamic>.broadcast();
      addTearDown(stoppedController.close);

      for (int i = 0; i < 2; i += 1) {
        kCurrentNode = 'wss://remote.node:35998';
        kEmbeddedNodeRunning = true;
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () {
            scheduleMicrotask(() => stoppedController.add(null));
            return true;
          },
        );
        expect(kEmbeddedNodeRunning, isFalse);
        expect(stoppedController.hasListener, isFalse);
      }

      // Emitting a stray event after both stops must not fail any old
      // completer.
      stoppedController.add(null);
      await Future<void>.delayed(Duration.zero);
    });

    test(
      'keeps timed-out embedded stop pending and observable until isolate exit '
      'arrives, and lets subsequent close/wait callers retry and join',
      () async {
        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(stoppedController.close);

        int stopCalls = 0;
        kEmbeddedNodeRunning = true;
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () {
            stopCalls += 1;
            return true;
          },
          stopTimeout: const Duration(milliseconds: 20),
        );

        // After timeout, embedded node is STILL running and stop listener stays
        // active until the isolate actually exits.
        expect(stopCalls, 1);
        expect(kEmbeddedNodeRunning, isTrue);
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
        expect(stoppedController.hasListener, isTrue);

        // waitForPendingEmbeddedNodeStop times out cleanly while stopping.
        expect(
          await NodeUtils.waitForPendingEmbeddedNodeStop(
            timeout: const Duration(milliseconds: 15),
          ),
          isFalse,
        );
        expect(kEmbeddedNodeRunning, isTrue);

        // A subsequent closeEmbeddedNode retries stopNode() and joins the same
        // pending stop completer, completing as soon as isolate exit arrives.
        final Future<bool> waiterFuture =
            NodeUtils.waitForPendingEmbeddedNodeStop(
              timeout: const Duration(seconds: 5),
            );
        final Future<void> retryCloseFuture = NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () {
            stopCalls += 1;
            scheduleMicrotask(() => stoppedController.add(null));
            return true;
          },
          stopTimeout: const Duration(seconds: 5),
        );

        await retryCloseFuture;
        expect(await waiterFuture, isTrue);
        expect(stopCalls, 2);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);
        expect(stoppedController.hasListener, isFalse);
      },
    );

    test('clears stale kEmbeddedNodeRunning immediately when initial stopNode '
        'reports no registered isolate port', () async {
      final StreamController<dynamic> stoppedController =
          StreamController<dynamic>.broadcast();
      addTearDown(stoppedController.close);

      kEmbeddedNodeRunning = true;
      expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);

      await NodeUtils.closeEmbeddedNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        wakelock: fakeWakelock(),
        embeddedStoppedStream: stoppedController.stream,
        stopNode: () => false,
        stopTimeout: const Duration(seconds: 5),
      );

      expect(kEmbeddedNodeRunning, isFalse);
      expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);
      expect(stoppedController.hasListener, isFalse);
    });

    test(
      'keeps pending timed-out embedded stop active when retry stopNode sees '
      'no registered isolate port until isolate exit arrives on stream',
      () async {
        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(stoppedController.close);

        kEmbeddedNodeRunning = true;
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => true,
          stopTimeout: const Duration(milliseconds: 15),
        );
        expect(kEmbeddedNodeRunning, isTrue);
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
        expect(stoppedController.hasListener, isTrue);

        // Retry observes stopNode() == false (port already unregistered while
        // native StopNode() is still running): must NOT clear pending stop or
        // cancel the exit listener prematurely.
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => false,
          stopTimeout: const Duration(milliseconds: 20),
        );

        expect(kEmbeddedNodeRunning, isTrue);
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
        expect(stoppedController.hasListener, isTrue);
        expect(
          await NodeUtils.waitForPendingEmbeddedNodeStop(
            timeout: const Duration(milliseconds: 15),
          ),
          isFalse,
        );

        // Waiter and retry remain pending until embeddedStoppedStream emits
        // exit.
        final Future<bool> waiterFuture =
            NodeUtils.waitForPendingEmbeddedNodeStop(
              timeout: const Duration(seconds: 5),
            );
        final Future<void> retryCloseFuture = NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => false,
          stopTimeout: const Duration(seconds: 5),
        );

        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
        expect(kEmbeddedNodeRunning, isTrue);

        stoppedController.add(null);
        await retryCloseFuture;
        expect(await waiterFuture, isTrue);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);
        expect(stoppedController.hasListener, isFalse);
      },
    );
  });

  group('NotificationUtils.sendNodeSyncingNotification', () {
    late Zenon? originalZenon;
    late String? originalCurrentNode;
    late bool hadNotificationsBloc;
    late NotificationsBloc? previousNotificationsBloc;

    setUp(() async {
      originalZenon = zenon;
      originalCurrentNode = kCurrentNode;
      hadNotificationsBloc = sl.isRegistered<NotificationsBloc>();
      previousNotificationsBloc = hadNotificationsBloc
          ? sl<NotificationsBloc>()
          : null;
      if (hadNotificationsBloc) {
        await sl.unregister<NotificationsBloc>();
      }
    });

    tearDown(() async {
      zenon = originalZenon;
      kCurrentNode = originalCurrentNode;
      if (sl.isRegistered<NotificationsBloc>()) {
        await sl.unregister<NotificationsBloc>();
      }
      if (hadNotificationsBloc && previousNotificationsBloc != null) {
        sl.registerSingleton<NotificationsBloc>(previousNotificationsBloc!);
      }
    });

    test('skips RPC and notification when wsClient is connected to a '
        'different node than kCurrentNode', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockStatsApi mockStats = _MockStatsApi();
      final _MockNotificationsBloc notifications = _MockNotificationsBloc();
      sl.registerSingleton<NotificationsBloc>(notifications);

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.stats).thenReturn(mockStats);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(mockWs.isClosed).thenReturn(false);
      when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);

      zenon = mockZenon;
      kCurrentNode = 'wss://rpc.testnet.zenon.info:443';

      await NotificationUtils.sendNodeSyncingNotification();

      verifyNever(mockStats.syncInfo);
      verifyNever(() => notifications.addNotification(any()));
    });

    test('discards syncing notification if kCurrentNode changes while '
        'syncInfo RPC is in flight', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockStatsApi mockStats = _MockStatsApi();
      final _MockNotificationsBloc notifications = _MockNotificationsBloc();
      final Completer<SyncInfo> syncCompleter = Completer<SyncInfo>();
      sl.registerSingleton<NotificationsBloc>(notifications);

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.stats).thenReturn(mockStats);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(mockWs.isClosed).thenReturn(false);
      when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
      when(mockStats.syncInfo).thenAnswer((_) => syncCompleter.future);

      zenon = mockZenon;
      kCurrentNode = kEmbeddedNode;

      final Future<void> call = NotificationUtils.sendNodeSyncingNotification();
      await Future<void>.delayed(Duration.zero);

      // Switch node before syncInfo resolves.
      kCurrentNode = 'wss://rpc.testnet.zenon.info:443';
      syncCompleter.complete(
        SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncing.index,
          'currentHeight': 100,
          'targetHeight': 10000,
        }),
      );
      await call;

      verifyNever(() => notifications.addNotification(any()));
    });

    test('posts syncing notification when connected to current node and still '
        'syncing', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockStatsApi mockStats = _MockStatsApi();
      final _MockNotificationsBloc notifications = _MockNotificationsBloc();
      sl.registerSingleton<NotificationsBloc>(notifications);

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.stats).thenReturn(mockStats);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(mockWs.isClosed).thenReturn(false);
      when(() => mockWs.url).thenReturn('wss://rpc.testnet.zenon.info:443');
      when(mockStats.syncInfo).thenAnswer(
        (_) async => SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncing.index,
          'currentHeight': 100,
          'targetHeight': 10000,
        }),
      );
      when(() => notifications.addNotification(any())).thenAnswer((_) async {});

      zenon = mockZenon;
      kCurrentNode = 'wss://rpc.testnet.zenon.info:443';

      await NotificationUtils.sendNodeSyncingNotification();

      verify(() => notifications.addNotification(any())).called(1);
    });
  });

  group('NodeUtils.probeNodeChainIdentifier', () {
    test(
      'returns probed chainIdentifier from loopback JSON-RPC server',
      () async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest request) async {
          final WebSocket ws = await WebSocketTransformer.upgrade(request);
          ws.listen((dynamic raw) {
            final Map<String, dynamic> req =
                json.decode(raw.toString()) as Map<String, dynamic>;
            ws.add(
              json.encode(<String, Object>{
                'jsonrpc': '2.0',
                'id': req['id'] as Object,
                'result': <String, Object>{'chainIdentifier': 3},
              }),
            );
          });
        });

        final NodeChainProbeResult result =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:${server.port}',
            );
        expect(result, const NodeChainProbeResult.probed(3));
      },
    );

    test('returns unreachable for invalid URL scheme', () async {
      final NodeChainProbeResult result =
          await NodeUtils.probeNodeChainIdentifier('https://not-a-ws.example');
      expect(result, const NodeChainProbeResult.unreachable());
    });

    test(
      'ignores non-matching JSON-RPC notifications and resolves on id 1 reply',
      () async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest request) async {
          final WebSocket ws = await WebSocketTransformer.upgrade(request);
          ws.listen((dynamic raw) {
            final Map<String, dynamic> req =
                json.decode(raw.toString()) as Map<String, dynamic>;
            // Send an unsolicited notification and an unrelated id before id 1.
            ws
              ..add(
                json.encode(const <String, Object>{
                  'jsonrpc': '2.0',
                  'method': 'ledger.subscription',
                  'params': <String, Object>{'result': <Object>[]},
                }),
              )
              ..add(
                json.encode(const <String, Object>{
                  'jsonrpc': '2.0',
                  'id': 99,
                  'result': <String, Object>{'chainIdentifier': 999},
                }),
              )
              ..add(
                json.encode(<String, Object>{
                  'jsonrpc': '2.0',
                  'id': req['id'] as Object,
                  'result': <String, Object>{'chainIdentifier': 73404},
                }),
              );
          });
        });

        final NodeChainProbeResult result =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:${server.port}',
            );
        expect(result, const NodeChainProbeResult.probed(73404));
      },
    );

    test('closes a late-resolving probe socket after connectTimeout', () async {
      final Completer<WebSocket> connectCompleter = Completer<WebSocket>();
      final Completer<void> lateSocketClosed = Completer<void>();
      final _MockWebSocket lateSocket = _MockWebSocket();
      when(() => lateSocket.close(any(), any())).thenAnswer((_) async {
        if (!lateSocketClosed.isCompleted) {
          lateSocketClosed.complete();
        }
      });

      final NodeChainProbeResult result =
          await NodeUtils.probeNodeChainIdentifier(
            'ws://127.0.0.1:35998',
            connectTimeout: const Duration(milliseconds: 15),
            connectWebSocket: (_) => connectCompleter.future,
          );
      expect(result, const NodeChainProbeResult.unreachable());

      // Handshake completes after timeout -> probe must close the late socket.
      connectCompleter.complete(lateSocket);
      await lateSocketClosed.future.timeout(const Duration(seconds: 5));
      verify(() => lateSocket.close(any(), any())).called(1);
    });

    test('returns portOccupied when a loopback HTTP server rejects WebSocket '
        'upgrade', () async {
      final HttpServer httpServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => httpServer.close(force: true));

      httpServer.listen((HttpRequest request) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..write('not a websocket');
        unawaited(request.response.close());
      });

      final NodeChainProbeResult result =
          await NodeUtils.probeNodeChainIdentifier(
            'ws://127.0.0.1:${httpServer.port}',
          );
      expect(result.portOccupied, isTrue);
      expect(result.reachable, isFalse);
      expect(result.supported, isTrue);
    });

    test(
      'returns portOccupied when a raw loopback TCP server accepts and closes '
      'without speaking HTTP/WebSocket',
      () async {
        final ServerSocket tcpServer = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(tcpServer.close);

        tcpServer.listen((Socket client) {
          client.destroy();
        });

        final NodeChainProbeResult result =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:${tcpServer.port}',
            );
        expect(result.portOccupied, isTrue);
        expect(result.reachable, isFalse);
        expect(result.supported, isTrue);
      },
    );

    test(
      'returns portOccupied when a loopback HttpServer upgrades to WebSocket '
      'and drops/ignores RPC messages, while closed port returns unreachable',
      () async {
        final HttpServer wsServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final int serverPort = wsServer.port;
        addTearDown(() => wsServer.close(force: true));

        final List<WebSocket> openSockets = <WebSocket>[];
        wsServer.listen((HttpRequest request) async {
          final WebSocket socket = await WebSocketTransformer.upgrade(request);
          openSockets.add(socket);
          // Deliberately ignore all incoming RPC requests.
          socket.listen((_) {});
        });
        addTearDown(() async {
          for (final WebSocket s in openSockets) {
            try {
              await s.close();
            } on Object catch (_) {}
          }
        });

        final NodeChainProbeResult occupiedResult =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:$serverPort',
              responseTimeout: const Duration(milliseconds: 50),
            );
        expect(occupiedResult.portOccupied, isTrue);
        expect(occupiedResult.reachable, isFalse);
        expect(occupiedResult.supported, isTrue);

        // Once the server is shut down (ECONNREFUSED), the same probe MUST
        // return unreachable so bundled launch can proceed cleanly.
        await wsServer.close(force: true);
        final NodeChainProbeResult freeResult =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:$serverPort',
              responseTimeout: const Duration(milliseconds: 50),
            );
        expect(freeResult, const NodeChainProbeResult.unreachable());
      },
    );
  });

  group('NodeUtils.setNode per-chain config & startup safety', () {
    late SharedPrefsService? originalSharedPrefs;
    late String? originalCurrentNode;
    late bool originalEmbeddedNodeRunning;
    late int? originalEmbeddedNodeChainId;
    late int originalClientChainId;
    late Directory tempRoot;

    setUp(() async {
      originalSharedPrefs = sharedPrefsService;
      originalCurrentNode = kCurrentNode;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      originalEmbeddedNodeChainId = kEmbeddedNodeChainId;
      originalClientChainId = getChainIdentifier();
      tempRoot = await Directory.systemTemp.createTemp(
        'syrius_node_utils_set_node_',
      );
      kEmbeddedNodeRunning = false;
      kEmbeddedNodeChainId = null;
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() async {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      sharedPrefsService = originalSharedPrefs;
      kCurrentNode = originalCurrentNode;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
      kEmbeddedNodeChainId = originalEmbeddedNodeChainId;
      setChainIdentifier(chainIdentifier: originalClientChainId);
      NodeUtils.notifyNodeStateChanged();
      if (tempRoot.existsSync()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('leaves config.json uncreated for default Chain 1 before spawning '
        'embedded node and records kEmbeddedNodeChainId', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 1;
      sharedPrefsService = prefs;

      int spawns = 0;
      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        embeddedRootDir: tempRoot,
        probeNodeChainId: (_) async => const NodeChainProbeResult.unreachable(),
        establishConnection: (_) async => false,
        wakelock: fakeWakelock(),
        spawnEmbeddedNode: () async {
          spawns += 1;
        },
      );

      expect(spawns, 1);
      expect(kEmbeddedNodeRunning, isTrue);
      expect(kEmbeddedNodeChainId, 1);
      final File configFile = File(path.join(tempRoot.path, 'config.json'));
      expect(configFile.existsSync(), isFalse);

      // Closing embedded node clears kEmbeddedNodeChainId.
      await NodeUtils.closeEmbeddedNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        wakelock: fakeWakelock(),
        stopNode: () => false,
      );
      expect(kEmbeddedNodeRunning, isFalse);
      expect(kEmbeddedNodeChainId, isNull);
    });

    test('keeps the computer awake while the embedded node runs without '
        'dropping a swap that still needs it', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 1;
      sharedPrefsService = prefs;
      final List<String> calls = <String>[];
      final WakelockCoordinator wakelock = fakeWakelock(calls);

      Future<void> runNode() => NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        embeddedRootDir: tempRoot,
        probeNodeChainId: (_) async => const NodeChainProbeResult.unreachable(),
        establishConnection: (_) async => false,
        wakelock: wakelock,
        spawnEmbeddedNode: () async {},
      );
      Future<void> closeNode() => NodeUtils.closeEmbeddedNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        wakelock: wakelock,
        stopNode: () => false,
      );

      await runNode();
      await closeNode();
      await pumpEventQueue();
      expect(calls, <String>['enable', 'disable']);

      calls.clear();
      await runNode();
      wakelock.acquire(WakelockHolder.p2pSwaps);
      await closeNode();
      await pumpEventQueue();
      expect(calls, <String>['enable']);
    });

    test('does not keep the computer awake when the embedded node fails to '
        'launch', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 1;
      sharedPrefsService = prefs;
      final List<String> calls = <String>[];

      await expectLater(
        NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          establishConnection: (_) async => false,
          wakelock: fakeWakelock(calls),
          spawnEmbeddedNode: () async => throw StateError('spawn failed'),
        ),
        throwsStateError,
      );
      await pumpEventQueue();
      expect(kEmbeddedNodeRunning, isFalse);
      expect(calls, isEmpty);
    });

    test('skips launching embedded node without crashing when custom chain has '
        'no genesis.json', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 73404;
      sharedPrefsService = prefs;

      int spawns = 0;
      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        embeddedRootDir: tempRoot,
        probeNodeChainId: (_) async => const NodeChainProbeResult.unreachable(),
        establishConnection: (_) async => false,
        wakelock: fakeWakelock(),
        spawnEmbeddedNode: () async {
          spawns += 1;
        },
      );

      expect(spawns, 0);
      expect(kEmbeddedNodeRunning, isFalse);
      expect(kEmbeddedNodeChainId, isNull);
      expect(
        File(path.join(tempRoot.path, 'config.json')).existsSync(),
        isFalse,
      );
    });

    test('prepares custom chain config.json and launches when valid genesis '
        'exists on disk', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 73404;
      sharedPrefsService = prefs;

      final String genesisPath =
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          );
      writeValidGoZenonGenesisFile(genesisPath, chainId: 73404);

      int spawns = 0;
      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        embeddedRootDir: tempRoot,
        probeNodeChainId: (_) async => const NodeChainProbeResult.unreachable(),
        establishConnection: (_) async => false,
        wakelock: fakeWakelock(),
        spawnEmbeddedNode: () async {
          spawns += 1;
        },
      );

      expect(spawns, 1);
      expect(kEmbeddedNodeRunning, isTrue);
      expect(kEmbeddedNodeChainId, 73404);
      final Map<String, dynamic> decoded =
          json.decode(
                File(
                  path.join(tempRoot.path, 'config.json'),
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(
        decoded['DataPath'],
        EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot),
      );
      expect(
        decoded['GenesisFile'],
        path.normalize(File(genesisPath).resolveSymbolicLinksSync()),
      );
    });

    test(
      'waits for pending embedded node stop before preparing config or '
      'spawning, and clears kEmbeddedNodeChainId only when isolate exits',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = kEmbeddedNode;
        prefs.store[kChainIdKey] = 1;
        sharedPrefsService = prefs;

        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(stoppedController.close);

        kEmbeddedNodeRunning = true;
        kEmbeddedNodeChainId = 73404;
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => true,
          stopTimeout: const Duration(milliseconds: 15),
        );
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
        expect(kEmbeddedNodeRunning, isTrue);
        expect(kEmbeddedNodeChainId, 73404);

        int prepareCalls = 0;
        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          embeddedStopWaitTimeout: const Duration(milliseconds: 20),
          prepareConfig: (_) async => prepareCalls += 1,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          establishConnection: (_) async => false,
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );
        expect(prepareCalls, 0);
        expect(spawns, 0);
        expect(kEmbeddedNodeChainId, 73404);

        // Once isolate exit arrives, kEmbeddedNodeChainId clears and setNode
        // launches Chain 1 cleanly.
        stoppedController.add(null);
        await Future<void>.delayed(Duration.zero);
        expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(kEmbeddedNodeChainId, isNull);

        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          embeddedStopWaitTimeout: const Duration(milliseconds: 20),
          prepareConfig: (_) async => prepareCalls += 1,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          establishConnection: (_) async => false,
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );
        expect(prepareCalls, 1);
        expect(spawns, 1);
        expect(kEmbeddedNodeRunning, isTrue);
        expect(kEmbeddedNodeChainId, 1);
      },
    );

    test(
      'reuses standalone localhost node directly when probed Chain ID matches '
      'configured Chain ID without touching config.json or spawning',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = kEmbeddedNode;
        prefs.store[kChainIdKey] = 73404;
        sharedPrefsService = prefs;

        final List<String> connectedUrls = <String>[];
        int prepareCalls = 0;
        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.probed(73404),
          prepareConfig: (_) async => prepareCalls += 1,
          establishConnection: (String url) async {
            connectedUrls.add(url);
            return true;
          },
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(connectedUrls, <String>[kLocalhostDefaultNodeUrl]);
        expect(prepareCalls, 0);
        expect(spawns, 0);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(kEmbeddedNodeChainId, isNull);
        expect(
          File(path.join(tempRoot.path, 'config.json')).existsSync(),
          isFalse,
        );
      },
    );

    test('does NOT connect or spawn when standalone localhost node reports a '
        'different Chain ID or unsupported response on startup', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 73404;
      sharedPrefsService = prefs;

      for (final NodeChainProbeResult probeResult
          in const <NodeChainProbeResult>[
            NodeChainProbeResult.probed(1),
            NodeChainProbeResult.unsupported(),
            NodeChainProbeResult.portOccupied(),
          ]) {
        int establishCalls = 0;
        int prepareCalls = 0;
        int spawns = 0;

        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async => probeResult,
          prepareConfig: (_) async => prepareCalls += 1,
          establishConnection: (_) async {
            establishCalls += 1;
            return true;
          },
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(
          establishCalls,
          0,
          reason: 'Must not bind wsClient for $probeResult',
        );
        expect(prepareCalls, 0);
        expect(spawns, 0);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(kEmbeddedNodeChainId, isNull);
      }
    });

    test(
      'setNode falls through to bundled launch when live dial after matching '
      'probe fails and re-probe shows localhost is now clear',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = kEmbeddedNode;
        prefs.store[kChainIdKey] = 1;
        sharedPrefsService = prefs;

        int probeCalls = 0;
        int prepareCalls = 0;
        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async {
            probeCalls += 1;
            return probeCalls == 1
                ? const NodeChainProbeResult.probed(1)
                : const NodeChainProbeResult.unreachable();
          },
          establishConnection: (_) async => false,
          prepareConfig: (_) async => prepareCalls += 1,
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(probeCalls, 2);
        expect(prepareCalls, 1);
        expect(spawns, 1);
        expect(kEmbeddedNodeRunning, isTrue);
        expect(kEmbeddedNodeChainId, 1);
      },
    );

    test('setNode stays disconnected without spawning when live dial after '
        'matching probe fails and re-probe shows localhost occupied or '
        'on another chain', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kEmbeddedNode;
      prefs.store[kChainIdKey] = 1;
      sharedPrefsService = prefs;

      for (final NodeChainProbeResult reprobeResult
          in const <NodeChainProbeResult>[
            NodeChainProbeResult.portOccupied(),
            NodeChainProbeResult.unsupported(),
            NodeChainProbeResult.probed(73404),
            NodeChainProbeResult.probed(1),
          ]) {
        int probeCalls = 0;
        int prepareCalls = 0;
        int spawns = 0;

        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async {
            probeCalls += 1;
            return probeCalls == 1
                ? const NodeChainProbeResult.probed(1)
                : reprobeResult;
          },
          establishConnection: (_) async => false,
          prepareConfig: (_) async => prepareCalls += 1,
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(probeCalls, 2);
        expect(prepareCalls, 0, reason: 'reprobe=$reprobeResult');
        expect(spawns, 0, reason: 'reprobe=$reprobeResult');
        expect(kEmbeddedNodeRunning, isFalse);
        expect(kEmbeddedNodeChainId, isNull);
      }
    });

    test(
      'initWebSocketClient refuses to connect to a mismatched standalone '
      'localhost node or foreign port listener unless explicitly accepted',
      () async {
        final Zenon? originalZenon = zenon;
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        addTearDown(() => zenon = originalZenon);

        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(
          () => mockWs.addOnConnectionEstablishedCallback(any()),
        ).thenReturn(null);
        when(mockWs.stop).thenReturn(null);
        when(mockWs.status).thenReturn(WebsocketStatus.stopped);
        when(mockWs.isClosed).thenReturn(true);
        when(
          () => mockWs.initialize(any(), retry: false),
        ).thenAnswer((_) async => true);

        zenon = mockZenon;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kChainIdKey] = 73404;
        sharedPrefsService = prefs;
        setChainIdentifier(chainIdentifier: 73404);
        kCurrentNode = kEmbeddedNode;
        kEmbeddedNodeRunning = false;

        // 1. Wrong-chain standalone localhost -> refused without dialing.
        await NodeUtils.initWebSocketClient(
          probeNodeChainId: (_) async => const NodeChainProbeResult.probed(1),
        );
        verifyNever(() => mockWs.initialize(any(), retry: false));
        expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);

        // 2. Foreign HTTP/TCP listener -> refused without dialing.
        await NodeUtils.initWebSocketClient(
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.portOccupied(),
        );
        verifyNever(() => mockWs.initialize(any(), retry: false));
        expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);

        // 3. Matching chain -> dials normally.
        await NodeUtils.initWebSocketClient(
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.probed(73404),
        );
        verify(
          () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
        ).called(1);

        // 4. Explicitly accepted mismatch -> dials normally.
        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          1,
          clientChainId: 73404,
          prefs: prefs,
        );
        await NodeUtils.initWebSocketClient(
          probeNodeChainId: (_) async => const NodeChainProbeResult.probed(1),
        );
        verify(
          () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
        ).called(1);
      },
    );

    test(
      'persists standalone localhost mismatch consent across simulated restart '
      'strictly for the exact (endpoint, nodeChainId, clientChainId) tuple',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = kEmbeddedNode;
        prefs.store[kChainIdKey] = 73404;
        sharedPrefsService = prefs;
        setChainIdentifier(chainIdentifier: 73404);

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          1,
          clientChainId: 73404,
          prefs: prefs,
        );
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            1,
            clientChainId: 73404,
            prefs: prefs,
          ),
          isTrue,
        );

        // Simulate full app restart by clearing ONLY the in-memory cache while
        // keeping SharedPrefsService intact.
        NodeUtils.clearInMemoryStandaloneLocalhostConsentForTesting();
        expect(NodeUtils.acceptedStandaloneLocalhostChainId, isNull);

        // Exact tuple matches across restart!
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            1,
            clientChainId: 73404,
            prefs: prefs,
          ),
          isTrue,
        );
        // Different node chain ID, changed client chain ID, or non-localhost
        // endpoint MUST still be refused!
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            99,
            clientChainId: 73404,
            prefs: prefs,
          ),
          isFalse,
        );
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            1,
            clientChainId: 3,
            prefs: prefs,
          ),
          isFalse,
        );
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            1,
            endpoint: 'wss://remote.example:35998',
            clientChainId: 73404,
            prefs: prefs,
          ),
          isFalse,
        );

        // Startup setNode reconnects to the accepted standalone Chain 1 node
        // after restart without spawning bundled libznn.
        final List<String> established = <String>[];
        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async => const NodeChainProbeResult.probed(1),
          establishConnection: (String url) async {
            established.add(url);
            return true;
          },
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );
        expect(established, <String>[kLocalhostDefaultNodeUrl]);
        expect(spawns, 0);

        // Switching to a remote node clears persisted consent too!
        NodeUtils.setCurrentNode('wss://remote.example:35998');
        await Future<void>.delayed(Duration.zero);
        NodeUtils.clearInMemoryStandaloneLocalhostConsentForTesting();
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            1,
            clientChainId: 73404,
            prefs: prefs,
          ),
          isFalse,
        );
      },
    );

    test('initWebSocketClient and background retry discard stale blocked '
        'localhost probe after switching to a remote node without calling '
        'stopWebSocketClient', () async {
      final Zenon? originalZenon = zenon;
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      addTearDown(() => zenon = originalZenon);

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.isClosed).thenReturn(true);
      when(
        () => mockWs.initialize(any(), retry: false),
      ).thenAnswer((_) async => false);

      zenon = mockZenon;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kChainIdKey] = 73404;
      sharedPrefsService = prefs;
      setChainIdentifier(chainIdentifier: 73404);
      kCurrentNode = kEmbeddedNode;
      kEmbeddedNodeRunning = false;

      // 1. In-flight initWebSocketClient probe completes as blocked AFTER
      //    switching to a remote node -> MUST NOT call mockWs.stop()!
      final Completer<NodeChainProbeResult> initProbe =
          Completer<NodeChainProbeResult>();
      final Future<void> initFuture = NodeUtils.initWebSocketClient(
        probeNodeChainId: (_) => initProbe.future,
      );
      await Future<void>.delayed(Duration.zero);

      NodeUtils.setCurrentNode('wss://remote.example:35998');
      initProbe.complete(const NodeChainProbeResult.portOccupied());
      await initFuture;
      verifyNever(mockWs.stop);

      // 2. In-flight background retry probe completes as blocked AFTER
      //    switching to a remote node -> MUST NOT call mockWs.stop()!
      kCurrentNode = kEmbeddedNode;
      NodeUtils.wsRetryDelay = const Duration(milliseconds: 10);
      int retryProbeCalls = 0;
      final Completer<NodeChainProbeResult> retryProbe =
          Completer<NodeChainProbeResult>();
      NodeUtils.debugLocalhostProbeForTesting = (_) {
        retryProbeCalls += 1;
        if (retryProbeCalls == 1) {
          return Future<NodeChainProbeResult>.value(
            const NodeChainProbeResult.unreachable(),
          );
        }
        return retryProbe.future;
      };

      await NodeUtils.initWebSocketClient();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(retryProbeCalls, 2);

      NodeUtils.setCurrentNode('wss://remote.example:35998');
      retryProbe.complete(const NodeChainProbeResult.portOccupied());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(mockWs.stop);
    });

    test(
      'setNode continues embedded node startup with in-memory consent '
      'invalidated if clearing persisted standalone localhost consent throws',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = kEmbeddedNode;
        prefs.store[kChainIdKey] = 1;
        sharedPrefsService = prefs;
        setChainIdentifier();

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
          prefs: prefs,
        );
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            73404,
            clientChainId: 1,
            prefs: prefs,
          ),
          isTrue,
        );

        prefs.onPut = (String key, dynamic value) async {
          if (key == kAcceptedStandaloneLocalhostChainConsentKey) {
            throw StateError('prefs write failed');
          }
        };
        addTearDown(() async {
          prefs.onPut = null;
          await NodeUtils.clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
        });

        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(spawns, 1);
        expect(kEmbeddedNodeRunning, isTrue);
        expect(kEmbeddedNodeChainId, 1);
        expect(NodeUtils.acceptedStandaloneLocalhostChainId, isNull);
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            73404,
            clientChainId: 1,
            prefs: prefs,
          ),
          isFalse,
        );
      },
    );
  });

  group('Remote plaintext ws:// enforcement & startup migration', () {
    late Zenon? originalZenon;
    late SharedPrefsService? originalSharedPrefs;
    late String? originalCurrentNode;
    late bool originalEmbeddedNodeRunning;
    late int? originalEmbeddedNodeChainId;
    late List<String> originalDefaultNodes;
    late List<String> originalDbNodes;
    late List<String> originalCommunityNodes;

    setUpAll(() {
      registerFallbackValue(_FakeWalletNotification());
    });

    setUp(() async {
      originalZenon = zenon;
      originalSharedPrefs = sharedPrefsService;
      originalCurrentNode = kCurrentNode;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      originalEmbeddedNodeChainId = kEmbeddedNodeChainId;
      originalDefaultNodes = List<String>.of(kDefaultNodes);
      originalDbNodes = List<String>.of(kDbNodes);
      originalCommunityNodes = List<String>.of(kDefaultCommunityNodes);
      kEmbeddedNodeRunning = false;
      kEmbeddedNodeChainId = null;
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() async {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      sharedPrefsService = originalSharedPrefs;
      kCurrentNode = originalCurrentNode;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
      kEmbeddedNodeChainId = originalEmbeddedNodeChainId;
      kDefaultNodes = originalDefaultNodes;
      kDbNodes = originalDbNodes;
      kDefaultCommunityNodes = originalCommunityNodes;
      if (sl.isRegistered<NotificationsBloc>()) {
        await sl.unregister<NotificationsBloc>();
      }
    });

    test('establishConnectionToNode throws LocalizedSyriusException on remote '
        'ws:// and mobile loopback ws:// without dialing wsClient', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      zenon = mockZenon;

      await expectLater(
        () => NodeUtils.establishConnectionToNode(
          'ws://1.2.3.4:35998',
          capabilities: const RuntimePlatformCapabilities.macOS(),
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.remoteNodeRequiresWss,
          ),
        ),
      );

      await expectLater(
        () => NodeUtils.establishConnectionToNode(
          'ws://127.0.0.1:35998',
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.remoteNodeRequiresWss,
          ),
        ),
      );

      verifyNever(() => mockWs.initialize(any(), retry: any(named: 'retry')));
      verifyNever(mockWs.stop);
    });

    test(
      'initWebSocketClient refuses to dial or schedule retries for remote ws://',
      () async {
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(mockWs.status).thenReturn(WebsocketStatus.stopped);
        when(mockWs.stop).thenReturn(null);
        zenon = mockZenon;
        kCurrentNode = 'ws://1.2.3.4:35998';
        NodeUtils.wsRetryDelay = const Duration(milliseconds: 10);

        await NodeUtils.initWebSocketClient(
          capabilities: const RuntimePlatformCapabilities.macOS(),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        verifyNever(() => mockWs.initialize(any(), retry: any(named: 'retry')));
      },
    );

    test(
      'probeNodeChainIdentifier rejects remote plaintext ws:// without dialing',
      () async {
        int dialAttempts = 0;
        final NodeChainProbeResult result =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://1.2.3.4:35998',
              capabilities: const RuntimePlatformCapabilities.macOS(),
              connectWebSocket: (String _) async {
                dialAttempts += 1;
                return _MockWebSocket();
              },
            );

        expect(result, const NodeChainProbeResult.unreachable());
        expect(dialAttempts, 0);
      },
    );

    test(
      'setNode on desktop migrates saved remote ws:// to Embedded Node, '
      'persists replacement, notifies user, and starts embedded node',
      () async {
        final Directory tempRoot = await Directory.systemTemp.createTemp(
          'syrius_wss_migration_desktop_',
        );
        addTearDown(() async {
          if (tempRoot.existsSync()) {
            await tempRoot.delete(recursive: true);
          }
        });

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] = 'ws://1.2.3.4:35998';
        prefs.store[kChainIdKey] = 1;
        sharedPrefsService = prefs;

        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        final List<WalletNotification> emitted = <WalletNotification>[];
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          final WalletNotification? n =
              inv.positionalArguments.first as WalletNotification?;
          if (n != null) {
            emitted.add(n);
          }
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);

        int spawns = 0;
        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async => spawns += 1,
        );

        expect(kCurrentNode, kEmbeddedNode);
        expect(prefs.store[kSelectedNodeKey], kEmbeddedNode);
        expect(spawns, 1);
        expect(emitted.length, 1);
        expect(emitted.single.details, contains('ws://1.2.3.4:35998'));
        expect(emitted.single.details, contains(kEmbeddedNode));
      },
    );

    test('setNode on desktop preserves saved loopback ws://127.0.0.1:35998 '
        'without notification', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = kLocalhostDefaultNodeUrl;
      sharedPrefsService = prefs;

      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      when(
        () => mockNotifications.addNotification(any()),
      ).thenAnswer((_) async {});
      sl.registerSingleton<NotificationsBloc>(mockNotifications);

      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
      );

      expect(kCurrentNode, kLocalhostDefaultNodeUrl);
      expect(prefs.store[kSelectedNodeKey], kLocalhostDefaultNodeUrl);
      verifyNever(() => mockNotifications.addNotification(any()));
    });

    test('setNode on mobile migrates saved remote ws:// to a wss:// community '
        'node, persists it, and notifies user', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = 'ws://1.2.3.4:35998';
      sharedPrefsService = prefs;

      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      final List<WalletNotification> emitted = <WalletNotification>[];
      when(() => mockNotifications.addNotification(any())).thenAnswer((
        Invocation inv,
      ) async {
        final WalletNotification? n =
            inv.positionalArguments.first as WalletNotification?;
        if (n != null) {
          emitted.add(n);
        }
      });
      sl.registerSingleton<NotificationsBloc>(mockNotifications);

      const List<String> community = <String>[
        'wss://community-a.zenon.example:35998',
      ];
      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.ios(),
        communityNodes: community,
      );

      expect(kCurrentNode, 'wss://community-a.zenon.example:35998');
      expect(
        prefs.store[kSelectedNodeKey],
        'wss://community-a.zenon.example:35998',
      );
      expect(emitted.length, 1);
      expect(emitted.single.details, contains('ws://1.2.3.4:35998'));
      expect(
        emitted.single.details,
        contains('wss://community-a.zenon.example:35998'),
      );
    });

    test('ensureSelectedNodeStarted migrates disallowed persisted ws:// node, '
        'notifies user, and invokes startNode on desktop', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      prefs.store[kSelectedNodeKey] = 'ws://1.2.3.4:35998';
      sharedPrefsService = prefs;
      kCurrentNode = 'ws://1.2.3.4:35998';

      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      final List<WalletNotification> emitted = <WalletNotification>[];
      when(() => mockNotifications.addNotification(any())).thenAnswer((
        Invocation inv,
      ) async {
        final WalletNotification? n =
            inv.positionalArguments.first as WalletNotification?;
        if (n != null) {
          emitted.add(n);
        }
      });
      sl.registerSingleton<NotificationsBloc>(mockNotifications);

      int startCalls = 0;
      await NodeUtils.ensureSelectedNodeStarted(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        startNode: () async => startCalls += 1,
      );

      expect(kCurrentNode, kEmbeddedNode);
      expect(prefs.store[kSelectedNodeKey], kEmbeddedNode);
      expect(startCalls, 1);
      expect(emitted.length, 1);
      expect(emitted.single.details, contains('ws://1.2.3.4:35998'));
    });

    test('loadDbNodes prunes persisted remote ws:// entries from Hive and '
        'excludes disallowed kCurrentNode from kDefaultNodes', () async {
      final Directory hiveDir = await Directory.systemTemp.createTemp(
        'syrius_load_db_nodes_',
      );
      Hive.init(hiveDir.path);
      addTearDown(() async {
        if (Hive.isBoxOpen(kNodesBox)) {
          await Hive.box<String>(kNodesBox).close();
        }
        await Hive.close();
        if (hiveDir.existsSync()) {
          await hiveDir.delete(recursive: true);
        }
      });

      final Box<String> box = await Hive.openBox<String>(kNodesBox);
      await box.addAll(<String>[
        'ws://1.2.3.4:35998',
        'ws://192.168.1.10:35998',
        'ws://127.0.0.1:35998',
        'wss://custom.zenon.example:35998',
      ]);
      kCurrentNode = 'ws://1.2.3.4:35998';
      kDefaultNodes = <String>[kEmbeddedNode];

      await NodeUtils.loadDbNodes(
        capabilities: const RuntimePlatformCapabilities.macOS(),
      );

      expect(box.values.toList(), <String>[
        'ws://127.0.0.1:35998',
        'wss://custom.zenon.example:35998',
      ]);
      expect(kDbNodes, <String>[
        'ws://127.0.0.1:35998',
        'wss://custom.zenon.example:35998',
      ]);
      expect(kDefaultNodes, isNot(contains('ws://1.2.3.4:35998')));

      // On mobile, loopback ws:// is also hidden from kDbNodes.
      await NodeUtils.loadDbNodes(
        capabilities: const RuntimePlatformCapabilities.ios(),
      );
      expect(kDbNodes, <String>['wss://custom.zenon.example:35998']);
    });

    test(
      'setNode strips credentials from logs and notifications and reports '
      'invalid format instead of missing wss:// for authenticated wss:// URLs',
      () async {
        final Directory tempRoot = await Directory.systemTemp.createTemp(
          'syrius_userinfo_migration_desktop_',
        );
        addTearDown(() async {
          if (tempRoot.existsSync()) {
            await tempRoot.delete(recursive: true);
          }
        });

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] =
            'wss://alice:supersecret-token@node.example.com:35998';
        prefs.store[kChainIdKey] = 1;
        sharedPrefsService = prefs;

        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        final List<WalletNotification> emitted = <WalletNotification>[];
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          final WalletNotification? n =
              inv.positionalArguments.first as WalletNotification?;
          if (n != null) {
            emitted.add(n);
          }
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);

        final List<String> logMessages = <String>[];
        final StreamSubscription<LogRecord> logSub = Logger('NodeUtils')
            .onRecord
            .listen((LogRecord record) => logMessages.add(record.message));
        addTearDown(logSub.cancel);

        await NodeUtils.setNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          embeddedRootDir: tempRoot,
          probeNodeChainId: (_) async =>
              const NodeChainProbeResult.unreachable(),
          wakelock: fakeWakelock(),
          spawnEmbeddedNode: () async {},
        );

        expect(kCurrentNode, kEmbeddedNode);
        expect(prefs.store[kSelectedNodeKey], kEmbeddedNode);
        expect(emitted, hasLength(1));
        final String details = emitted.single.details!;
        expect(details, contains('wss://node.example.com:35998'));
        expect(details, contains(kEmbeddedNode));
        expect(details, isNot(contains('alice')));
        expect(details, isNot(contains('supersecret-token')));
        expect(
          details,
          isNot(contains('Remote nodes must use encrypted wss://')),
        );
        expect(details, contains('without credentials or paths'));

        final String combinedLogs = logMessages.join('\n');
        expect(combinedLogs, contains('wss://node.example.com:35998'));
        expect(combinedLogs, isNot(contains('alice')));
        expect(combinedLogs, isNot(contains('supersecret-token')));
        expect(
          combinedLogs,
          isNot(contains('remote nodes must use encrypted wss://')),
        );
      },
    );

    test(
      'ensureSelectedNodeStarted and initWebSocketClient strip credentials '
      'from logs and notifications for legacy authenticated node URLs',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kSelectedNodeKey] =
            'ws://proxyuser:secret123@1.2.3.4:35998';
        sharedPrefsService = prefs;
        kCurrentNode = 'ws://proxyuser:secret123@1.2.3.4:35998';

        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        final List<WalletNotification> emitted = <WalletNotification>[];
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          final WalletNotification? n =
              inv.positionalArguments.first as WalletNotification?;
          if (n != null) {
            emitted.add(n);
          }
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);

        final List<String> logMessages = <String>[];
        final StreamSubscription<LogRecord> logSub = Logger('NodeUtils')
            .onRecord
            .listen((LogRecord record) => logMessages.add(record.message));
        addTearDown(logSub.cancel);

        await NodeUtils.ensureSelectedNodeStarted(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          startNode: () async {},
        );

        expect(emitted, hasLength(1));
        expect(emitted.single.details, contains('ws://1.2.3.4:35998'));
        expect(emitted.single.details, isNot(contains('proxyuser')));
        expect(emitted.single.details, isNot(contains('secret123')));
        expect(
          emitted.single.details,
          contains('without credentials or paths'),
        );

        // Also verify initWebSocketClient refusal log strips userinfo.
        logMessages.clear();
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(mockWs.status).thenReturn(WebsocketStatus.stopped);
        when(mockWs.stop).thenReturn(null);
        zenon = mockZenon;
        kCurrentNode = 'wss://bob:topsecret@node.example.com:35998';

        await NodeUtils.initWebSocketClient(
          capabilities: const RuntimePlatformCapabilities.macOS(),
        );

        final String refusalLogs = logMessages.join('\n');
        expect(refusalLogs, contains('wss://node.example.com:35998'));
        expect(refusalLogs, isNot(contains('bob')));
        expect(refusalLogs, isNot(contains('topsecret')));
        verifyNever(() => mockWs.initialize(any(), retry: any(named: 'retry')));
      },
    );
  });

  group('Stage 6 embedded backoff, ECONNREFUSED short-circuit & auto-receive '
      'gate', () {
    late bool originalEmbeddedRunning;
    late SharedPrefsService? originalSharedPrefs;
    late Zenon? originalZenon;
    late List<String?> originalAddresses;

    setUp(() {
      originalEmbeddedRunning = kEmbeddedNodeRunning;
      originalSharedPrefs = sharedPrefsService;
      originalZenon = zenon;
      originalAddresses = List<String?>.of(kDefaultAddressList);
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      kEmbeddedNodeRunning = originalEmbeddedRunning;
      sharedPrefsService = originalSharedPrefs;
      zenon = originalZenon;
      kDefaultAddressList = originalAddresses;
    });

    test('uses fast exponential WS retry backoff when kEmbeddedNodeRunning is '
        'true and steady 5s delay otherwise', () {
      kEmbeddedNodeRunning = true;
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(0),
        const Duration(milliseconds: 200),
      );
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(1),
        const Duration(milliseconds: 500),
      );
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(2),
        const Duration(seconds: 1),
      );
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(3),
        const Duration(seconds: 2),
      );
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(4),
        const Duration(seconds: 5),
      );
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(10),
        const Duration(seconds: 5),
      );

      kEmbeddedNodeRunning = false;
      expect(
        NodeUtils.nextWebSocketRetryDelayForTesting(0),
        const Duration(seconds: 5),
      );
    });

    test('probeNodeChainIdentifier short-circuits TCP probe on explicit '
        'ECONNREFUSED without weakening non-refusal checks', () async {
      for (final int code in const <int>[61, 111, 10061]) {
        int tcpProbes = 0;
        final NodeChainProbeResult result =
            await NodeUtils.probeNodeChainIdentifier(
              'ws://127.0.0.1:35998',
              capabilities: const RuntimePlatformCapabilities.macOS(),
              connectWebSocket: (_) async => throw SocketException(
                'Connection refused',
                osError: OSError('Connection refused', code),
              ),
              probeTcpPort: (String _, int _) async {
                tcpProbes += 1;
                return true;
              },
            );
        expect(result, const NodeChainProbeResult.unreachable());
        expect(tcpProbes, 0);
      }

      // Non-ECONNREFUSED socket errors still probe TCP port to detect
      // foreign listeners (e.g. raw TCP server resetting connection).
      int tcpProbesOnReset = 0;
      final NodeChainProbeResult resetResult =
          await NodeUtils.probeNodeChainIdentifier(
            'ws://127.0.0.1:35998',
            capabilities: const RuntimePlatformCapabilities.macOS(),
            connectWebSocket: (_) async => throw const SocketException(
              'Connection reset by peer',
              osError: OSError('Connection reset', 54),
            ),
            probeTcpPort: (String _, int _) async {
              tcpProbesOnReset += 1;
              return true;
            },
          );
      expect(resetResult.portOccupied, isTrue);
      expect(tcpProbesOnReset, 1);
    });

    test(
      'getUnreceivedTransactions skips RPC sweep when auto-receive is disabled',
      () async {
        final _MockZenon mockZenon = _MockZenon();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        zenon = mockZenon;
        kDefaultAddressList = <String?>[
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        ];
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kAutoReceiveKey] = false;
        sharedPrefsService = prefs;

        await NodeUtils.getUnreceivedTransactions();
        verifyNever(() => mockLedger.getUnreceivedBlocksByAddress(any()));
      },
    );

    test(
      'WebSocket connect invalidates RPC cache, attaches momentum listener '
      'before sweep, and invalidates cache on the first momentum (height 0->N)',
      () async {
        final Zenon realZenon = Zenon();
        final WsClient originalWs = realZenon.wsClient;
        final _MockWsClient fakeWs = _MockWsClient();
        final StreamController<Map<String, dynamic>?> broadcaster =
            StreamController<Map<String, dynamic>?>.broadcast();
        void Function(Stream<Map<String, dynamic>?>)? registeredCallback;

        when(() => fakeWs.url).thenReturn('wss://node.example:35998');
        when(fakeWs.status).thenReturn(WebsocketStatus.running);
        when(() => fakeWs.addOnConnectionEstablishedCallback(any())).thenAnswer(
          (Invocation invocation) {
            registeredCallback =
                invocation.positionalArguments.single
                    as void Function(Stream<Map<String, dynamic>?>);
          },
        );

        final Completer<dynamic> sweepGate = Completer<dynamic>();
        bool listenerActiveDuringSweep = false;
        when(() => fakeWs.sendRequest(any(), any())).thenAnswer((
          Invocation invocation,
        ) {
          final String method = invocation.positionalArguments[0] as String;
          if (method == 'ledger.getFrontierMomentum') {
            return Future<dynamic>.value(<String, dynamic>{
              'version': 1,
              'chainIdentifier': 1,
              'hash': emptyHash.toString(),
              'previousHash': emptyHash.toString(),
              'height': 10,
              'timestamp': 1700000000,
              'data': '',
              'content': const <dynamic>[],
              'changesHash': emptyHash.toString(),
              'publicKey': null,
              'signature': null,
              'producer': emptyAddress.toString(),
            });
          }
          if (method == 'ledger.subscribe') {
            return Future<dynamic>.value('sub-id');
          }
          if (method == 'ledger.getUnreceivedBlocksByAddress') {
            listenerActiveDuringSweep = broadcaster.hasListener;
            return sweepGate.future;
          }
          return Future<dynamic>.value(<String, dynamic>{'state': 2});
        });

        realZenon.wsClient = fakeWs;
        realZenon.ledger.setClient(fakeWs);
        realZenon.stats.setClient(fakeWs);
        realZenon.embedded.setClient(fakeWs);
        realZenon.subscribe.setClient(fakeWs);
        zenon = realZenon;

        addTearDown(() async {
          await broadcaster.close();
          realZenon.wsClient = originalWs;
          realZenon.ledger.setClient(originalWs);
          realZenon.stats.setClient(originalWs);
          realZenon.embedded.setClient(originalWs);
          realZenon.subscribe.setClient(originalWs);
        });

        kWalletInitCompleted = true;
        kCurrentNode = 'wss://node.example:35998';
        kDefaultAddressList = <String?>[
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        ];
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kAutoReceiveKey] = true;
        sharedPrefsService = prefs;

        await NodeUtils.addOnWebSocketConnectedCallback();
        final CoalescingRpcClient? coalescing = activeCoalescingRpcClient(
          realZenon,
        );
        expect(coalescing, isNotNull);

        // Seed cache before WS connect callback fires.
        await coalescing!.sendRequest('stats.networkInfo', const <dynamic>[]);
        expect(coalescing.cacheSize, 1);

        int nodeConnectedEvents = 0;
        final StreamSubscription<void> nodeConnected = NodeUtils
            .nodeConnectedStream
            .listen((_) => nodeConnectedEvents++);
        addTearDown(nodeConnected.cancel);

        // Trigger WS connected callback (mirrors SDK auto-reconnect).
        expect(registeredCallback, isNotNull);
        registeredCallback!(broadcaster.stream);
        await Future<void>.delayed(Duration.zero);

        // 1. Cache was invalidated at start of _handleWebSocketConnected.
        expect(coalescing.cacheSize, 0);
        // 2. Momentum/account-block listener was attached BEFORE sweep ran.
        expect(listenerActiveDuringSweep, isTrue);
        // Failed requests can be retried without waiting for the sweep.
        expect(nodeConnectedEvents, 1);

        sweepGate.complete(<String, dynamic>{
          'count': 0,
          'list': const <dynamic>[],
          'more': false,
        });
        await Future<void>.delayed(Duration.zero);

        // 3. First momentum event (_kHeight == 0 -> 11) invalidates cache.
        await coalescing.sendRequest('stats.networkInfo', const <dynamic>[]);
        expect(coalescing.cacheSize, greaterThanOrEqualTo(1));
        broadcaster.add(<String, dynamic>{
          'method': 'ledger.subscription',
          'params': <String, dynamic>{
            'result': <Map<String, dynamic>>[
              <String, dynamic>{'height': 11},
            ],
          },
        });
        await Future<void>.delayed(Duration.zero);
        expect(coalescing.cacheSize, 0);
      },
    );
  });
}
