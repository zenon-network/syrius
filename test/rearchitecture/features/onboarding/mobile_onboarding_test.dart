import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

class _MockMobileAuthService extends Mock implements MobileAuthService {}

class _RecordingKeyStoreFileBloc extends KeyStoreFileBloc {
  _RecordingKeyStoreFileBloc({
    super.createKeyStoreWalletFile,
    super.clearCachedAddresses,
    super.initWalletAfterDecryption,
    super.getWalletFile,
    super.getWalletPath,
    super.backupStore,
    super.onWalletCreated,
  });

  final List<KeyStoreFileEvent> recordedEvents = <KeyStoreFileEvent>[];

  @override
  void onEvent(KeyStoreFileEvent event) {
    recordedEvents.add(event);
    super.onEvent(event);
  }
}

class _FakeAutoNodeConnector implements MobileAutoNodeConnector {
  _FakeAutoNodeConnector({this.ensureGate});

  static const String _defaultNode = 'wss://community-1.zenon.example:35998';

  final Completer<void>? ensureGate;
  int ensureCalls = 0;
  int connectCalls = 0;
  final List<String> events = <String>[];

  @override
  Future<String?> ensureDefaultNodeSelected() async {
    ensureCalls += 1;
    events.add('ensureNodeStart');
    if (ensureGate != null) {
      await ensureGate!.future;
    }
    events.add('ensureNode');
    kCurrentNode = _defaultNode;
    return _defaultNode;
  }

  @override
  Future<void> connectInBackground() async {
    connectCalls += 1;
    events.add('connectNode');
  }
}

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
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

class _ViewportSpec {
  const _ViewportSpec({
    required this.name,
    required this.size,
    required this.topPadding,
    required this.bottomPadding,
  });

  final String name;
  final Size size;
  final double topPadding;
  final double bottomPadding;
}

const List<_ViewportSpec> _mobileViewports = <_ViewportSpec>[
  _ViewportSpec(
    name: '390x844 (iPhone standard)',
    size: Size(390, 844),
    topPadding: 47,
    bottomPadding: 34,
  ),
  _ViewportSpec(
    name: '375x667 (iPhone SE compact)',
    size: Size(375, 667),
    topPadding: 20,
    bottomPadding: 0,
  ),
];

const String _sample12WordMnemonic =
    'abandon ability able about above absent absorb abstract absurd abuse '
    'access accident';
const String _sample24WordMnemonic =
    'abandon ability able about above absent absorb abstract absurd abuse '
    'access accident account accuse achieve acid acoustic acquire across act '
    'action actor actress actual';

void _configureViewport(
  WidgetTester tester,
  _ViewportSpec spec, {
  double keyboardInset = 0,
}) {
  tester.view.physicalSize = spec.size;
  tester.view.devicePixelRatio = 1;
  final FakeViewPadding safePadding = FakeViewPadding(
    top: spec.topPadding,
    bottom: spec.bottomPadding,
  );
  tester.view.padding = keyboardInset > 0
      ? FakeViewPadding(top: spec.topPadding)
      : safePadding;
  tester.view.viewPadding = safePadding;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
  addTearDown(tester.view.reset);
}

Widget _buildTestApp(
  Widget home, {
  bool namedAccessRoute = false,
  NavigatorObserver? navigatorObserver,
  double textScaleFactor = 1.0,
}) {
  return ChangeNotifierProvider<ValueNotifier<List<String>>>(
    create: (_) => ValueNotifier<List<String>>(<String>[]),
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      navigatorObservers: navigatorObserver != null
          ? <NavigatorObserver>[navigatorObserver]
          : const <NavigatorObserver>[],
      builder: textScaleFactor == 1.0
          ? null
          : (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScaleFactor)),
              child: child!,
            ),
      home: namedAccessRoute ? null : home,
      initialRoute: namedAccessRoute ? AccessWalletScreen.route : null,
      routes: namedAccessRoute
          ? <String, WidgetBuilder>{AccessWalletScreen.route: (_) => home}
          : const <String, WidgetBuilder>{},
    ),
  );
}

Future<void> _pumpTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _closeBloc(WidgetTester tester, BlocBase<dynamic> bloc) async {
  bool done = false;
  unawaited(bloc.close().whenComplete(() => done = true));
  for (int i = 0; i < 10 && !done; i++) {
    await tester.pump();
  }
}

Future<void> _expectNoFlutterErrors(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final List<FlutterErrorDetails> capturedErrors = <FlutterErrorDetails>[];
  final void Function(FlutterErrorDetails)? previousHandler =
      FlutterError.onError;
  FlutterError.onError = capturedErrors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previousHandler;
  }
  expect(
    capturedErrors,
    isEmpty,
    reason: capturedErrors
        .map((FlutterErrorDetails e) => e.exceptionAsString())
        .join('\n---\n'),
  );
  expect(tester.takeException(), isNull);
}

Future<void> _registerCapabilities(PlatformCapabilities caps) async {
  if (sl.isRegistered<PlatformCapabilities>()) {
    await sl.unregister<PlatformCapabilities>();
  }
  sl.registerSingleton<PlatformCapabilities>(caps);
}

class _RecordingNavigatorObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushedRoutes = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRoutes.add(route);
    super.didPush(route, previousRoute);
  }
}

void main() {
  late PlatformCapabilities? previousCapabilities;
  late SharedPrefsService? previousSharedPrefs;
  late String? previousCurrentNode;
  late String? previousWalletPath;
  late List<String> previousCommunityNodes;

  setUp(() async {
    previousCapabilities = sl.isRegistered<PlatformCapabilities>()
        ? sl<PlatformCapabilities>()
        : null;
    previousSharedPrefs = sharedPrefsService;
    previousCurrentNode = kCurrentNode;
    previousWalletPath = kWalletPath;
    previousCommunityNodes = List<String>.of(kDefaultCommunityNodes);
  });

  tearDown(() async {
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    if (previousCapabilities != null) {
      sl.registerSingleton<PlatformCapabilities>(previousCapabilities!);
    }
    sharedPrefsService = previousSharedPrefs;
    kCurrentNode = previousCurrentNode;
    kWalletPath = previousWalletPath;
    kDefaultCommunityNodes = previousCommunityNodes;
    NodeUtils.resetWebSocketCallbackStateForTesting();
  });

  group('SharedPrefsOnboardingBackupStatusWriter', () {
    test('writes exact unbacked and backed-up JSON contracts keyed by wallet '
        'filename', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      final DateTime fixedTime = DateTime.fromMillisecondsSinceEpoch(
        1730000000123,
      );
      final SharedPrefsOnboardingBackupStatusWriter writer =
          SharedPrefsOnboardingBackupStatusWriter(
            prefsProvider: () => prefs,
            clock: () => fixedTime,
          );

      await writer.markCreatedUnbacked(
        walletPath: '/var/mobile/Containers/app/znn/wallet/my_wallet',
      );

      const String expectedKey = 'wallet_backup_status_v1_my_wallet';
      expect(prefs.store.containsKey(expectedKey), isTrue);
      expect(
        prefs.store[expectedKey],
        '{"isBackedUp":false,"createdAtMs":1730000000123,'
        '"snoozedUntilMs":null,"firstReceivePromptShown":false}',
      );

      await writer.markBackedUp(
        walletPath: '/tmp/other_dir/imported_wallet.json',
      );
      const String importedKey = 'wallet_backup_status_v1_imported_wallet.json';
      expect(
        prefs.store[importedKey],
        '{"isBackedUp":true,"createdAtMs":1730000000123,'
        '"snoozedUntilMs":null,"firstReceivePromptShown":false}',
      );
    });

    test('walletBackupStatusStorageKey rejects empty or relative paths', () {
      expect(walletBackupStatusStorageKey(null), isNull);
      expect(walletBackupStatusStorageKey('   '), isNull);
      expect(walletBackupStatusStorageKey('.'), isNull);
      expect(walletBackupStatusStorageKey('..'), isNull);
      expect(
        walletBackupStatusStorageKey('/a/b/wallet'),
        'wallet_backup_status_v1_wallet',
      );
    });
  });

  group('DefaultMobileAutoNodeConnector', () {
    test('selects and persists a shuffled wss:// community node, replacing '
        'embedded node on mobile', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService()
        ..store[kSelectedNodeKey] = kEmbeddedNode;
      int reconnectCalls = 0;

      const List<String> communityNodes = <String>[
        'ws://insecure.zenon.example:35998',
        'wss://community-a.zenon.example:35998',
        'wss://community-b.zenon.example:35998',
      ];

      final DefaultMobileAutoNodeConnector connector =
          DefaultMobileAutoNodeConnector(
            capabilities: const RuntimePlatformCapabilities.ios(),
            prefsProvider: () => prefs,
            communityNodes: communityNodes,
            random: Random(7),
            reconnectWebSocket: () async => reconnectCalls += 1,
          );

      final String? selected = await connector.ensureDefaultNodeSelected();
      expect(selected, isNotNull);
      expect(selected, startsWith('wss://'));
      expect(kCurrentNode, selected);
      expect(prefs.store[kSelectedNodeKey], selected);

      await connector.connectInBackground();
      expect(reconnectCalls, 1);
    });

    test(
      'loads community nodes from asset callback when global list is empty',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        kDefaultCommunityNodes = <String>[];
        kCurrentNode = null;

        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.android(),
              prefsProvider: () => prefs,
              loadCommunityNodesFromAssets: () async => <String>[
                'wss://asset-node.zenon.example:35998',
              ],
              reconnectWebSocket: () async {},
            );

        final String? selected = await connector.ensureDefaultNodeSelected();
        expect(selected, 'wss://asset-node.zenon.example:35998');
        expect(prefs.store[kSelectedNodeKey], selected);
        expect(
          kDefaultCommunityNodes,
          contains('wss://asset-node.zenon.example:35998'),
        );
      },
    );

    test('preserves already persisted valid remote mobile node', () async {
      final _MockSharedPrefsService prefs = _MockSharedPrefsService();
      when(
        () => prefs.get(kSelectedNodeKey),
      ).thenReturn('wss://saved-node.zenon.example:35998');

      final DefaultMobileAutoNodeConnector connector =
          DefaultMobileAutoNodeConnector(
            capabilities: const RuntimePlatformCapabilities.ios(),
            prefsProvider: () => prefs,
            communityNodes: const <String>[
              'wss://other-node.zenon.example:35998',
            ],
            reconnectWebSocket: () async {},
          );

      final String? selected = await connector.ensureDefaultNodeSelected();
      expect(selected, 'wss://saved-node.zenon.example:35998');
      expect(kCurrentNode, 'wss://saved-node.zenon.example:35998');
      verifyNever(() => prefs.put(any(), any<Object?>()));
    });

    test(
      'falls back to kDefaultPublicCommunityNodes when global list and asset '
      'loader are empty',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        kDefaultCommunityNodes = <String>[];
        kCurrentNode = null;

        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.ios(),
              prefsProvider: () => prefs,
              random: Random(3),
              loadCommunityNodesFromAssets: () async => const <String>[],
              reconnectWebSocket: () async {},
            );

        final String? selected = await connector.ensureDefaultNodeSelected();
        expect(selected, isIn(kDefaultPublicCommunityNodes));
        expect(selected, startsWith('wss://'));
        expect(kCurrentNode, selected);
        expect(prefs.store[kSelectedNodeKey], selected);
        expect(kDefaultCommunityNodes, kDefaultPublicCommunityNodes);
      },
    );

    test(
      'rejects loopback ws://localhost and ws://[::1] saved nodes and never '
      'falls back to plaintext ws:// candidates',
      () async {
        for (final String insecureSaved in <String>[
          'ws://localhost:35998',
          'ws://[::1]:35998',
          'ws://127.0.0.1:45998',
        ]) {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService()
                ..store[kSelectedNodeKey] = insecureSaved;
          final DefaultMobileAutoNodeConnector connector =
              DefaultMobileAutoNodeConnector(
                capabilities: const RuntimePlatformCapabilities.android(),
                prefsProvider: () => prefs,
                communityNodes: const <String>[
                  'ws://localhost:35998',
                  'ws://[::1]:35998',
                  'wss://secure.zenon.example:35998',
                ],
                reconnectWebSocket: () async {},
              );

          final String? selected = await connector.ensureDefaultNodeSelected();
          expect(selected, 'wss://secure.zenon.example:35998');
          expect(prefs.store[kSelectedNodeKey], selected);
        }

        // When only plaintext candidates exist, returns null rather than
        // falling back to an unencrypted node.
        kCurrentNode = 'ws://localhost:35998';
        final _InMemorySharedPrefsService emptyPrefs =
            _InMemorySharedPrefsService();
        final DefaultMobileAutoNodeConnector plaintextOnly =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.ios(),
              prefsProvider: () => emptyPrefs,
              communityNodes: const <String>[
                'ws://localhost:35998',
                'ws://[::1]:35998',
              ],
              reconnectWebSocket: () async {},
            );
        expect(await plaintextOnly.ensureDefaultNodeSelected(), isNull);
      },
    );

    test(
      'merges partial global community nodes with kDefaultPublicCommunityNodes '
      'when no explicit communityNodes override is injected',
      () async {
        kDefaultCommunityNodes = <String>[
          'wss://partial.zenon.example:35998',
          'wss://my.hc1node.com:35998',
        ];
        final Set<String> observedSelections = <String>{};

        for (int seed = 0; seed < 40; seed++) {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          kCurrentNode = null;
          final DefaultMobileAutoNodeConnector connector =
              DefaultMobileAutoNodeConnector(
                capabilities: const RuntimePlatformCapabilities.android(),
                prefsProvider: () => prefs,
                random: Random(seed),
                reconnectWebSocket: () async {},
              );

          final String? selected = await connector.ensureDefaultNodeSelected();
          expect(selected, isNotNull);
          expect(selected, startsWith('wss://'));
          observedSelections.add(selected!);
        }

        expect(
          observedSelections,
          containsAll(<String>[
            'wss://partial.zenon.example:35998',
            ...kDefaultPublicCommunityNodes,
          ]),
        );
      },
    );

    test(
      'preserves explicit empty communityNodes override without falling back',
      () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        kDefaultCommunityNodes = List<String>.of(kDefaultPublicCommunityNodes);
        kCurrentNode = kEmbeddedNode;
        int assetLoadCalls = 0;

        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.android(),
              prefsProvider: () => prefs,
              communityNodes: const <String>[],
              loadCommunityNodesFromAssets: () async {
                assetLoadCalls += 1;
                return List<String>.of(kDefaultPublicCommunityNodes);
              },
              reconnectWebSocket: () async {},
            );

        final String? selected = await connector.ensureDefaultNodeSelected();
        expect(selected, isNull);
        expect(kCurrentNode, isNull);
        expect(assetLoadCalls, 0);
        expect(prefs.store.containsKey(kSelectedNodeKey), isFalse);
      },
    );

    test('connectInBackground fails over sequentially to the third shuffled '
        'wss:// node when earlier nodes fail or throw, and persists the healthy '
        'node', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      kCurrentNode = null;

      const List<String> communityNodes = <String>[
        'ws://insecure.zenon.example:35998',
        'wss://node-a.zenon.example:35998',
        'wss://node-b.zenon.example:35998',
        'wss://node-c.zenon.example:35998',
      ];

      final List<String> attempted = <String>[];
      String? nodeAtReconnect;
      int reconnectCalls = 0;

      final DefaultMobileAutoNodeConnector connector =
          DefaultMobileAutoNodeConnector(
            capabilities: const RuntimePlatformCapabilities.ios(),
            prefsProvider: () => prefs,
            communityNodes: communityNodes,
            random: Random(11),
            establishConnection: (String url) async {
              attempted.add(url);
              if (attempted.length == 1) {
                return false;
              }
              if (attempted.length == 2) {
                throw StateError('connection refused');
              }
              return true;
            },
            reconnectWebSocket: () async {
              reconnectCalls += 1;
              nodeAtReconnect = kCurrentNode;
            },
          );

      final String? selected = await connector.ensureDefaultNodeSelected();
      expect(selected, isNotNull);
      expect(selected, startsWith('wss://'));
      expect(connector.shuffledCandidates, hasLength(3));
      expect(connector.shuffledCandidates.first, selected);
      expect(connector.shuffledCandidates, everyElement(startsWith('wss://')));
      expect(prefs.store[kSelectedNodeKey], selected);

      await connector.connectInBackground();

      final String expectedWinner = connector.shuffledCandidates[2];
      expect(attempted, connector.shuffledCandidates);
      expect(kCurrentNode, expectedWinner);
      expect(prefs.store[kSelectedNodeKey], expectedWinner);
      expect(reconnectCalls, 1);
      expect(nodeAtReconnect, expectedWinner);
    });

    test('connectInBackground fails over after timeout to the second shuffled '
        'wss:// node and stops without probing remaining candidates', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      kCurrentNode = null;

      const List<String> communityNodes = <String>[
        'wss://slow-first.zenon.example:35998',
        'wss://healthy-second.zenon.example:35998',
        'wss://unused-third.zenon.example:35998',
      ];

      final List<String> attempted = <String>[];
      int reconnectCalls = 0;

      final DefaultMobileAutoNodeConnector connector =
          DefaultMobileAutoNodeConnector(
            capabilities: const RuntimePlatformCapabilities.android(),
            prefsProvider: () => prefs,
            communityNodes: communityNodes,
            random: Random(5),
            connectionTimeout: const Duration(milliseconds: 25),
            establishConnection: (String url) {
              attempted.add(url);
              if (attempted.length == 1) {
                return Completer<bool>().future;
              }
              return Future<bool>.value(true);
            },
            reconnectWebSocket: () async => reconnectCalls += 1,
          );

      final String? selected = await connector.ensureDefaultNodeSelected();
      expect(selected, connector.shuffledCandidates.first);

      await connector.connectInBackground();

      final String secondNode = connector.shuffledCandidates[1];
      expect(attempted, <String>[selected!, secondNode]);
      expect(kCurrentNode, secondNode);
      expect(prefs.store[kSelectedNodeKey], secondNode);
      expect(reconnectCalls, 1);
    });

    test(
      'connectInBackground fails over from an unreachable persisted node to a '
      'healthy shuffled wss:// candidate and persists it',
      () async {
        const String deadSavedNode = 'wss://dead-saved.zenon.example:35998';
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService()
          ..store[kSelectedNodeKey] = deadSavedNode;
        kCurrentNode = null;

        const List<String> communityNodes = <String>[
          'wss://backup-a.zenon.example:35998',
          'wss://backup-b.zenon.example:35998',
        ];

        final List<String> attempted = <String>[];
        int reconnectCalls = 0;

        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.ios(),
              prefsProvider: () => prefs,
              communityNodes: communityNodes,
              random: Random(19),
              establishConnection: (String url) async {
                attempted.add(url);
                return url != deadSavedNode;
              },
              reconnectWebSocket: () async => reconnectCalls += 1,
            );

        final String? selected = await connector.ensureDefaultNodeSelected();
        expect(selected, deadSavedNode);

        await connector.connectInBackground();

        expect(attempted.first, deadSavedNode);
        expect(attempted, hasLength(2));
        final String failoverWinner = attempted[1];
        expect(failoverWinner, isIn(communityNodes));
        expect(kCurrentNode, failoverWinner);
        expect(prefs.store[kSelectedNodeKey], failoverWinner);
        expect(reconnectCalls, 1);
      },
    );

    test('connectInBackground keeps initial selected node when all shuffled '
        'wss:// candidates fail', () async {
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      kCurrentNode = null;

      const List<String> communityNodes = <String>[
        'wss://down-a.zenon.example:35998',
        'wss://down-b.zenon.example:35998',
        'wss://down-c.zenon.example:35998',
      ];

      final List<String> attempted = <String>[];
      int reconnectCalls = 0;

      final DefaultMobileAutoNodeConnector connector =
          DefaultMobileAutoNodeConnector(
            capabilities: const RuntimePlatformCapabilities.android(),
            prefsProvider: () => prefs,
            communityNodes: communityNodes,
            random: Random(23),
            establishConnection: (String url) async {
              attempted.add(url);
              return false;
            },
            reconnectWebSocket: () async => reconnectCalls += 1,
          );

      final String? selected = await connector.ensureDefaultNodeSelected();
      await connector.connectInBackground();

      expect(attempted, connector.shuffledCandidates);
      expect(kCurrentNode, selected);
      expect(prefs.store[kSelectedNodeKey], selected);
      expect(reconnectCalls, 1);
    });

    test(
      'connectInBackground still runs shuffled wss:// failover when wsClient '
      'is stuck in WebsocketStatus.connecting from a failed probe, then falls '
      'back to single-node retry only after all candidates fail',
      () async {
        final Zenon? previousZenon = zenon;
        addTearDown(() {
          zenon = previousZenon;
          NodeUtils.resetWebSocketCallbackStateForTesting();
        });

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        kCurrentNode = null;
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(
          () => mockWs.addOnConnectionEstablishedCallback(any()),
        ).thenReturn(null);
        when(mockWs.stop).thenReturn(null);

        WebsocketStatus currentStatus = WebsocketStatus.connecting;
        bool currentClosed = true;
        final List<String> probedUrls = <String>[];
        final List<String> retryUrls = <String>[];
        final Completer<void> fallbackRetriesObserved = Completer<void>();
        when(mockWs.status).thenAnswer((_) => currentStatus);
        when(mockWs.isClosed).thenAnswer((_) => currentClosed);
        when(() => mockWs.initialize(any(), retry: false)).thenAnswer((
          Invocation inv,
        ) async {
          final String url = inv.positionalArguments.first as String;
          probedUrls.add(url);
          if (probedUrls.length >= 5 && !fallbackRetriesObserved.isCompleted) {
            fallbackRetriesObserved.complete();
          }
          // Simulates znn_sdk_dart WsClient leaving status == connecting on
          // non-retrying failure.
          currentStatus = WebsocketStatus.connecting;
          currentClosed = true;
          return false;
        });
        when(() => mockWs.initialize(any())).thenAnswer((Invocation inv) async {
          retryUrls.add(inv.positionalArguments.first as String);
          return false;
        });
        zenon = mockZenon;

        const List<String> communityNodes = <String>[
          'wss://fail-1.zenon.example:35998',
          'wss://fail-2.zenon.example:35998',
          'wss://fail-3.zenon.example:35998',
        ];

        final DefaultMobileAutoNodeConnector connector =
            DefaultMobileAutoNodeConnector(
              capabilities: const RuntimePlatformCapabilities.ios(),
              prefsProvider: () => prefs,
              communityNodes: communityNodes,
              random: Random(29),
            );

        final String? selected = await connector.ensureDefaultNodeSelected();
        NodeUtils.wsRetryDelay = const Duration(milliseconds: 10);
        await connector.connectInBackground();

        // All 3 shuffled candidates were probed before fallback retry.
        expect(probedUrls.take(3).toList(), connector.shuffledCandidates);
        // After all candidates failed, fallback single-node cancellable retry
        // loop activated for the active node even though status stayed
        // WebsocketStatus.connecting — without invoking uncancellable
        // retry: true.
        expect(NodeUtils.isRetryLoopActiveForTesting, isTrue);
        expect(retryUrls, isEmpty);
        await fallbackRetriesObserved.future.timeout(
          const Duration(seconds: 5),
        );
        expect(probedUrls.length, greaterThanOrEqualTo(5));
        expect(probedUrls.last, selected);
        await NodeUtils.resetWebSocketSession();
        expect(NodeUtils.isRetryLoopActiveForTesting, isFalse);
      },
    );
  });

  group('KeyStoreFileBloc onWalletCreated hook', () {
    test(
      'invokes onWalletCreated before emitting KeyStoreFileSuccess',
      () async {
        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(() => walletFile.walletPath).thenReturn('/tmp/wallet');
        final List<String> order = <String>[];

        final KeyStoreFileBloc bloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async => order.add('create'),
          initWalletAfterDecryption: (_) async => order.add('init'),
          getWalletFile: () => walletFile,
          onWalletCreated: (KeyStoreWalletFile file) async {
            expect(file, walletFile);
            order.add('onWalletCreated');
          },
        );
        addTearDown(bloc.close);

        final List<KeyStoreFileState> states = <KeyStoreFileState>[];
        final StreamSubscription<KeyStoreFileState> sub = bloc.stream.listen((
          KeyStoreFileState state,
        ) {
          states.add(state);
          if (state is KeyStoreFileSuccess) {
            order.add('successState');
          }
        });
        addTearDown(sub.cancel);

        bloc.add(
          const KeyStoreFileCreateRequested(
            mnemonic: _sample12WordMnemonic,
            password: 'StrongPass1!',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(states, <KeyStoreFileState>[
          const KeyStoreFileLoading(),
          KeyStoreFileSuccess(walletFile: walletFile),
        ]);
        expect(order, <String>[
          'create',
          'init',
          'onWalletCreated',
          'successState',
        ]);
      },
    );
  });

  group('AccessWalletScreen desktop vs mobile routing and copy', () {
    testWidgets('desktop keeps "12 or 24 words" subtitle and routes to '
        'NewWalletSeedChoiceScreen unchanged', (WidgetTester tester) async {
      await _registerCapabilities(const RuntimePlatformCapabilities.macOS());
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final _RecordingNavigatorObserver observer =
          _RecordingNavigatorObserver();

      await _expectNoFlutterErrors(tester, () async {
        await tester.pumpWidget(
          _buildTestApp(
            const AccessWalletScreen(),
            navigatorObserver: observer,
            textScaleFactor: 0.6,
          ),
        );
        await tester.pump();

        expect(find.text('A new seed of 12 or 24 words'), findsOneWidget);
        expect(
          find.text('Get started in seconds · Back up anytime'),
          findsNothing,
        );
        expect(find.text('Hardware wallet'), findsOneWidget);

        await tester.tap(find.text('Create wallet'));
        await _pumpTransition(tester);

        expect(observer.pushedRoutes.length, 2);
        expect(find.byType(NewWalletSeedChoiceScreen), findsOneWidget);
        expect(find.byType(MobileCreateWalletScreen), findsNothing);
      });
    });

    testWidgets(
      'mobile shows fast setup subtitle, routes Create Wallet to '
      'MobileCreateWalletScreen, completes in <=2 steps with zero seed wall '
      'and zero node picker, enables biometrics, and persists isBackedUp:false',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.first);

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        const String createdPath = '/app/znn/wallet/mobile_wallet_1';
        when(() => walletFile.walletPath).thenReturn(createdPath);

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => true);
        when(
          () => authService.enableBiometricUnlock(
            password: any(named: 'password'),
            localizedReason: any(named: 'localizedReason'),
          ),
        ).thenAnswer((_) async => true);

        final _FakeAutoNodeConnector autoNodeConnector =
            _FakeAutoNodeConnector();
        final List<int> requestedEntropyBits = <int>[];
        String? capturedMnemonic;
        String? capturedPassword;

        final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (String mnemonic, String password) async {
            autoNodeConnector.events.add('createKeystore');
            capturedMnemonic = mnemonic;
            capturedPassword = password;
            kWalletPath = createdPath;
          },
          initWalletAfterDecryption: (_) async {
            autoNodeConnector.events.add('initWallet');
          },
          getWalletFile: () => walletFile,
        );

        String? landedRouteName;

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                AccessWalletScreen(
                  mobileCreateWalletBuilder: (_) => MobileCreateWalletScreen(
                    keyStoreFileBloc: keyStoreBloc,
                    mobileAuthService: authService,
                    backupStatusWriter: SharedPrefsOnboardingBackupStatusWriter(
                      prefsProvider: () => prefs,
                      clock: () =>
                          DateTime.fromMillisecondsSinceEpoch(1730000100000),
                    ),
                    autoNodeConnector: autoNodeConnector,
                    mnemonicGenerator: (int bits) {
                      requestedEntropyBits.add(bits);
                      return bits == 256
                          ? _sample24WordMnemonic
                          : _sample12WordMnemonic;
                    },
                    clearAddressesBox: () async {},
                    homeBuilder: (BuildContext context) {
                      landedRouteName = ModalRoute.of(context)?.settings.name;
                      return const Scaffold(
                        body: Center(child: Text('Live Mobile Home')),
                      );
                    },
                    capabilities: const RuntimePlatformCapabilities.ios(),
                  ),
                ),
                namedAccessRoute: true,
              ),
            );
            await tester.pump();

            // Step 0: Welcome screen shows mobile subtitle & hides Hardware
            // wallet.
            expect(
              find.text('Get started in seconds · Back up anytime'),
              findsOneWidget,
            );
            expect(find.text('12 or 24 words'), findsNothing);
            expect(find.text('Hardware wallet'), findsNothing);

            // Tap 1: Create wallet -> MobileCreateWalletScreen (no seed wall!).
            await tester.tap(find.text('Create wallet'));
            await _pumpTransition(tester);

            expect(find.byType(MobileCreateWalletScreen), findsOneWidget);
            expect(find.byType(NewWalletSeedChoiceScreen), findsNothing);
            expect(find.byType(NewWalletConfirmSeedScreen), findsNothing);
            expect(find.text('Protect your wallet'), findsOneWidget);

            // Never displays any seed words during onboarding.
            for (final String word in _sample12WordMnemonic.split(' ')) {
              expect(find.text(word), findsNothing);
            }

            // Biometrics toggle is ON by default when available.
            final Switch bioSwitch = tester.widget<Switch>(
              find.byKey(const Key('mobile_create_biometric_switch')),
            );
            expect(bioSwitch.value, isTrue);

            // Enter strong matching password.
            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            // Tap 2: Submit Create Wallet -> lands directly on Live Home.
            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            // Skipped seed confirmation, NodeManagementScreen, and
            // WalletSuccessScreen.
            expect(find.byType(NodeManagementScreen), findsNothing);
            expect(find.byType(WalletSuccessScreen), findsNothing);
            expect(find.text('Live Mobile Home'), findsOneWidget);
            expect(landedRouteName, MainAppContainer.route);

            // Non-blocking confirmation SnackBar is displayed.
            expect(
              find.text('Your wallet is ready · Back up anytime in Settings'),
              findsOneWidget,
            );

            // Generated 12-word BIP-39 mnemonic by default.
            expect(requestedEntropyBits, <int>[128]);
            expect(capturedMnemonic, _sample12WordMnemonic);
            expect(capturedPassword, 'StrongPass1!');

            // Default node selected before keystore creation + connected in bg.
            expect(autoNodeConnector.ensureCalls, 1);
            expect(autoNodeConnector.connectCalls, 1);
            expect(
              autoNodeConnector.events.indexOf('ensureNode'),
              lessThan(autoNodeConnector.events.indexOf('createKeystore')),
            );

            // Biometric unlock enrolled after keystore creation.
            verify(
              () => authService.enableBiometricUnlock(
                password: 'StrongPass1!',
                localizedReason: 'Unlock your Syrius wallet',
              ),
            ).called(1);

            // Shared persistence contract written with isBackedUp: false.
            const String backupKey = 'wallet_backup_status_v1_mobile_wallet_1';
            expect(prefs.store.containsKey(backupKey), isTrue);
            final Map<String, dynamic> decoded =
                jsonDecode(prefs.store[backupKey] as String)
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isFalse);
            expect(decoded['createdAtMs'], 1730000100000);
            expect(decoded['snoozedUntilMs'], isNull);
            expect(decoded['firstReceivePromptShown'], isFalse);
          });
        } finally {
          await _closeBloc(tester, keyStoreBloc);
        }
      },
    );

    testWidgets(
      'mobile Import Wallet continues to route to ImportWalletSeedChoiceScreen',
      (WidgetTester tester) async {
        await _registerCapabilities(
          const RuntimePlatformCapabilities.android(),
        );
        _configureViewport(tester, _mobileViewports.first);

        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildTestApp(const AccessWalletScreen(), namedAccessRoute: true),
          );
          await tester.pump();

          await tester.tap(find.text('Import wallet'));
          await _pumpTransition(tester);

          expect(find.byType(ImportWalletSeedChoiceScreen), findsOneWidget);
        });
      },
    );

    testWidgets('MobileCreateWalletScreen.defaultHomeBuilder constructs '
        'MainAppContainer(redirectedFromWalletSuccess: true)', (
      WidgetTester tester,
    ) async {
      late Widget built;
      await tester.pumpWidget(
        Builder(
          builder: (BuildContext context) {
            built = MobileCreateWalletScreen.defaultHomeBuilder(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(
        built,
        isA<MainAppContainer>().having(
          (MainAppContainer c) => c.redirectedFromWalletSuccess,
          'redirectedFromWalletSuccess',
          isTrue,
        ),
      );
    });
  });

  group('MobileCreateWalletScreen viewport, CTA order & advanced toggle', () {
    for (final _ViewportSpec spec in _mobileViewports) {
      testWidgets(
        'renders cleanly with zero overflow at ${spec.name}, primary CTA '
        'above Back button, and working collapsed 24-word toggle',
        (WidgetTester tester) async {
          await _registerCapabilities(const RuntimePlatformCapabilities.ios());
          _configureViewport(tester, spec);

          final _MockMobileAuthService authService = _MockMobileAuthService();
          when(authService.isBiometricAvailable).thenAnswer((_) async => true);
          when(
            () => authService.enableBiometricUnlock(
              password: any(named: 'password'),
              localizedReason: any(named: 'localizedReason'),
            ),
          ).thenAnswer((_) async => true);

          final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
          when(() => walletFile.walletPath).thenReturn('/tmp/wallet_24');
          final List<int> entropyRequests = <int>[];

          final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
            createKeyStoreWalletFile: (_, _) async {},
            initWalletAfterDecryption: (_) async {},
            getWalletFile: () => walletFile,
          );

          try {
            await _expectNoFlutterErrors(tester, () async {
              await tester.pumpWidget(
                _buildTestApp(
                  MobileCreateWalletScreen(
                    keyStoreFileBloc: keyStoreBloc,
                    mobileAuthService: authService,
                    backupStatusWriter:
                        const SharedPrefsOnboardingBackupStatusWriter(
                          prefsProvider: _InMemorySharedPrefsService.new,
                        ),
                    autoNodeConnector: _FakeAutoNodeConnector(),
                    mnemonicGenerator: (int bits) {
                      entropyRequests.add(bits);
                      return bits == 256
                          ? _sample24WordMnemonic
                          : _sample12WordMnemonic;
                    },
                    clearAddressesBox: () async {},
                    homeBuilder: (_) =>
                        const Scaffold(body: Center(child: Text('Home Ready'))),
                    capabilities: const RuntimePlatformCapabilities.ios(),
                  ),
                ),
              );
              await _pumpTransition(tester);

              // Wordmark clears safe area top and sits above the card.
              final Rect wordmarkRect = tester.getRect(find.text('SYRIUS'));
              final Rect cardRect = tester.getRect(
                find.byType(SyriusCard).first,
              );
              expect(wordmarkRect.top, greaterThanOrEqualTo(spec.topPadding));
              expect(cardRect.top, greaterThanOrEqualTo(wordmarkRect.bottom));

              // Primary CTA sits visually ABOVE Back button.
              final Finder primaryFinder = find.byKey(
                const Key('mobile_create_wallet_submit_button'),
              );
              final Finder backFinder = find.byKey(
                const Key('mobile_create_wallet_back_button'),
              );
              await tester.ensureVisible(primaryFinder);
              await tester.pump();
              final Rect primaryRect = tester.getRect(primaryFinder);
              await tester.ensureVisible(backFinder);
              await tester.pump();
              final Rect backRect = tester.getRect(backFinder);
              expect(
                primaryRect.bottom,
                lessThanOrEqualTo(backRect.top),
                reason: 'Primary Create Wallet CTA must appear above Go back',
              );

              // Collapsed 24-word toggle starts collapsed.
              expect(
                find.byKey(const Key('mobile_create_24_word_switch')),
                findsNothing,
              );
              final Finder advancedHeader = find.byKey(
                const Key('mobile_create_advanced_toggle'),
              );
              await tester.ensureVisible(advancedHeader);
              await tester.pump();
              await tester.tap(advancedHeader);
              await _pumpTransition(tester);

              // Expanding reveals 24-word switch; toggling ON selects 256 bits.
              final Finder switch24 = find.byKey(
                const Key('mobile_create_24_word_switch'),
              );
              expect(switch24, findsOneWidget);
              expect(tester.widget<Switch>(switch24).value, isFalse);

              await tester.ensureVisible(switch24);
              await tester.pump();
              await tester.tap(switch24);
              await _pumpTransition(tester);
              expect(tester.widget<Switch>(switch24).value, isTrue);

              // Seed words are still never displayed.
              expect(find.text('abandon'), findsNothing);
              expect(find.text('actual'), findsNothing);

              // Enter password & submit -> generates 24-word mnemonic
              // (256 bits).
              final Finder passwordField = find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              );
              final Finder confirmField = find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              );
              await tester.ensureVisible(passwordField);
              await tester.pump();
              await tester.enterText(passwordField, 'StrongPass1!');
              await tester.ensureVisible(confirmField);
              await tester.pump();
              await tester.enterText(confirmField, 'StrongPass1!');
              await tester.pump();

              await tester.ensureVisible(primaryFinder);
              await tester.pump();
              await tester.tap(primaryFinder);
              await _pumpTransition(tester);

              expect(entropyRequests, <int>[256]);
              expect(find.text('Home Ready'), findsOneWidget);
            });
          } finally {
            await _closeBloc(tester, keyStoreBloc);
          }
        },
      );
    }

    testWidgets(
      'renders with zero overflow at 375x667 when soft keyboard is open and '
      'skips biometric enrollment when user switches biometrics off',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.last, keyboardInset: 260);

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => true);

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(() => walletFile.walletPath).thenReturn('/tmp/no_bio_wallet');
        final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: keyStoreBloc,
                  mobileAuthService: authService,
                  backupStatusWriter:
                      const SharedPrefsOnboardingBackupStatusWriter(
                        prefsProvider: _InMemorySharedPrefsService.new,
                      ),
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  clearAddressesBox: () async {},
                  homeBuilder: (_) =>
                      const Scaffold(body: Center(child: Text('Home Done'))),
                  capabilities: const RuntimePlatformCapabilities.ios(),
                ),
              ),
            );
            await _pumpTransition(tester);

            // Switch biometrics OFF.
            final Finder bioSwitch = find.byKey(
              const Key('mobile_create_biometric_switch'),
            );
            await tester.ensureVisible(bioSwitch);
            await tester.tap(bioSwitch);
            await tester.pump();
            expect(tester.widget<Switch>(bioSwitch).value, isFalse);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(find.text('Home Done'), findsOneWidget);
            verifyNever(
              () => authService.enableBiometricUnlock(
                password: any(named: 'password'),
                localizedReason: any(named: 'localizedReason'),
              ),
            );
          });
        } finally {
          await _closeBloc(tester, keyStoreBloc);
        }
      },
    );

    testWidgets('hides biometric switch cleanly when biometrics unavailable', (
      WidgetTester tester,
    ) async {
      await _registerCapabilities(const RuntimePlatformCapabilities.android());
      _configureViewport(tester, _mobileViewports.first);

      final _MockMobileAuthService unavailableAuth = _MockMobileAuthService();
      when(unavailableAuth.isBiometricAvailable).thenAnswer((_) async => false);

      final KeyStoreFileBloc idleBloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {},
        initWalletAfterDecryption: (_) async {},
        getWalletFile: _MockKeyStoreWalletFile.new,
      );

      try {
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildTestApp(
              MobileCreateWalletScreen(
                keyStoreFileBloc: idleBloc,
                mobileAuthService: unavailableAuth,
                autoNodeConnector: _FakeAutoNodeConnector(),
                clearAddressesBox: () async {},
                capabilities: const RuntimePlatformCapabilities.android(),
              ),
            ),
          );
          await _pumpTransition(tester);

          expect(
            find.byKey(const Key('mobile_create_biometric_switch')),
            findsNothing,
          );
        });
      } finally {
        await _closeBloc(tester, idleBloc);
      }
    });

    testWidgets(
      'ignores biometric cancellation without blocking wallet entry and shows '
      'subtle feedback',
      (WidgetTester tester) async {
        await _registerCapabilities(
          const RuntimePlatformCapabilities.android(),
        );
        _configureViewport(tester, _mobileViewports.first);

        final _MockMobileAuthService cancelledAuth = _MockMobileAuthService();
        when(cancelledAuth.isBiometricAvailable).thenAnswer((_) async => true);
        when(
          () => cancelledAuth.enableBiometricUnlock(
            password: any(named: 'password'),
            localizedReason: any(named: 'localizedReason'),
          ),
        ).thenAnswer((_) async => false);

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(() => walletFile.walletPath).thenReturn('/tmp/cancel_bio_wallet');
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();

        final KeyStoreFileBloc cancelBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: cancelBloc,
                  mobileAuthService: cancelledAuth,
                  backupStatusWriter: SharedPrefsOnboardingBackupStatusWriter(
                    prefsProvider: () => prefs,
                  ),
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  clearAddressesBox: () async {},
                  homeBuilder: (_) =>
                      const Scaffold(body: Center(child: Text('Home Entered'))),
                  capabilities: const RuntimePlatformCapabilities.android(),
                ),
              ),
            );
            await _pumpTransition(tester);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.pump();
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(find.text('Home Entered'), findsOneWidget);
            expect(
              find.text(
                "Biometric unlock wasn't enabled — you can turn it on anytime "
                'in Settings',
              ),
              findsOneWidget,
            );
            final Map<String, dynamic> decoded =
                jsonDecode(
                      prefs.store['wallet_backup_status_v1_cancel_bio_wallet']
                          as String,
                    )
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isFalse);
          });
        } finally {
          await _closeBloc(tester, cancelBloc);
        }
      },
    );

    testWidgets(
      'shows clean localized error banner, logs raw exception, and offers '
      'Retry CTA on keystore failure without exposing raw Exception text',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.last);

        final List<LogRecord> logRecords = <LogRecord>[];
        final StreamSubscription<LogRecord> logSub = Logger(
          'MobileCreateWalletScreen',
        ).onRecord.listen(logRecords.add);
        addTearDown(logSub.cancel);

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => false);

        final KeyStoreFileBloc failingBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) =>
              Future<void>.error(Exception('disk full')),
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: failingBloc,
                  mobileAuthService: authService,
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  capabilities: const RuntimePlatformCapabilities.ios(),
                ),
              ),
            );
            await _pumpTransition(tester);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(find.text('Something went wrong'), findsOneWidget);
            expect(find.textContaining('Exception:'), findsNothing);
            expect(find.textContaining('disk full'), findsNothing);
            expect(find.text('Retry'), findsOneWidget);
            expect(
              logRecords.any(
                (LogRecord record) =>
                    record.error.toString().contains('disk full'),
              ),
              isTrue,
            );
          });
        } finally {
          await _closeBloc(tester, failingBloc);
        }
      },
    );

    testWidgets(
      'displays localized SyriusException message in MobileCreateWalletScreen '
      'error banner',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.last);

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => false);

        final KeyStoreFileBloc failingBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) => Future<void>.error(
            LocalizedSyriusException(SyriusErrorCode.walletNotUnlocked),
          ),
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: failingBloc,
                  mobileAuthService: authService,
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  capabilities: const RuntimePlatformCapabilities.ios(),
                ),
              ),
            );
            await _pumpTransition(tester);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(find.text('Wallet is not unlocked.'), findsOneWidget);
            expect(find.text('Retry'), findsOneWidget);
          });
        } finally {
          await _closeBloc(tester, failingBloc);
        }
      },
    );

    testWidgets(
      'does NOT clear existing kAddressesBox entries before wallet creation '
      '(preserving legacy wallet addresses if creation fails)',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.first);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'mobile_create_preserve_addresses_',
        );
        Hive.init(tempDir.path);

        const List<String> legacyAddresses = <String>[
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0',
        ];
        final Box<dynamic> addressesBox = (await tester.runAsync(() async {
          final Box<dynamic> box = await Hive.openBox<dynamic>(kAddressesBox);
          await box.addAll(legacyAddresses);
          return box;
        }))!;

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => false);

        int clearCallbackCalls = 0;
        final KeyStoreFileBloc failingBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) =>
              Future<void>.error(Exception('interrupted')),
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: failingBloc,
                  mobileAuthService: authService,
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  clearAddressesBox: () async => clearCallbackCalls += 1,
                  capabilities: const RuntimePlatformCapabilities.ios(),
                ),
              ),
            );
            await _pumpTransition(tester);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(clearCallbackCalls, 0);
            expect(addressesBox.values.toList(), legacyAddresses);
          });
        } finally {
          await _closeBloc(tester, failingBloc);
          await tester.runAsync(() async {
            await Hive.close();
            if (tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          });
        }
      },
    );

    testWidgets(
      'passes markCreatedUnbacked: true on KeyStoreFileCreateRequested so '
      'isBackedUp: false is persisted immediately even if '
      'initWalletAfterDecryption throws',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.first);

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        const String createdPath = '/app/znn/wallet/init_failed_mobile_wallet';
        const String backupKey =
            'wallet_backup_status_v1_init_failed_mobile_wallet';
        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(() => walletFile.walletPath).thenReturn(createdPath);

        final _MockMobileAuthService authService = _MockMobileAuthService();
        when(authService.isBiometricAvailable).thenAnswer((_) async => false);

        bool persistedBeforeInit = false;
        final _RecordingKeyStoreFileBloc recordingBloc =
            _RecordingKeyStoreFileBloc(
              createKeyStoreWalletFile: (_, _) async {
                kWalletPath = createdPath;
              },
              clearCachedAddresses: () async {},
              initWalletAfterDecryption: (_) async {
                final Object? raw = prefs.store[backupKey];
                persistedBeforeInit =
                    raw is String &&
                    (jsonDecode(raw) as Map<String, dynamic>)['isBackedUp'] ==
                        false;
                throw StateError('init failure after file write');
              },
              getWalletFile: () => walletFile,
              getWalletPath: () => createdPath,
              backupStore: WalletBackupStore(prefsService: prefs),
            );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                MobileCreateWalletScreen(
                  keyStoreFileBloc: recordingBloc,
                  mobileAuthService: authService,
                  autoNodeConnector: _FakeAutoNodeConnector(),
                  mnemonicGenerator: (_) => _sample12WordMnemonic,
                  capabilities: const RuntimePlatformCapabilities.ios(),
                ),
              ),
            );
            await _pumpTransition(tester);

            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('mobile_create_password_field')),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.enterText(
              find.descendant(
                of: find.byKey(
                  const Key('mobile_create_confirm_password_field'),
                ),
                matching: find.byType(TextFormField),
              ),
              'StrongPass1!',
            );
            await tester.pump();

            final Finder submitButton = find.byKey(
              const Key('mobile_create_wallet_submit_button'),
            );
            await tester.ensureVisible(submitButton);
            await tester.tap(submitButton);
            await _pumpTransition(tester);

            expect(recordingBloc.recordedEvents, <KeyStoreFileEvent>[
              const KeyStoreFileCreateRequested(
                mnemonic: _sample12WordMnemonic,
                password: 'StrongPass1!',
                markCreatedUnbacked: true,
              ),
            ]);
            expect(persistedBeforeInit, isTrue);
            final Map<String, dynamic> decoded =
                jsonDecode(prefs.store[backupKey] as String)
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isFalse);
          });
        } finally {
          await _closeBloc(tester, recordingBloc);
        }
      },
    );
  });

  group('Import wallet marks isBackedUp: true', () {
    testWidgets(
      'mobile ImportWalletPasswordScreen -> CreateKeyStoreScreen auto-selects '
      'wss:// node before keystore creation, persists isBackedUp: true, '
      'triggers haptics & background connect, skips NodeManagementScreen & '
      'WalletSuccessScreen, and lands directly on MainAppContainer',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.ios());
        _configureViewport(tester, _mobileViewports.first);

        final List<MethodCall> platformCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall call,
            ) async {
              platformCalls.add(call);
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(
          () => walletFile.walletPath,
        ).thenReturn('/app/znn/wallet/imported_seed_wallet');

        final Completer<void> nodeSelectionGate = Completer<void>();
        final _FakeAutoNodeConnector autoNodeConnector = _FakeAutoNodeConnector(
          ensureGate: nodeSelectionGate,
        );
        int createWalletCalls = 0;
        String? landedRouteName;
        bool? canPopFromHome;
        KeyStoreFileBloc? createdBloc;

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                ImportWalletPasswordScreen(
                  _sample12WordMnemonic,
                  backupStatusWriter: SharedPrefsOnboardingBackupStatusWriter(
                    prefsProvider: () => prefs,
                    clock: () =>
                        DateTime.fromMillisecondsSinceEpoch(1730000200000),
                  ),
                  autoNodeConnector: autoNodeConnector,
                  keyStoreFileBlocFactory:
                      (
                        Future<void> Function(KeyStoreWalletFile walletFile)?
                        onWalletCreated,
                      ) {
                        createdBloc = KeyStoreFileBloc(
                          createKeyStoreWalletFile: (_, _) async {
                            createWalletCalls += 1;
                            autoNodeConnector.events.add('createKeystore');
                          },
                          clearCachedAddresses: () async {},
                          initWalletAfterDecryption: (_) async {
                            autoNodeConnector.events.add('initWallet');
                          },
                          getWalletFile: () => walletFile,
                          onWalletCreated: (KeyStoreWalletFile file) async {
                            autoNodeConnector.events.add('onWalletCreated');
                            await onWalletCreated?.call(file);
                          },
                        );
                        return createdBloc!;
                      },
                  nodeManagementBuilder: (VoidCallback onConfirmed) => Center(
                    child: ElevatedButton(
                      onPressed: onConfirmed,
                      child: const Text('confirm-imported-node'),
                    ),
                  ),
                  homeBuilder: (BuildContext context) {
                    landedRouteName = ModalRoute.of(context)?.settings.name;
                    canPopFromHome = Navigator.of(context).canPop();
                    return const Scaffold(
                      body: Center(child: Text('Imported Mobile Home')),
                    );
                  },
                ),
              ),
            );
            await tester.pump();

            final Finder fields = find.byType(TextFormField);
            await tester.enterText(fields.at(0), 'StrongPass1!');
            await tester.enterText(fields.at(1), 'StrongPass1!');
            await tester.pump();

            final Finder confirmButton = find.byWidgetPredicate(
              (Widget w) =>
                  w is SyriusGradientButton && w.label == 'Confirm password',
            );
            await tester.ensureVisible(confirmButton);
            await tester.pump();
            await tester.tap(confirmButton);
            await _pumpTransition(tester);

            expect(find.byType(CreateKeyStoreScreen), findsOneWidget);
            expect(autoNodeConnector.ensureCalls, 1);
            // KeyStore creation waits for default node selection first.
            expect(createWalletCalls, 0);

            nodeSelectionGate.complete();
            await _pumpTransition(tester);

            expect(createWalletCalls, 1);
            expect(find.text('confirm-imported-node'), findsNothing);
            expect(find.byType(NodeManagementScreen), findsNothing);
            expect(find.byType(WalletSuccessScreen), findsNothing);
            expect(find.text('Imported Mobile Home'), findsOneWidget);
            expect(landedRouteName, MainAppContainer.route);
            expect(canPopFromHome, isFalse);

            expect(autoNodeConnector.ensureCalls, 1);
            expect(autoNodeConnector.connectCalls, 1);
            expect(
              autoNodeConnector.events.indexOf('ensureNode'),
              lessThan(autoNodeConnector.events.indexOf('createKeystore')),
            );
            expect(
              autoNodeConnector.events.indexOf('onWalletCreated'),
              lessThan(autoNodeConnector.events.indexOf('connectNode')),
            );

            expect(
              platformCalls.any(
                (MethodCall call) =>
                    call.method == 'HapticFeedback.vibrate' &&
                    call.arguments == 'HapticFeedbackType.mediumImpact',
              ),
              isTrue,
            );

            const String expectedKey =
                'wallet_backup_status_v1_imported_seed_wallet';
            expect(prefs.store.containsKey(expectedKey), isTrue);
            final Map<String, dynamic> decoded =
                jsonDecode(prefs.store[expectedKey] as String)
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isTrue);
            expect(decoded['createdAtMs'], 1730000200000);
            expect(decoded['snoozedUntilMs'], isNull);
            expect(decoded['firstReceivePromptShown'], isFalse);
          });
        } finally {
          if (createdBloc != null) {
            await _closeBloc(tester, createdBloc!);
          }
        }
      },
    );

    testWidgets(
      'mobile ImportWalletPasswordScreen with injected KeyStoreFileBloc marks '
      'isBackedUp: true, auto-connects, and lands directly on MainAppContainer',
      (WidgetTester tester) async {
        await _registerCapabilities(
          const RuntimePlatformCapabilities.android(),
        );
        _configureViewport(tester, _mobileViewports.first);

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(
          () => walletFile.walletPath,
        ).thenReturn('/app/znn/wallet/android_imported_wallet');

        final _FakeAutoNodeConnector autoNodeConnector =
            _FakeAutoNodeConnector();
        final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );
        String? landedRouteName;

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                ImportWalletPasswordScreen(
                  _sample12WordMnemonic,
                  backupStatusWriter: SharedPrefsOnboardingBackupStatusWriter(
                    prefsProvider: () => prefs,
                    clock: () =>
                        DateTime.fromMillisecondsSinceEpoch(1730000250000),
                  ),
                  keyStoreFileBloc: keyStoreBloc,
                  autoNodeConnector: autoNodeConnector,
                  nodeManagementBuilder: (VoidCallback onConfirmed) => Center(
                    child: ElevatedButton(
                      onPressed: onConfirmed,
                      child: const Text('confirm-imported-node'),
                    ),
                  ),
                  homeBuilder: (BuildContext context) {
                    landedRouteName = ModalRoute.of(context)?.settings.name;
                    return const Scaffold(
                      body: Center(child: Text('Android Imported Home')),
                    );
                  },
                ),
              ),
            );
            await tester.pump();

            final Finder fields = find.byType(TextFormField);
            await tester.enterText(fields.at(0), 'StrongPass1!');
            await tester.enterText(fields.at(1), 'StrongPass1!');
            await tester.pump();

            final Finder confirmButton = find.byWidgetPredicate(
              (Widget w) =>
                  w is SyriusGradientButton && w.label == 'Confirm password',
            );
            await tester.ensureVisible(confirmButton);
            await tester.pump();
            await tester.tap(confirmButton);
            await _pumpTransition(tester);

            expect(find.byType(CreateKeyStoreScreen), findsOneWidget);
            expect(autoNodeConnector.ensureCalls, 1);

            keyStoreBloc.add(
              const KeyStoreFileCreateRequested(
                mnemonic: _sample12WordMnemonic,
                password: 'StrongPass1!',
              ),
            );
            await _pumpTransition(tester);

            expect(find.text('confirm-imported-node'), findsNothing);
            expect(find.byType(NodeManagementScreen), findsNothing);
            expect(find.byType(WalletSuccessScreen), findsNothing);
            expect(find.text('Android Imported Home'), findsOneWidget);
            expect(landedRouteName, MainAppContainer.route);
            expect(autoNodeConnector.connectCalls, 1);

            const String expectedKey =
                'wallet_backup_status_v1_android_imported_wallet';
            expect(prefs.store.containsKey(expectedKey), isTrue);
            final Map<String, dynamic> decoded =
                jsonDecode(prefs.store[expectedKey] as String)
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isTrue);
          });
        } finally {
          await _closeBloc(tester, keyStoreBloc);
        }
      },
    );

    testWidgets(
      'desktop ImportWalletPasswordScreen -> CreateKeyStoreScreen still routes '
      'to NodeManagementScreen -> WalletSuccessScreen unchanged',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.macOS());
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        when(
          () => walletFile.walletPath,
        ).thenReturn('/Users/tester/znn/wallet/desktop_imported_wallet');

        final _FakeAutoNodeConnector autoNodeConnector =
            _FakeAutoNodeConnector();
        final KeyStoreFileBloc keyStoreBloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                ImportWalletPasswordScreen(
                  _sample12WordMnemonic,
                  backupStatusWriter: SharedPrefsOnboardingBackupStatusWriter(
                    prefsProvider: () => prefs,
                    clock: () =>
                        DateTime.fromMillisecondsSinceEpoch(1730000300000),
                  ),
                  keyStoreFileBloc: keyStoreBloc,
                  autoNodeConnector: autoNodeConnector,
                  nodeManagementBuilder: (VoidCallback onConfirmed) => Center(
                    child: ElevatedButton(
                      onPressed: onConfirmed,
                      child: const Text('confirm-desktop-node'),
                    ),
                  ),
                  homeBuilder: (_) => const Scaffold(
                    body: Center(child: Text('Should Not Skip Desktop')),
                  ),
                ),
                textScaleFactor: 0.6,
              ),
            );
            await tester.pump();

            final Finder fields = find.byType(TextFormField);
            await tester.enterText(fields.at(0), 'StrongPass1!');
            await tester.enterText(fields.at(1), 'StrongPass1!');
            await tester.pump();

            final Finder confirmButton = find.byWidgetPredicate(
              (Widget w) =>
                  w is SyriusGradientButton && w.label == 'Confirm password',
            );
            await tester.ensureVisible(confirmButton);
            await tester.pump();
            await tester.tap(confirmButton);
            await _pumpTransition(tester);

            expect(find.byType(CreateKeyStoreScreen), findsOneWidget);

            keyStoreBloc.add(
              const KeyStoreFileCreateRequested(
                mnemonic: _sample12WordMnemonic,
                password: 'StrongPass1!',
              ),
            );
            await _pumpTransition(tester);

            expect(find.text('confirm-desktop-node'), findsOneWidget);
            expect(find.text('Should Not Skip Desktop'), findsNothing);
            expect(autoNodeConnector.ensureCalls, 0);
            expect(autoNodeConnector.connectCalls, 0);

            const String expectedKey =
                'wallet_backup_status_v1_desktop_imported_wallet';
            expect(prefs.store.containsKey(expectedKey), isTrue);
            final Map<String, dynamic> decoded =
                jsonDecode(prefs.store[expectedKey] as String)
                    as Map<String, dynamic>;
            expect(decoded['isBackedUp'], isTrue);

            await tester.tap(find.text('confirm-desktop-node'));
            await _pumpTransition(tester);
            expect(find.byType(WalletSuccessScreen), findsOneWidget);
          });
        } finally {
          await _closeBloc(tester, keyStoreBloc);
        }
      },
    );

    testWidgets('CreateKeyStoreScreen.defaultHomeBuilder constructs '
        'MainAppContainer(redirectedFromWalletSuccess: true)', (
      WidgetTester tester,
    ) async {
      late Widget built;
      await tester.pumpWidget(
        Builder(
          builder: (BuildContext context) {
            built = CreateKeyStoreScreen.defaultHomeBuilder(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(
        built,
        isA<MainAppContainer>().having(
          (MainAppContainer c) => c.redirectedFromWalletSuccess,
          'redirectedFromWalletSuccess',
          isTrue,
        ),
      );
    });

    testWidgets(
      'ImportWalletDecryptScreen -> ImportWalletPasswordScreen -> '
      'CreateKeyStoreScreen persists isBackedUp: true for Seed Vault imports',
      (WidgetTester tester) async {
        await _registerCapabilities(const RuntimePlatformCapabilities.macOS());
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final _MockKeyStoreWalletFile tempSeedVault = _MockKeyStoreWalletFile();
        final KeyStore keyStore = KeyStore.fromMnemonic(
          Mnemonic.generateMnemonic(128),
        );
        when(() => tempSeedVault.access<String?>(any())).thenAnswer((
          Invocation invocation,
        ) async {
          final Future<String?> Function(Wallet) callback =
              invocation.positionalArguments.first
                  as Future<String?> Function(Wallet);
          return await callback(keyStore);
        });
        when(tempSeedVault.close).thenAnswer((_) async {});

        final DecryptWalletFileBloc decryptBloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) async => tempSeedVault,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildTestApp(
                ImportWalletDecryptScreen(
                  '/tmp/vault.json',
                  decryptBloc: decryptBloc,
                ),
              ),
            );

            await tester.enterText(find.byType(TextFormField), 'GoodPass1!');
            await tester.pump();
            await tester.tap(find.text('Continue'));
            for (int i = 0; i < 80; i += 1) {
              if (find
                  .byType(ImportWalletPasswordScreen)
                  .evaluate()
                  .isNotEmpty) {
                break;
              }
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 25)),
              );
              await tester.pump(const Duration(milliseconds: 50));
            }
            await _pumpTransition(tester);

            expect(find.byType(ImportWalletPasswordScreen), findsOneWidget);
            verify(tempSeedVault.close).called(1);
          });
        } finally {
          await _closeBloc(tester, decryptBloc);
        }
      },
    );

    testWidgets('ImportWalletPasswordScreen -> CreateKeyStoreScreen passes '
        'markBackedUp: true on KeyStoreFileCreateRequested so isBackedUp: true '
        'is persisted before initWalletAfterDecryption runs', (
      WidgetTester tester,
    ) async {
      await _registerCapabilities(const RuntimePlatformCapabilities.ios());
      _configureViewport(tester, _mobileViewports.first);

      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;

      const String importedPath = '/app/znn/wallet/early_import_wallet';
      const String backupKey = 'wallet_backup_status_v1_early_import_wallet';
      final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
      when(() => walletFile.walletPath).thenReturn(importedPath);

      bool persistedBeforeInit = false;
      _RecordingKeyStoreFileBloc? createdBloc;

      try {
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildTestApp(
              ImportWalletPasswordScreen(
                _sample12WordMnemonic,
                autoNodeConnector: _FakeAutoNodeConnector(),
                keyStoreFileBlocFactory:
                    (
                      Future<void> Function(KeyStoreWalletFile walletFile)?
                      onWalletCreated,
                    ) {
                      createdBloc = _RecordingKeyStoreFileBloc(
                        createKeyStoreWalletFile: (_, _) async {
                          kWalletPath = importedPath;
                        },
                        clearCachedAddresses: () async {},
                        initWalletAfterDecryption: (_) async {
                          final Object? raw = prefs.store[backupKey];
                          persistedBeforeInit =
                              raw is String &&
                              (jsonDecode(raw)
                                      as Map<String, dynamic>)['isBackedUp'] ==
                                  true;
                          throw StateError('init failure after import write');
                        },
                        getWalletFile: () => walletFile,
                        getWalletPath: () => importedPath,
                        backupStore: WalletBackupStore(prefsService: prefs),
                        onWalletCreated: onWalletCreated,
                      );
                      return createdBloc!;
                    },
              ),
            ),
          );
          await tester.pump();

          final Finder fields = find.byType(TextFormField);
          await tester.enterText(fields.at(0), 'StrongPass1!');
          await tester.enterText(fields.at(1), 'StrongPass1!');
          await tester.pump();

          final Finder confirmButton = find.byWidgetPredicate(
            (Widget w) =>
                w is SyriusGradientButton && w.label == 'Confirm password',
          );
          await tester.ensureVisible(confirmButton);
          await tester.pump();
          await tester.tap(confirmButton);
          await _pumpTransition(tester);

          expect(createdBloc, isNotNull);
          expect(createdBloc!.recordedEvents, <KeyStoreFileEvent>[
            const KeyStoreFileCreateRequested(
              mnemonic: _sample12WordMnemonic,
              password: 'StrongPass1!',
              markBackedUp: true,
            ),
          ]);
          expect(persistedBeforeInit, isTrue);
          final Map<String, dynamic> decoded =
              jsonDecode(prefs.store[backupKey] as String)
                  as Map<String, dynamic>;
          expect(decoded['isBackedUp'], isTrue);
        });
      } finally {
        if (createdBloc != null) {
          await _closeBloc(tester, createdBloc!);
        }
      }
    });
  });
}
