import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockStartP2pSwapBloc
    extends MockBloc<StartP2pSwapEvent, StartP2pSwapState>
    implements StartP2pSwapBloc {}

AccountInfo _buildAccountInfo({
  required String address,
  required BigInt znnBalance,
  required BigInt qsrBalance,
}) {
  final Map<String, dynamic> balanceInfoMap = <String, dynamic>{};
  if (znnBalance > BigInt.zero) {
    balanceInfoMap[kZnnCoin.tokenStandard.toString()] = <String, dynamic>{
      'token': kZnnCoin.toJson(),
      'balance': znnBalance.toString(),
    };
  }
  if (qsrBalance > BigInt.zero) {
    balanceInfoMap[kQsrCoin.tokenStandard.toString()] = <String, dynamic>{
      'token': kQsrCoin.toJson(),
      'balance': qsrBalance.toString(),
    };
  }
  return AccountInfo.fromJson(<String, dynamic>{
    'address': address,
    'accountHeight': 1,
    'balanceInfoMap': balanceInfoMap,
  });
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      StartP2pSwapRequested(
        selfAddress: emptyAddress,
        counterpartyAddress: emptyAddress,
        fromToken: kZnnCoin,
        fromAmount: BigInt.one,
      ),
    );
  });

  group('StartP2pSwapModal', () {
    final Address selfAddr = Address.fromPublicKey(List<int>.filled(32, 3));
    final Address peerAddr = Address.fromPublicKey(List<int>.filled(32, 9));
    final BigInt baseUnit = BigInt.from(100000000);

    late _MockMultipleBalanceBloc balanceBloc;
    late _MockStartP2pSwapBloc startSwapBloc;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;
    late Map<String, String> previousAddressLabels;

    setUp(() {
      previousSelectedAddress = kSelectedAddress;
      previousAddressList = List<String?>.from(kDefaultAddressList);
      previousAddressLabels = Map<String, String>.from(kAddressLabelMap);

      kSelectedAddress = selfAddr.toString();
      kDefaultAddressList = <String?>[selfAddr.toString()];
      kAddressLabelMap = <String, String>{selfAddr.toString(): 'Primary'};

      balanceBloc = _MockMultipleBalanceBloc();
      startSwapBloc = _MockStartP2pSwapBloc();
      when(() => startSwapBloc.state).thenReturn(const StartP2pSwapInitial());
      whenListen<StartP2pSwapState>(
        startSwapBloc,
        const Stream<StartP2pSwapState>.empty(),
        initialState: const StartP2pSwapInitial(),
      );
    });

    tearDown(() {
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      kAddressLabelMap = previousAddressLabels;
    });

    Future<void> pumpModal(
      WidgetTester tester, {
      required BigInt znnBalance,
      required BigInt qsrBalance,
      ThemeData? theme,
    }) async {
      tester.view.physicalSize = const Size(900, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final MultipleBalanceState loaded = MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{
          selfAddr.toString(): _buildAccountInfo(
            address: selfAddr.toString(),
            znnBalance: znnBalance,
            qsrBalance: qsrBalance,
          ),
        },
      );
      when(() => balanceBloc.state).thenReturn(loaded);
      whenListen<MultipleBalanceState>(
        balanceBloc,
        Stream<MultipleBalanceState>.value(loaded),
        initialState: loaded,
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: <SingleChildWidget>[
            BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
            BlocProvider<StartP2pSwapBloc>.value(value: startSwapBloc),
          ],
          child: MaterialApp(
            theme: theme ?? AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Center(child: StartP2pSwapModal())),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'disables reverse and preserves send amount when receive token is not '
      'sendable',
      (WidgetTester tester) async {
        await pumpModal(
          tester,
          znnBalance: BigInt.from(100) * baseUnit,
          qsrBalance: BigInt.zero,
        );

        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_amount_field')),
          '10',
        );
        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_receive_amount_field')),
          '250',
        );
        await tester.pumpAndSettle();

        final InkWell reverseButton = tester.widget<InkWell>(
          find.byKey(const Key('start_p2p_swap_reverse_button')),
        );
        expect(reverseButton.onTap, isNull);

        await tester.tap(
          find.byKey(const Key('start_p2p_swap_reverse_button')),
        );
        await tester.pumpAndSettle();

        final TextField sendField = tester.widget<TextField>(
          find.byKey(const Key('start_p2p_swap_amount_field')),
        );
        final TextField receiveField = tester.widget<TextField>(
          find.byKey(const Key('start_p2p_swap_receive_amount_field')),
        );
        expect(sendField.controller!.text, '10');
        expect(receiveField.controller!.text, '250');
        expect(find.textContaining('100 ZNN'), findsOneWidget);
      },
    );

    testWidgets('disables reverse when send token has zero balance', (
      WidgetTester tester,
    ) async {
      await pumpModal(
        tester,
        znnBalance: BigInt.zero,
        qsrBalance: BigInt.from(500) * baseUnit,
      );

      await tester.enterText(
        find.byKey(const Key('start_p2p_swap_amount_field')),
        '10',
      );
      await tester.enterText(
        find.byKey(const Key('start_p2p_swap_receive_amount_field')),
        '250',
      );
      await tester.pumpAndSettle();

      final InkWell reverseButton = tester.widget<InkWell>(
        find.byKey(const Key('start_p2p_swap_reverse_button')),
      );
      expect(reverseButton.onTap, isNull);

      await tester.tap(find.byKey(const Key('start_p2p_swap_reverse_button')));
      await tester.pumpAndSettle();

      final TextField sendField = tester.widget<TextField>(
        find.byKey(const Key('start_p2p_swap_amount_field')),
      );
      final TextField receiveField = tester.widget<TextField>(
        find.byKey(const Key('start_p2p_swap_receive_amount_field')),
      );
      expect(sendField.controller!.text, '10');
      expect(receiveField.controller!.text, '250');
    });

    testWidgets(
      'swaps both tokens and amounts cleanly when both tokens are sendable',
      (WidgetTester tester) async {
        await pumpModal(
          tester,
          znnBalance: BigInt.from(100) * baseUnit,
          qsrBalance: BigInt.from(500) * baseUnit,
        );

        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_amount_field')),
          '10',
        );
        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_receive_amount_field')),
          '250',
        );
        await tester.pumpAndSettle();

        final InkWell reverseButton = tester.widget<InkWell>(
          find.byKey(const Key('start_p2p_swap_reverse_button')),
        );
        expect(reverseButton.onTap, isNotNull);

        await tester.tap(
          find.byKey(const Key('start_p2p_swap_reverse_button')),
        );
        await tester.pumpAndSettle();

        final TextField sendField = tester.widget<TextField>(
          find.byKey(const Key('start_p2p_swap_amount_field')),
        );
        final TextField receiveField = tester.widget<TextField>(
          find.byKey(const Key('start_p2p_swap_receive_amount_field')),
        );
        expect(sendField.controller!.text, '250');
        expect(receiveField.controller!.text, '10');
        expect(find.textContaining('500 QSR'), findsOneWidget);
        expect(
          find.textContaining(
            'Planned rate 1 QSR = 0.04 ZNN',
            findRichText: true,
          ),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_counterparty_address_field')),
          peerAddr.toString(),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('start_p2p_swap_submit_button')));
        await tester.pump();

        final VerificationResult captured = verify(
          () => startSwapBloc.add(captureAny()),
        )..called(1);
        final StartP2pSwapRequested requested =
            captured.captured.single as StartP2pSwapRequested;
        expect(requested.fromToken.tokenStandard, kQsrCoin.tokenStandard);
        expect(requested.fromAmount, BigInt.from(250) * baseUnit);
      },
    );

    testWidgets(
      'keeps the whole reverse button tappable on the gap between the cards, '
      'clear of the receive labels',
      (WidgetTester tester) async {
        await pumpModal(
          tester,
          znnBalance: BigInt.from(100) * baseUnit,
          qsrBalance: BigInt.from(500) * baseUnit,
        );

        Rect cardRect(Finder child) => tester.getRect(
          find
              .ancestor(
                of: child,
                matching: find.byWidgetPredicate(
                  (Widget w) =>
                      w is Container && w.padding == const EdgeInsets.all(14),
                ),
              )
              .first,
        );
        final Finder receiveLabel = find.text('YOU RECEIVE · ESTIMATE');
        final Rect sendCard = cardRect(find.text('YOU SEND'));
        final Rect receiveCard = cardRect(receiveLabel);
        final Finder button = find.byKey(
          const Key('start_p2p_swap_reverse_button'),
        );
        final Rect buttonRect = tester.getRect(button);

        expect(
          buttonRect.center.dy,
          closeTo((sendCard.bottom + receiveCard.top) / 2, 0.5),
        );
        expect(buttonRect.center.dx, closeTo(sendCard.center.dx, 0.5));
        expect(buttonRect.overlaps(tester.getRect(receiveLabel)), isFalse);
        expect(
          tester.getRect(find.text('to Primary')).right,
          closeTo(receiveCard.right - 15, 1),
        );

        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_amount_field')),
          '10',
        );
        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_receive_amount_field')),
          '250',
        );
        await tester.pumpAndSettle();
        String sendAmount() => tester
            .widget<TextField>(
              find.byKey(const Key('start_p2p_swap_amount_field')),
            )
            .controller!
            .text;
        for (final (Offset point, String expected) in <(Offset, String)>[
          (buttonRect.topCenter + const Offset(0, 2), '250'),
          (buttonRect.bottomCenter - const Offset(0, 2), '10'),
        ]) {
          await tester.tapAt(point);
          await tester.pumpAndSettle();
          expect(sendAmount(), expected);
        }
      },
    );

    testWidgets(
      'labels receive card as estimate/rate planner and clarifies HTLC '
      'funding scope in dark and light themes',
      (WidgetTester tester) async {
        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          await pumpModal(
            tester,
            znnBalance: BigInt.from(100) * baseUnit,
            qsrBalance: BigInt.from(500) * baseUnit,
            theme: theme,
          );

          expect(tester.takeException(), isNull);
          expect(find.text('YOU RECEIVE · ESTIMATE'), findsOneWidget);
          expect(
            find.text('Rate planner only — not locked in your HTLC deposit.'),
            findsOneWidget,
          );
          expect(
            find.text(
              'Funding only locks your sent amount in an HTLC. It does not '
              'enforce what the counterparty deposits — verify their HTLC '
              'before completing the swap.',
            ),
            findsOneWidget,
          );
        }
      },
    );
  });
}
