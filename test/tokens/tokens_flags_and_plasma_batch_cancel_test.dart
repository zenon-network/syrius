import 'dart:async';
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
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockMomentum extends Mock implements Momentum {}

class _MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class _MockZenonAddressUtils extends Mock implements ZenonAddressUtils {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockPlasmaStatsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PlasmaInfoWrapper>>
    implements PlasmaStatsBloc {}

class _FakeAddress extends Fake implements Address {}

class _FakeHash extends Fake implements Hash {}

class _FakeTokenStandard extends Fake implements TokenStandard {}

class _FakeAccountBlockTemplate extends Fake implements AccountBlockTemplate {}

class _FakeWalletNotification extends Fake implements WalletNotification {}

Widget _wrapThemed(Widget child) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: const MediaQueryData(
        size: Size(1280, 820),
        disableAnimations: true,
      ),
      child: Scaffold(body: child),
    ),
  );
}

Token _buildToken({
  required String name,
  required String symbol,
  required Address owner,
  required int seedByte,
  required bool isMintable,
  required bool isBurnable,
}) => Token(
  name,
  symbol,
  'zenon.network',
  BigInt.from(1000),
  0,
  owner,
  TokenStandard.fromBytes(List<int>.filled(TokenStandard.coreSize, seedByte)),
  BigInt.from(10000),
  isBurnable,
  isMintable,
  true,
);

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeAddress());
    registerFallbackValue(_FakeHash());
    registerFallbackValue(_FakeTokenStandard());
    registerFallbackValue(_FakeAccountBlockTemplate());
    registerFallbackValue(_FakeWalletNotification());
  });

  group('TokensTabChild Flags (M10) & PlasmaTabChild Batch Cancel', () {
    final Address myAddress = Address.fromPublicKey(List<int>.filled(32, 7));
    late _MockZenon mockZenon;
    late _MockWsClient mockWsClient;
    late _MockEmbeddedApi mockEmbedded;
    late _MockLedgerApi mockLedger;
    late _MockTokenApi mockTokenApi;
    late _MockPlasmaApi mockPlasmaApi;
    late _MockAccountBlockUtils mockAccountBlockUtils;
    late _MockZenonAddressUtils mockAddressUtils;
    late _MockNotificationsBloc mockNotificationsBloc;
    late _MockMultipleBalanceBloc mockBalanceBloc;
    late _MockPlasmaStatsBloc mockPlasmaStatsBloc;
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
      mockLedger = _MockLedgerApi();
      mockTokenApi = _MockTokenApi();
      mockPlasmaApi = _MockPlasmaApi();
      mockAccountBlockUtils = _MockAccountBlockUtils();
      mockAddressUtils = _MockZenonAddressUtils();
      mockNotificationsBloc = _MockNotificationsBloc();
      mockBalanceBloc = _MockMultipleBalanceBloc();
      mockPlasmaStatsBloc = _MockPlasmaStatsBloc();

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(
        () => mockWsClient.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());
      when(() => mockZenon.embedded).thenReturn(mockEmbedded);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(() => mockEmbedded.token).thenReturn(mockTokenApi);
      when(() => mockEmbedded.plasma).thenReturn(mockPlasmaApi);
      when(() => mockAddressUtils.refreshBalance()).thenReturn(null);
      when(
        () => mockNotificationsBloc.addNotification(any()),
      ).thenAnswer((_) async {});

      app.zenon = mockZenon;
      kSelectedAddress = myAddress.toString();
      kDefaultAddressList = <String?>[myAddress.toString()];
      kAddressLabelMap = <String, String>{myAddress.toString(): 'Primary'};

      final AccountInfo emptyAccount = AccountInfo.fromJson(<String, dynamic>{
        'address': myAddress.toString(),
        'accountHeight': 1,
        'balanceInfoMap': const <String, dynamic>{},
      });
      final MultipleBalanceState populatedBalance = MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{myAddress.toString(): emptyAccount},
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

    Future<void> pumpTokensTab(
      WidgetTester tester, {
      required Token token,
    }) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await Hive.openBox<dynamic>(kFavoriteTokensBox, bytes: Uint8List(0));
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
          child: _wrapThemed(
            TokensTabChild(
              onStepperNotificationSeeMorePressed: () {},
              flagsBlocBuilder: () => TransferTokenBloc(
                accountBlockUtils: mockAccountBlockUtils,
                zenon: mockZenon,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to All filter, expand the token row, and open Flags.
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(token.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Flags'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'TokensTabChild Flags disables Mintable switch when token is not '
      'mintable',
      (WidgetTester tester) async {
        final Token nonMintable = _buildToken(
          name: 'FixedSupply',
          symbol: 'FIX',
          owner: myAddress,
          seedByte: 21,
          isMintable: false,
          isBurnable: true,
        );

        await pumpTokensTab(tester, token: nonMintable);

        final Switch mintableSwitch = tester.widget<Switch>(
          find.byKey(const Key('token_flags_mintable_switch')),
        );
        final Switch burnableSwitch = tester.widget<Switch>(
          find.byKey(const Key('token_flags_burnable_switch')),
        );

        expect(mintableSwitch.value, isFalse);
        expect(mintableSwitch.onChanged, isNull);
        expect(burnableSwitch.value, isTrue);
        expect(burnableSwitch.onChanged, isNotNull);
        expect(
          find.text('Minting is disabled and cannot be re-enabled.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'TokensTabChild Flags requires confirmation to disable Mintable '
      'permanently',
      (WidgetTester tester) async {
        final Token mintableToken = _buildToken(
          name: 'MintableCoin',
          symbol: 'MINT',
          owner: myAddress,
          seedByte: 22,
          isMintable: true,
          isBurnable: false,
        );
        final AccountBlockTemplate txBlock = AccountBlockTemplate(blockType: 2);
        when(
          () => mockTokenApi.updateToken(any(), any(), any(), any()),
        ).thenReturn(txBlock);
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) async => txBlock);

        await pumpTokensTab(tester, token: mintableToken);

        // Turn Mintable OFF -> inline warning appears.
        await tester.tap(find.byKey(const Key('token_flags_mintable_switch')));
        await tester.pumpAndSettle();
        expect(
          find.text('Disabling minting is permanent and cannot be undone.'),
          findsOneWidget,
        );

        // Tapping Update opens confirmation dialog; Cancel aborts submission.
        await tester.tap(find.byKey(const Key('token_flags_update_button')));
        await tester.pumpAndSettle();
        expect(find.text('Disable minting permanently?'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Disable minting permanently?'), findsNothing);
        verifyNever(() => mockTokenApi.updateToken(any(), any(), any(), any()));

        // Confirming dispatches UpdateTokenFlagsRequested with
        // isMintable=false.
        await tester.tap(find.byKey(const Key('token_flags_update_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('confirm_disable_minting_button')),
        );
        await tester.pumpAndSettle();

        verify(
          () => mockTokenApi.updateToken(
            mintableToken.tokenStandard,
            myAddress,
            false,
            false,
          ),
        ).called(1);
      },
    );

    testWidgets(
      'TokensTabChild Flags updates Burnable without Mintable confirmation '
      'dialog',
      (WidgetTester tester) async {
        final Token mintableToken = _buildToken(
          name: 'BurnToggleCoin',
          symbol: 'BRN',
          owner: myAddress,
          seedByte: 23,
          isMintable: true,
          isBurnable: false,
        );
        final AccountBlockTemplate txBlock = AccountBlockTemplate(blockType: 2);
        when(
          () => mockTokenApi.updateToken(any(), any(), any(), any()),
        ).thenReturn(txBlock);
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) async => txBlock);

        await pumpTokensTab(tester, token: mintableToken);

        await tester.tap(find.byKey(const Key('token_flags_burnable_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('token_flags_update_button')));
        await tester.pumpAndSettle();

        expect(find.text('Disable minting permanently?'), findsNothing);
        verify(
          () => mockTokenApi.updateToken(
            mintableToken.tokenStandard,
            myAddress,
            true,
            true,
          ),
        ).called(1);
      },
    );

    Future<({Hash id1, Hash id2})> pumpPlasmaTab(
      WidgetTester tester, {
      required CancelPlasmaBloc Function() cancelPlasmaBlocBuilder,
    }) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final Hash id1 = Hash.digest(<int>[1, 2, 3]);
      final Hash id2 = Hash.digest(<int>[4, 5, 6]);
      final FusionEntry entry1 = FusionEntry(
        beneficiary: myAddress,
        expirationHeight: 10,
        id: id1,
        qsrAmount: BigInt.from(10) * BigInt.from(100000000),
      );
      final FusionEntry entry2 = FusionEntry(
        beneficiary: myAddress,
        expirationHeight: 10,
        id: id2,
        qsrAmount: BigInt.from(20) * BigInt.from(100000000),
      );
      final FusionEntryList entryList = FusionEntryList.fromJson(
        <String, dynamic>{
          'qsrAmount': (BigInt.from(30) * BigInt.from(100000000)).toString(),
          'count': 2,
          'list': <Map<String, dynamic>>[entry1.toJson(), entry2.toJson()],
        },
      );
      final _MockMomentum frontier = _MockMomentum();
      when(() => frontier.height).thenReturn(20);
      when(() => mockLedger.getFrontierMomentum()).thenAnswer(
        (_) async => frontier,
      );
      when(
        () => mockPlasmaApi.getEntriesByAddress(
          any(),
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((_) async => entryList);

      final PlasmaInfo plasmaInfo = PlasmaInfo.fromJson(<String, dynamic>{
        'currentPlasma': 126000,
        'maxPlasma': 126000,
        'qsrAmount': (BigInt.from(30) * BigInt.from(100000000)).toString(),
      });
      final InfiniteListState<PlasmaInfoWrapper> statsState =
          InfiniteListState<PlasmaInfoWrapper>(
            status: InfiniteListStatus.success,
            data: <PlasmaInfoWrapper>[
              PlasmaInfoWrapper(
                address: myAddress.toString(),
                plasmaInfo: plasmaInfo,
              ),
            ],
            hasReachedMax: true,
          );
      when(() => mockPlasmaStatsBloc.state).thenReturn(statsState);
      whenListen<InfiniteListState<PlasmaInfoWrapper>>(
        mockPlasmaStatsBloc,
        Stream<InfiniteListState<PlasmaInfoWrapper>>.value(statsState),
        initialState: statsState,
      );

      final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
      final SelectedAddressNotifier addressNotifier = SelectedAddressNotifier();
      final PlasmaGeneratedNotifier plasmaGeneratedNotifier =
          PlasmaGeneratedNotifier();
      addTearDown(uiPrefs.dispose);
      addTearDown(addressNotifier.dispose);
      addTearDown(plasmaGeneratedNotifier.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: uiPrefs,
            ),
            ChangeNotifierProvider<SelectedAddressNotifier>.value(
              value: addressNotifier,
            ),
            ChangeNotifierProvider<PlasmaGeneratedNotifier>.value(
              value: plasmaGeneratedNotifier,
            ),
            BlocProvider<MultipleBalanceBloc>.value(value: mockBalanceBloc),
            BlocProvider<PlasmaStatsBloc>.value(value: mockPlasmaStatsBloc),
            BlocProvider<PowGeneratingStatusBloc>(
              create: (_) => PowGeneratingStatusBloc(),
            ),
          ],
          child: _wrapThemed(
            PlasmaTabChild(cancelPlasmaBlocBuilder: cancelPlasmaBlocBuilder),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (id1: id1, id2: id2);
    }

    testWidgets(
      'PlasmaTabChild moves the sends estimate to its own line when it does '
      'not fit beside the fused amount',
      (WidgetTester tester) async {
        await pumpPlasmaTab(
          tester,
          cancelPlasmaBlocBuilder: () => CancelPlasmaBloc(
            accountBlockUtils: mockAccountBlockUtils,
            zenon: mockZenon,
            zenonAddressUtils: mockAddressUtils,
          ),
        );

        final Rect bar = tester.getRect(find.byType(SyriusPlasmaBar));
        final Rect fused = tester.getRect(
          find.textContaining('30 QSR', findRichText: true).first,
        );
        final Rect estimate = tester.getRect(
          find.textContaining('Enough for about'),
        );
        expect(fused.left, bar.left);
        expect(estimate.left, bar.left);
        expect(estimate.top, greaterThanOrEqualTo(fused.bottom));
        expect(estimate.width, greaterThan(bar.width / 2));
      },
    );

    testWidgets(
      'PlasmaTabChild batch cancel emits confirmation notification with '
      'cancel summary details',
      (WidgetTester tester) async {
        final AccountBlockTemplate cancelBlock = AccountBlockTemplate(
          blockType: 2,
        );
        when(() => mockPlasmaApi.cancel(any())).thenReturn(cancelBlock);
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            'cancel Plasma',
            waitForRequiredPlasma: true,
          ),
        ).thenAnswer((_) async => cancelBlock);

        final ({Hash id1, Hash id2}) ids = await pumpPlasmaTab(
          tester,
          cancelPlasmaBlocBuilder: () => CancelPlasmaBloc(
            accountBlockUtils: mockAccountBlockUtils,
            zenon: mockZenon,
            zenonAddressUtils: mockAddressUtils,
          ),
        );

        await tester.tap(
          find.byKey(Key('plasma_fusion_checkbox_${ids.id1}')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(Key('plasma_fusion_checkbox_${ids.id2}')),
        );
        await tester.pump();

        await tester.tap(find.text('Cancel 2 fuses'));
        await tester.pumpAndSettle();

        final VerificationResult captured = verify(
          () => mockNotificationsBloc.addNotification(captureAny()),
        )..called(1);
        final WalletNotification notification =
            captured.captured.single as WalletNotification;

        expect(notification.type, NotificationType.confirm);
        expect(notification.title, 'Cancelled 2 fuses');
        expect(notification.details, 'Cancelled 2 fuses');
        expect(notification.details, isNot(contains('Error while fusing')));
      },
    );

    testWidgets(
      'PlasmaTabChild leaving tab mid-batch cancel closes cleanly without '
      'StateError',
      (WidgetTester tester) async {
        final AccountBlockTemplate cancelBlock = AccountBlockTemplate(
          blockType: 2,
        );
        final Completer<AccountBlockTemplate> pendingCancel =
            Completer<AccountBlockTemplate>();
        when(() => mockPlasmaApi.cancel(any())).thenReturn(cancelBlock);
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            'cancel Plasma',
            waitForRequiredPlasma: true,
          ),
        ).thenAnswer((_) => pendingCancel.future);

        final ({Hash id1, Hash id2}) ids = await pumpPlasmaTab(
          tester,
          cancelPlasmaBlocBuilder: () => CancelPlasmaBloc(
            accountBlockUtils: mockAccountBlockUtils,
            zenon: mockZenon,
            zenonAddressUtils: mockAddressUtils,
          ),
        );

        await tester.tap(
          find.byKey(Key('plasma_fusion_checkbox_${ids.id1}')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(Key('plasma_fusion_checkbox_${ids.id2}')),
        );
        await tester.pump();

        await tester.tap(find.text('Cancel 2 fuses'));
        await tester.pump();

        // Navigate away / dispose PlasmaTabChild while cancel is still pending.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        // Even if the in-flight RPC resolves later, nothing throws.
        pendingCancel.complete(cancelBlock);
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PlasmaTabChild settles under pumpAndSettle with animations enabled and '
      'opens Fuse drawer with BDD providers',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockMomentum frontier = _MockMomentum();
        when(() => frontier.height).thenReturn(20);
        when(mockLedger.getFrontierMomentum).thenAnswer((_) async => frontier);
        when(
          () => mockPlasmaApi.getEntriesByAddress(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => FusionEntryList.fromJson(const <String, dynamic>{
            'qsrAmount': '0',
            'count': 0,
            'list': <Map<String, dynamic>>[],
          }),
        );

        final PlasmaInfo plasmaInfo = PlasmaInfo.fromJson(
          const <String, dynamic>{
            'currentPlasma': 0,
            'maxPlasma': 0,
            'qsrAmount': '0',
          },
        );
        final InfiniteListState<PlasmaInfoWrapper> statsState =
            InfiniteListState<PlasmaInfoWrapper>(
              status: InfiniteListStatus.success,
              data: <PlasmaInfoWrapper>[
                PlasmaInfoWrapper(
                  address: myAddress.toString(),
                  plasmaInfo: plasmaInfo,
                ),
              ],
              hasReachedMax: true,
            );
        when(() => mockPlasmaStatsBloc.state).thenReturn(statsState);
        whenListen<InfiniteListState<PlasmaInfoWrapper>>(
          mockPlasmaStatsBloc,
          Stream<InfiniteListState<PlasmaInfoWrapper>>.value(statsState),
          initialState: statsState,
        );

        final AccountInfo qsrAccount = AccountInfo(
          address: myAddress.toString(),
          blockCount: 1,
          balanceInfoList: <BalanceInfoListItem>[
            BalanceInfoListItem(
              token: kQsrCoin,
              balance: BigInt.from(50) * BigInt.from(100000000),
            ),
          ],
        );
        final MultipleBalanceState balanceState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{myAddress.toString(): qsrAccount},
        );
        when(() => mockBalanceBloc.state).thenReturn(balanceState);
        whenListen<MultipleBalanceState>(
          mockBalanceBloc,
          Stream<MultipleBalanceState>.value(balanceState),
          initialState: balanceState,
        );

        // Intentionally do NOT set MediaQuery(disableAnimations: true) so
        // _BreathingPlasmaBolt exercises its WidgetsFlutterBinding test guard.
        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>(
                create: (_) => AppUiPreferencesNotifier(),
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>(
                create: (_) => SelectedAddressNotifier(),
              ),
              ChangeNotifierProvider<PlasmaGeneratedNotifier>(
                create: (_) => PlasmaGeneratedNotifier(),
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: mockBalanceBloc),
              BlocProvider<PlasmaStatsBloc>.value(value: mockPlasmaStatsBloc),
              BlocProvider<PowGeneratingStatusBloc>(
                create: (_) => PowGeneratingStatusBloc(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: PlasmaTabChild()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder openDrawerButton = find.byKey(
          const Key('plasma_open_fuse_drawer_button'),
        );
        expect(openDrawerButton, findsOneWidget);
        await tester.tap(openDrawerButton);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('fuse_plasma_amount_field')),
          '10',
        );
        await tester.pumpAndSettle();

        final SyriusGradientButton submitButton = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('fuse_plasma_submit_button')),
            );
        expect(submitButton.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
