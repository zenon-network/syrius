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
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/tab_children_widgets/tokens_tab_child.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockEmbedded extends Mock implements EmbeddedApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _FakeWalletNotification extends Fake implements WalletNotification {}

Token _buildToken({
  required String name,
  required String symbol,
  required String owner,
  required int seedByte,
}) => Token(
  name,
  symbol,
  'zenon.org',
  BigInt.from(85),
  0,
  Address.parse(owner),
  TokenStandard.fromBytes(List<int>.filled(TokenStandard.coreSize, seedByte)),
  BigInt.from(100),
  false,
  false,
  true,
);

void main() {
  initHydratedStorage();

  const String walletOwner = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
  const String otherOwner = 'z1qp3yph55qgresyytz83anynr2f4z39x2z3ej3e';

  late Box<dynamic> favoriteTokensBox;
  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockEmbedded mockEmbedded;
  late _MockTokenApi mockTokenApi;
  late _MockMultipleBalanceBloc multipleBalanceBloc;
  late _MockNotificationsBloc notificationsBloc;
  late _MockSharedPrefsService mockSharedPrefsService;
  late Zenon? previousZenon;
  late SharedPrefsService? previousSharedPrefsService;

  setUpAll(() {
    registerFallbackValue(_FakeWalletNotification());
  });

  setUp(() async {
    favoriteTokensBox = await Hive.openBox<dynamic>(
      kFavoriteTokensBox,
      bytes: Uint8List(0),
    );

    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockEmbedded = _MockEmbedded();
    mockTokenApi = _MockTokenApi();
    multipleBalanceBloc = _MockMultipleBalanceBloc();
    notificationsBloc = _MockNotificationsBloc();
    mockSharedPrefsService = _MockSharedPrefsService();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
    when(() => mockZenon.embedded).thenReturn(mockEmbedded);
    when(() => mockEmbedded.token).thenReturn(mockTokenApi);
    when(
      () => multipleBalanceBloc.state,
    ).thenReturn(const MultipleBalanceState());
    when(
      () => notificationsBloc.addNotification(any()),
    ).thenAnswer((_) async {});
    when(
      () => mockSharedPrefsService.get(
        any<String>(),
        defaultValue: any<dynamic>(named: 'defaultValue'),
      ),
    ).thenAnswer((Invocation inv) => inv.namedArguments[#defaultValue]);

    previousZenon = app.zenon;
    previousSharedPrefsService = app.sharedPrefsService;
    app.zenon = mockZenon;
    app.sharedPrefsService = mockSharedPrefsService;

    if (app.sl.isRegistered<NotificationsBloc>()) {
      await app.sl.unregister<NotificationsBloc>();
    }
    app.sl.registerSingleton<NotificationsBloc>(notificationsBloc);

    kSelectedAddress = walletOwner;
    kDefaultAddressList = <String?>[walletOwner];
    kAddressLabelMap = <String, String>{walletOwner: 'Wallet 1'};
  });

  tearDown(() async {
    await multipleBalanceBloc.close();
    await Hive.close();
    app.zenon = previousZenon;
    app.sharedPrefsService = previousSharedPrefsService;
    if (app.sl.isRegistered<NotificationsBloc>()) {
      await app.sl.unregister<NotificationsBloc>();
    }
    kSelectedAddress = null;
    kDefaultAddressList = <String?>[];
    kAddressLabelMap = <String, String>{};
  });

  Future<void> pumpFrames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
  }

  Future<void> pumpTokensTab(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
    await pumpFrames(tester);

    // Switch segment from Held to All so non-held ZTS tokens are visible.
    await tester.tap(find.text('All'));
    await pumpFrames(tester);
  }

  group('TokensTabChild', () {
    testWidgets(
      'excludes native coins and preserves RPC order without reordering '
      'owned or favorite tokens',
      (WidgetTester tester) async {
        final Token regularToken = _buildToken(
          name: 'First Regular',
          symbol: 'REG1',
          owner: otherOwner,
          seedByte: 1,
        );
        final Token ownedToken = _buildToken(
          name: 'Second Owned',
          symbol: 'OWN2',
          owner: walletOwner,
          seedByte: 2,
        );
        final Token favoriteToken = _buildToken(
          name: 'Third Favorite',
          symbol: 'FAV3',
          owner: otherOwner,
          seedByte: 3,
        );
        await favoriteTokensBox.add(favoriteToken.tokenStandard.toString());

        when(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => TokenList(
            count: 5,
            list: <Token>[
              kZnnCoin,
              kQsrCoin,
              regularToken,
              ownedToken,
              favoriteToken,
            ],
          ),
        );

        await pumpTokensTab(tester);

        final Finder listFinder = find.byType(SyriusPaginatedListView);
        expect(
          find.descendant(of: listFinder, matching: find.text(kZnnCoin.name)),
          findsNothing,
        );
        expect(
          find.descendant(of: listFinder, matching: find.text(kQsrCoin.name)),
          findsNothing,
        );

        final double y1 = tester.getTopLeft(find.text('First Regular')).dy;
        final double y2 = tester.getTopLeft(find.text('Second Owned')).dy;
        final double y3 = tester.getTopLeft(find.text('Third Favorite')).dy;
        expect(y1, lessThan(y2));
        expect(y2, lessThan(y3));
      },
    );

    testWidgets(
      'appends later pages in order and toggles favorites (add and remove) '
      'in place with notifications without resetting loaded pages',
      (WidgetTester tester) async {
        final List<Token> page0Zts = List<Token>.generate(
          kPageSize - 2,
          (int index) => _buildToken(
            name: 'Page0 Token $index',
            symbol: 'P0T$index',
            owner: otherOwner,
            seedByte: index + 10,
          ),
        );
        final List<Token> page0 = <Token>[kZnnCoin, kQsrCoin, ...page0Zts];
        final Token page1OwnedFavorite = _buildToken(
          name: 'Page1 Owned Favorite',
          symbol: 'P1OF',
          owner: walletOwner,
          seedByte: 99,
        );
        await favoriteTokensBox.add(
          page1OwnedFavorite.tokenStandard.toString(),
        );

        when(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation invocation) async {
          final int pageIndex = invocation.namedArguments[#pageIndex]! as int;
          if (pageIndex == 0) {
            return TokenList(count: kPageSize + 1, list: page0);
          }
          return TokenList(
            count: kPageSize + 1,
            list: <Token>[page1OwnedFavorite],
          );
        });

        await pumpTokensTab(tester);

        final BuildContext listContext = tester.element(
          find.byType(SyriusPaginatedListView),
        );
        final TokensBloc tokensBloc = listContext.read<TokensBloc>()
          ..add(const InfiniteListMoreRequested());
        await pumpFrames(tester);

        expect(
          tokensBloc.state.data!
              .where(
                (Token t) =>
                    t.tokenStandard != kZnnCoin.tokenStandard &&
                    t.tokenStandard != kQsrCoin.tokenStandard,
              )
              .map((Token t) => t.name)
              .toList(),
          <String>[
            ...page0Zts.map((Token t) => t.name),
            'Page1 Owned Favorite',
          ],
        );
        verify(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).called(2);

        // Toggle favorite ON for the first visible token.
        final Finder firstRow = find.byKey(
          ValueKey<String>(page0Zts.first.tokenStandard.toString()),
        );
        await tester.tap(
          find.descendant(
            of: firstRow,
            matching: find.byIcon(Icons.star_border),
          ),
        );
        await pumpFrames(tester);

        expect(
          favoriteTokensBox.values,
          contains(page0Zts.first.tokenStandard.toString()),
        );
        expect(
          find.descendant(of: firstRow, matching: find.byIcon(Icons.star)),
          findsOneWidget,
        );
        verifyNever(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        );
        expect(tokensBloc.state.data!.last.name, 'Page1 Owned Favorite');

        // Toggle favorite OFF again and confirm notification fired for both.
        await tester.tap(
          find.descendant(of: firstRow, matching: find.byIcon(Icons.star)),
        );
        await pumpFrames(tester);

        expect(
          favoriteTokensBox.values,
          isNot(contains(page0Zts.first.tokenStandard.toString())),
        );
        expect(
          find.descendant(
            of: firstRow,
            matching: find.byIcon(Icons.star_border),
          ),
          findsOneWidget,
        );
        verify(() => notificationsBloc.addNotification(any())).called(2);
      },
    );

    testWidgets(
      'toggling a favorite in search results preserves order and does not '
      're-fetch tokens',
      (WidgetTester tester) async {
        final Token firstMatch = _buildToken(
          name: 'Alpha First',
          symbol: 'ALP1',
          owner: otherOwner,
          seedByte: 11,
        );
        final Token secondMatch = _buildToken(
          name: 'Alpha Second',
          symbol: 'ALP2',
          owner: walletOwner,
          seedByte: 12,
        );

        when(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async =>
              TokenList(count: 2, list: <Token>[firstMatch, secondMatch]),
        );

        await pumpTokensTab(tester);
        clearInteractions(mockTokenApi);

        await tester.enterText(find.byType(TextField), 'Alpha');
        await tester.pump(const Duration(milliseconds: 400));
        await pumpFrames(tester);

        expect(
          tester.getTopLeft(find.text('Alpha First')).dy,
          lessThan(tester.getTopLeft(find.text('Alpha Second')).dy),
        );
        verify(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).called(1);

        final Finder secondRow = find.byKey(
          ValueKey<String>(secondMatch.tokenStandard.toString()),
        );
        await tester.tap(
          find.descendant(
            of: secondRow,
            matching: find.byIcon(Icons.star_border),
          ),
        );
        await pumpFrames(tester);

        expect(
          favoriteTokensBox.values,
          contains(secondMatch.tokenStandard.toString()),
        );
        verifyNever(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        );
        expect(
          tester.getTopLeft(find.text('Alpha First')).dy,
          lessThan(tester.getTopLeft(find.text('Alpha Second')).dy),
        );
      },
    );
  });
}
