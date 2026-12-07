import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:layout/layout.dart';
import 'package:mocktail/mocktail.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../../../helpers/embedded_node_genesis_helper.dart';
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

class _MockNotificationsBloc
    extends MockBloc<NotificationsEvent, NotificationsState>
    implements NotificationsBloc {}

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
    registerFallbackValue(const EmbeddedNodeChainConfig());
  });

  group('Settings -> Node -> Embedded node per-chain & wipe/resync UI', () {
    late Zenon? originalZenon;
    late String? originalCurrentNode;
    late int? originalNodeChainId;
    late int originalClientChainId;
    late SharedPrefsService? originalSharedPrefs;
    late String? originalSelectedAddress;
    late Directory tempDir;

    setUp(() async {
      originalZenon = zenon;
      originalCurrentNode = kCurrentNode;
      originalNodeChainId = kNodeChainId;
      originalClientChainId = getChainIdentifier();
      originalSharedPrefs = sharedPrefsService;
      originalSelectedAddress = kSelectedAddress;
      NodeUtils.resetWebSocketCallbackStateForTesting();
      tempDir = await Directory.systemTemp.createTemp(
        'syrius_embedded_card_widget_test_',
      );
    });

    tearDown(() async {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      kCurrentNode = originalCurrentNode;
      kNodeChainId = originalNodeChainId;
      setChainIdentifier(chainIdentifier: originalClientChainId);
      sharedPrefsService = originalSharedPrefs;
      kSelectedAddress = originalSelectedAddress;
      NodeUtils.notifyNodeStateChanged();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<
      ({
        _MockNodeManagementRepository repo,
        NodeManagementBloc nodeBloc,
        _MockNodeSyncStatusCubit syncCubit,
        _MockStatsApi mockStats,
      })
    >
    pumpSettingsNodePane(
      WidgetTester tester, {
      required int clientChainId,
      required EmbeddedNodeChainStatus chainStatus,
      int connectedChainId = 1,
      String activeNode = kEmbeddedNode,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      sharedPrefsService = _InMemorySharedPrefsService();
      kSelectedAddress = null;

      const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockStatsApi mockStats = _MockStatsApi();
      final _MockLedgerApi mockLedger = _MockLedgerApi();

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.stats).thenReturn(mockStats);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(
        () => mockWs.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(mockWs.isClosed).thenReturn(false);
      when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
      when(mockLedger.getFrontierMomentum).thenAnswer(
        (_) async => Momentum.fromJson(<String, dynamic>{
          'version': 1,
          'chainIdentifier': connectedChainId,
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
      setChainIdentifier(chainIdentifier: clientChainId);
      NodeUtils.setCurrentNode(activeNode);
      NodeUtils.setConnectedNodeChainId(connectedChainId);

      final _MockNodeManagementRepository repo =
          _MockNodeManagementRepository();
      EmbeddedNodeChainStatus liveStatus = chainStatus;
      when(repo.shuffleCommunityNodes).thenReturn(null);
      when(repo.getAvailableNodes).thenReturn(<String>[
        kEmbeddedNode,
        if (activeNode != kEmbeddedNode) activeNode,
      ]);
      when(
        () => repo.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenReturn(activeNode);
      when(repo.getClientChainId).thenReturn(clientChainId);
      when(repo.getNodeChainId).thenAnswer((_) async => connectedChainId);
      when(repo.getFrontierChainId).thenAnswer((_) async => connectedChainId);
      when(repo.isWebSocketConnected).thenReturn(true);
      when(() => repo.isConnectedToNode(any())).thenReturn(true);
      when(repo.getAutoReceive).thenReturn(true);
      when(repo.isEmbeddedNodeRunning).thenReturn(activeNode == kEmbeddedNode);
      when(() => repo.isDefaultNode(kEmbeddedNode)).thenReturn(true);
      when(
        () => repo.isDefaultNode(activeNode),
      ).thenReturn(activeNode == kEmbeddedNode);
      when(() => repo.isCommunityNode(any())).thenReturn(false);
      when(
        () => repo.getEmbeddedNodeChainStatus(any()),
      ).thenAnswer((_) => liveStatus);
      when(repo.disconnectFromNode).thenReturn(null);
      when(repo.stopEmbeddedNode).thenAnswer((_) async {});
      when(repo.waitForPendingEmbeddedStop).thenAnswer((_) async => true);
      when(
        () => repo.connectToNode(
          any(),
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
          allowChainMismatchReuse: any(named: 'allowChainMismatchReuse'),
          approvedMismatchChainId: any(named: 'approvedMismatchChainId'),
        ),
      ).thenAnswer((_) async => true);
      when(
        () => repo.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => repo.resetLastCheckedHtlcBlockHeight(
          chainId: any(named: 'chainId'),
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      ).thenAnswer((_) async {});
      when(repo.stopHtlcSwapSync).thenAnswer((_) async => false);
      when(repo.startHtlcSwapSync).thenReturn(null);
      when(() => repo.getHtlcWipeGeneration(any())).thenReturn(0);
      when(
        () => repo.incrementHtlcWipeGeneration(chainId: any(named: 'chainId')),
      ).thenAnswer((_) async => 1);
      when(
        () => repo.isHtlcCheckpointResetPending(chainId: any(named: 'chainId')),
      ).thenAnswer((_) async => false);
      when(
        () => repo.approveEmbeddedExternalConfig(
          expectedFingerprint: any(named: 'expectedFingerprint'),
        ),
      ).thenAnswer((Invocation inv) async {
        final EmbeddedNodeExternalConfigInfo current =
            liveStatus.externalConfig;
        final String expected =
            inv.namedArguments[#expectedFingerprint] as String;
        if (expected != current.fingerprint) {
          return false;
        }
        liveStatus = EmbeddedNodeChainStatus(
          chainId: liveStatus.chainId,
          dataPath: liveStatus.dataPath,
          config: liveStatus.config,
          effectiveGenesisFilePath: liveStatus.effectiveGenesisFilePath,
          isGenesisAutoDetected: liveStatus.isGenesisAutoDetected,
          configError: liveStatus.configError,
          externalConfig: EmbeddedNodeExternalConfigInfo(
            configExists: current.configExists,
            hasBackup: current.hasBackup,
            hasProducerSection: current.hasProducerSection,
            customDataPath: current.customDataPath,
            customWalletPath: current.customWalletPath,
            isSyriusManaged: current.isSyriusManaged,
            modificationApproved: true,
          ),
        );
        return true;
      });
      when(() => repo.saveClientChainId(any())).thenAnswer((_) async {});
      when(
        () => repo.notifyClientChainIdChanged(any()),
      ).thenAnswer((_) async {});
      when(
        () => repo.wipeEmbeddedNodeChainData(
          chainId: any(named: 'chainId'),
          disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => repo.saveEmbeddedNodeChainConfig(
          chainId: any(named: 'chainId'),
          config: any(named: 'config'),
        ),
      ).thenAnswer((Invocation inv) async {
        final EmbeddedNodeChainConfig cfg =
            inv.namedArguments[#config] as EmbeddedNodeChainConfig;
        liveStatus = EmbeddedNodeChainStatus(
          chainId: clientChainId,
          dataPath: chainStatus.dataPath,
          config: cfg,
          effectiveGenesisFilePath: cfg.genesisFilePath,
          externalConfig: liveStatus.externalConfig,
        );
      });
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
                  onNodeChangedCallback: () {},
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

      return (
        repo: repo,
        nodeBloc: nodeBloc,
        syncCubit: syncCubit,
        mockStats: mockStats,
      );
    }

    testWidgets(
      'displays active per-chain data path, confirms Wipe & resync dialog, '
      'and restarts embedded node while refreshing telemetry',
      (WidgetTester tester) async {
        const String chain1DataPath = '/custom/znn';
        final ({
          _MockStatsApi mockStats,
          NodeManagementBloc nodeBloc,
          _MockNodeManagementRepository repo,
          _MockNodeSyncStatusCubit syncCubit,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          chainStatus: const EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: chain1DataPath,
          ),
        );

        expect(find.text(chain1DataPath), findsOneWidget);
        expect(find.byKey(const Key('embedded_node_chain_id')), findsOneWidget);
        expect(
          find.byKey(const Key('embedded_node_restart_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
          findsOneWidget,
        );
        // Mainnet does not show custom-chain Configure chain button.
        expect(
          find.byKey(const Key('embedded_node_configure_chain_button')),
          findsNothing,
        );

        clearInteractions(harness.mockStats);

        // Tap Wipe & resync -> confirmation dialog names Chain 1 and data path.
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Wipe Chain 1 data & resync'), findsOneWidget);
        expect(find.textContaining(chain1DataPath), findsWidgets);
        expect(find.textContaining('wallet files'), findsOneWidget);

        // Cancelling does not wipe.
        await tester.tap(find.byKey(const Key('dialog_cancel_button')));
        await tester.pumpAndSettle();
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );

        // Confirming wipes Chain 1, restarts embedded node, and refreshes
        // sync, peers, and about telemetry.
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: true,
          ),
        ).called(1);
        verify(
          () => harness.repo.resetLastCheckedHtlcBlockHeight(
            chainId: 1,
            wipeGeneration: 1,
          ),
        ).called(1);
        verify(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).called(1);
        verify(harness.syncCubit.resetForNodeSwitch).called(1);
        verify(harness.mockStats.networkInfo).called(greaterThanOrEqualTo(1));

        // Restart node button opens confirmation dialog; cancel does not
        // dispatch restart, confirm restarts without wiping.
        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();

        expect(find.text('Restart embedded node'), findsOneWidget);
        expect(
          find.textContaining('briefly interrupting the local RPC connection'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('dialog_cancel_button')));
        await tester.pumpAndSettle();
        verifyNever(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );

        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).called(1);
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
      },
    );

    testWidgets(
      'shows remote-node wipe and restart copy when connected to a remote node',
      (WidgetTester tester) async {
        const String remoteNode = 'wss://remote.example:35998';
        const String chain1DataPath = '/custom/znn';
        final ({
          _MockStatsApi mockStats,
          NodeManagementBloc nodeBloc,
          _MockNodeManagementRepository repo,
          _MockNodeSyncStatusCubit syncCubit,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          activeNode: remoteNode,
          chainStatus: const EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: chain1DataPath,
          ),
        );

        // Restart dialog from remote node explains switching active connection
        // from remoteNode to the embedded node.
        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();

        expect(find.text('Restart embedded node'), findsOneWidget);
        expect(
          find.textContaining(
            'switch your active connection from $remoteNode to the embedded '
            'node',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('briefly interrupting the local RPC connection'),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('dialog_cancel_button')));
        await tester.pumpAndSettle();

        // Wipe dialog from remote node keeps remote connection active.
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Wipe Chain 1 sync data'), findsOneWidget);
        expect(
          find.textContaining(
            'Your current remote node connection will remain',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('resync Chain 1 from genesis'),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: false,
          ),
        ).called(1);
        verifyNever(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        final VerificationResult notifyCall = verify(
          () => harness.repo.addNotification(captureAny()),
        )..called(1);
        final WalletNotification notification =
            notifyCall.captured.single as WalletNotification;
        expect(notification.title, 'Chain 1 sync data wiped');
      },
    );

    testWidgets(
      'Settings listener reconciles 1 -> 42 -> 1 connectedNodeChainId '
      'transitions during a busy non-restarting config save',
      (WidgetTester tester) async {
        const String remoteNode = 'wss://remote.example:35998';
        final String chain73404Path = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final ({
          _MockStatsApi mockStats,
          NodeManagementBloc nodeBloc,
          _MockNodeManagementRepository repo,
          _MockNodeSyncStatusCubit syncCubit,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          activeNode: remoteNode,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: tempDir.path,
          ),
        );

        final Completer<void> saveCompleter = Completer<void>();
        when(
          () => harness.repo.saveEmbeddedNodeChainConfig(
            chainId: 73404,
            config: any(named: 'config'),
          ),
        ).thenAnswer((_) => saveCompleter.future);

        harness.nodeBloc.add(
          NodeManagementEmbeddedChainConfigSaved(
            chainId: 73404,
            config: EmbeddedNodeChainConfig(
              genesisFilePath: path.join(chain73404Path, 'genesis.json'),
            ),
            successTitle: 'Saved',
            successDetails: 'Saved',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Save failed',
          ),
        );
        await tester.pump();
        expect(harness.nodeBloc.state.isSavingEmbeddedChainConfig, isTrue);

        // Live node connection flips 1 -> 42 -> 1 while save is in flight.
        NodeUtils.setConnectedNodeChainId(42);
        await tester.pump();
        NodeUtils.setConnectedNodeChainId(1);
        await tester.pump();

        saveCompleter.complete();
        await tester.pumpAndSettle();

        expect(harness.nodeBloc.state.isSavingEmbeddedChainConfig, isFalse);
        expect(harness.nodeBloc.state.connectedNodeChainId, 1);
      },
    );

    testWidgets(
      'tapping embedded data path falls back to parent on non-done OpenResult '
      'and reports error notification when both fail',
      (WidgetTester tester) async {
        final Directory chainDir = Directory(
          path.join(tempDir.path, 'chains', 'chain-1'),
        )..createSync(recursive: true);

        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(
          () => mockNotifications.addErrorNotification(any(), any()),
        ).thenAnswer((_) async {});
        final bool hadNotifications = sl.isRegistered<NotificationsBloc>();
        if (hadNotifications) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          debugOpenEmbeddedDataPath = null;
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: chainDir.path,
          ),
        );

        // 1. Primary path returns non-done -> falls back to parent -> succeeds
        //    without posting an error notification.
        final List<String> openedPaths = <String>[];
        debugOpenEmbeddedDataPath = (String p) async {
          openedPaths.add(p);
          if (p == chainDir.path) {
            return OpenResult(type: ResultType.error, message: 'dir failed');
          }
          return OpenResult();
        };

        await tester.tap(find.byKey(const Key('embedded_node_data_path')));
        await tester.pumpAndSettle();

        expect(openedPaths, <String>[chainDir.path, chainDir.parent.path]);
        verifyNever(() => mockNotifications.addErrorNotification(any(), any()));

        // 2. Both primary path and parent return non-done -> error notification
        //    is posted so the user gets feedback.
        openedPaths.clear();
        debugOpenEmbeddedDataPath = (String p) async {
          openedPaths.add(p);
          return OpenResult(
            type: ResultType.noAppToOpen,
            message: 'no handler',
          );
        };

        await tester.tap(find.byKey(const Key('embedded_node_data_path')));
        await tester.pumpAndSettle();

        expect(openedPaths, <String>[chainDir.path, chainDir.parent.path]);
        verify(
          () => mockNotifications.addErrorNotification(
            'no handler',
            'Could not open data folder',
          ),
        ).called(1);
      },
    );

    testWidgets(
      'custom Chain 73404 displays isolated data path, missing genesis '
      'warning, and Configure chain dialog with inline validation',
      (WidgetTester tester) async {
        final String chain73404Path = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final String expectedAutoGenesis = path.join(
          chain73404Path,
          'genesis.json',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(tempDir.path, 'testnet.json'),
          chainId: 73404,
        );
        final File wrongGenesis = writeValidGoZenonGenesisFile(
          path.join(tempDir.path, 'mainnet.json'),
          chainId: 1,
        );

        final ({
          _MockStatsApi mockStats,
          NodeManagementBloc nodeBloc,
          _MockNodeManagementRepository repo,
          _MockNodeSyncStatusCubit syncCubit,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Path,
            configError: EmbeddedNodeGenesisRequiredException(
              chainId: 73404,
              defaultGenesisPath: expectedAutoGenesis,
            ),
          ),
        );

        expect(find.text(chain73404Path), findsOneWidget);
        expect(
          find.byKey(const Key('embedded_node_genesis_warning')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('embedded_node_configure_chain_button')),
          findsOneWidget,
        );

        // Open Configure chain dialog.
        await tester.tap(
          find.byKey(const Key('embedded_node_configure_chain_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Configure Chain 73404'), findsOneWidget);

        // Wrong chainIdentifier shows inline validation error, disabling Save.
        await tester.enterText(
          find.byKey(const Key('embedded_chain_genesis_input')),
          wrongGenesis.path,
        );
        await tester.pump();
        expect(
          find.textContaining('does not match Chain 73404'),
          findsOneWidget,
        );

        // Invalid seeder shows inline error.
        await tester.enterText(
          find.byKey(const Key('embedded_chain_genesis_input')),
          validGenesis.path,
        );
        await tester.enterText(
          find.byKey(const Key('embedded_chain_seeders_input')),
          'enode://$kTestValidEnodeIdA@seed.example.com:35995',
        );
        await tester.pump();
        expect(find.textContaining('Invalid P2P seeder URL'), findsOneWidget);

        // Valid genesis + valid 128-hex IP enode seeder enables Save and
        // dispatches event.
        const String validSeeder =
            'enode://$kTestValidEnodeIdA@192.0.2.5:35995';
        await tester.enterText(
          find.byKey(const Key('embedded_chain_seeders_input')),
          validSeeder,
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('embedded_chain_config_save_button')),
        );
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.saveEmbeddedNodeChainConfig(
            chainId: 73404,
            config: EmbeddedNodeChainConfig(
              genesisFilePath: validGenesis.path,
              seeders: const <String>[validSeeder],
            ),
          ),
        ).called(1);
        expect(
          find.byKey(const Key('embedded_node_genesis_warning')),
          findsNothing,
        );
        expect(find.text(validGenesis.path), findsOneWidget);
      },
    );

    testWidgets(
      'Chain 1 wipe dialog shows standalone znnd shared directory notice',
      (WidgetTester tester) async {
        await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          chainStatus: const EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: '/znn/data',
          ),
        );
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'Chain 1 uses the same default data directory as a standalone znnd '
            'node.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'custom Chain 73404 wipe-only dialog omits Chain 1 notice and honors '
      'restartAfterWipe=false even if genesis appears before confirming',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            configError: EmbeddedNodeGenesisRequiredException(
              chainId: 73404,
              defaultGenesisPath: path.join(chain73404Dir, 'genesis.json'),
            ),
          ),
        );

        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wipe Chain 73404 sync data'), findsOneWidget);
        expect(
          find.textContaining('Chain 1 uses the same default data directory'),
          findsNothing,
        );

        // Place valid genesis status BEFORE confirming the wipe-only dialog.
        when(() => harness.repo.getEmbeddedNodeChainStatus(73404)).thenReturn(
          EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: path.join(chain73404Dir, 'genesis.json'),
          ),
        );

        await tester.tap(find.text('Wipe data'));
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: 73404,
            disconnectActiveWebSocket: true,
          ),
        ).called(1);
        verifyNever(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        expect(harness.nodeBloc.state.isDisconnected, isTrue);
      },
    );

    testWidgets(
      'displays standalone znnd config warning banner and gates '
      'config-mutating actions behind explicit confirmation before approving',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
              customDataPath: '/ssd/znnd',
              customWalletPath: '/ssd/wallet',
            ),
          ),
        );

        expect(
          find.byKey(const Key('embedded_node_external_config_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Standalone znnd configuration detected'),
          findsOneWidget,
        );
        expect(find.textContaining('Producer section'), findsOneWidget);
        expect(find.textContaining('/ssd/znnd'), findsOneWidget);
        expect(find.textContaining('/ssd/wallet'), findsOneWidget);
        expect(
          find.byKey(const Key('embedded_node_approve_external_config_button')),
          findsOneWidget,
        );

        // 1. Restart on custom chain requires external config approval ->
        //    canceling aborts cleanly without approving or restarting.
        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Restart node').last);
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        verifyNever(
          () => harness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verifyNever(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );

        // 2. Banner approve button confirms and updates UI badge to approved.
        await tester.tap(
          find.byKey(const Key('embedded_node_approve_external_config_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);
        await tester.tap(find.text('Approve & continue'));
        await tester.pumpAndSettle();

        verify(
          () => harness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: '1|9:/ssd/znnd|11:/ssd/wallet',
          ),
        ).called(1);
        expect(find.text('Config updates approved'), findsOneWidget);
        expect(
          find.byKey(const Key('embedded_node_approve_external_config_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'gates Configure chain save behind external config confirmation dialog',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harnessA = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
            ),
          ),
        );

        await tester.tap(
          find.byKey(const Key('embedded_node_configure_chain_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('embedded_chain_genesis_input')),
          validGenesis.path,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('embedded_chain_config_save_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);

        // Cancel -> does NOT approve or save.
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        verifyNever(
          () => harnessA.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verifyNever(
          () => harnessA.repo.saveEmbeddedNodeChainConfig(
            chainId: any(named: 'chainId'),
            config: any(named: 'config'),
          ),
        );

        // Confirm -> approves and saves!
        await tester.tap(
          find.byKey(const Key('embedded_chain_config_save_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve & continue'));
        await tester.pumpAndSettle();
        verify(
          () => harnessA.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: '1|-1:|-1:',
          ),
        ).called(1);
        verify(
          () => harnessA.repo.saveEmbeddedNodeChainConfig(
            chainId: 73404,
            config: EmbeddedNodeChainConfig(genesisFilePath: validGenesis.path),
          ),
        ).called(1);
      },
    );

    testWidgets(
      'gates non-mainnet Chain ID switch behind external config confirmation '
      'dialog',
      (WidgetTester tester) async {
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harnessB = await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          chainStatus: const EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: '/znn',
            externalConfig: EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/ssd/znnd',
            ),
          ),
        );

        // Expand Chain identifier collapsible card and tap "Chain 3".
        await tester.ensureVisible(find.text('Chain identifier'));
        await tester.tap(find.text('Chain identifier'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Chain 3'));
        await tester.tap(find.text('Chain 3'));
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        verifyNever(() => harnessB.repo.saveClientChainId(3));

        await tester.tap(find.text('Chain 3'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve & continue'));
        await tester.pumpAndSettle();
        verify(
          () => harnessB.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: '0|9:/ssd/znnd|-1:',
          ),
        ).called(1);
        verify(() => harnessB.repo.saveClientChainId(3)).called(1);
      },
    );

    testWidgets(
      'disables Wipe & resync on Chain 1 and shows notice when standalone '
      'znnd config specifies a custom DataPath',
      (WidgetTester tester) async {
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 1,
          chainStatus: const EmbeddedNodeChainStatus(
            chainId: 1,
            dataPath: '/znn',
            externalConfig: EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/mnt/nvme/znn',
            ),
          ),
        );

        expect(
          find.byKey(const Key('embedded_node_custom_data_path_wipe_notice')),
          findsOneWidget,
        );
        expect(find.textContaining('/mnt/nvme/znn'), findsWidgets);

        final SyriusPillButton wipeButton = tester.widget<SyriusPillButton>(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        expect(wipeButton.onPressed, isNull);

        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
      },
    );

    testWidgets(
      'gates restarting wipe behind external config approval while wipe-only '
      'does not require external config approval',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );

        // Part A: Restarting wipe on Chain 73404 with unapproved standalone
        // config -> Cancel aborts wipe; Approve proceeds with wipe & resync.
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        restartingHarness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
            ),
          ),
        );

        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wipe Chain 73404 data & resync'), findsOneWidget);
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);

        // Cancel approval -> MUST NOT approve or wipe!
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        verifyNever(
          () => restartingHarness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verifyNever(
          () => restartingHarness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );

        // Confirm approval -> approves, wipes, and restarts!
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);
        await tester.tap(find.text('Approve & continue'));
        await tester.pumpAndSettle();

        verify(
          () => restartingHarness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: '1|-1:|-1:',
          ),
        ).called(1);
        verify(
          () => restartingHarness.repo.wipeEmbeddedNodeChainData(
            chainId: 73404,
            disconnectActiveWebSocket: true,
          ),
        ).called(1);
        verify(
          () => restartingHarness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).called(1);

        // Part B: Wipe-only (on remote node) with unapproved standalone config
        // -> MUST NOT ask for external config approval!
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        wipeOnlyHarness = await pumpSettingsNodePane(
          tester,
          activeNode: 'wss://remote.example:35998',
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
            ),
          ),
        );

        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wipe Chain 73404 sync data'), findsOneWidget);
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();

        expect(find.text('Update shared znnd config?'), findsNothing);
        verifyNever(
          () => wipeOnlyHarness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verify(
          () => wipeOnlyHarness.repo.wipeEmbeddedNodeChainData(
            chainId: 73404,
            disconnectActiveWebSocket: false,
          ),
        ).called(1);
      },
    );

    testWidgets(
      'refuses approval and aborts Restart when config.json mutates on disk '
      'while external config confirmation dialog is open',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/data/A',
            ),
          ),
        );

        expect(find.textContaining('/data/A'), findsOneWidget);

        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Restart node').last);
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);

        // Mutate on-disk config from /data/A -> /data/B BEFORE confirming!
        when(() => harness.repo.getEmbeddedNodeChainStatus(73404)).thenReturn(
          EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/data/B',
            ),
          ),
        );

        await tester.tap(find.text('Approve & continue'));
        await tester.pumpAndSettle();

        // Approval MUST be refused, Restart MUST abort, and banner MUST refresh
        // to show /data/B!
        verifyNever(
          () => harness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verifyNever(
          () => harness.repo.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        expect(find.textContaining('/data/B'), findsOneWidget);
        expect(
          harness.nodeBloc.state.embeddedExternalConfig.modificationApproved,
          isFalse,
        );
      },
    );

    testWidgets(
      're-reads external config approval right before dispatching a restarting '
      'wipe if config.json mutated while the wipe confirmation dialog was open',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
          ),
        );

        // Open Wipe & resync dialog while no standalone config is detected.
        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wipe Chain 73404 data & resync'), findsOneWidget);

        // Mutate config.json on disk while the wipe confirmation dialog is open
        // so external config approval is now required!
        when(() => harness.repo.getEmbeddedNodeChainStatus(73404)).thenReturn(
          EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
            ),
          ),
        );

        // Confirm wipe dialog -> MUST detect mutated config and show external
        // config approval dialog before dispatching any wipe!
        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.text('Update shared znnd config?'), findsOneWidget);

        // Cancel external config approval -> ZERO sync data deleted!
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();

        verifyNever(
          () => harness.repo.approveEmbeddedExternalConfig(
            expectedFingerprint: any(named: 'expectedFingerprint'),
          ),
        );
        verifyNever(
          () => harness.repo.incrementHtlcWipeGeneration(
            chainId: any(named: 'chainId'),
          ),
        );
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
      },
    );

    testWidgets(
      'aborts restarting wipe without external config approval or data '
      'deletion when genesis becomes invalid while wipe dialog is open',
      (WidgetTester tester) async {
        final String chain73404Dir = path.join(
          tempDir.path,
          'chains',
          'chain-73404',
        );
        final File validGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final ({
          _MockNodeManagementRepository repo,
          NodeManagementBloc nodeBloc,
          _MockNodeSyncStatusCubit syncCubit,
          _MockStatsApi mockStats,
        })
        harness = await pumpSettingsNodePane(
          tester,
          clientChainId: 73404,
          connectedChainId: 73404,
          chainStatus: EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            effectiveGenesisFilePath: validGenesis.path,
          ),
        );

        await tester.tap(
          find.byKey(const Key('embedded_node_wipe_resync_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wipe Chain 73404 data & resync'), findsOneWidget);

        // Genesis becomes missing AND an unapproved external config appears
        // while the Wipe & resync dialog is open.
        final EmbeddedNodeGenesisRequiredException missingGenesis =
            EmbeddedNodeGenesisRequiredException(
              chainId: 73404,
              defaultGenesisPath: validGenesis.path,
            );
        when(() => harness.repo.getEmbeddedNodeChainStatus(73404)).thenReturn(
          EmbeddedNodeChainStatus(
            chainId: 73404,
            dataPath: chain73404Dir,
            configError: missingGenesis,
            externalConfig: const EmbeddedNodeExternalConfigInfo(
              configExists: true,
              hasProducerSection: true,
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('dialog_confirm_button')));
        await tester.pumpAndSettle();

        // Must NOT prompt for external config approval, disconnect, stop, or
        // wipe any sync data; must refresh embeddedNodeConfigError and report
        // the genesis error.
        expect(find.text('Update shared znnd config?'), findsNothing);
        verifyNever(harness.repo.disconnectFromNode);
        verifyNever(harness.repo.stopEmbeddedNode);
        verifyNever(
          () => harness.repo.incrementHtlcWipeGeneration(
            chainId: any(named: 'chainId'),
          ),
        );
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
        verify(
          () => harness.repo.reportError(missingGenesis, any()),
        ).called(1);
        expect(
          harness.nodeBloc.state.embeddedNodeConfigError,
          missingGenesis,
        );
        expect(harness.nodeBloc.state.isDisconnected, isFalse);
      },
    );
  });
}
