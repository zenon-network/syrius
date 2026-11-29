import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockStorage extends Mock implements Storage {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

AccountBlock _makeBlock({
  required BlockTypeEnum blockType,
  required String address,
  required String toAddress,
}) {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': blockType.index,
    'hash': emptyHash.toString(),
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 10,
    },
    'address': address,
    'toAddress': toAddress,
    'amount': '100000000',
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
  });
}

void main() {
  const String ownPrimary = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String ownSecondary = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';
  // Valid Zenon Bech32 pair sharing 6-char prefix (`z1qqjn`) and 4-char
  // suffix (`sww7`) with different middle characters.
  const String trustedAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
  const String lookalikeAddress = 'z1qqjnwjs9d5m42mmpanz6csze6tcmtzzdassww7';

  group('address_lookalike_utils', () {
    test('detects look-alike against contacts, own addresses, recent '
        'recipients, and outgoing send history while ignoring exact matches '
        'and incoming senders', () {
      // Saved contact match.
      final LookalikeAddressMatch? contactMatch = detectLookalikeAddress(
        candidate: lookalikeAddress,
        ownAddresses: const <String>[ownPrimary],
        contacts: const <String, String>{trustedAddress: 'Alice'},
        recentRecipients: const <String>[],
      );
      expect(
        contactMatch,
        const LookalikeAddressMatch(address: trustedAddress, label: 'Alice'),
      );

      // Exact trusted address is never flagged.
      expect(
        detectLookalikeAddress(
          candidate: trustedAddress,
          ownAddresses: const <String>[ownPrimary],
          contacts: const <String, String>{trustedAddress: 'Alice'},
          recentRecipients: const <String>[],
        ),
        isNull,
      );

      // Own wallet address match.
      final LookalikeAddressMatch? ownMatch = detectLookalikeAddress(
        candidate: lookalikeAddress,
        ownAddresses: const <String>[trustedAddress],
        contacts: const <String, String>{},
        recentRecipients: const <String>[],
        addressLabels: const <String, String>{trustedAddress: 'Vault 1'},
      );
      expect(
        ownMatch,
        const LookalikeAddressMatch(address: trustedAddress, label: 'Vault 1'),
      );

      // Recent recipient match.
      final LookalikeAddressMatch? recentMatch = detectLookalikeAddress(
        candidate: lookalikeAddress,
        ownAddresses: const <String>[ownPrimary],
        contacts: const <String, String>{},
        recentRecipients: const <String>[trustedAddress],
      );
      expect(recentMatch?.address, trustedAddress);

      // Outgoing send-block recipient match.
      final LookalikeAddressMatch? txMatch = detectLookalikeAddress(
        candidate: lookalikeAddress,
        ownAddresses: const <String>[ownPrimary],
        contacts: const <String, String>{},
        recentRecipients: const <String>[],
        transactionHistory: <AccountBlock>[
          _makeBlock(
            blockType: BlockTypeEnum.userSend,
            address: ownPrimary,
            toAddress: trustedAddress,
          ),
        ],
      );
      expect(txMatch?.address, trustedAddress);

      // Incoming receive block MUST NOT populate the trusted set.
      expect(
        detectLookalikeAddress(
          candidate: lookalikeAddress,
          ownAddresses: const <String>[ownPrimary],
          contacts: const <String, String>{},
          recentRecipients: const <String>[],
          transactionHistory: <AccountBlock>[
            _makeBlock(
              blockType: BlockTypeEnum.userReceive,
              address: trustedAddress,
              toAddress: ownPrimary,
            ),
          ],
        ),
        isNull,
      );
    });

    test('buildDiffHighlightedAddressSpans splits 6-char prefix, middle, and '
        '4-char suffix', () {
      const TextStyle dim = TextStyle(color: Colors.grey);
      const TextStyle mid = TextStyle(
        color: Colors.amber,
        fontWeight: FontWeight.w600,
      );
      final List<InlineSpan> spans = buildDiffHighlightedAddressSpans(
        address: lookalikeAddress,
        dimStyle: dim,
        middleStyle: mid,
      );
      expect(spans, hasLength(3));
      expect((spans[0] as TextSpan).text, 'z1qqjn');
      expect((spans[0] as TextSpan).style, dim);
      expect(
        (spans[1] as TextSpan).text,
        lookalikeAddress.substring(6, lookalikeAddress.length - 4),
      );
      expect((spans[1] as TextSpan).style, mid);
      expect((spans[2] as TextSpan).text, 'sww7');
      expect((spans[2] as TextSpan).style, dim);
    });
  });

  group('MobileSendScreen look-alike and CodeRabbit hardening', () {
    late _MockStorage mockStorage;
    late _MockMultipleBalanceBloc mockBalanceBloc;
    late _MockLatestTransactionsBloc mockLatestBloc;
    late _MockSendTransactionBloc mockSendBloc;
    late StreamController<SendTransactionState> sendController;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;

    final TokenStandard customZts = TokenStandard.fromBytes(<int>[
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
    final Token customToken = Token.fromJson(<String, dynamic>{
      'name': 'Custom Token',
      'symbol': 'CTK',
      'domain': 'custom.example',
      'totalSupply': '1000000000',
      'decimals': 6,
      'owner': ownPrimary,
      'tokenStandard': customZts.toString(),
      'maxSupply': '1000000000',
      'isBurnable': false,
      'isMintable': false,
      'isUtility': true,
    });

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

      kSelectedAddress = ownPrimary;
      kDefaultAddressList = <String?>[ownPrimary, ownSecondary];

      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.ios(),
      );

      mockBalanceBloc = _MockMultipleBalanceBloc();
      mockLatestBloc = _MockLatestTransactionsBloc();
      mockSendBloc = _MockSendTransactionBloc();
      sendController = StreamController<SendTransactionState>.broadcast();

      when(() => mockLatestBloc.state).thenReturn(
        const InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
        ),
      );
      whenListen(
        mockLatestBloc,
        const Stream<InfiniteListState<AccountBlock>>.empty(),
        initialState: const InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
        ),
      );
      when(() => mockSendBloc.state).thenReturn(const SendTransactionState());
      whenListen(
        mockSendBloc,
        sendController.stream,
        initialState: const SendTransactionState(),
      );
    });

    tearDown(() async {
      await sendController.close();
      await mockBalanceBloc.close();
      await mockLatestBloc.close();
      await mockSendBloc.close();
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    MultipleBalanceState fundedBalanceState({
      bool includeCustomOnPrimary = true,
    }) {
      return MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{
          ownPrimary: AccountInfo(
            address: ownPrimary,
            blockCount: 2,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(5000000000),
              ),
              if (includeCustomOnPrimary)
                BalanceInfoListItem(
                  token: customToken,
                  balance: BigInt.from(50000000),
                ),
            ],
          ),
          ownSecondary: AccountInfo(
            address: ownSecondary,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(5000000000),
              ),
            ],
          ),
        },
      );
    }

    Widget wrapSend(
      Widget child, {
      required MultipleBalanceState balanceState,
      AppUiPreferencesNotifier? uiPrefs,
    }) {
      when(() => mockBalanceBloc.state).thenReturn(balanceState);
      whenListen(
        mockBalanceBloc,
        const Stream<MultipleBalanceState>.empty(),
        initialState: balanceState,
      );
      return MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<AppUiPreferencesNotifier>(
            create: (_) => uiPrefs ?? AppUiPreferencesNotifier(),
          ),
        ],
        child: MultiBlocProvider(
          providers: <SingleChildWidget>[
            BlocProvider<MultipleBalanceBloc>.value(value: mockBalanceBloc),
            BlocProvider<LatestTransactionsBloc>.value(value: mockLatestBloc),
            BlocProvider<SendTransactionBloc>.value(value: mockSendBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: child,
          ),
        ),
      );
    }

    testWidgets(
      'flags look-alike recipient, holds Send until acknowledged, resets '
      'dismissal on edit, and supports Use trusted contact replacement',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        await uiPrefs.saveContact(trustedAddress, 'Alice');

        await tester.pumpWidget(
          wrapSend(
            MobileSendScreen(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
            ),
            balanceState: fundedBalanceState(),
            uiPrefs: uiPrefs,
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          lookalikeAddress,
        );
        await tester.enterText(
          find.byKey(const Key('mobile_send_amount_field')),
          '1',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsOneWidget,
        );
        expect(find.text('Looks like Alice, but is not'), findsOneWidget);

        // Send MUST be held while warning is active.
        SyriusGradientButton submitButton = tester.widget<SyriusGradientButton>(
          find.byKey(const Key('mobile_send_submit_button')),
        );
        expect(submitButton.onPressed, isNull);

        // Explicitly dismiss warning -> Send becomes enabled.
        final Finder dismissButton = find.byKey(
          const Key('mobile_send_dismiss_lookalike_button'),
        );
        await tester.ensureVisible(dismissButton);
        await tester.tap(dismissButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsNothing,
        );
        submitButton = tester.widget<SyriusGradientButton>(
          find.byKey(const Key('mobile_send_submit_button')),
        );
        expect(submitButton.onPressed, isNotNull);

        // Changing recipient text and returning to look-alike re-arms warning.
        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          ownSecondary,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          lookalikeAddress,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsOneWidget,
        );

        // Tapping "Use Alice" swaps to trusted address and enables Send.
        final Finder useTrustedButton = find.byKey(
          const Key('mobile_send_use_trusted_address_button'),
        );
        await tester.ensureVisible(useTrustedButton);
        await tester.tap(useTrustedButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsNothing,
        );
        final TextField recipientField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_recipient_field')),
        );
        expect(recipientField.controller?.text, trustedAddress);
        submitButton = tester.widget<SyriusGradientButton>(
          find.byKey(const Key('mobile_send_submit_button')),
        );
        expect(submitButton.onPressed, isNotNull);
      },
    );

    testWidgets(
      'records sent recipient on MobileSendScreen success without saveContact '
      'and flags subsequent look-alike address',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        expect(uiPrefs.contacts, isEmpty);
        expect(uiPrefs.recentRecipientAddresses(), isEmpty);

        await tester.pumpWidget(
          wrapSend(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    key: const Key('open_mobile_send_for_recent_test'),
                    onPressed: () {
                      Navigator.of(context).push<bool>(
                        MaterialPageRoute<bool>(
                          builder: (_) => MobileSendScreen(
                            network: WalletNetwork.zenon(
                              rpcUrl: 'wss://node.example',
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Send'),
                  );
                },
              ),
            ),
            balanceState: fundedBalanceState(),
            uiPrefs: uiPrefs,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open MobileSendScreen and send to trustedAddress without saving
        // any contact.
        await tester.tap(
          find.byKey(const Key('open_mobile_send_for_recent_test')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          trustedAddress,
        );
        await tester.enterText(
          find.byKey(const Key('mobile_send_amount_field')),
          '1',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsNothing,
        );

        final Finder submitFinder = find.byKey(
          const Key('mobile_send_submit_button'),
        );
        await tester.ensureVisible(submitFinder);
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();

        // Confirm transfer dialog.
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();

        verify(
          () => mockSendBloc.add(
            SendTransactionInitiate(
              fromAddress: ownPrimary,
              toAddress: trustedAddress,
              amount: BigInt.from(100000000),
              token: kZnnCoin,
            ),
          ),
        ).called(1);

        // Failed send must NOT record the recipient and must clear pending
        // submitted state while keeping the Send screen open.
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.loading),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.failure),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MobileSendScreen), findsOneWidget);
        expect(uiPrefs.recentRecipientAddresses(), isEmpty);

        // Retry send and emit loading -> success; MobileSendScreen records
        // recipient before clearing inputs and popping.
        await tester.ensureVisible(submitFinder);
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();

        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.loading),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MobileSendScreen), findsNothing);
        expect(uiPrefs.contacts, isEmpty);
        expect(uiPrefs.recentRecipientAddresses(), contains(trustedAddress));

        // 2. Re-open MobileSendScreen and enter a look-alike address; warning
        // card must render and disable Send purely from recent recipients.
        sendController.add(const SendTransactionState());
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('open_mobile_send_for_recent_test')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('mobile_send_recipient_field')),
          lookalikeAddress,
        );
        await tester.enterText(
          find.byKey(const Key('mobile_send_amount_field')),
          '1',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_send_lookalike_warning')),
          findsOneWidget,
        );
        final SyriusGradientButton submitButton = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('mobile_send_submit_button')),
            );
        expect(submitButton.onPressed, isNull);
      },
    );

    testWidgets(
      'clears previous amount field when replacement QR scan has no amount',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapSend(
            MobileSendScreen(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              initialRecipient: ownSecondary,
              initialAmount: BigInt.from(250000000),
              scanQr: (_) async =>
                  const MobileQrPayment(address: trustedAddress),
            ),
            balanceState: fundedBalanceState(),
          ),
        );
        await tester.pumpAndSettle();

        TextField amountField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_amount_field')),
        );
        expect(amountField.controller?.text, '2.5');

        await tester.tap(find.byTooltip('Scan QR'));
        await tester.pumpAndSettle();

        amountField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_amount_field')),
        );
        expect(amountField.controller?.text, isEmpty);
        final TextField recipientField = tester.widget<TextField>(
          find.byKey(const Key('mobile_send_recipient_field')),
        );
        expect(recipientField.controller?.text, trustedAddress);
      },
    );

    testWidgets(
      'does not substitute ZNN when selected ZTS token becomes unavailable on '
      'sender switch and keeps submit disabled',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapSend(
            MobileSendScreen(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              initialRecipient: trustedAddress,
              initialTokenStandard: customZts.toString(),
              initialAmount: BigInt.from(1250000),
            ),
            balanceState: fundedBalanceState(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('CTK (Custom Token)'), findsOneWidget);
        expect(
          find.byKey(const Key('mobile_send_token_error_banner')),
          findsNothing,
        );

        // Switch sender to ownSecondary which does NOT hold customToken.
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(ownSecondary).last);
        await tester.pumpAndSettle();

        // Must show error banner and disable submit — never substitute ZNN.
        expect(
          find.byKey(const Key('mobile_send_token_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining(customZts.toString()), findsWidgets);
        final SyriusGradientButton submitButton = tester
            .widget<SyriusGradientButton>(
              find.byKey(const Key('mobile_send_submit_button')),
            );
        expect(submitButton.onPressed, isNull);
      },
    );

    testWidgets(
      'closes only the Send route on transaction success without popping '
      'parent routes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapSend(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    key: const Key('open_parent_then_send'),
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (BuildContext parentContext) => Scaffold(
                            body: Column(
                              children: <Widget>[
                                const Text('Parent Screen'),
                                ElevatedButton(
                                  key: const Key('open_send_screen'),
                                  onPressed: () {
                                    Navigator.of(parentContext).push<bool>(
                                      MaterialPageRoute<bool>(
                                        builder: (_) => MobileSendScreen(
                                          network: WalletNetwork.zenon(
                                            rpcUrl: 'wss://node.example',
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                  child: const Text('Go Send'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Go Parent'),
                  );
                },
              ),
            ),
            balanceState: fundedBalanceState(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_parent_then_send')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open_send_screen')));
        await tester.pumpAndSettle();
        expect(find.byType(MobileSendScreen), findsOneWidget);

        // Emit success twice (with a reset in between); only Send must pop.
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.loading),
        );
        await tester.pump();
        sendController.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MobileSendScreen), findsNothing);
        expect(find.text('Parent Screen'), findsOneWidget);
      },
    );
  });
}
