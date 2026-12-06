import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:layout/layout.dart';
import 'package:mocktail/mocktail.dart';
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
        _MockNodeSyncStatusCubit syncCubit,
        _MockStatsApi mockStats,
      })
    >
    pumpSettingsNodePane(
      WidgetTester tester, {
      required int clientChainId,
      required EmbeddedNodeChainStatus chainStatus,
      int connectedChainId = 1,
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
      NodeUtils.setCurrentNode(kEmbeddedNode);
      NodeUtils.setConnectedNodeChainId(connectedChainId);

      final _MockNodeManagementRepository repo =
          _MockNodeManagementRepository();
      EmbeddedNodeChainStatus liveStatus = chainStatus;
      when(repo.shuffleCommunityNodes).thenReturn(null);
      when(repo.getAvailableNodes).thenReturn(<String>[kEmbeddedNode]);
      when(
        () => repo.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenReturn(kEmbeddedNode);
      when(repo.getClientChainId).thenReturn(clientChainId);
      when(repo.getNodeChainId).thenAnswer((_) async => connectedChainId);
      when(repo.getFrontierChainId).thenAnswer((_) async => connectedChainId);
      when(() => repo.isConnectedToNode(any())).thenReturn(true);
      when(repo.getAutoReceive).thenReturn(true);
      when(repo.isEmbeddedNodeRunning).thenReturn(true);
      when(() => repo.isDefaultNode(kEmbeddedNode)).thenReturn(true);
      when(() => repo.isCommunityNode(any())).thenReturn(false);
      when(
        () => repo.getEmbeddedNodeChainStatus(any()),
      ).thenAnswer((_) => liveStatus);
      when(repo.disconnectFromNode).thenReturn(null);
      when(repo.stopEmbeddedNode).thenAnswer((_) async {});
      when(
        () => repo.connectToNode(kEmbeddedNode),
      ).thenAnswer((_) async => true);
      when(() => repo.saveSelectedNode(any())).thenAnswer((_) async {});
      when(
        () => repo.resetLastCheckedHtlcBlockHeight(
          chainId: any(named: 'chainId'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => repo.wipeEmbeddedNodeChainData(chainId: any(named: 'chainId')),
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

      return (repo: repo, syncCubit: syncCubit, mockStats: mockStats);
    }

    testWidgets(
      'displays active per-chain data path, confirms Wipe & resync dialog, '
      'and restarts embedded node while refreshing telemetry',
      (WidgetTester tester) async {
        const String chain1DataPath = '/custom/znn';
        final ({
          _MockStatsApi mockStats,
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
          () => harness.repo.wipeEmbeddedNodeChainData(chainId: 1),
        ).called(1);
        verify(
          () => harness.repo.resetLastCheckedHtlcBlockHeight(chainId: 1),
        ).called(1);
        verify(() => harness.repo.connectToNode(kEmbeddedNode)).called(1);
        verify(harness.syncCubit.resetForNodeSwitch).called(1);
        verify(harness.mockStats.networkInfo).called(greaterThanOrEqualTo(1));

        // Restart node button restarts without wiping.
        await tester.tap(find.byKey(const Key('embedded_node_restart_button')));
        await tester.pumpAndSettle();
        verify(() => harness.repo.connectToNode(kEmbeddedNode)).called(1);
        verifyNever(
          () => harness.repo.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
          ),
        );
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
        final File validGenesis = File(path.join(tempDir.path, 'testnet.json'))
          ..writeAsStringSync(
            json.encode(<String, dynamic>{'ChainIdentifier': 73404}),
          );
        final File wrongGenesis = File(path.join(tempDir.path, 'mainnet.json'))
          ..writeAsStringSync(
            json.encode(<String, dynamic>{'ChainIdentifier': 1}),
          );

        final ({
          _MockStatsApi mockStats,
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
          'http://invalid-seeder',
        );
        await tester.pump();
        expect(find.textContaining('Invalid P2P seeder URL'), findsOneWidget);

        // Valid genesis + valid enode seeder enables Save and dispatches event.
        const String validSeeder = 'enode://abcdef123456@192.0.2.5:35995';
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
  });
}
