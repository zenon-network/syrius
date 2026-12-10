import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_theme_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/pair.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _FakeAddress extends Fake implements Address {}

void _setClipboardText(String? text) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (
        MethodCall call,
      ) async {
        if (call.method == 'Clipboard.getData') {
          return text == null ? null : <String, dynamic>{'text': text};
        }
        return null;
      });
}

void main() {
  initHydratedStorage();

  const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockStatsApi mockStatsApi;
  late _MockSharedPrefsService mockPrefs;
  late Zenon? previousZenon;
  late SharedPrefsService? previousPrefs;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousAddressLabels;
  late String? previousCurrentNode;

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
  });

  setUp(() {
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockStatsApi = _MockStatsApi();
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

    app.zenon = mockZenon;
    app.sharedPrefsService = mockPrefs;
    kSelectedAddress = selfAddress;
    kDefaultAddressList = <String?>[selfAddress];
    kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};
    kCurrentNode = kEmbeddedNode;
  });

  tearDown(() {
    app.zenon = previousZenon;
    app.sharedPrefsService = previousPrefs;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap = previousAddressLabels;
    kCurrentNode = previousCurrentNode;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpSecurityPane(
    WidgetTester tester,
    SettingsSecurityBloc secBloc,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
              settingsSecurityBloc: secBloc,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Security'));
    await tester.pumpAndSettle();
  }

  group(
    'SettingsTabChild Security pane paste & copy controls (Issue #143 / PR #155)',
    () {
      testWidgets(
        'Sign a message uses PasteContentButton, enables Sign button on paste, '
        'and shows CopyToClipboardButton on signature and public key outputs',
        (WidgetTester tester) async {
          _setClipboardText('payload to sign');
          final SettingsSecurityBloc bloc = SettingsSecurityBloc(
            initialAutoLockMinutes: 15,
            initialAutoEraseAttempts: 3,
            prefsService: mockPrefs,
            signBytes: (_) async => Signature('deadbeef', 'cafebabe'),
          );
          addTearDown(bloc.close);

          await pumpSecurityPane(tester, bloc);

          final Finder signHeader = find.text('Sign a message');
          await tester.ensureVisible(signHeader);
          await tester.tap(signHeader);
          await tester.pumpAndSettle();

          final Finder signCard = find.ancestor(
            of: signHeader,
            matching: find.byType(SyriusCard),
          );
          final Finder signPasteButton = find.descendant(
            of: signCard,
            matching: find.byType(PasteContentButton),
          );
          expect(signPasteButton, findsOneWidget);
          expect(
            find.descendant(
              of: signCard,
              matching: find.byType(CopyToClipboardButton),
            ),
            findsNothing,
          );

          final Finder signButtonFinder = find.descendant(
            of: signCard,
            matching: find.widgetWithText(SyriusPillButton, 'Sign'),
          );
          expect(
            tester.widget<SyriusPillButton>(signButtonFinder).onPressed,
            isNull,
          );

          await tester.tap(signPasteButton);
          await tester.pump();

          expect(find.text('payload to sign'), findsOneWidget);
          expect(
            tester.widget<SyriusPillButton>(signButtonFinder).onPressed,
            isNotNull,
          );

          await tester.tap(signButtonFinder);
          await tester.pumpAndSettle();

          expect(find.text('deadbeef'), findsOneWidget);
          expect(find.text('cafebabe'), findsOneWidget);
          expect(
            find.descendant(
              of: signCard,
              matching: find.byType(CopyToClipboardButton),
            ),
            findsNWidgets(2),
          );
        },
      );

      testWidgets(
        'Verify a signature uses PasteContentButton on all three inputs and '
        'enables Verify button once all three fields are pasted',
        (WidgetTester tester) async {
          final List<String> clipboardValues = <String>[
            'hello',
            'aabbcc',
            'ddeeff',
          ];
          int pasteIndex = 0;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, (
                MethodCall call,
              ) async {
                if (call.method == 'Clipboard.getData') {
                  return <String, dynamic>{
                    'text': clipboardValues[pasteIndex++],
                  };
                }
                return null;
              });

          final SettingsSecurityBloc bloc = SettingsSecurityBloc(
            initialAutoLockMinutes: 15,
            initialAutoEraseAttempts: 3,
            prefsService: mockPrefs,
          );
          addTearDown(bloc.close);

          await pumpSecurityPane(tester, bloc);

          final Finder verifyHeader = find.text('Verify a signature');
          await tester.ensureVisible(verifyHeader);
          await tester.tap(verifyHeader);
          await tester.pumpAndSettle();

          final Finder verifyCard = find.ancestor(
            of: verifyHeader,
            matching: find.byType(SyriusCard),
          );
          final Finder pasteButtons = find.descendant(
            of: verifyCard,
            matching: find.byType(PasteContentButton),
          );
          expect(pasteButtons, findsNWidgets(3));

          final Finder verifyButtonFinder = find.descendant(
            of: verifyCard,
            matching: find.widgetWithText(SyriusPillButton, 'Verify'),
          );
          expect(
            tester.widget<SyriusPillButton>(verifyButtonFinder).onPressed,
            isNull,
          );

          await tester.tap(pasteButtons.at(0));
          await tester.pump();
          await tester.tap(pasteButtons.at(1));
          await tester.pump();
          await tester.tap(pasteButtons.at(2));
          await tester.pump();

          expect(find.text('hello'), findsOneWidget);
          expect(find.text('aabbcc'), findsOneWidget);
          expect(find.text('ddeeff'), findsOneWidget);
          expect(
            tester.widget<SyriusPillButton>(verifyButtonFinder).onPressed,
            isNotNull,
          );
        },
      );

      testWidgets(
        'Verify file uses PasteContentButton on both hash and public key '
        'inputs',
        (WidgetTester tester) async {
          final SettingsSecurityBloc bloc = SettingsSecurityBloc(
            initialAutoLockMinutes: 15,
            initialAutoEraseAttempts: 3,
            prefsService: mockPrefs,
          );
          addTearDown(bloc.close);

          await pumpSecurityPane(tester, bloc);

          final Finder verifyFileHeader = find.text('Verify file');
          await tester.ensureVisible(verifyFileHeader);
          await tester.tap(verifyFileHeader);
          await tester.pumpAndSettle();

          final Finder verifyFileCard = find.ancestor(
            of: verifyFileHeader,
            matching: find.byType(SyriusCard),
          );
          expect(
            find.descendant(
              of: verifyFileCard,
              matching: find.byType(PasteContentButton),
            ),
            findsNWidgets(2),
          );
        },
      );
    },
  );
}
