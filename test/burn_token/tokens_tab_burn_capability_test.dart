import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockEmbedded extends Mock implements EmbeddedApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

Token _buildToken({required String owner, required bool isBurnable}) => Token(
  'Test Token',
  'TST',
  'zenon.org',
  BigInt.from(85),
  0,
  Address.parse(owner),
  TokenStandard.fromBytes(List<int>.filled(TokenStandard.coreSize, 7)),
  BigInt.from(100),
  isBurnable,
  false,
  true,
);

AccountInfo _buildAccountWithToken(String address, Token token, BigInt held) =>
    AccountInfo(
      address: address,
      blockCount: 1,
      balanceInfoList: <BalanceInfoListItem>[
        BalanceInfoListItem(token: token, balance: held),
      ],
    );

void main() {
  initHydratedStorage();

  const String owner = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
  const String holder = 'z1qp3yph55qgresyytz83anynr2f4z39x2z3ej3e';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockEmbedded mockEmbedded;
  late _MockTokenApi mockTokenApi;
  late _MockMultipleBalanceBloc multipleBalanceBloc;
  late _MockSharedPrefsService mockSharedPrefs;
  late Zenon? previousZenon;
  late SharedPrefsService? previousSharedPrefs;

  setUp(() async {
    await Hive.openBox<dynamic>(kFavoriteTokensBox, bytes: Uint8List(0));
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockEmbedded = _MockEmbedded();
    mockTokenApi = _MockTokenApi();
    multipleBalanceBloc = _MockMultipleBalanceBloc();
    mockSharedPrefs = _MockSharedPrefsService();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
    when(() => mockZenon.embedded).thenReturn(mockEmbedded);
    when(() => mockEmbedded.token).thenReturn(mockTokenApi);
    when(
      () => mockSharedPrefs.get(
        any<String>(),
        defaultValue: any<dynamic>(named: 'defaultValue'),
      ),
    ).thenReturn(false);

    previousZenon = app.zenon;
    previousSharedPrefs = app.sharedPrefsService;
    app.zenon = mockZenon;
    app.sharedPrefsService = mockSharedPrefs;

    kSelectedAddress = holder;
    kDefaultAddressList = <String?>[holder];
    kAddressLabelMap = <String, String>{holder: 'Holder'};
  });

  tearDown(() async {
    await multipleBalanceBloc.close();
    await Hive.close();
    app.zenon = previousZenon;
    app.sharedPrefsService = previousSharedPrefs;
    kSelectedAddress = null;
    kDefaultAddressList = <String?>[];
    kAddressLabelMap = <String, String>{};
  });

  Future<void> pumpAndExpandToken(WidgetTester tester, Token token) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    when(
      () => mockTokenApi.getAll(
        pageIndex: any(named: 'pageIndex'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer((_) async => TokenList(count: 1, list: <Token>[token]));

    final String activeAddr = kSelectedAddress!;
    when(() => multipleBalanceBloc.state).thenReturn(
      MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{
          activeAddr: _buildAccountWithToken(
            activeAddr,
            token,
            BigInt.from(10),
          ),
        },
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<AppUiPreferencesNotifier>(
            create: (_) => AppUiPreferencesNotifier(),
          ),
          ChangeNotifierProvider<SelectedAddressNotifier>(
            create: (_) => SelectedAddressNotifier(),
          ),
          BlocProvider<MultipleBalanceBloc>.value(value: multipleBalanceBloc),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TokensTabChild(onStepperNotificationSeeMorePressed: () {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('Test Token'));
    await tester.pumpAndSettle();
  }

  testWidgets('allows a non-owner to burn a publicly burnable token', (
    WidgetTester tester,
  ) async {
    await pumpAndExpandToken(
      tester,
      _buildToken(owner: owner, isBurnable: true),
    );

    final Finder burnButton = find.widgetWithText(SyriusPillButton, 'Burn');
    expect(burnButton, findsOneWidget);
    expect(tester.widget<SyriusPillButton>(burnButton).onPressed, isNotNull);
  });

  testWidgets('allows the owner to burn an owner-only token', (
    WidgetTester tester,
  ) async {
    kSelectedAddress = owner;
    kDefaultAddressList = <String?>[owner];
    kAddressLabelMap = <String, String>{owner: 'Owner'};

    await pumpAndExpandToken(
      tester,
      _buildToken(owner: owner, isBurnable: false),
    );

    // Owner action panel exposes the Burn tab and inline burn submit action
    // even when isBurnable is false.
    expect(find.text('Burn'), findsWidgets);
    expect(find.widgetWithText(SyriusPillButton, 'Burn'), findsOneWidget);
  });

  testWidgets('hides owner-only burn from the selected non-owner', (
    WidgetTester tester,
  ) async {
    kDefaultAddressList = <String?>[holder, owner];
    kAddressLabelMap = <String, String>{holder: 'Holder', owner: 'Owner'};

    await pumpAndExpandToken(
      tester,
      _buildToken(owner: owner, isBurnable: false),
    );

    expect(find.widgetWithText(SyriusPillButton, 'Burn'), findsNothing);
    expect(find.text('Burn'), findsNothing);
  });
}
