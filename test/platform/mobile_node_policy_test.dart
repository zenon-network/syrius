import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/repository/node_management_repository.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/view/mobile_create_wallet/mobile_auto_node_connector.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

void main() {
  group('Mobile node defaults and embedded node gating', () {
    late List<String> previousDefaultNodes;
    late List<String> previousCommunityNodes;
    late List<String> previousDbNodes;
    late String? previousCurrentNode;
    late SharedPrefsService? previousSharedPrefs;
    late PlatformCapabilities? previousCapabilities;

    setUp(() async {
      previousDefaultNodes = List<String>.of(kDefaultNodes);
      previousCommunityNodes = List<String>.of(kDefaultCommunityNodes);
      previousDbNodes = List<String>.of(kDbNodes);
      previousCurrentNode = kCurrentNode;
      previousSharedPrefs = sharedPrefsService;
      previousCapabilities = sl.isRegistered<PlatformCapabilities>()
          ? sl<PlatformCapabilities>()
          : null;
      if (previousCapabilities != null) {
        await sl.unregister<PlatformCapabilities>();
      }
    });

    tearDown(() async {
      kDefaultNodes = previousDefaultNodes;
      kDefaultCommunityNodes = previousCommunityNodes;
      kDbNodes = previousDbNodes;
      kCurrentNode = previousCurrentNode;
      sharedPrefsService = previousSharedPrefs;
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      if (previousCapabilities != null) {
        sl.registerSingleton<PlatformCapabilities>(previousCapabilities!);
      }
    });

    test('excludes Embedded Node and localhost from mobile defaults', () {
      kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];

      final List<String> mobileDefaults = NodeUtils.defaultNodesForPlatform(
        capabilities: const RuntimePlatformCapabilities.android(),
      );
      final List<String> desktopDefaults = NodeUtils.defaultNodesForPlatform(
        capabilities: const RuntimePlatformCapabilities.macOS(),
      );

      expect(mobileDefaults, isNot(contains(kEmbeddedNode)));
      expect(mobileDefaults, isNot(contains(kLocalhostDefaultNodeUrl)));
      expect(desktopDefaults, contains(kEmbeddedNode));
    });

    test('prefers wss:// community nodes on mobile first run', () {
      const List<String> community = <String>[
        'ws://insecure.zenon.example:35998',
        'wss://node1.zenon.example:35998',
        'wss://node2.zenon.example:35998',
      ];

      final String? selected = NodeUtils.resolveDefaultNode(
        capabilities: const RuntimePlatformCapabilities.ios(),
        communityNodes: community,
        random: Random(42),
      );

      expect(selected, isNotNull);
      expect(selected, startsWith('wss://'));
      expect(selected, isNot(kEmbeddedNode));
    });

    test('NodeUtils.setNode replaces null or embedded pref with wss node on '
        'mobile without spawning embedded node', () async {
      final _MockSharedPrefsService prefs = _MockSharedPrefsService();
      when(() => prefs.get(kSelectedNodeKey)).thenReturn(kEmbeddedNode);
      when(
        () => prefs.put(kSelectedNodeKey, any<Object?>()),
      ).thenAnswer((_) async {});
      sharedPrefsService = prefs;

      const List<String> community = <String>[
        'wss://community-a.zenon.example:35998',
        'wss://community-b.zenon.example:35998',
      ];

      await NodeUtils.setNode(
        capabilities: const RuntimePlatformCapabilities.android(),
        communityNodes: community,
        random: Random(7),
      );

      expect(kCurrentNode, isIn(community));
      expect(kEmbeddedNodeRunning, isFalse);
      verify(() => prefs.put(kSelectedNodeKey, kCurrentNode)).called(1);
    });

    test('DefaultNodeManagementRepository hides and rejects Embedded Node on '
        'mobile', () async {
      kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
      kDefaultCommunityNodes = <String>['wss://community.zenon.example:35998'];
      kDbNodes = <String>['wss://custom.zenon.example:35998'];
      kCurrentNode = null;

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.ios(),
          );

      final List<String> available = repository.getAvailableNodes();
      expect(available, isNot(contains(kEmbeddedNode)));
      expect(available, isNot(contains(kLocalhostDefaultNodeUrl)));
      expect(available, contains('wss://community.zenon.example:35998'));
      expect(available, contains('wss://custom.zenon.example:35998'));
      expect(
        repository.getCurrentNode(fallback: kEmbeddedNode),
        'wss://community.zenon.example:35998',
      );

      await expectLater(
        () => repository.connectToNode(kEmbeddedNode),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeNotSupportedOnMobile,
          ),
        ),
      );
    });

    test('EmbeddedNode refuses initialization and execution on mobile', () {
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.android(),
      );

      expect(EmbeddedNode.initializeNodeLib, throwsA(isA<UnsupportedError>()));
      expect(
        () => EmbeddedNode.runNode(<String>['']),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test(
      'addOnWebSocketConnectedCallback is idempotent and '
      'reconnectWebSocketIfNeeded tracks explicit in-flight state rather than '
      'assuming WebsocketStatus.connecting implies an active retry loop',
      () async {
        final Zenon? previousZenon = zenon;
        addTearDown(() {
          zenon = previousZenon;
          NodeUtils.resetWebSocketCallbackRegistrationForTesting();
        });
        NodeUtils.resetWebSocketCallbackRegistrationForTesting();

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        int callbackRegistrations = 0;
        when(
          () => mockWsClient.addOnConnectionEstablishedCallback(any()),
        ).thenAnswer((_) {
          callbackRegistrations += 1;
        });

        zenon = mockZenon;
        kCurrentNode = 'wss://my.hc1node.com:35998';

        // Registering repeatedly on the same WsClient only attaches once.
        await NodeUtils.addOnWebSocketConnectedCallback();
        await NodeUtils.addOnWebSocketConnectedCallback();
        await NodeUtils.addOnWebSocketConnectedCallback();
        expect(callbackRegistrations, 1);

        int reconnectCalls = 0;
        Future<void> fakeInit() async {
          reconnectCalls += 1;
        }

        // Stale WebsocketStatus.connecting (e.g. after a failed non-retrying
        // probe) with no explicit reconnect/retry in flight MUST still
        // reconnect.
        when(mockWsClient.status).thenReturn(WebsocketStatus.connecting);
        when(mockWsClient.isClosed).thenReturn(true);
        await NodeUtils.reconnectWebSocketIfNeeded(initClient: fakeInit);
        expect(reconnectCalls, 1);

        // Concurrent caller while a reconnect is explicitly in flight is
        // skipped until the in-flight reconnect settles.
        final Completer<void> inflightCompleter = Completer<void>();
        final Future<void> firstReconnect =
            NodeUtils.reconnectWebSocketIfNeeded(
              initClient: () async {
                reconnectCalls += 1;
                await inflightCompleter.future;
              },
            );
        await Future<void>.delayed(Duration.zero);
        await NodeUtils.reconnectWebSocketIfNeeded(initClient: fakeInit);
        expect(reconnectCalls, 2);
        inflightCompleter.complete();
        await firstReconnect;

        // Skip when running and open.
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        when(mockWsClient.isClosed).thenReturn(false);
        await NodeUtils.reconnectWebSocketIfNeeded(initClient: fakeInit);
        expect(reconnectCalls, 2);

        // Reconnect when stopped or running-but-closed.
        when(mockWsClient.status).thenReturn(WebsocketStatus.stopped);
        when(mockWsClient.isClosed).thenReturn(true);
        await NodeUtils.reconnectWebSocketIfNeeded(initClient: fakeInit);
        expect(reconnectCalls, 3);

        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        when(mockWsClient.isClosed).thenReturn(true);
        await NodeUtils.reconnectWebSocketIfNeeded(initClient: fakeInit);
        expect(reconnectCalls, 4);
      },
    );

    test(
      'InitUtils reuses an already-running WebSocket connected to kCurrentNode '
      'and avoids competing single-node init during onboarding failover',
      () async {
        final Zenon? previousZenon = zenon;
        addTearDown(() {
          zenon = previousZenon;
          NodeUtils.resetWebSocketCallbackStateForTesting();
        });
        NodeUtils.resetWebSocketCallbackStateForTesting();

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(mockWsClient.status).thenReturn(WebsocketStatus.running);
        when(mockWsClient.isClosed).thenReturn(false);
        when(() => mockWsClient.url).thenReturn('wss://my.hc1node.com:35998');
        when(mockWsClient.stop).thenReturn(null);

        zenon = mockZenon;
        kCurrentNode = 'wss://my.hc1node.com:35998';

        // Teardown preserves the live WebSocket when already connected to
        // kCurrentNode.
        await InitUtils.teardownWalletSession(
          closeWalletFile: false,
          preserveAddressesSnapshot: false,
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          clearAutoReceivePool: () {},
        );
        verifyNever(mockWsClient.stop);

        // initializeWebSocketForActiveWallet reuses the connected socket
        // instead of calling initWebSocketClient.
        int initCalls = 0;
        int reuseCalls = 0;
        await InitUtils.initializeWebSocketForActiveWallet(
          initWebSocketClient: () async => initCalls += 1,
          reuseConnectedWebSocket: () async => reuseCalls += 1,
        );
        expect(reuseCalls, 1);
        expect(initCalls, 0);

        // When connected to a DIFFERENT node URL, does not reuse.
        when(
          () => mockWsClient.url,
        ).thenReturn('wss://other.zenon.example:35998');
        await InitUtils.initializeWebSocketForActiveWallet(
          initWebSocketClient: () async => initCalls += 1,
          reuseConnectedWebSocket: () async => reuseCalls += 1,
        );
        expect(reuseCalls, 1);
        expect(initCalls, 1);

        // When onboarding failover is actively running, does NOT kick off a
        // competing single-node initWebSocketClient loop.
        when(mockWsClient.status).thenReturn(WebsocketStatus.connecting);
        when(mockWsClient.isClosed).thenReturn(true);
        final Completer<bool> failoverGate = Completer<bool>();
        final List<String> attempted = <String>[];
        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.ios(),
              communityNodes: const <String>[
                'wss://dead-a.zenon.example:35998',
                'wss://healthy-b.zenon.example:35998',
              ],
              random: Random(1),
              establishConnection: (String url) {
                attempted.add(url);
                if (attempted.length == 1) {
                  return failoverGate.future;
                }
                return Future<bool>.value(true);
              },
              reconnectWebSocket: () async {},
            );
        await connector.ensureDefaultNodeSelected();
        final Future<void> failoverFuture = connector.connectInBackground();
        await Future<void>.delayed(Duration.zero);
        expect(NodeUtils.isAutoNodeFailoverInFlight, isTrue);

        await InitUtils.initializeWebSocketForActiveWallet(
          initWebSocketClient: () async => initCalls += 1,
          reuseConnectedWebSocket: () async => reuseCalls += 1,
        );
        expect(initCalls, 1);
        expect(reuseCalls, 1);

        failoverGate.complete(false);
        await failoverFuture;
        expect(NodeUtils.isAutoNodeFailoverInFlight, isFalse);
        expect(attempted, hasLength(2));
      },
    );

    test(
      'kDefaultPublicCommunityNodes and assets/community-nodes.json expose all '
      '3 verified wss:// mainnet nodes without duplicates',
      () {
        const List<String> expectedNodes = <String>[
          'wss://my.hc1node.com:35998',
          'wss://node.zenonhub.io:35998',
          'wss://node.atsocy.com:35998',
        ];

        expect(kDefaultPublicCommunityNodes, expectedNodes);
        expect(kDefaultPublicCommunityNodes.toSet().length, 3);
        for (final String node in kDefaultPublicCommunityNodes) {
          expect(node, startsWith('wss://'));
          expect(InputValidators.node(node), isNull);
        }

        final String rawAsset = File(
          'assets/community-nodes.json',
        ).readAsStringSync();
        final List<dynamic> decodedAsset =
            jsonDecode(rawAsset) as List<dynamic>;
        final List<String> assetNodes = decodedAsset
            .map((dynamic entry) => entry.toString())
            .toList();
        expect(assetNodes, expectedNodes);
        expect(assetNodes.toSet().length, 3);
        for (final String node in assetNodes) {
          expect(node, startsWith('wss://'));
          expect(InputValidators.node(node), isNull);
        }
      },
    );

    test('loadDefaultCommunityNodes merges asset nodes with verified public '
        'nodes, deduplicates, and recovers on asset failure', () async {
      final List<String> merged = await loadDefaultCommunityNodes(
        loadAssetJson: (_) async => <dynamic>[
          '  wss://extra.zenon.example:35998  ',
          'wss://node.zenonhub.io:35998',
          'wss://NODE.ZENONHUB.IO:35998',
          'not-a-valid-node',
          null,
          'wss://my.hc1node.com:35998',
        ],
      );

      expect(merged, <String>[
        'wss://extra.zenon.example:35998',
        'wss://node.zenonhub.io:35998',
        'wss://my.hc1node.com:35998',
        'wss://node.atsocy.com:35998',
      ]);
      expect(kDefaultCommunityNodes, merged);
      // Must remain mutable so shuffleCommunityNodes() can shuffle in place.
      expect(kDefaultCommunityNodes.shuffle, returnsNormally);

      final List<String> recovered = await loadDefaultCommunityNodes(
        loadAssetJson: (_) async => throw Exception('asset missing'),
      );
      expect(recovered, kDefaultPublicCommunityNodes);
      expect(kDefaultCommunityNodes, kDefaultPublicCommunityNodes);
    });

    test(
      'resolveDefaultNode falls back to verified public wss:// nodes on mobile '
      'when global list is empty, respects explicit empty override, and keeps '
      'kEmbeddedNode on desktop',
      () {
        kDefaultCommunityNodes = <String>[];

        final String? mobileSelected = NodeUtils.resolveDefaultNode(
          capabilities: const RuntimePlatformCapabilities.android(),
          random: Random(11),
        );
        expect(mobileSelected, isIn(kDefaultPublicCommunityNodes));
        expect(mobileSelected, startsWith('wss://'));

        final String? emptyOverride = NodeUtils.resolveDefaultNode(
          capabilities: const RuntimePlatformCapabilities.ios(),
          communityNodes: const <String>[],
        );
        expect(emptyOverride, isNull);

        kDefaultCommunityNodes = List<String>.of(kDefaultPublicCommunityNodes);
        for (final PlatformCapabilities desktopCaps in <PlatformCapabilities>[
          const RuntimePlatformCapabilities.macOS(),
          const RuntimePlatformCapabilities.windows(),
          const RuntimePlatformCapabilities.linux(),
        ]) {
          expect(
            NodeUtils.resolveDefaultNode(capabilities: desktopCaps),
            kEmbeddedNode,
          );
        }
      },
    );
  });
}
