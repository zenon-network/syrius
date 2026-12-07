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
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _FakeWalletNotification extends Fake implements WalletNotification {}

Token _buildMintableToken({required Address owner}) => Token(
  'testnet',
  'TEST',
  'test.com',
  BigInt.from(100),
  0,
  owner,
  TokenStandard.fromBytes(List<int>.filled(TokenStandard.coreSize, 42)),
  BigInt.from(1000000000),
  true,
  true,
  true,
);

void main() {
  initHydratedStorage();

  setUpAll(() {
    registerFallbackValue(_FakeWalletNotification());
  });

  group('TokensTabChild inline Mint form layout', () {
    final Address myAddress = Address.fromPublicKey(List<int>.filled(32, 9));
    late _MockZenon mockZenon;
    late _MockWsClient mockWsClient;
    late _MockEmbeddedApi mockEmbedded;
    late _MockTokenApi mockTokenApi;
    late _MockNotificationsBloc mockNotificationsBloc;
    late _MockMultipleBalanceBloc mockBalanceBloc;
    late Zenon? previousZenon;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;
    late Map<String, String> previousAddressLabels;

    setUp(() async {
      previousZenon = app.zenon;
      previousSelectedAddress = kSelectedAddress;
      previousAddressList = List<String?>.from(kDefaultAddressList);
      previousAddressLabels = Map<String, String>.from(kAddressLabelMap);

      mockZenon = _MockZenon();
      mockWsClient = _MockWsClient();
      mockEmbedded = _MockEmbeddedApi();
      mockTokenApi = _MockTokenApi();
      mockNotificationsBloc = _MockNotificationsBloc();
      mockBalanceBloc = _MockMultipleBalanceBloc();

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(
        () => mockWsClient.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());
      when(() => mockZenon.embedded).thenReturn(mockEmbedded);
      when(() => mockEmbedded.token).thenReturn(mockTokenApi);
      when(
        () => mockNotificationsBloc.addNotification(any()),
      ).thenAnswer((_) async {});

      app.zenon = mockZenon;
      kSelectedAddress = myAddress.toString();
      kDefaultAddressList = <String?>[myAddress.toString()];
      kAddressLabelMap = <String, String>{myAddress.toString(): 'Address 1'};

      final AccountInfo accountInfo = AccountInfo.fromJson(<String, dynamic>{
        'address': myAddress.toString(),
        'accountHeight': 1,
        'balanceInfoMap': const <String, dynamic>{},
      });
      final MultipleBalanceState populatedBalance = MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{myAddress.toString(): accountInfo},
      );
      when(() => mockBalanceBloc.state).thenReturn(populatedBalance);
      whenListen<MultipleBalanceState>(
        mockBalanceBloc,
        Stream<MultipleBalanceState>.value(populatedBalance),
        initialState: populatedBalance,
      );

      if (app.sl.isRegistered<NotificationsBloc>()) {
        await app.sl.unregister<NotificationsBloc>();
      }
      if (app.sl.isRegistered<MultipleBalanceBloc>()) {
        await app.sl.unregister<MultipleBalanceBloc>();
      }
      app.sl.registerSingleton<NotificationsBloc>(mockNotificationsBloc);
      app.sl.registerSingleton<MultipleBalanceBloc>(mockBalanceBloc);
    });

    tearDown(() async {
      app.zenon = previousZenon;
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      kAddressLabelMap = previousAddressLabels;
      if (app.sl.isRegistered<NotificationsBloc>()) {
        await app.sl.unregister<NotificationsBloc>();
      }
      if (app.sl.isRegistered<MultipleBalanceBloc>()) {
        await app.sl.unregister<MultipleBalanceBloc>();
      }
      if (Hive.isBoxOpen(kFavoriteTokensBox)) {
        await Hive.box<dynamic>(kFavoriteTokensBox).close();
      }
    });

    Future<void> pumpMintForm(
      WidgetTester tester, {
      required Size viewportSize,
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      tester.view.physicalSize = viewportSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      if (!Hive.isBoxOpen(kFavoriteTokensBox)) {
        await Hive.openBox<dynamic>(kFavoriteTokensBox, bytes: Uint8List(0));
      }

      final Token token = _buildMintableToken(owner: myAddress);
      when(
        () => mockTokenApi.getAll(
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((_) async => TokenList(count: 1, list: <Token>[token]));

      final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
      final SelectedAddressNotifier addressNotifier = SelectedAddressNotifier();
      addTearDown(uiPrefs.dispose);
      addTearDown(addressNotifier.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: uiPrefs,
            ),
            ChangeNotifierProvider<SelectedAddressNotifier>.value(
              value: addressNotifier,
            ),
            BlocProvider<MultipleBalanceBloc>.value(value: mockBalanceBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(
                size: viewportSize,
                textScaler: textScaler,
                disableAnimations: true,
              ),
              child: Scaffold(
                body: TokensTabChild(
                  onStepperNotificationSeeMorePressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(token.name));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'expands mint form on desktop so the full 40-char Zenon address fits '
      'beside the This address badge in a single row',
      (WidgetTester tester) async {
        await pumpMintForm(tester, viewportSize: const Size(1280, 820));
        expect(tester.takeException(), isNull);

        final Finder formFinder = find.byKey(const Key('token_mint_form'));
        final Finder amountFinder = find.byKey(
          const Key('token_mint_amount_field'),
        );
        final Finder addressFinder = find.byKey(
          const Key('token_mint_address_field'),
        );
        final Finder submitFinder = find.byKey(
          const Key('token_mint_submit_button'),
        );
        final Finder editableFinder = find.descendant(
          of: addressFinder,
          matching: find.byType(EditableText),
        );

        expect(formFinder, findsOneWidget);
        expect(addressFinder, findsOneWidget);
        expect(editableFinder, findsOneWidget);

        final TextField addressField = tester.widget<TextField>(addressFinder);
        expect(addressField.controller!.text, myAddress.toString());
        expect(addressField.controller!.text.length, 40);

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect submitRect = tester.getRect(submitFinder);
        final Rect editableRect = tester.getRect(editableFinder);

        // Expanded beyond the old 720px cap up to the new 920px maxWidth.
        expect(formRect.width, closeTo(920, 1.0));

        // Single-row layout on standard desktop widths.
        expect(amountRect.top, closeTo(addressRect.top, 1.0));
        expect(amountRect.right, lessThan(addressRect.left));
        expect(addressRect.right, lessThan(submitRect.left));

        // A 40-char z1 address in 12.5px monospace (0.60–0.65em) requires
        // ~300–325px; verify the editable viewport comfortably exceeds that
        // even under wider test font metrics for the "This address" suffix.
        expect(addressRect.width, greaterThanOrEqualTo(550));
        expect(editableRect.width, greaterThanOrEqualTo(350));

        // All controls stay within the form container bounds.
        expect(amountRect.left, greaterThanOrEqualTo(formRect.left));
        expect(submitRect.right, lessThanOrEqualTo(formRect.right));
      },
    );

    testWidgets(
      'keeps full address unobstructed at 1000px card width in single-row mode',
      (WidgetTester tester) async {
        await pumpMintForm(tester, viewportSize: const Size(1000, 820));
        expect(tester.takeException(), isNull);

        final Finder formFinder = find.byKey(const Key('token_mint_form'));
        final Finder amountFinder = find.byKey(
          const Key('token_mint_amount_field'),
        );
        final Finder addressFinder = find.byKey(
          const Key('token_mint_address_field'),
        );
        final Finder editableFinder = find.descendant(
          of: addressFinder,
          matching: find.byType(EditableText),
        );

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect editableRect = tester.getRect(editableFinder);

        expect(formRect.width, closeTo(920, 4.0));
        expect(amountRect.top, closeTo(addressRect.top, 1.0));
        expect(addressRect.width, greaterThanOrEqualTo(550));
        expect(editableRect.width, greaterThanOrEqualTo(350));
      },
    );

    testWidgets(
      'stacks address above amount and Mint button on narrow viewports so the '
      'full address stays unobstructed without overflow',
      (WidgetTester tester) async {
        await pumpMintForm(tester, viewportSize: const Size(800, 820));
        expect(tester.takeException(), isNull);

        final Finder formFinder = find.byKey(const Key('token_mint_form'));
        final Finder amountFinder = find.byKey(
          const Key('token_mint_amount_field'),
        );
        final Finder addressFinder = find.byKey(
          const Key('token_mint_address_field'),
        );
        final Finder submitFinder = find.byKey(
          const Key('token_mint_submit_button'),
        );
        final Finder editableFinder = find.descendant(
          of: addressFinder,
          matching: find.byType(EditableText),
        );

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect submitRect = tester.getRect(submitFinder);
        final Rect editableRect = tester.getRect(editableFinder);

        // Stacked 2-row layout: full-width address above [amount + Mint].
        expect(addressRect.bottom, lessThan(amountRect.top));
        expect(amountRect.top, closeTo(submitRect.top, 1.0));
        expect(amountRect.right, lessThan(submitRect.left));

        // Full-width address field still comfortably fits a 40-char address.
        expect(addressRect.width, closeTo(formRect.width - 26, 2.0));
        expect(editableRect.width, greaterThanOrEqualTo(400));

        // "This address" action still restores the selected address.
        await tester.enterText(addressFinder, 'z1invalid');
        await tester.pump();
        await tester.tap(find.text('This address'));
        await tester.pump();
        expect(
          tester.widget<TextField>(addressFinder).controller!.text,
          myAddress.toString(),
        );
      },
    );

    testWidgets(
      'stacks cleanly under 1.5x text scale without RenderFlex overflow',
      (WidgetTester tester) async {
        await pumpMintForm(
          tester,
          viewportSize: const Size(1080, 820),
          textScaler: const TextScaler.linear(1.5),
        );
        expect(tester.takeException(), isNull);

        final Rect formRect = tester.getRect(
          find.byKey(const Key('token_mint_form')),
        );
        final Rect amountRect = tester.getRect(
          find.byKey(const Key('token_mint_amount_field')),
        );
        final Rect addressRect = tester.getRect(
          find.byKey(const Key('token_mint_address_field')),
        );
        final Rect submitRect = tester.getRect(
          find.byKey(const Key('token_mint_submit_button')),
        );

        expect(addressRect.bottom, lessThan(amountRect.top));
        expect(addressRect.right, lessThanOrEqualTo(formRect.right));
        expect(submitRect.right, lessThanOrEqualTo(formRect.right));
      },
    );
  });
}
