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

/// Estimates the rendered width of a monospace Zenon address using the live
/// [EditableText]'s [TextStyle] and [TextScaler].
///
/// Under Flutter's headless test harness (where system monospace fonts are not
/// loaded and the 1.0em-wide Ahem fallback font is active), this normalizes
/// only the 1.0em Ahem glyph box to a conservative 0.65em monospace glyph
/// advance while preserving actual [TextStyle.fontSize], [TextScaler], and
/// [TextStyle.letterSpacing]. If a real monospace font is active, its direct
/// [TextPainter] width is returned unchanged.
double _measureAddressWidth({
  required String address,
  required TextStyle style,
  required TextScaler textScaler,
}) {
  final TextPainter fullPainter = TextPainter(
    text: TextSpan(text: address, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final TextPainter glyphPainter = TextPainter(
    text: TextSpan(text: '0', style: style.copyWith(letterSpacing: 0)),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();

  final double scaledFontSize = textScaler.scale(style.fontSize ?? 14);
  final double glyphAdvance = glyphPainter.width;
  final double letterSpacingOverhead =
      fullPainter.width - (glyphAdvance * address.length);
  final double effectiveGlyphAdvance = glyphAdvance >= scaledFontSize * 0.85
      ? scaledFontSize * 0.65
      : glyphAdvance;
  return (effectiveGlyphAdvance * address.length) + letterSpacingOverhead;
}

void _expectFullAddressFitsEditableViewport(
  WidgetTester tester, {
  required Finder addressFinder,
  required String expectedAddress,
}) {
  final Finder editableFinder = find.descendant(
    of: addressFinder,
    matching: find.byType(EditableText),
  );
  expect(editableFinder, findsOneWidget);

  final EditableText editable = tester.widget<EditableText>(editableFinder);
  expect(editable.controller.text, expectedAddress);
  expect(editable.controller.text.length, 40);

  final BuildContext editableContext = tester.element(editableFinder);
  final TextScaler textScaler = MediaQuery.textScalerOf(editableContext);
  final double renderedAddressWidth = _measureAddressWidth(
    address: expectedAddress,
    style: editable.style,
    textScaler: textScaler,
  );
  final double caretAllowance = editable.cursorWidth + 2.0;
  final Rect editableRect = tester.getRect(editableFinder);

  expect(
    editableRect.width,
    greaterThanOrEqualTo(renderedAddressWidth + caretAllowance),
    reason:
        'Editable viewport (${editableRect.width.toStringAsFixed(1)}px) must '
        'fit the full 40-char address plus caret '
        '(${(renderedAddressWidth + caretAllowance).toStringAsFixed(1)}px) '
        'under style=${editable.style} and textScaler=$textScaler',
  );
}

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
            builder: (BuildContext context, Widget? child) {
              return MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: textScaler, disableAnimations: true),
                child: child!,
              );
            },
            home: Scaffold(
              body: TokensTabChild(onStepperNotificationSeeMorePressed: () {}),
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

        expect(formFinder, findsOneWidget);
        expect(addressFinder, findsOneWidget);

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect submitRect = tester.getRect(submitFinder);

        // Expanded beyond the old 720px cap up to the new 920px maxWidth.
        expect(formRect.width, closeTo(920, 1.0));

        // Single-row layout on standard desktop widths.
        expect(amountRect.top, closeTo(addressRect.top, 1.0));
        expect(amountRect.right, lessThan(addressRect.left));
        expect(addressRect.right, lessThan(submitRect.left));

        // Rendered 40-char address fits inside the editable viewport beside
        // the "This address" badge.
        _expectFullAddressFitsEditableViewport(
          tester,
          addressFinder: addressFinder,
          expectedAddress: myAddress.toString(),
        );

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

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);

        expect(formRect.width, closeTo(920, 4.0));
        expect(amountRect.top, closeTo(addressRect.top, 1.0));
        _expectFullAddressFitsEditableViewport(
          tester,
          addressFinder: addressFinder,
          expectedAddress: myAddress.toString(),
        );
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

        final Rect formRect = tester.getRect(formFinder);
        final Rect amountRect = tester.getRect(amountFinder);
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect submitRect = tester.getRect(submitFinder);

        // Stacked 2-row layout: full-width address above [amount + Mint].
        expect(addressRect.bottom, lessThan(amountRect.top));
        expect(amountRect.top, closeTo(submitRect.top, 1.0));
        expect(amountRect.right, lessThan(submitRect.left));

        // Full-width address field still fits the rendered 40-char address.
        expect(addressRect.width, closeTo(formRect.width - 26, 2.0));
        _expectFullAddressFitsEditableViewport(
          tester,
          addressFinder: addressFinder,
          expectedAddress: myAddress.toString(),
        );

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
      'stacks cleanly under 1.5x text scale without RenderFlex overflow and '
      'still fits the full address',
      (WidgetTester tester) async {
        await pumpMintForm(
          tester,
          viewportSize: const Size(1080, 820),
          textScaler: const TextScaler.linear(1.5),
        );
        expect(tester.takeException(), isNull);

        final Finder addressFinder = find.byKey(
          const Key('token_mint_address_field'),
        );
        final Rect formRect = tester.getRect(
          find.byKey(const Key('token_mint_form')),
        );
        final Rect amountRect = tester.getRect(
          find.byKey(const Key('token_mint_amount_field')),
        );
        final Rect addressRect = tester.getRect(addressFinder);
        final Rect submitRect = tester.getRect(
          find.byKey(const Key('token_mint_submit_button')),
        );

        expect(addressRect.bottom, lessThan(amountRect.top));
        expect(addressRect.right, lessThanOrEqualTo(formRect.right));
        expect(submitRect.right, lessThanOrEqualTo(formRect.right));
        _expectFullAddressFitsEditableViewport(
          tester,
          addressFinder: addressFinder,
          expectedAddress: myAddress.toString(),
        );
      },
    );

    testWidgets(
      'preserves focus for both amount and address fields when resizing across '
      'the single-row and stacked layout breakpoint',
      (WidgetTester tester) async {
        await pumpMintForm(tester, viewportSize: const Size(1280, 820));
        expect(tester.takeException(), isNull);

        final Finder amountFinder = find.byKey(
          const Key('token_mint_amount_field'),
        );
        final Finder addressFinder = find.byKey(
          const Key('token_mint_address_field'),
        );

        // 1) Focus the beneficiary address field and resize wide -> narrow ->
        // wide across the breakpoint.
        await tester.tap(addressFinder);
        await tester.pump();
        expect(
          tester.widget<TextField>(addressFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        expect(
          tester.getRect(amountFinder).top,
          closeTo(tester.getRect(addressFinder).top, 1.0),
        );

        tester.view.physicalSize = const Size(800, 820);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(addressFinder).bottom,
          lessThan(tester.getRect(amountFinder).top),
        );
        expect(
          tester.widget<TextField>(addressFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );

        tester.view.physicalSize = const Size(1280, 820);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(amountFinder).top,
          closeTo(tester.getRect(addressFinder).top, 1.0),
        );
        expect(
          tester.widget<TextField>(addressFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );

        // 2) Focus the amount field and resize wide -> narrow -> wide across
        // the breakpoint.
        await tester.tap(amountFinder);
        await tester.pump();
        expect(
          tester.widget<TextField>(amountFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );

        tester.view.physicalSize = const Size(800, 820);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(addressFinder).bottom,
          lessThan(tester.getRect(amountFinder).top),
        );
        expect(
          tester.widget<TextField>(amountFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );

        tester.view.physicalSize = const Size(1280, 820);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(amountFinder).top,
          closeTo(tester.getRect(addressFinder).top, 1.0),
        );
        expect(
          tester.widget<TextField>(amountFinder).focusNode!.hasPrimaryFocus,
          isTrue,
        );
      },
    );
  });
}
