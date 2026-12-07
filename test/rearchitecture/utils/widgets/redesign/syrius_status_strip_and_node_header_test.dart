import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:layout/layout.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../../../helpers/hydrated_bloc.dart';

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockNodeManagementRepository extends Mock
    implements NodeManagementRepository {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockNetworkInfo extends Mock implements NetworkInfo {}

class _MockPeer extends Mock implements Peer {}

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

class _FakeWalletNotification extends Fake implements WalletNotification {}

void main() {
  initHydratedStorage();

  setUpAll(() {
    registerFallbackValue(_FakeWalletNotification());
  });

  group('SyriusStatusStrip & Settings Node header Chain ID consistency', () {
    late Zenon? originalZenon;
    late String? originalCurrentNode;
    late int? originalNodeChainId;
    late int originalClientChainId;
    late SharedPrefsService? originalSharedPrefs;
    late String? originalSelectedAddress;

    setUp(() {
      originalZenon = zenon;
      originalCurrentNode = kCurrentNode;
      originalNodeChainId = kNodeChainId;
      originalClientChainId = getChainIdentifier();
      originalSharedPrefs = sharedPrefsService;
      originalSelectedAddress = kSelectedAddress;
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      kCurrentNode = originalCurrentNode;
      kNodeChainId = originalNodeChainId;
      setChainIdentifier(chainIdentifier: originalClientChainId);
      sharedPrefsService = originalSharedPrefs;
      kSelectedAddress = originalSelectedAddress;
      NodeUtils.notifyNodeStateChanged();
    });

    testWidgets(
      'SyriusStatusStrip reacts immediately to node/chain changes, surfaces '
      'Chain/Client mismatch in warning color, and refreshes peers',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockStatsApi mockStats = _MockStatsApi();
        final _MockNetworkInfo initialNet = _MockNetworkInfo();
        final _MockNetworkInfo switchedNet = _MockNetworkInfo();
        final _MockPeer peer = _MockPeer();

        int networkCalls = 0;
        String activeWsUrl = kLocalhostDefaultNodeUrl;
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.stats).thenReturn(mockStats);
        when(mockWs.status).thenReturn(WebsocketStatus.running);
        when(mockWs.isClosed).thenReturn(false);
        when(() => mockWs.url).thenAnswer((_) => activeWsUrl);
        when(() => initialNet.peers).thenReturn(<Peer>[peer, peer]);
        when(
          () => switchedNet.peers,
        ).thenReturn(<Peer>[peer, peer, peer, peer]);
        when(mockStats.networkInfo).thenAnswer((_) async {
          networkCalls += 1;
          return networkCalls == 1 ? initialNet : switchedNet;
        });

        zenon = mockZenon;
        setChainIdentifier();
        NodeUtils.setCurrentNode(kEmbeddedNode);
        NodeUtils.setConnectedNodeChainId(1);

        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 2,
              'currentHeight': 13205424,
              'targetHeight': 13205424,
            }),
          ),
        );
        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        when(() => syncCubit.state).thenReturn(syncedState);
        whenListen<NodeSyncStatusState>(
          syncCubit,
          const Stream<NodeSyncStatusState>.empty(),
          initialState: syncedState,
        );

        await tester.pumpWidget(
          BlocProvider<NodeSyncStatusCubit>.value(
            value: syncCubit,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SyriusStatusStrip(onNodePressed: () {})),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Chain 1'), findsOneWidget);
        expect(find.textContaining('Peers 2'), findsOneWidget);

        // Switch node to remote testnet on Chain 73404 while client stays on 1.
        // Status strip must update immediately without waiting for syncCubit.
        activeWsUrl = 'wss://rpc.testnet.zenon.info:443';
        NodeUtils.setCurrentNode('wss://rpc.testnet.zenon.info:443');
        NodeUtils.setConnectedNodeChainId(73404);
        await tester.pump();

        expect(find.text('Chain 73404 · Client 1'), findsOneWidget);
        expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
        expect(find.textContaining('Peers 4'), findsOneWidget);

        final Text warningText = tester.widget<Text>(
          find.text('Chain 73404 · Client 1'),
        );
        expect(
          warningText.style?.color,
          AppTheme.darkTheme.extension<SyriusThemeTokens>()!.warning,
        );

        // Align client Chain ID to 73404 -> mismatch clears immediately.
        setChainIdentifier(chainIdentifier: 73404);
        NodeUtils.notifyNodeStateChanged();
        await tester.pump();

        expect(find.text('Chain 73404'), findsOneWidget);
        expect(find.text('Chain 73404 · Client 1'), findsNothing);
        expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
      },
    );

    testWidgets(
      'SyriusStatusStrip refreshes peers immediately once socket URL catches '
      'up after node switch instead of waiting 30s',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockStatsApi mockStats = _MockStatsApi();
        final _MockNetworkInfo initialNet = _MockNetworkInfo();
        final _MockNetworkInfo switchedNet = _MockNetworkInfo();
        final _MockPeer peer = _MockPeer();

        int networkCalls = 0;
        String activeWsUrl = kLocalhostDefaultNodeUrl;
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.stats).thenReturn(mockStats);
        when(mockWs.status).thenReturn(WebsocketStatus.running);
        when(mockWs.isClosed).thenReturn(false);
        when(() => mockWs.url).thenAnswer((_) => activeWsUrl);
        when(() => initialNet.peers).thenReturn(<Peer>[peer, peer]);
        when(
          () => switchedNet.peers,
        ).thenReturn(<Peer>[peer, peer, peer, peer, peer]);
        when(mockStats.networkInfo).thenAnswer((_) async {
          networkCalls += 1;
          return networkCalls == 1 ? initialNet : switchedNet;
        });

        zenon = mockZenon;
        setChainIdentifier();
        NodeUtils.setCurrentNode(kEmbeddedNode);
        NodeUtils.setConnectedNodeChainId(1);

        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 2,
              'currentHeight': 13205424,
              'targetHeight': 13205424,
            }),
          ),
        );
        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        when(() => syncCubit.state).thenReturn(syncedState);
        whenListen<NodeSyncStatusState>(
          syncCubit,
          const Stream<NodeSyncStatusState>.empty(),
          initialState: syncedState,
        );

        await tester.pumpWidget(
          BlocProvider<NodeSyncStatusCubit>.value(
            value: syncCubit,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SyriusStatusStrip(onNodePressed: () {})),
            ),
          ),
        );
        await tester.pump();

        expect(find.textContaining('Peers 2'), findsOneWidget);
        expect(networkCalls, 1);

        // Node selection updates BEFORE wsClient.url moves to the new node:
        // peer count clears and RPC skips the mismatched socket.
        const String remoteNode = 'wss://rpc.testnet.zenon.info:443';
        NodeUtils.setCurrentNode(remoteNode);
        await tester.pump();

        expect(find.textContaining('Peers'), findsNothing);
        expect(networkCalls, 1);

        // Now the socket finishes connecting to the new node and publishes its
        // chain ID: peer count must refresh immediately without waiting 30s.
        activeWsUrl = remoteNode;
        NodeUtils.setConnectedNodeChainId(73404);
        await tester.pump();

        expect(networkCalls, 2);
        expect(find.textContaining('Peers 5'), findsOneWidget);
      },
    );

    testWidgets(
      'SyriusStatusStrip times out a hung networkInfo() RPC, releases the '
      'refresh gate, and allows a later refresh to succeed',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockStatsApi mockStats = _MockStatsApi();
        final _MockNetworkInfo recoveredNet = _MockNetworkInfo();
        final _MockPeer peer = _MockPeer();
        final Completer<NetworkInfo> hungRequest = Completer<NetworkInfo>();

        int networkCalls = 0;
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.stats).thenReturn(mockStats);
        when(mockWs.status).thenReturn(WebsocketStatus.running);
        when(mockWs.isClosed).thenReturn(false);
        when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
        when(() => recoveredNet.peers).thenReturn(<Peer>[peer, peer, peer]);
        when(mockStats.networkInfo).thenAnswer((_) {
          networkCalls += 1;
          if (networkCalls == 1) {
            return hungRequest.future;
          }
          return Future<NetworkInfo>.value(recoveredNet);
        });

        zenon = mockZenon;
        setChainIdentifier();
        NodeUtils.setCurrentNodeAndChainId(
          kEmbeddedNode,
          connectedNodeChainId: 1,
        );

        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 2,
              'currentHeight': 13205424,
              'targetHeight': 13205424,
            }),
          ),
        );
        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        when(() => syncCubit.state).thenReturn(syncedState);
        whenListen<NodeSyncStatusState>(
          syncCubit,
          const Stream<NodeSyncStatusState>.empty(),
          initialState: syncedState,
        );

        await tester.pumpWidget(
          BlocProvider<NodeSyncStatusCubit>.value(
            value: syncCubit,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SyriusStatusStrip(onNodePressed: () {})),
            ),
          ),
        );
        await tester.pump();

        // First networkInfo() call is hung on an open WebSocket.
        expect(networkCalls, 1);
        expect(find.textContaining('Peers'), findsNothing);

        // Before the 5s timeout expires, the in-flight gate still suppresses
        // duplicate refreshes on the same node.
        await tester.pump(const Duration(seconds: 2));
        NodeUtils.setConnectedNodeChainId(2);
        await tester.pump();
        expect(networkCalls, 1);

        // Advance past the 5s timeout -> gate is released cleanly.
        await tester.pump(const Duration(seconds: 4));
        expect(find.textContaining('Peers'), findsNothing);

        // Next scheduled 30s periodic refresh (24s remaining) succeeds and
        // displays the updated peer count.
        await tester.pump(const Duration(seconds: 25));
        expect(networkCalls, 2);
        expect(find.textContaining('Peers 3'), findsOneWidget);
      },
    );

    testWidgets(
      'Settings -> Node header shows connectedNodeChainId (not clientChainId) '
      'with mismatch warning and refreshes Sync, About, and Peers on commit',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String remoteNode = 'wss://rpc.testnet.zenon.info:443';
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        kSelectedAddress = null;

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockStatsApi mockStats = _MockStatsApi();
        final _MockLedgerApi mockLedger = _MockLedgerApi();

        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.stats).thenReturn(mockStats);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockWs.restartedStream).thenAnswer(
          (_) => const Stream<bool>.empty(),
        );
        when(mockWs.status).thenReturn(WebsocketStatus.running);
        when(mockWs.isClosed).thenReturn(false);
        when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
        when(mockLedger.getFrontierMomentum).thenAnswer(
          (_) async => Momentum.fromJson(<String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'hash': emptyHash.toString(),
            'previousHash': emptyHash.toString(),
            'height': 100,
            'timestamp': 1700000000,
            'data': '',
            'content': const <dynamic>[],
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'producer': selfAddress,
          }),
        );
        when(mockStats.processInfo).thenAnswer(
          (_) async => ProcessInfo.fromJson(const <String, dynamic>{
            'version': 'v0.0.10-libznn',
            'commit': 'abcdef12',
          }),
        );
        when(mockStats.osInfo).thenAnswer(
          (_) async => OsInfo.fromJson(const <String, dynamic>{
            'os': 'macos',
            'platform': 'darwin',
            'platformFamily': 'darwin',
            'platformVersion': '15.0',
            'kernelVersion': '25.0',
            'memoryTotal': 16000000000,
            'memoryFree': 8000000000,
            'numCPU': 8,
            'numGoroutine': 20,
          }),
        );
        when(mockStats.networkInfo).thenAnswer(
          (_) async => NetworkInfo.fromJson(const <String, dynamic>{
            'numPeers': 1,
            'self': <String, dynamic>{'publicKey': 'pk', 'ip': '127.0.0.1'},
            'peers': <Map<String, dynamic>>[
              <String, dynamic>{'publicKey': 'pub1', 'ip': '1.2.3.4'},
            ],
          }),
        );

        zenon = mockZenon;
        setChainIdentifier(chainIdentifier: 73404);
        NodeUtils.setCurrentNode(kEmbeddedNode);
        NodeUtils.setConnectedNodeChainId(1);

        final _MockNodeManagementRepository repo =
            _MockNodeManagementRepository();
        String currentNode = kEmbeddedNode;
        when(repo.shuffleCommunityNodes).thenReturn(null);
        when(repo.getAvailableNodes).thenReturn(<String>[
          kEmbeddedNode,
          remoteNode,
        ]);
        when(
          () => repo.getCurrentNode(fallback: any(named: 'fallback')),
        ).thenAnswer((_) => currentNode);
        when(repo.getClientChainId).thenReturn(73404);
        when(repo.getNodeChainId).thenAnswer((_) async => 1);
        when(repo.getFrontierChainId).thenAnswer((_) async => 73404);
        when(repo.getAutoReceive).thenReturn(true);
        when(() => repo.isDefaultNode(kEmbeddedNode)).thenReturn(true);
        when(() => repo.isDefaultNode(remoteNode)).thenReturn(false);
        when(() => repo.isCommunityNode(any())).thenReturn(false);
        when(() => repo.probeNodeChainId(remoteNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
        when(
          () => repo.connectToNode(remoteNode),
        ).thenAnswer((_) async => true);
        when(() => repo.isConnectedToNode(any())).thenReturn(true);
        when(repo.isWebSocketConnected).thenReturn(true);
        when(() => repo.getHtlcWipeGeneration(any())).thenReturn(0);
        when(
          () =>
              repo.isHtlcCheckpointResetPending(chainId: any(named: 'chainId')),
        ).thenAnswer((_) async => false);
        when(repo.stopHtlcSwapSync).thenAnswer((_) async => false);
        when(repo.startHtlcSwapSync).thenReturn(null);
        when(repo.disconnectFromNode).thenReturn(null);
        when(repo.stopEmbeddedNode).thenAnswer((_) async {});
        when(repo.waitForPendingEmbeddedStop).thenAnswer((_) async => true);
        when(
          () => repo.saveSelectedNode(
            remoteNode,
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        ).thenAnswer((Invocation inv) async {
          currentNode = remoteNode;
          NodeUtils.setCurrentNodeAndChainId(
            remoteNode,
            connectedNodeChainId: inv.namedArguments[#verifiedChainId] as int?,
          );
        });
        when(
          () => repo.resetLastCheckedHtlcBlockHeight(
            chainId: any(named: 'chainId'),
          ),
        ).thenAnswer((_) async {});
        when(() => repo.addNotification(any())).thenAnswer((_) async {});
        when(() => repo.reportError(any(), any())).thenAnswer((_) async {});

        final NodeManagementBloc nodeBloc = NodeManagementBloc(
          checkChainIdMismatch: true,
          resetHtlcBlockHeightOnChange: true,
          repository: repo,
          shuffleCommunityNodes: false,
        );
        final PeersBloc peersBloc = PeersBloc(zenon: mockZenon)
          ..add(const PeersRequested());
        final AboutBloc aboutBloc = AboutBloc(zenon: mockZenon)
          ..add(const AboutRequested());
        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 2,
              'currentHeight': 13205424,
              'targetHeight': 13205424,
            }),
          ),
        );
        when(() => syncCubit.state).thenReturn(syncedState);
        whenListen<NodeSyncStatusState>(
          syncCubit,
          const Stream<NodeSyncStatusState>.empty(),
          initialState: syncedState,
        );
        when(syncCubit.resetForNodeSwitch).thenAnswer((_) async {});

        final _MockMultipleBalanceBloc balanceBloc = _MockMultipleBalanceBloc();
        when(() => balanceBloc.state).thenReturn(const MultipleBalanceState());
        whenListen<MultipleBalanceState>(
          balanceBloc,
          const Stream<MultipleBalanceState>.empty(),
          initialState: const MultipleBalanceState(),
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        final ShellNavigationController shellNav = ShellNavigationController()
          ..requestSettingsSection(SettingsSection.node);
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        final AppThemeNotifier themeNotifier = AppThemeNotifier();
        final TextScalingNotifier textScalingNotifier = TextScalingNotifier();

        addTearDown(() {
          unawaited(nodeBloc.close());
          unawaited(peersBloc.close());
          unawaited(aboutBloc.close());
          uiPrefs.dispose();
          shellNav.dispose();
          addrNotifier.dispose();
          themeNotifier.dispose();
          textScalingNotifier.dispose();
        });

        int onNodeChangedCalls = 0;
        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              Provider<ShellNavigationController>.value(value: shellNav),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: textScalingNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
            ],
            child: Layout(
              child: MaterialApp(
                theme: AppTheme.darkTheme,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: SettingsTabChild(
                    () {},
                    onStepperNotificationSeeMorePressed: () {},
                    onNodeChangedCallback: () => onNodeChangedCalls += 1,
                    nodeManagementBloc: nodeBloc,
                    peersBloc: peersBloc,
                    aboutBloc: aboutBloc,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Connected node is on Chain 1 while clientChainId is 73404 -> header
        // MUST show connected node's Chain 1 with Client 73404 warning, NOT
        // silently show "Chain 73404".
        expect(find.text('Chain 1 · Client 73404'), findsOneWidget);
        expect(find.text('Chain 73404'), findsNothing);
        expect(tester.takeException(), isNull);

        clearInteractions(mockStats);
        clearInteractions(mockLedger);

        // Commit switch to remote testnet node on Chain 73404 (matches client
        // Chain ID 73404).
        await tester.tap(find.text(remoteNode));
        await tester.pumpAndSettle();

        expect(onNodeChangedCalls, 1);
        expect(find.text('Chain 73404'), findsWidgets);
        expect(find.text('Chain 1 · Client 73404'), findsNothing);
        verify(syncCubit.resetForNodeSwitch).called(1);
        verify(mockStats.networkInfo).called(greaterThanOrEqualTo(1));
        verify(mockStats.processInfo).called(greaterThanOrEqualTo(1));
        verify(mockLedger.getFrontierMomentum).called(greaterThanOrEqualTo(1));

        // External chain-ID publication updates NodeManagementBloc state via
        // NodeManagementConnectedChainIdSynced without triggering another RPC.
        clearInteractions(repo);
        NodeUtils.setConnectedNodeChainId(999);
        await tester.pumpAndSettle();

        expect(find.text('Chain 999 · Client 73404'), findsOneWidget);
        verifyNever(repo.getNodeChainId);
      },
    );
  });
}
