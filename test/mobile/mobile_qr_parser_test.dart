import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockStorage extends Mock implements Storage {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

void main() {
  const String validAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String secondaryAddress = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';
  const String validWcUri =
      'wc:00e46b692d07958b353272276a613426940933349f16c3e2f565107474627392@2'
      '?relay-protocol=irn&symKey=abcdef1234567890';

  final TokenStandard heldCustomZts = TokenStandard.fromBytes(<int>[
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
  ]);
  final TokenStandard unheldCustomZts = TokenStandard.fromBytes(<int>[
    10,
    9,
    8,
    7,
    6,
    5,
    4,
    3,
    2,
    1,
  ]);

  final Token customToken = Token.fromJson(<String, dynamic>{
    'name': 'Custom Token',
    'symbol': 'CTK',
    'domain': 'custom.example',
    'totalSupply': '1000000000',
    'decimals': 6,
    'owner': validAddress,
    'tokenStandard': heldCustomZts.toString(),
    'maxSupply': '1000000000',
    'isBurnable': false,
    'isMintable': false,
    'isUtility': true,
  });

  group('parseMobileQrPayload', () {
    test('recognizes WalletConnect v2 pairing URIs', () {
      final MobileQrScanResult? result = parseMobileQrPayload(validWcUri);
      expect(result, isA<MobileQrWalletConnect>());
      expect((result! as MobileQrWalletConnect).uri, validWcUri);
    });

    test('recognizes bare Zenon Bech32 addresses', () {
      final MobileQrScanResult? result = parseMobileQrPayload(
        '  $validAddress  ',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, isNull);
      expect(payment.amount, isNull);
    });

    test('recognizes ZNN payment request URIs with token and amount', () {
      final MobileQrScanResult? result = parseMobileQrPayload(
        'znn:$validAddress?zts=$znnTokenStandard&amount=250000000',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, znnTokenStandard);
      expect(payment.amount, BigInt.from(250000000));
    });

    test('recognizes QSR payment request URIs with token and amount', () {
      final MobileQrScanResult? result = parseMobileQrPayload(
        'znn:$validAddress?zts=$qsrTokenStandard&amount=1000000000',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, qsrTokenStandard);
      expect(payment.amount, BigInt.from(1000000000));
    });

    test('recognizes custom ZTS token standard payment request URIs', () {
      final String customZtsStr = heldCustomZts.toString();
      final MobileQrScanResult? result = parseMobileQrPayload(
        'znn:$validAddress?zts=$customZtsStr&amount=1250000',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, customZtsStr);
      expect(payment.amount, BigInt.from(1250000));
    });

    test(
      'rejects payment URIs with malformed zts instead of falling back to ZNN',
      () {
        final MobileQrScanResult? result = parseMobileQrPayload(
          'znn:$validAddress?zts=not-a-valid-zts&amount=250000000',
        );
        expect(result, isNull);
      },
    );

    test('returns null for empty or unrecognized QR payloads', () {
      expect(parseMobileQrPayload(null), isNull);
      expect(parseMobileQrPayload('   '), isNull);
      expect(parseMobileQrPayload('https://example.com'), isNull);
      expect(parseMobileQrPayload('not-a-zenon-address'), isNull);
    });
  });

  group('resolveMobileQrToken', () {
    final List<Token> accountTokens = <Token>[kZnnCoin, kQsrCoin, customToken];

    test('preserves fallback token when requestedTokenStandard is null', () {
      final MobileQrTokenResolution resolution = resolveMobileQrToken(
        requestedTokenStandard: null,
        availableTokens: accountTokens,
        fallbackToken: kQsrCoin,
      );
      expect(resolution, isA<MobileQrTokenMatched>());
      expect((resolution as MobileQrTokenMatched).token, kQsrCoin);
    });

    test('resolves ZNN and QSR token standards', () {
      final MobileQrTokenResolution znnRes = resolveMobileQrToken(
        requestedTokenStandard: znnTokenStandard,
        availableTokens: accountTokens,
        fallbackToken: kQsrCoin,
      );
      expect(znnRes, isA<MobileQrTokenMatched>());
      expect((znnRes as MobileQrTokenMatched).token, kZnnCoin);

      final MobileQrTokenResolution qsrRes = resolveMobileQrToken(
        requestedTokenStandard: qsrTokenStandard,
        availableTokens: accountTokens,
        fallbackToken: kZnnCoin,
      );
      expect(qsrRes, isA<MobileQrTokenMatched>());
      expect((qsrRes as MobileQrTokenMatched).token, kQsrCoin);
    });

    test('resolves held custom ZTS token standard with its own decimals', () {
      final MobileQrTokenResolution res = resolveMobileQrToken(
        requestedTokenStandard: heldCustomZts.toString(),
        availableTokens: accountTokens,
        fallbackToken: kZnnCoin,
      );
      expect(res, isA<MobileQrTokenMatched>());
      final Token matched = (res as MobileQrTokenMatched).token;
      expect(matched.tokenStandard, heldCustomZts);
      expect(matched.symbol, 'CTK');
      expect(matched.decimals, 6);
    });

    test(
      'rejects unknown/unheld ZTS token standard instead of ZNN fallback',
      () {
        final String unknownStr = unheldCustomZts.toString();
        final MobileQrTokenResolution res = resolveMobileQrToken(
          requestedTokenStandard: unknownStr,
          availableTokens: accountTokens,
          fallbackToken: kZnnCoin,
        );
        expect(res, isA<MobileQrTokenUnknown>());
        expect((res as MobileQrTokenUnknown).tokenStandard, unknownStr);
      },
    );

    test('rejects syntactically invalid token standard string', () {
      final MobileQrTokenResolution res = resolveMobileQrToken(
        requestedTokenStandard: 'invalid-zts',
        availableTokens: accountTokens,
        fallbackToken: kZnnCoin,
      );
      expect(res, isA<MobileQrTokenUnknown>());
      expect((res as MobileQrTokenUnknown).tokenStandard, 'invalid-zts');
    });
  });

  group('MobileSendScreen QR ZTS resolution', () {
    late _MockStorage mockStorage;
    late _MockMultipleBalanceBloc mockBalanceBloc;
    late _MockSendTransactionBloc mockSendBloc;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;

    setUp(() async {
      previousSelectedAddress = kSelectedAddress;
      previousAddressList = List<String?>.of(kDefaultAddressList);

      mockStorage = _MockStorage();
      when(() => mockStorage.read(any())).thenReturn(null);
      when(
        () => mockStorage.write(any(), any<dynamic>()),
      ).thenAnswer((_) async {});
      when(() => mockStorage.delete(any())).thenAnswer((_) async {});
      when(mockStorage.clear).thenAnswer((_) async {});
      HydratedBloc.storage = mockStorage;

      kSelectedAddress = validAddress;
      kDefaultAddressList = <String?>[validAddress, secondaryAddress];

      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.ios(),
      );

      mockBalanceBloc = _MockMultipleBalanceBloc();
      mockSendBloc = _MockSendTransactionBloc();
      when(() => mockSendBloc.state).thenReturn(const SendTransactionState());
      whenListen(
        mockSendBloc,
        const Stream<SendTransactionState>.empty(),
        initialState: const SendTransactionState(),
      );
    });

    tearDown(() async {
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
    });

    Future<void> pumpSendScreen(
      WidgetTester tester, {
      required MultipleBalanceState balanceState,
      String? initialRecipient,
      String? initialTokenStandard,
      BigInt? initialAmount,
    }) async {
      when(() => mockBalanceBloc.state).thenReturn(balanceState);
      whenListen(
        mockBalanceBloc,
        const Stream<MultipleBalanceState>.empty(),
        initialState: balanceState,
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: <SingleChildWidget>[
            BlocProvider<MultipleBalanceBloc>.value(value: mockBalanceBloc),
            BlocProvider<SendTransactionBloc>.value(value: mockSendBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileSendScreen(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              initialRecipient: initialRecipient,
              initialTokenStandard: initialTokenStandard,
              initialAmount: initialAmount,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'selects held custom ZTS token and formats amount with its 6 decimals',
      (WidgetTester tester) async {
        final MultipleBalanceState balanceState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            validAddress: AccountInfo(
              address: validAddress,
              blockCount: 2,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(500000000),
                ),
                BalanceInfoListItem(
                  token: customToken,
                  balance: BigInt.from(50000000),
                ),
              ],
            ),
          },
        );

        await pumpSendScreen(
          tester,
          balanceState: balanceState,
          initialRecipient: secondaryAddress,
          initialTokenStandard: heldCustomZts.toString(),
          initialAmount: BigInt.from(1250000),
        );

        expect(
          find.byKey(const Key('mobile_send_token_error_banner')),
          findsNothing,
        );
        expect(find.text('CTK (Custom Token)'), findsOneWidget);
        final TextField amountField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_amount_field')),
        );
        // 1_250_000 atomic units with 6 decimals == 1.25 (NOT 0.0125 ZNN).
        expect(amountField.controller?.text, '1.25');
      },
    );

    testWidgets(
      'rejects unknown/unheld ZTS token with clear error and blocks submit',
      (WidgetTester tester) async {
        final MultipleBalanceState balanceState = MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{
            validAddress: AccountInfo(
              address: validAddress,
              blockCount: 2,
              balanceInfoList: <BalanceInfoListItem>[
                BalanceInfoListItem(
                  token: kZnnCoin,
                  balance: BigInt.from(500000000),
                ),
              ],
            ),
          },
        );
        final String unknownZts = unheldCustomZts.toString();

        await pumpSendScreen(
          tester,
          balanceState: balanceState,
          initialRecipient: secondaryAddress,
          initialTokenStandard: unknownZts,
          initialAmount: BigInt.from(1250000),
        );

        expect(
          find.byKey(const Key('mobile_send_token_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining(unknownZts), findsWidgets);
        // Amount must NOT be populated using ZNN's decimals.
        final TextField amountField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_amount_field')),
        );
        expect(amountField.controller?.text, isEmpty);

        // Submit button must remain disabled while token error is active.
        final SyriusGradientButton submitButton = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('mobile_send_submit_button')),
            );
        expect(submitButton.onPressed, isNull);
      },
    );
  });
}
