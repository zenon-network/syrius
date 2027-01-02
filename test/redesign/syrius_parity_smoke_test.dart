import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/fiat_price_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/in_flight_tx_tracker.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_theme_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/pair.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _FakeAddress extends Fake implements Address {}

AccountBlock _buildPendingReceiveBlock({
  required String fromAddress,
  required String toAddress,
  required BigInt amount,
  String hash =
      '00000000000000000000000000000000000000000000000000000000000000ab',
  bool confirmed = true,
}) {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': 2,
    'hash': hash,
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 3281900,
    },
    'address': fromAddress,
    'toAddress': toAddress,
    'amount': amount.toString(),
    'tokenStandard': znnTokenStandard,
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': '',
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': kZnnCoin.toJson(),
    'confirmationDetail': confirmed
        ? <String, dynamic>{
            'numConfirmations': 2,
            'momentumHeight': 3281900,
            'momentumHash': emptyHash.toString(),
            'momentumTimestamp':
                DateTime.now().millisecondsSinceEpoch ~/ 1000 - 120,
          }
        : null,
  });
}

Widget _wrapThemed(Widget child, {required ThemeData theme}) {
  return MaterialApp(
    theme: theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
  const String counterpartyAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockStatsApi mockStatsApi;
  late _MockEmbeddedApi mockEmbeddedApi;
  late _MockPlasmaApi mockPlasmaApi;
  late _MockPillarApi mockPillarApi;
  late _MockSentinelApi mockSentinelApi;
  late _MockStakeApi mockStakeApi;
  late _MockTokenApi mockTokenApi;

  late Zenon? previousZenon;
  late SharedPrefsService? previousPrefs;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousAddressLabels;

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
  });

  setUp(() {
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockStatsApi = _MockStatsApi();
    mockEmbeddedApi = _MockEmbeddedApi();
    mockPlasmaApi = _MockPlasmaApi();
    mockPillarApi = _MockPillarApi();
    mockSentinelApi = _MockSentinelApi();
    mockStakeApi = _MockStakeApi();
    mockTokenApi = _MockTokenApi();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
    when(() => mockZenon.stats).thenReturn(mockStatsApi);
    when(() => mockZenon.embedded).thenReturn(mockEmbeddedApi);
    when(() => mockEmbeddedApi.plasma).thenReturn(mockPlasmaApi);
    when(() => mockEmbeddedApi.pillar).thenReturn(mockPillarApi);
    when(() => mockEmbeddedApi.sentinel).thenReturn(mockSentinelApi);
    when(() => mockEmbeddedApi.stake).thenReturn(mockStakeApi);
    when(() => mockEmbeddedApi.token).thenReturn(mockTokenApi);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => const Stream<bool>.empty());

    final AccountInfo fundedAccount = AccountInfo(
      address: selfAddress,
      blockCount: 7,
      balanceInfoList: <BalanceInfoListItem>[
        BalanceInfoListItem(
          token: kZnnCoin,
          balance: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
        ),
        BalanceInfoListItem(
          token: kQsrCoin,
          balance: BigInt.from(1000) * BigInt.from(10).pow(coinDecimals),
        ),
      ],
    );
    when(
      () => mockLedgerApi.getAccountInfoByAddress(any()),
    ).thenAnswer((_) async => fundedAccount);
    when(
      () => mockLedgerApi.getAccountBlocksByPage(
        any(),
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
    );
    when(
      () => mockLedgerApi.getAccountBlocksByHeight(any(), any(), any()),
    ).thenAnswer(
      (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
    );
    when(() => mockLedgerApi.getFrontierMomentum()).thenAnswer(
      (_) async => Momentum.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': 3281904,
        'timestamp': 1700000000,
        'data': '',
        'content': const <dynamic>[],
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'producer': selfAddress,
      }),
    );
    when(() => mockPlasmaApi.get(any())).thenAnswer(
      (_) async => PlasmaInfo(
        currentPlasma: 1000000,
        maxPlasma: 1000000,
        qsrAmount: BigInt.from(120) * BigInt.from(10).pow(coinDecimals),
      ),
    );
    final UncollectedReward zeroReward = UncollectedReward.fromJson(
      const <String, dynamic>{
        'address': selfAddress,
        'znnAmount': '0',
        'qsrAmount': '0',
      },
    );
    when(
      () => mockPillarApi.getUncollectedReward(any()),
    ).thenAnswer((_) async => zeroReward);
    when(
      () => mockSentinelApi.getUncollectedReward(any()),
    ).thenAnswer((_) async => zeroReward);
    when(
      () => mockStakeApi.getUncollectedReward(any()),
    ).thenAnswer((_) async => zeroReward);
    when(
      () => mockTokenApi.getAll(
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => TokenList(count: 2, list: <Token>[kZnnCoin, kQsrCoin]),
    );
    when(() => mockStatsApi.networkInfo()).thenAnswer(
      (_) async => NetworkInfo.fromJson(const <String, dynamic>{
        'numPeers': 12,
        'self': <String, dynamic>{'publicKey': 'pk', 'ip': '127.0.0.1'},
        'peers': <dynamic>[],
      }),
    );
    when(() => mockStatsApi.processInfo()).thenAnswer(
      (_) async => ProcessInfo.fromJson(const <String, dynamic>{
        'version': 'v0.0.8',
        'commit': 'abcdef12',
      }),
    );
    when(() => mockStatsApi.osInfo()).thenAnswer(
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

    previousZenon = app.zenon;
    previousPrefs = app.sharedPrefsService;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.from(kDefaultAddressList);
    previousAddressLabels = Map<String, String>.from(kAddressLabelMap);

    final _MockSharedPrefsService mockPrefs = _MockSharedPrefsService();
    when(
      () => mockPrefs.get(any(), defaultValue: any(named: 'defaultValue')),
    ).thenAnswer((Invocation inv) => inv.namedArguments[#defaultValue]);
    when(() => mockPrefs.put(any(), any<dynamic>())).thenAnswer((_) async {});

    app.zenon = mockZenon;
    app.sharedPrefsService = mockPrefs;
    kSelectedAddress = selfAddress;
    kDefaultAddressList = <String?>[selfAddress];
    kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};
  });

  tearDown(() {
    app.zenon = previousZenon;
    app.sharedPrefsService = previousPrefs;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap = previousAddressLabels;
  });

  group('Phase 3 dark & light reskin parity smoke tests', () {
    testWidgets(
      'DashboardTabChild renders USD values, hidden-balance masking, and '
      'in-flight pending card across dark and light themes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
            zenon: mockZenon,
          )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
          addTearDown(balanceBloc.close);

          final _MockLatestTransactionsBloc latestBloc =
              _MockLatestTransactionsBloc();
          const InfiniteListState<AccountBlock> emptyList =
              InfiniteListState<AccountBlock>(
                status: InfiniteListStatus.success,
                data: <AccountBlock>[],
                hasReachedMax: true,
              );
          when(() => latestBloc.state).thenReturn(emptyList);
          whenListen<InfiniteListState<AccountBlock>>(
            latestBloc,
            const Stream<InfiniteListState<AccountBlock>>.empty(),
            initialState: emptyList,
          );

          final _MockPendingTransactionsBloc pendingBloc =
              _MockPendingTransactionsBloc();
          when(() => pendingBloc.state).thenReturn(emptyList);
          whenListen<InfiniteListState<AccountBlock>>(
            pendingBloc,
            const Stream<InfiniteListState<AccountBlock>>.empty(),
            initialState: emptyList,
          );

          final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
          final ShellNavigationController shellNav =
              ShellNavigationController();
          final SelectedAddressNotifier addrNotifier =
              SelectedAddressNotifier();
          uiPrefs.showFiatValues = true;
          final FiatPriceService fiatService = FiatPriceService(
            fetcher: () async => FiatPriceSnapshot(
              znnUsd: 1,
              qsrUsd: 0.1,
              updatedAt: DateTime(2026, 11, 28, 12),
            ),
          );
          await fiatService.refresh();
          final InFlightTxTracker txTracker = InFlightTxTracker(
            pollInterval: const Duration(hours: 1),
            blockFetcher: (_) async => null,
          );
          final String txId = txTracker.trackSending(
            fromAddress: selfAddress,
            label: 'Sending 12.5 ZNN',
            amountDisplay: '12.5',
            symbol: 'ZNN',
          );
          txTracker.markBroadcast(
            txId,
            hash: Hash.parse(
              '00000000000000000000000000000000'
              '00000000000000000000000000000001',
            ),
          );
          addTearDown(() {
            uiPrefs.dispose();
            shellNav.dispose();
            addrNotifier.dispose();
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
                ChangeNotifierProvider<FiatPriceService>.value(
                  value: fiatService,
                ),
                ChangeNotifierProvider<InFlightTxTracker>.value(
                  value: txTracker,
                ),
                BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
                BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
                BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              ],
              child: _wrapThemed(const DashboardTabChild(), theme: theme),
            ),
          );
          await tester.pumpAndSettle();

          // Visible balances + USD formatting (100 ZNN @ $1 + 1000 QSR @ $0.1).
          expect(find.textContaining(r'$100.00'), findsWidgets);
          expect(find.textContaining(r'≈ $200.00'), findsOneWidget);
          // In-flight Pending accordion auto-opened for active block.
          expect(find.text('Sending 12.5 ZNN'), findsOneWidget);

          // Toggle Hide Balances -> dots mask ZNN & USD.
          uiPrefs.hideBalances = true;
          await tester.pumpAndSettle();
          expect(find.textContaining('••••'), findsWidgets);
          expect(tester.takeException(), isNull);

          // Unmount and dispose timers before testWidgets checks invariants.
          await tester.pumpWidget(const SizedBox.shrink());
          txTracker.dispose();
          fiatService.dispose();
        }
      },
    );

    testWidgets(
      'DashboardTabChild shows Pending instead of an age until a sent payment '
      'is confirmed',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);
        final InfiniteListState<AccountBlock> activity =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                _buildPendingReceiveBlock(
                  fromAddress: selfAddress,
                  toAddress: counterpartyAddress,
                  amount: BigInt.from(3 * oneZnn),
                  hash: 'cd'.padLeft(64, '0'),
                  confirmed: false,
                ),
                _buildPendingReceiveBlock(
                  fromAddress: selfAddress,
                  toAddress: counterpartyAddress,
                  amount: BigInt.from(2 * oneZnn),
                ),
              ],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(activity);
        when(
          () => latestBloc.isLoadingMoreListenable,
        ).thenReturn(ValueNotifier<bool>(false));
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: activity,
        );
        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyList =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyList);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyList,
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>(
                create: (_) => AppUiPreferencesNotifier(),
              ),
              Provider<ShellNavigationController>(
                create: (_) => ShellNavigationController(),
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>(
                create: (_) => SelectedAddressNotifier(),
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapThemed(
              const DashboardTabChild(),
              theme: AppTheme.darkTheme,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pending'), findsOneWidget);
        expect(find.text('2 min'), findsOneWidget);
        expect(find.textContaining(RegExp(r'^\d+ d$')), findsNothing);
      },
    );

    testWidgets(
      'TransferTabChild renders high-contrast dark-ink Receive QR and pending '
      'To receive rows across dark and light themes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
            zenon: mockZenon,
          )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
          addTearDown(balanceBloc.close);

          final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
          when(() => sendBloc.state).thenReturn(const SendTransactionState());
          whenListen<SendTransactionState>(
            sendBloc,
            const Stream<SendTransactionState>.empty(),
            initialState: const SendTransactionState(),
          );

          final AccountBlock pendingBlock = _buildPendingReceiveBlock(
            fromAddress: counterpartyAddress,
            toAddress: selfAddress,
            amount: BigInt.from(25) * BigInt.from(10).pow(coinDecimals),
          );
          final InfiniteListState<AccountBlock> pendingState =
              InfiniteListState<AccountBlock>(
                status: InfiniteListStatus.success,
                data: <AccountBlock>[pendingBlock],
                hasReachedMax: true,
              );
          final _MockPendingTransactionsBloc pendingBloc =
              _MockPendingTransactionsBloc();
          when(() => pendingBloc.state).thenReturn(pendingState);
          whenListen<InfiniteListState<AccountBlock>>(
            pendingBloc,
            const Stream<InfiniteListState<AccountBlock>>.empty(),
            initialState: pendingState,
          );

          final NodeSyncStatusState syncedState = NodeSyncStatusState(
            status: TimerStatus.success,
            data: Pair<SyncState, SyncInfo>(
              SyncState.syncDone,
              SyncInfo.fromJson(const <String, dynamic>{
                'state': 2,
                'currentHeight': 3281904,
                'targetHeight': 3281904,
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

          final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
          final ShellNavigationController shellNav =
              ShellNavigationController();
          addTearDown(() {
            uiPrefs.dispose();
            shellNav.dispose();
          });

          await tester.pumpWidget(
            MultiProvider(
              providers: <SingleChildWidget>[
                ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                  value: uiPrefs,
                ),
                Provider<ShellNavigationController>.value(value: shellNav),
                BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
                BlocProvider<SendTransactionBloc>.value(value: sendBloc),
                BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
                BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
              ],
              child: _wrapThemed(const TransferTabChild(), theme: theme),
            ),
          );
          await tester.pumpAndSettle();

          // Pending "To receive" row renders cleanly without crash.
          expect(find.text('To receive'), findsOneWidget);
          expect(find.textContaining('25'), findsWidgets);

          // Switch to Receive mode and reveal QR.
          await tester.tap(
            find.descendant(
              of: find.byType(SyriusSegmentedControl<TransferMode>),
              matching: find.text('Receive'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Show QR'));
          await tester.pumpAndSettle();

          expect(find.text('Hide QR'), findsOneWidget);
          expect(find.text('Copy payment link'), findsOneWidget);
          expect(find.text('Save'), findsOneWidget);

          // Verify QR uses reskinned ReceiveQrImage (no legacy IconButtons).
          expect(find.byType(ReceiveQrImage), findsOneWidget);
          expect(find.byType(PrettyQrView), findsOneWidget);
          expect(find.byIcon(Icons.share_rounded), findsNothing);
          expect(find.byIcon(Icons.save_alt_rounded), findsNothing);
          expect(tester.takeException(), isNull);

          // Unmount cleanly so each theme iteration starts fresh.
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets(
      'SettingsTabChild switches across Display, Wallet, and About (with '
      'ReleaseUpdateService badge) across dark and light themes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
            zenon: mockZenon,
          )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
          addTearDown(balanceBloc.close);

          final NodeSyncStatusState syncedState = NodeSyncStatusState(
            status: TimerStatus.success,
            data: Pair<SyncState, SyncInfo>(
              SyncState.syncDone,
              SyncInfo.fromJson(const <String, dynamic>{
                'state': 2,
                'currentHeight': 3281904,
                'targetHeight': 3281904,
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

          final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
          final ShellNavigationController shellNav =
              ShellNavigationController();
          final SelectedAddressNotifier addrNotifier =
              SelectedAddressNotifier();
          final AppThemeNotifier themeNotifier = AppThemeNotifier();
          final TextScalingNotifier textScalingNotifier = TextScalingNotifier();
          final ReleaseUpdateService updateService = ReleaseUpdateService(
            currentSyriusVersion: '0.2.5',
            currentEmbeddedNodeVersion: 'v0.0.8',
            fetcher: (String repo) async => ReleaseInfo(
              repo: repo,
              tagName: repo == ReleaseUpdateService.kSyriusRepo
                  ? 'v0.3.0'
                  : 'v0.0.10-alphanet',
              version: repo == ReleaseUpdateService.kSyriusRepo
                  ? '0.3.0'
                  : '0.0.10',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases',
              isNewer: false,
            ),
          );
          await updateService.checkNow();
          addTearDown(() {
            uiPrefs.dispose();
            shellNav.dispose();
            addrNotifier.dispose();
            themeNotifier.dispose();
            textScalingNotifier.dispose();
            updateService.dispose();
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
                ChangeNotifierProvider<ReleaseUpdateService>.value(
                  value: updateService,
                ),
                BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
                BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
              ],
              child: _wrapThemed(
                SettingsTabChild(
                  () {},
                  onStepperNotificationSeeMorePressed: () {},
                  onNodeChangedCallback: () {},
                ),
                theme: theme,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Switch to Display pane (Screen 32).
          await tester.tap(find.text('Display'));
          await tester.pumpAndSettle();
          expect(find.text('Dollar values'), findsOneWidget);
          expect(find.text('Small'), findsOneWidget);
          expect(find.text('Default'), findsOneWidget);
          expect(find.text('Large'), findsOneWidget);

          // Switch to Wallet pane (Screen 33).
          await tester.tap(find.text('Wallet'));
          await tester.pumpAndSettle();
          expect(find.text('Modes'), findsOneWidget);
          expect(find.text('Delete cache'), findsOneWidget);

          // Switch to About pane (Screen 36) and check update pill.
          await tester.tap(find.text('About'));
          await tester.pumpAndSettle();
          expect(find.text('0.3.0 is out'), findsOneWidget);
          expect(find.text('Download and verify'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets(
      'Sign-up and wallet-restore onboarding screens render cleanly in both '
      'dark and light themes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<String> sampleWords = Mnemonic.generateMnemonic(
          128,
        ).split(' ');

        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          // Screen 43: Welcome
          await tester.pumpWidget(
            _wrapThemed(const AccessWalletScreen(), theme: theme),
          );
          await tester.pumpAndSettle();
          expect(find.text('Welcome'), findsOneWidget);
          expect(find.text('Create wallet'), findsOneWidget);
          expect(find.text('Import wallet'), findsOneWidget);
          expect(find.text('Hardware wallet'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());

          // New Wallet Step 1: Seed choice (12 / 24 toggle)
          await tester.pumpWidget(
            _wrapThemed(const NewWalletSeedChoiceScreen(), theme: theme),
          );
          await tester.pumpAndSettle();
          expect(find.text('12 words'), findsOneWidget);
          expect(find.text('24 words'), findsOneWidget);
          await tester.tap(find.text('24 words'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());

          // Screen 45: Confirm 3 words quiz
          await tester.pumpWidget(
            _wrapThemed(
              NewWalletConfirmSeedScreen(
                sampleWords,
                randomIndexes: const <int>[1, 4, 8],
              ),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('0 of 3 done.'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());

          // Screen 44: Import wallet (any-extension drop + 24-word paste)
          await tester.pumpWidget(
            _wrapThemed(const ImportWalletSeedChoiceScreen(), theme: theme),
          );
          await tester.pumpAndSettle();
          final DropTarget dropTarget = tester.widget<DropTarget>(
            find.byType(DropTarget),
          );
          dropTarget.onDragDone!(
            DropDoneDetails(
              files: <DropItem>[DropItemFile('/tmp/my_backup.custom')],
              localPosition: Offset.zero,
              globalPosition: Offset.zero,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('/tmp/my_backup.custom'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());

          // Screen 46: Wallet Ready frosted glass card
          await tester.pumpWidget(
            _wrapThemed(const WalletSuccessScreen(), theme: theme),
          );
          await tester.pumpAndSettle();
          expect(find.byType(SyriusGlassCard), findsOneWidget);
          expect(find.text('Your wallet is ready'), findsOneWidget);
          expect(find.text('Open wallet'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  });
}
