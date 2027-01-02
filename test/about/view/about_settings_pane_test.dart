import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_theme_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/pair.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockAboutBloc extends MockBloc<AboutEvent, AboutState>
    implements AboutBloc {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockProcessInfo extends Mock implements ProcessInfo {}

class _FakeAddress extends Fake implements Address {}

class _FakeReleaseUpdateService extends ReleaseUpdateService {
  _FakeReleaseUpdateService();

  int checkNowCalls = 0;

  @override
  Future<void> checkNow({bool force = false}) async {
    checkNowCalls += 1;
  }
}

void main() {
  const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockStatsApi mockStatsApi;
  late _MockAboutBloc mockAboutBloc;
  late _MockSharedPrefsService mockPrefs;
  late Zenon? previousZenon;
  late SharedPrefsService? previousPrefs;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousAddressLabels;
  late String? previousCurrentNode;
  late WalletFile? previousWalletFile;

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
    registerFallbackValue(const AboutRequested());
  });

  setUp(() {
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockStatsApi = _MockStatsApi();
    mockAboutBloc = _MockAboutBloc();
    mockPrefs = _MockSharedPrefsService();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
    when(() => mockZenon.stats).thenReturn(mockStatsApi);
    when(() => mockWsClient.stop()).thenReturn(null);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
    when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer(
      (_) async => AccountInfo(
        address: selfAddress,
        blockCount: 1,
        balanceInfoList: const <BalanceInfoListItem>[],
      ),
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
    when(() => mockStatsApi.networkInfo()).thenAnswer(
      (_) async => NetworkInfo.fromJson(const <String, dynamic>{
        'numPeers': 2,
        'self': <String, dynamic>{'publicKey': 'pk', 'ip': '127.0.0.1'},
        'peers': <dynamic>[],
      }),
    );
    when(
      () => mockPrefs.get(any(), defaultValue: any(named: 'defaultValue')),
    ).thenAnswer((Invocation inv) => inv.namedArguments[#defaultValue]);
    when(() => mockPrefs.put(any(), any<dynamic>())).thenAnswer((_) async {});

    previousZenon = app.zenon;
    previousPrefs = app.sharedPrefsService;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.from(kDefaultAddressList);
    previousAddressLabels = Map<String, String>.from(kAddressLabelMap);
    previousCurrentNode = kCurrentNode;
    previousWalletFile = kWalletFile;

    app.zenon = mockZenon;
    app.sharedPrefsService = mockPrefs;
    kSelectedAddress = selfAddress;
    kDefaultAddressList = <String?>[selfAddress];
    kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};
    kCurrentNode = kEmbeddedNode;
    kWalletFile = null;
  });

  tearDown(() async {
    await mockAboutBloc.close();
    app.zenon = previousZenon;
    app.sharedPrefsService = previousPrefs;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap = previousAddressLabels;
    kCurrentNode = previousCurrentNode;
    kWalletFile = previousWalletFile;
  });

  Future<void> pumpAboutPane(
    WidgetTester tester, {
    required AboutState aboutState,
    ReleaseUpdateService? updateService,
  }) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    whenListen<AboutState>(
      mockAboutBloc,
      const Stream<AboutState>.empty(),
      initialState: aboutState,
    );

    final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
    final ShellNavigationController shellNav = ShellNavigationController();
    final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
    final AppThemeNotifier themeNotifier = AppThemeNotifier();
    final TextScalingNotifier textScalingNotifier = TextScalingNotifier();
    final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
    final _MockMultipleBalanceBloc balanceBloc = _MockMultipleBalanceBloc();

    final SyncInfo synced = SyncInfo.fromJson(const <String, dynamic>{
      'state': 2,
      'currentHeight': 100,
      'targetHeight': 100,
    });
    when(() => syncCubit.state).thenReturn(
      NodeSyncStatusState(
        status: TimerStatus.success,
        data: Pair<SyncState, SyncInfo>(SyncState.syncDone, synced),
      ),
    );
    when(() => balanceBloc.state).thenReturn(const MultipleBalanceState());

    addTearDown(() {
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
          ChangeNotifierProvider<AppThemeNotifier>.value(value: themeNotifier),
          ChangeNotifierProvider<TextScalingNotifier>.value(
            value: textScalingNotifier,
          ),
          if (updateService != null)
            ChangeNotifierProvider<ReleaseUpdateService>.value(
              value: updateService,
            ),
          BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
          BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SettingsTabChild(
              () {},
              onStepperNotificationSeeMorePressed: () {},
              onNodeChangedCallback: () {},
              aboutBloc: mockAboutBloc,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
  }

  group('SettingsTabChild About pane', () {
    testWidgets(
      'displays Syrius & embedded node versions and triggers Check update',
      (WidgetTester tester) async {
        final _MockProcessInfo processInfo = _MockProcessInfo();
        when(() => processInfo.version).thenReturn('0.0.7');
        final _FakeReleaseUpdateService updateService =
            _FakeReleaseUpdateService();
        addTearDown(updateService.dispose);

        await pumpAboutPane(
          tester,
          aboutState: AboutPopulated(
            nodeInfo: AboutNodeInfo(processInfo: processInfo),
          ),
          updateService: updateService,
        );

        expect(find.text(kWalletVersion), findsOneWidget);
        expect(find.text('0.0.7'), findsOneWidget);
        expect(find.text('Check update'), findsOneWidget);

        await tester.tap(find.text('Check update'));
        await tester.pump();
        expect(updateService.checkNowCalls, 1);
      },
    );

    testWidgets(
      'displays fallback dash when node info fails and expands all community '
      'links',
      (WidgetTester tester) async {
        await pumpAboutPane(
          tester,
          aboutState: AboutFailure(exception: FailureException()),
        );

        expect(find.text('—'), findsOneWidget);

        await tester.tap(find.text('Links'));
        await tester.pumpAndSettle();

        for (final String label in <String>[
          'Zenon Network',
          'Zenon ORG Community Forum',
          'Zenon Tools',
          'Zenon ORG Community',
          'Zenon Hub',
          'Zenon Explorer',
          'Zenon Hub Explorer',
          'Zenon Twitter',
          'Zenon Discord',
          'Zenon Telegram',
          'Zenon Medium',
          'Zenon Github',
          'Zenon Bitcoin Talk',
          'Zenon Reddit',
          'Zenon Youtube',
          'Zenon Wiki',
          'ZenonORG Community Wiki',
          'Zenon Whitepaper',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
      },
    );

    testWidgets(
      'keeps the arrows of collapsed cards at the right edge with and without '
      'a summary',
      (WidgetTester tester) async {
        await pumpAboutPane(
          tester,
          aboutState: const AboutPopulated(nodeInfo: AboutNodeInfo()),
        );

        for (final String title in <String>[
          'Links',
          'This computer',
          'Licences',
        ]) {
          final Finder card = find.ancestor(
            of: find.text(title),
            matching: find.byType(SyriusCard),
          );
          final Finder arrow = find.descendant(
            of: card,
            matching: find.byIcon(Icons.chevron_right_rounded),
          );
          expect(
            tester.getRect(card).right - tester.getRect(arrow).right,
            closeTo(18, 2),
            reason: title,
          );
        }
      },
    );

    testWidgets(
      'expands This computer diagnostics with local paths and text wallet type',
      (WidgetTester tester) async {
        await pumpAboutPane(
          tester,
          aboutState: const AboutPopulated(nodeInfo: AboutNodeInfo()),
        );

        await tester.tap(find.text('This computer'));
        await tester.pumpAndSettle();

        expect(find.text('ZENON MAIN DATA PATH'), findsOneWidget);
        expect(find.text('SYRIUS CACHE PATH'), findsOneWidget);
        expect(find.text('SYRIUS WALLET PATH'), findsOneWidget);
        expect(find.text('SYRIUS WALLET TYPE'), findsOneWidget);
        expect(find.text('ZENON SDK VERSION'), findsOneWidget);
        expect(find.text(znnDefaultPaths.main.absolute.path), findsOneWidget);
        expect(find.text('-'), findsOneWidget);
      },
    );
  });
}
