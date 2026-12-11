import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockDelegationBloc extends MockBloc<DelegationEvent, DelegationState>
    implements DelegationBloc {}

class _MockFusePlasmaBloc extends MockBloc<FusePlasmaEvent, FusePlasmaState>
    implements FusePlasmaBloc {}

class _FakeWalletNotification extends Fake implements WalletNotification {}

PillarInfo _pillarInfo(String name) => PillarInfo.fromJson(<String, dynamic>{
  'name': name,
  'rank': 0,
  'type': PillarInfo.regularPillarType,
  'ownerAddress': emptyAddress.toString(),
  'producerAddress': emptyAddress.toString(),
  'withdrawAddress': emptyAddress.toString(),
  'isRevocable': false,
  'revokeCooldown': 0,
  'revokeTimestamp': 0,
  'currentStats': const <String, dynamic>{
    'producedMomentums': 10,
    'expectedMomentums': 10,
  },
  'weight': '1500000000000',
  'giveMomentumRewardPercentage': 0,
  'giveDelegateRewardPercentage': 100,
});

void main() {
  const String sourcePrimary = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String sourceSecondary = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';
  // Valid Zenon Bech32 pair sharing 6-char prefix (`z1qqjn`) and 4-char
  // suffix (`sww7`) with different middle characters.
  const String trustedAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
  const String lookalikeAddress = 'z1qqjnwjs9d5m42mmpanz6csze6tcmtzzdassww7';

  setUpAll(() {
    registerFallbackValue(_FakeWalletNotification());
    registerFallbackValue(
      SendTransactionInitiate(
        fromAddress: sourcePrimary,
        toAddress: trustedAddress,
        amount: BigInt.one,
        token: kZnnCoin,
      ),
    );
    registerFallbackValue(
      DelegationRequested(
        address: Address.parse(sourcePrimary),
        pillarName: '',
      ),
    );
    registerFallbackValue(
      FusePlasmaRequested(
        beneficiaryAddress: trustedAddress,
        amount: BigInt.one,
      ),
    );
  });

  group('Desktop deep-link confirmation and dispatch flow', () {
    late Tabs? previousPage;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;
    late Map<String, String> previousAddressLabels;
    late _MockNotificationsBloc mockNotifications;
    late List<WalletNotification> recordedNotifications;

    setUp(() {
      previousPage = kCurrentPage;
      previousSelectedAddress = kSelectedAddress;
      previousAddressList = List<String?>.of(kDefaultAddressList);
      previousAddressLabels = Map<String, String>.of(kAddressLabelMap);

      kCurrentPage = Tabs.dashboard;
      kSelectedAddress = sourcePrimary;
      kDefaultAddressList = <String?>[sourcePrimary, sourceSecondary];
      kAddressLabelMap = <String, String>{
        sourcePrimary: 'Primary',
        sourceSecondary: 'Secondary',
      };

      mockNotifications = _MockNotificationsBloc();
      recordedNotifications = <WalletNotification>[];
      when(() => mockNotifications.addNotification(any())).thenAnswer((
        Invocation inv,
      ) async {
        final WalletNotification? notification =
            inv.positionalArguments.first as WalletNotification?;
        if (notification != null) {
          recordedNotifications.add(notification);
        }
      });
    });

    tearDown(() {
      kCurrentPage = previousPage;
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      kAddressLabelMap = previousAddressLabels;
    });

    Future<BuildContext> pumpHost(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                capturedContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return capturedContext;
    }

    testWidgets(
      'ignores deep link without dialog or RPC while wallet is locked or has '
      'no selected address',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        final List<Tabs> navigated = <Tabs>[];
        int tokenFetches = 0;

        kCurrentPage = Tabs.lock;
        final Uri uri = Uri.parse(
          'syrius://transfer?address=$trustedAddress&amount=5'
          '&zts=${kZnnCoin.tokenStandard}',
        );
        final Future<void> lockedFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          fetchTokenByZts: (_) async {
            tokenFetches += 1;
            return kZnnCoin;
          },
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await lockedFlow;
        expect(navigated, isEmpty);
        expect(recordedNotifications, isEmpty);
        expect(tokenFetches, 0);

        kCurrentPage = Tabs.dashboard;
        kSelectedAddress = null;
        final Future<void> noAddressFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          fetchTokenByZts: (_) async {
            tokenFetches += 1;
            return kZnnCoin;
          },
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await noAddressFlow;
        expect(recordedNotifications, isEmpty);
        expect(tokenFetches, 0);
      },
    );

    testWidgets(
      'transfer deep link confirms without lookalike warning for trusted '
      'recipient and dispatches SendTransactionInitiate on accept',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        await uiPrefs.saveContact(trustedAddress, 'Alice');

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        final List<SendTransactionEvent> dispatched = <SendTransactionEvent>[];
        when(() => sendBloc.add(any())).thenAnswer((Invocation inv) {
          dispatched.add(inv.positionalArguments.first as SendTransactionEvent);
        });

        final List<Tabs> navigated = <Tabs>[];
        final List<BlocBase<dynamic>> tracked = <BlocBase<dynamic>>[];
        final Uri uri = Uri.parse(
          'syrius://transfer?address=$trustedAddress&amount=1.25&zts=znn',
        );

        final Future<void> flow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: tracked.add,
          uiPrefs: uiPrefs,
          notificationsBloc: mockNotifications,
          createSendTransactionBloc: () => sendBloc,
        );
        await tester.pumpAndSettle();

        expect(navigated, <Tabs>[Tabs.transfer]);
        expect(recordedNotifications, hasLength(1));
        expect(
          recordedNotifications.single.details,
          'Deep link: syrius://transfer',
        );
        expect(
          recordedNotifications.single.details,
          isNot(contains(trustedAddress)),
        );
        expect(find.text('Transfer action'), findsOneWidget);
        expect(
          find.textContaining('1.25 ZNN (${kZnnCoin.tokenStandard})'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('deep_link_lookalike_warning')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await flow;

        expect(tracked, <BlocBase<dynamic>>[sendBloc]);
        expect(dispatched, hasLength(1));
        final SendTransactionInitiate event =
            dispatched.single as SendTransactionInitiate;
        expect(event.fromAddress, sourcePrimary);
        expect(event.toAddress, trustedAddress);
        expect(event.amount, BigInt.from(125000000));
        expect(event.token, kZnnCoin);
      },
    );

    testWidgets(
      'transfer deep link shows lookalike warning with diff-highlighted '
      'characters and does not dispatch when declined',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);
        await uiPrefs.saveContact(trustedAddress, 'Alice');

        int blocCreations = 0;
        final Uri uri = Uri.parse(
          'syrius://transfer?address=$lookalikeAddress&amount=10&zts=znn',
        );

        final Future<void> flow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          uiPrefs: uiPrefs,
          notificationsBloc: mockNotifications,
          createSendTransactionBloc: () {
            blocCreations += 1;
            return _MockSendTransactionBloc();
          },
        );
        await tester.pumpAndSettle();

        final Finder warningFinder = find.byKey(
          const Key('deep_link_lookalike_warning'),
        );
        expect(warningFinder, findsOneWidget);
        expect(find.text('Looks like Alice, but is not'), findsOneWidget);
        expect(
          find.text('Same first and last characters, different middle.'),
          findsOneWidget,
        );
        expect(find.text('Alice'), findsOneWidget);
        expect(find.text('Recipient'), findsOneWidget);

        // Verify differing middle characters are highlighted with warning
        // color & semi-bold weight while prefix/suffix are muted.
        final SyriusThemeTokens tokens = AppTheme.darkTheme
            .extension<SyriusThemeTokens>()!;
        final List<SelectableText> highlightedTexts = tester
            .widgetList<SelectableText>(
              find.descendant(
                of: warningFinder,
                matching: find.byType(SelectableText),
              ),
            )
            .toList();
        expect(highlightedTexts, hasLength(2));

        final List<InlineSpan> trustedSpans =
            highlightedTexts[0].textSpan!.children!;
        expect(trustedSpans, hasLength(3));
        expect((trustedSpans[0] as TextSpan).text, 'z1qqjn');
        expect((trustedSpans[0] as TextSpan).style?.color, tokens.textMuted);
        expect(
          (trustedSpans[1] as TextSpan).text,
          trustedAddress.substring(6, trustedAddress.length - 4),
        );
        expect((trustedSpans[1] as TextSpan).style?.color, tokens.textPrimary);
        expect((trustedSpans[2] as TextSpan).text, 'sww7');
        expect((trustedSpans[2] as TextSpan).style?.color, tokens.textMuted);

        final List<InlineSpan> candidateSpans =
            highlightedTexts[1].textSpan!.children!;
        expect(candidateSpans, hasLength(3));
        expect((candidateSpans[0] as TextSpan).text, 'z1qqjn');
        expect((candidateSpans[0] as TextSpan).style?.color, tokens.textMuted);
        expect(
          (candidateSpans[1] as TextSpan).text,
          lookalikeAddress.substring(6, lookalikeAddress.length - 4),
        );
        expect((candidateSpans[1] as TextSpan).style?.color, tokens.warning);
        expect(
          (candidateSpans[1] as TextSpan).style?.fontWeight,
          FontWeight.w600,
        );
        expect((candidateSpans[2] as TextSpan).text, 'sww7');
        expect((candidateSpans[2] as TextSpan).style?.color, tokens.textMuted);

        await tester.tap(find.byKey(const Key('dialog_no_button')));
        await tester.pumpAndSettle();
        await flow;

        expect(blocCreations, 0);
      },
    );

    testWidgets(
      'fuse deep link shows lookalike warning for poisoned own beneficiary '
      'address and dispatches FusePlasmaRequested with pinned fromAddress',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        kDefaultAddressList = <String?>[sourcePrimary, trustedAddress];
        kAddressLabelMap[trustedAddress] = 'Vault 1';

        final _MockFusePlasmaBloc fuseBloc = _MockFusePlasmaBloc();
        final List<FusePlasmaEvent> dispatched = <FusePlasmaEvent>[];
        when(() => fuseBloc.add(any())).thenAnswer((Invocation inv) {
          dispatched.add(inv.positionalArguments.first as FusePlasmaEvent);
        });

        final List<Tabs> navigated = <Tabs>[];
        final Uri uri = Uri.parse(
          'syrius://fuse?address=$lookalikeAddress&amount=25',
        );

        final Future<void> flow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          createFusePlasmaBloc: () => fuseBloc,
        );
        await tester.pumpAndSettle();

        expect(navigated, <Tabs>[Tabs.plasma]);
        expect(
          find.byKey(const Key('deep_link_lookalike_warning')),
          findsOneWidget,
        );
        expect(find.text('Looks like Vault 1, but is not'), findsOneWidget);
        expect(find.text('Beneficiary'), findsOneWidget);

        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await flow;

        expect(dispatched, hasLength(1));
        final FusePlasmaRequested event =
            dispatched.single as FusePlasmaRequested;
        expect(event.beneficiaryAddress, lookalikeAddress);
        expect(event.amount, BigInt.from(2500000000));
        expect(event.fromAddress, Address.parse(sourcePrimary));
      },
    );

    testWidgets(
      'aborts dispatch when active address switches or wallet locks while '
      'confirmation dialog is open',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        int sendCreations = 0;
        final Uri transferUri = Uri.parse(
          'syrius://transfer?address=$trustedAddress&amount=1&zts=znn',
        );

        final Future<void> transferFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: transferUri,
          redactedSummary: redactDeepLinkUriForDisplay(transferUri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          createSendTransactionBloc: () {
            sendCreations += 1;
            return _MockSendTransactionBloc();
          },
        );
        await tester.pumpAndSettle();

        // Active address switches before the user clicks Yes.
        kSelectedAddress = sourceSecondary;
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await transferFlow;
        expect(sendCreations, 0);

        // Wallet locks before the user clicks Yes on a fuse prompt.
        kSelectedAddress = sourcePrimary;
        int fuseCreations = 0;
        final Uri fuseUri = Uri.parse(
          'syrius://fuse?address=$trustedAddress&amount=10',
        );
        final Future<void> fuseFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: fuseUri,
          redactedSummary: redactDeepLinkUriForDisplay(fuseUri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          createFusePlasmaBloc: () {
            fuseCreations += 1;
            return _MockFusePlasmaBloc();
          },
        );
        await tester.pumpAndSettle();

        kCurrentPage = Tabs.lock;
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await fuseFlow;
        expect(fuseCreations, 0);
      },
    );

    testWidgets(
      'rejects malformed transfer, stake, and delegate deep links without '
      'showing confirmation dialogs, and dispatches valid stake/delegate links',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);

        for (final String raw in <String>[
          'syrius://transfer?address=not-valid&amount=1&zts=znn',
          'syrius://transfer?address=$trustedAddress&amount=0&zts=znn',
          'syrius://transfer?address=$trustedAddress&amount=1.123456789&zts=znn',
          'syrius://stake?amount=0.00000001&duration=3',
          'syrius://stake?amount=0.99999999&duration=3',
          'syrius://stake?amount=5&duration=0',
          'syrius://stake?amount=5&duration=13',
          'syrius://delegate?pillar=',
          'syrius://delegate?pillar=Foo%0A%0ASpoofed%20message',
          'syrius://delegate?pillar=Alpha%20Pillar',
          'syrius://delegate?pillar=${'a' * 41}',
          'syrius://fuse?address=bad&amount=10',
          'syrius://fuse?address=$trustedAddress&amount=1',
          'syrius://fuse?address=$trustedAddress&amount=9.99999999',
        ]) {
          int pillarLookups = 0;
          final Uri uri = Uri.parse(raw);
          final Future<void> flow = handleDesktopDeepLinkAction(
            context: context,
            uri: uri,
            redactedSummary: redactDeepLinkUriForDisplay(uri),
            isMounted: () => true,
            navigateTo: (_) {},
            trackTransientBloc: (_) {},
            notificationsBloc: mockNotifications,
            fetchPillarByName: (String name) async {
              pillarLookups += 1;
              return _pillarInfo(name);
            },
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('dialog_yes_button')),
            findsNothing,
            reason: 'Expected no dialog for malformed URI $raw',
          );
          await flow;
          expect(
            pillarLookups,
            0,
            reason: 'Expected no pillar RPC lookup for malformed URI $raw',
          );
        }

        // Exact minimum stake (1 ZNN, 1 month) dispatches cleanly.
        final _MockSendTransactionBloc stakeBloc = _MockSendTransactionBloc();
        final List<SendTransactionEvent> stakeEvents = <SendTransactionEvent>[];
        when(() => stakeBloc.add(any())).thenAnswer((Invocation inv) {
          stakeEvents.add(
            inv.positionalArguments.first as SendTransactionEvent,
          );
        });
        int? capturedStakeDurationSec;
        BigInt? capturedStakeAmount;
        final Uri stakeUri = Uri.parse('syrius://stake?amount=1&duration=1');
        final Future<void> stakeFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: stakeUri,
          redactedSummary: redactDeepLinkUriForDisplay(stakeUri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          createStakeBlock: (int durationSec, BigInt amount) {
            capturedStakeDurationSec = durationSec;
            capturedStakeAmount = amount;
            return AccountBlockTemplate.send(stakeAddress, znnZts, amount);
          },
          createSendTransactionBloc: () => stakeBloc,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await stakeFlow;

        expect(capturedStakeDurationSec, 1 * stakeTimeUnitSec);
        expect(capturedStakeAmount, stakeMinZnnAmount);
        expect(stakeEvents, hasLength(1));
        expect(
          (stakeEvents.single as SendTransactionInitiateFromBlock).fromAddress,
          sourcePrimary,
        );

        // Exact minimum fuse (10 QSR) dispatches cleanly.
        final _MockFusePlasmaBloc minFuseBloc = _MockFusePlasmaBloc();
        final List<FusePlasmaEvent> minFuseEvents = <FusePlasmaEvent>[];
        when(() => minFuseBloc.add(any())).thenAnswer((Invocation inv) {
          minFuseEvents.add(inv.positionalArguments.first as FusePlasmaEvent);
        });
        final Uri minFuseUri = Uri.parse(
          'syrius://fuse?address=$trustedAddress&amount=10',
        );
        final Future<void> minFuseFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: minFuseUri,
          redactedSummary: redactDeepLinkUriForDisplay(minFuseUri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          createFusePlasmaBloc: () => minFuseBloc,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await minFuseFlow;

        expect(minFuseEvents, hasLength(1));
        expect(
          (minFuseEvents.single as FusePlasmaRequested).amount,
          fuseMinQsrAmount,
        );

        // Valid delegate resolves canonical pillar name on-chain and dispatches
        // DelegationRequested with pinned address.
        final _MockDelegationBloc delegationBloc = _MockDelegationBloc();
        final List<DelegationEvent> delegationEvents = <DelegationEvent>[];
        when(() => delegationBloc.add(any())).thenAnswer((Invocation inv) {
          delegationEvents.add(
            inv.positionalArguments.first as DelegationEvent,
          );
        });
        final Uri delegateUri = Uri.parse(
          'syrius://delegate?pillar=alphapillar',
        );
        final PillarInfo expectedPillar = _pillarInfo('AlphaPillar');
        String? lookedUpPillarName;
        final Future<void> delegateFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: delegateUri,
          redactedSummary: redactDeepLinkUriForDisplay(delegateUri),
          isMounted: () => true,
          navigateTo: (_) {},
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          fetchPillarByName: (String name) async {
            lookedUpPillarName = name;
            return expectedPillar;
          },
          createDelegationBloc: () => delegationBloc,
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(lookedUpPillarName, 'alphapillar');
        expect(find.byKey(const Key('dialog_yes_button')), findsOneWidget);
        expect(find.textContaining('to Pillar AlphaPillar?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('dialog_yes_button')));
        await tester.pumpAndSettle();
        await delegateFlow;

        expect(delegationEvents, hasLength(1));
        final DelegationRequested req =
            delegationEvents.single as DelegationRequested;
        expect(req.address, Address.parse(sourcePrimary));
        expect(req.pillarName, 'AlphaPillar');
      },
    );

    testWidgets(
      'rejects unknown, RPC-failing, mismatched, or session-expired delegate '
      'deep links without showing a dialog',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        final List<Tabs> navigated = <Tabs>[];
        int blocCreations = 0;

        // Unknown pillar returns null from RPC.
        final Uri unknownUri = Uri.parse('syrius://delegate?pillar=NoSuchOne');
        final Future<void> unknownFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: unknownUri,
          redactedSummary: redactDeepLinkUriForDisplay(unknownUri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          fetchPillarByName: (_) async => null,
          createDelegationBloc: () {
            blocCreations += 1;
            return _MockDelegationBloc();
          },
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await unknownFlow;

        // RPC lookup throws.
        final Future<void> errorFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: unknownUri,
          redactedSummary: redactDeepLinkUriForDisplay(unknownUri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          notificationsBloc: mockNotifications,
          fetchPillarByName: (_) async => throw StateError('offline'),
          createDelegationBloc: () {
            blocCreations += 1;
            return _MockDelegationBloc();
          },
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await errorFlow;

        // Compromised node returns unrelated or newline-injected pillar name.
        for (final String badRpcName in <String>[
          'EvilPillar',
          'NoSuchOne\nInjected',
        ]) {
          final Future<void> badRpcFlow = handleDesktopDeepLinkAction(
            context: context,
            uri: unknownUri,
            redactedSummary: redactDeepLinkUriForDisplay(unknownUri),
            isMounted: () => true,
            navigateTo: navigated.add,
            trackTransientBloc: (_) {},
            notificationsBloc: mockNotifications,
            fetchPillarByName: (_) async => _pillarInfo(badRpcName),
            createDelegationBloc: () {
              blocCreations += 1;
              return _MockDelegationBloc();
            },
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
          await badRpcFlow;
        }

        // Session epoch advances while pillar RPC is in flight.
        int sessionEpoch = 1;
        final Completer<PillarInfo?> pendingLookup = Completer<PillarInfo?>();
        final Uri validUri = Uri.parse('syrius://delegate?pillar=AlphaPillar');
        final Future<void> expiredFlow = handleDesktopDeepLinkAction(
          context: context,
          uri: validUri,
          redactedSummary: redactDeepLinkUriForDisplay(validUri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          getSessionEpoch: () => sessionEpoch,
          notificationsBloc: mockNotifications,
          fetchPillarByName: (_) => pendingLookup.future,
          createDelegationBloc: () {
            blocCreations += 1;
            return _MockDelegationBloc();
          },
        );
        await tester.pump();
        sessionEpoch += 1;
        pendingLookup.complete(_pillarInfo('AlphaPillar'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await expiredFlow;

        expect(navigated, isEmpty);
        expect(blocCreations, 0);
      },
    );

    test('parseDeepLinkPillarName validates strictly in linear time', () {
      expect(parseDeepLinkPillarName('AlphaPillar'), 'AlphaPillar');
      expect(parseDeepLinkPillarName('my_pillar-1.2'), 'my_pillar-1.2');
      expect(parseDeepLinkPillarName('a' * 40), 'a' * 40);

      expect(parseDeepLinkPillarName(''), isNull);
      expect(parseDeepLinkPillarName('   '), isNull);
      expect(parseDeepLinkPillarName('a' * 41), isNull);
      expect(parseDeepLinkPillarName('Foo\n\nSend 100 ZNN'), isNull);
      expect(parseDeepLinkPillarName('Foo\rBar'), isNull);
      expect(parseDeepLinkPillarName('Alpha Pillar'), isNull);
      expect(parseDeepLinkPillarName('Foo?bar=1'), isNull);

      // Long non-matching input that triggers exponential backtracking in the
      // SDK's pillarNameRegExp must fail immediately.
      final Stopwatch sw = Stopwatch()..start();
      expect(parseDeepLinkPillarName('${'a' * 5000}!'), isNull);
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(100));
    });

    testWidgets(
      'discards pending transfer token lookup when wallet locks and unlocks '
      'the same address before lookup resolves',
      (WidgetTester tester) async {
        final BuildContext context = await pumpHost(tester);
        int sessionEpoch = 1;
        final Completer<Token?> tokenLookup = Completer<Token?>();
        final List<Tabs> navigated = <Tabs>[];

        final Uri uri = Uri.parse(
          'syrius://transfer?address=$trustedAddress&amount=5'
          '&zts=${kZnnCoin.tokenStandard}',
        );
        final Future<void> flow = handleDesktopDeepLinkAction(
          context: context,
          uri: uri,
          redactedSummary: redactDeepLinkUriForDisplay(uri),
          isMounted: () => true,
          navigateTo: navigated.add,
          trackTransientBloc: (_) {},
          getSessionEpoch: () => sessionEpoch,
          notificationsBloc: mockNotifications,
          fetchTokenByZts: (_) => tokenLookup.future,
        );
        await tester.pump();

        // Simulate lock + re-unlock of the same address while RPC lookup is
        // in flight: kCurrentPage and kSelectedAddress match again, but the
        // session epoch has advanced.
        sessionEpoch += 1;
        tokenLookup.complete(kZnnCoin);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dialog_yes_button')), findsNothing);
        await flow;
        expect(navigated, isEmpty);
      },
    );

    test('redactRawWalletConnectUriForDisplay strips symKey and handles '
        'invalid input', () {
      const String wcUri =
          'wc:00e46b693d0b0e6e86806c44b4c00279973b434a5a75a89c1b56862651c20b6d'
          '@2?relay-protocol=irn&symKey=supersecret123456';
      expect(redactRawWalletConnectUriForDisplay(wcUri), 'wc:[REDACTED]');
      expect(
        redactRawWalletConnectUriForDisplay(wcUri),
        isNot(contains('supersecret123456')),
      );
      expect(redactRawWalletConnectUriForDisplay(':::bad'), 'wc:[REDACTED]');
    });
  });
}
