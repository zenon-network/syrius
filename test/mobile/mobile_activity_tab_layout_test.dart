import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

class _MockAutoReceiveTxWorker extends MockCubit<AutoReceiveTxState>
    implements AutoReceiveTxWorker {}

void main() {
  const String primaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const List<Size> phoneViewports = <Size>[Size(390, 844), Size(375, 667)];

  late _MockLatestTransactionsBloc latestBloc;
  late _MockPendingTransactionsBloc pendingBloc;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousAddressLabelMap;

  setUpAll(() {
    registerFallbackValue(const InfiniteListMoreRequested());
    registerFallbackValue(emptyHash);
  });

  setUp(() {
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);
    previousAddressLabelMap = Map<String, String>.of(kAddressLabelMap);

    kSelectedAddress = primaryAddress;
    kDefaultAddressList = <String?>[primaryAddress];
    kAddressLabelMap
      ..clear()
      ..[primaryAddress] = 'Address 1';

    latestBloc = _MockLatestTransactionsBloc();
    pendingBloc = _MockPendingTransactionsBloc();
    const InfiniteListState<AccountBlock> emptyState =
        InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
          hasReachedMax: true,
        );
    when(() => latestBloc.state).thenReturn(emptyState);
    whenListen(
      latestBloc,
      const Stream<InfiniteListState<AccountBlock>>.empty(),
      initialState: emptyState,
    );
    when(() => pendingBloc.state).thenReturn(emptyState);
    whenListen(
      pendingBloc,
      const Stream<InfiniteListState<AccountBlock>>.empty(),
      initialState: emptyState,
    );
  });

  tearDown(() async {
    await latestBloc.close();
    await pendingBloc.close();
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap
      ..clear()
      ..addAll(previousAddressLabelMap);
  });

  Future<void> pumpActivityTab(
    WidgetTester tester, {
    required Size viewport,
    TextScaler textScaler = TextScaler.noScaling,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<AppUiPreferencesNotifier>(
            create: (_) => AppUiPreferencesNotifier(),
          ),
          ChangeNotifierProvider<SelectedAddressNotifier>(
            create: (_) => SelectedAddressNotifier(),
          ),
        ],
        child: MultiBlocProvider(
          providers: <SingleChildWidget>[
            BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
            BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (BuildContext context, Widget? child) {
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              );
            },
            home: Scaffold(
              body: MobileActivityTab(
                network: WalletNetwork.zenon(
                  rpcUrl: 'wss://my.hc1node.com:35998',
                ),
                onRefreshRequested: () async {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('MobileActivityTab layout alignment', () {
    for (final Size viewport in phoneViewports) {
      final String label =
          '${viewport.width.toInt()}x${viewport.height.toInt()}';

      testWidgets(
        'centers filter segmented control and pins address dropdown flush '
        'right at $label',
        (WidgetTester tester) async {
          // Ahem test glyphs are 1.0em squares (~1.7x wider than proportional
          // SF Pro/Roboto glyphs). Using 0.6x scaling simulates real mobile
          // proportional glyph widths so the 4-option control fits inside the
          // card without scrolling and exercises true Center positioning.
          await pumpActivityTab(
            tester,
            viewport: viewport,
            textScaler: const TextScaler.linear(0.6),
          );
          expect(tester.takeException(), isNull);

          final Finder cardFinder = find.byType(SyriusCard);
          final Finder controlFinder = find.byKey(
            const Key('mobile_activity_filter_control'),
          );
          final Finder addressButtonFinder = find.byKey(
            const Key('mobile_activity_address_scope_button'),
          );
          final Finder titleFinder = find.text('Activity');

          expect(cardFinder, findsOneWidget);
          expect(controlFinder, findsOneWidget);
          expect(addressButtonFinder, findsOneWidget);
          expect(titleFinder, findsOneWidget);

          final Rect cardRect = tester.getRect(cardFinder);
          final Rect controlRect = tester.getRect(controlFinder);
          final Rect addressRect = tester.getRect(addressButtonFinder);
          final Rect titleRect = tester.getRect(titleFinder);

          // Card border (1px) + symmetric header horizontal padding (14px).
          const double expectedContentInset = 15;

          // Segmented control fits inside the card and is centered.
          expect(
            controlRect.width,
            lessThan(cardRect.width - expectedContentInset * 2),
          );
          final double leftGap = controlRect.left - cardRect.left;
          final double rightGap = cardRect.right - controlRect.right;
          expect(leftGap, greaterThan(expectedContentInset));
          expect(rightGap, greaterThan(expectedContentInset));
          expect((leftGap - rightGap).abs(), lessThan(2.0));

          // Title stays flush on the left content edge.
          expect(
            (titleRect.left - cardRect.left - expectedContentInset).abs(),
            lessThanOrEqualTo(1.0),
          );

          // Address dropdown pill sits flush on the right content edge (clearly
          // in the right half, not trapped off-center by Flexible + Expanded).
          final double addressRightGap = cardRect.right - addressRect.right;
          expect(
            (addressRightGap - expectedContentInset).abs(),
            lessThanOrEqualTo(1.0),
          );
          expect(addressRect.left, greaterThan(cardRect.center.dx));
        },
      );

      testWidgets(
        'renders with zero overflow at default scale and long custom address '
        'label at $label',
        (WidgetTester tester) async {
          kAddressLabelMap[primaryAddress] =
              'Very Long Custom Primary Treasury Wallet Address Label 01';

          await pumpActivityTab(tester, viewport: viewport);
          expect(tester.takeException(), isNull);

          final Rect cardRect = tester.getRect(find.byType(SyriusCard));
          final Rect addressRect = tester.getRect(
            find.byKey(const Key('mobile_activity_address_scope_button')),
          );
          final Rect titleRect = tester.getRect(find.text('Activity'));
          final Finder scrollFinder = find.ancestor(
            of: find.byKey(const Key('mobile_activity_filter_control')),
            matching: find.byType(SingleChildScrollView),
          );
          final Rect scrollRect = tester.getRect(scrollFinder);

          const double expectedContentInset = 15;

          // Scroll wrapper remains centered inside the card with equal gaps.
          final double scrollLeftGap = scrollRect.left - cardRect.left;
          final double scrollRightGap = cardRect.right - scrollRect.right;
          expect((scrollLeftGap - scrollRightGap).abs(), lessThan(2.0));

          // Long custom label is constrained, stays compact single-line, does
          // not collide with the title, and stays flush on the right edge.
          expect(addressRect.width, lessThanOrEqualTo(180.01));
          expect(addressRect.height, closeTo(30.0, 0.5));
          expect(titleRect.right, lessThanOrEqualTo(addressRect.left));
          expect(
            (cardRect.right - addressRect.right - expectedContentInset).abs(),
            lessThanOrEqualTo(1.0),
          );

          // Toggling to All addresses keeps the pill flush right cleanly.
          await tester.tap(
            find.byKey(const Key('mobile_activity_address_scope_button')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('All addresses'), findsOneWidget);

          final Rect toggledRect = tester.getRect(
            find.byKey(const Key('mobile_activity_address_scope_button')),
          );
          expect(
            (cardRect.right - toggledRect.right - expectedContentInset).abs(),
            lessThanOrEqualTo(1.0),
          );
        },
      );
    }

    AccountBlock buildTxBlock({
      required String amount,
      required int height,
      BlockTypeEnum blockType = BlockTypeEnum.userSend,
    }) {
      return AccountBlock.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'blockType': blockType.index,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': height,
        'momentumAcknowledged': <String, dynamic>{
          'hash': emptyHash.toString(),
          'height': 100 + height,
        },
        'address': primaryAddress,
        'toAddress': 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62',
        'amount': amount,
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

    testWidgets('preserves full 8-decimal precision without trailing zeros and '
        'dispatches InfiniteListMoreRequested on scroll near bottom and tap', (
      WidgetTester tester,
    ) async {
      final List<AccountBlock> page1 = List<AccountBlock>.generate(
        15,
        (int i) => buildTxBlock(
          amount: i == 0
              ? '1' // 0.00000001 ZNN
              : i == 1
              ? '123456789' // 1.23456789 ZNN
              : '150000000', // 1.5 ZNN
          height: 100 - i,
        ),
      );
      final StreamController<InfiniteListState<AccountBlock>> stateCtrl =
          StreamController<InfiniteListState<AccountBlock>>.broadcast();
      addTearDown(stateCtrl.close);

      final InfiniteListState<AccountBlock> page1State =
          InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: page1,
          );
      final ValueNotifier<bool> loadingMore = ValueNotifier<bool>(false);
      addTearDown(loadingMore.dispose);

      when(() => latestBloc.state).thenReturn(page1State);
      when(() => latestBloc.isLoadingMoreListenable).thenReturn(loadingMore);
      whenListen(latestBloc, stateCtrl.stream, initialState: page1State);
      final List<InfiniteListEvent> dispatched = <InfiniteListEvent>[];
      when(() => latestBloc.add(any())).thenAnswer((Invocation inv) {
        dispatched.add(inv.positionalArguments.first as InfiniteListEvent);
      });

      await pumpActivityTab(tester, viewport: const Size(390, 667));

      // Full 8-decimal precision without truncating to 4 decimals or keeping
      // trailing zeros.
      expect(find.text('- 0.00000001 ZNN'), findsOneWidget);
      expect(find.text('- 1.23456789 ZNN'), findsOneWidget);
      expect(find.text('- 1.5 ZNN'), findsWidgets);

      // Scroll to bottom -> dispatches InfiniteListMoreRequested once for
      // page 1 snapshot.
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();

      expect(
        dispatched.whereType<InfiniteListMoreRequested>().toList(),
        hasLength(1),
      );
      expect(
        dispatched.whereType<InfiniteListMoreRequested>().single.address,
        Address.parse(primaryAddress),
      );

      // Loading-more footer shows spinner while loadingMore == true.
      loadingMore.value = true;
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Loading finishes with more pages -> See more button allows manual
      // load as well.
      loadingMore.value = false;
      await tester.pump();
      final Finder seeMoreFinder = find.byKey(
        const Key('mobile_activity_load_more_button'),
      );
      expect(seeMoreFinder, findsOneWidget);
      await tester.ensureVisible(seeMoreFinder);
      await tester.tap(seeMoreFinder);
      await tester.pump();
      expect(
        dispatched.whereType<InfiniteListMoreRequested>().toList(),
        hasLength(2),
      );
    });

    testWidgets(
      're-enables pending Receive controls on rows and detail sheet when '
      'AutoReceiveTxWorker finishes',
      (WidgetTester tester) async {
        final _MockAutoReceiveTxWorker worker = _MockAutoReceiveTxWorker();
        final StreamController<AutoReceiveTxState> workerStates =
            StreamController<AutoReceiveTxState>.broadcast();
        addTearDown(workerStates.close);
        bool running = true;
        when(() => worker.running).thenAnswer((_) => running);
        when(() => worker.state).thenAnswer(
          (_) => AutoReceiveTxState(isRunning: running),
        );
        when(() => worker.stream).thenAnswer((_) => workerStates.stream);

        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        sl.registerSingleton<AutoReceiveTxWorker>(worker);
        addTearDown(() async {
          if (sl.isRegistered<AutoReceiveTxWorker>()) {
            await sl.unregister<AutoReceiveTxWorker>();
          }
        });

        final AccountBlock pendingBlock = buildTxBlock(
          amount: '100000000',
          height: 5,
        );
        final InfiniteListState<AccountBlock> pendingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[pendingBlock],
            );
        when(() => pendingBloc.state).thenReturn(pendingState);
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: pendingState,
        );

        await pumpActivityTab(tester, viewport: phoneViewports.first);
        await tester.tap(find.text('Pending'));
        await tester.pumpAndSettle();

        final Finder rowButtonFinder = find.byKey(
          Key('mobile_activity_receive_pending_${pendingBlock.hash}'),
        );
        expect(rowButtonFinder, findsOneWidget);
        expect(
          tester.widget<SyriusPillButton>(rowButtonFinder).onPressed,
          isNull,
        );

        // Open the pending transaction detail sheet while the worker is busy.
        await tester.tap(find.text('Pending').last);
        await tester.pumpAndSettle();
        final Finder detailButtonFinder = find.byKey(
          const Key('mobile_activity_detail_receive_button'),
        );
        expect(detailButtonFinder, findsOneWidget);
        expect(
          tester.widget<SyriusGradientButton>(detailButtonFinder).onPressed,
          isNull,
        );

        // Worker finishes -> detail sheet Receive button reactively re-enables.
        running = false;
        workerStates.add(const AutoReceiveTxState());
        await tester.pump();
        await tester.pump();
        expect(
          tester.widget<SyriusGradientButton>(detailButtonFinder).onPressed,
          isNotNull,
        );

        // Close sheet -> inline row Receive button is also enabled.
        Navigator.of(tester.element(detailButtonFinder)).pop();
        await tester.pumpAndSettle();
        expect(
          tester.widget<SyriusPillButton>(rowButtonFinder).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'refreshes LatestTransactionsBloc with null All-addresses scope even if '
      'the pending row unmounts while Receive is in flight',
      (WidgetTester tester) async {
        final Completer<AccountBlockTemplate?> receiveCompleter =
            Completer<AccountBlockTemplate?>();
        final _MockAutoReceiveTxWorker worker = _MockAutoReceiveTxWorker();
        when(() => worker.running).thenReturn(false);
        when(() => worker.state).thenReturn(const AutoReceiveTxState());
        whenListen(worker, const Stream<AutoReceiveTxState>.empty());
        when(
          () => worker.autoReceiveTransactionHash(any()),
        ).thenAnswer((_) => receiveCompleter.future);

        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        sl.registerSingleton<AutoReceiveTxWorker>(worker);
        addTearDown(() async {
          if (sl.isRegistered<AutoReceiveTxWorker>()) {
            await sl.unregister<AutoReceiveTxWorker>();
          }
        });

        final AccountBlock pendingBlock = buildTxBlock(
          amount: '100000000',
          height: 6,
        );
        final InfiniteListState<AccountBlock> pendingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[pendingBlock],
            );
        when(() => pendingBloc.state).thenReturn(pendingState);
        whenListen(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: pendingState,
        );
        final List<InfiniteListEvent> latestEvents = <InfiniteListEvent>[];
        when(() => latestBloc.add(any())).thenAnswer((Invocation inv) {
          latestEvents.add(inv.positionalArguments.first as InfiniteListEvent);
        });

        await pumpActivityTab(tester, viewport: phoneViewports.first);
        // Switch scope to All addresses, then switch filter to Pending.
        await tester.tap(
          find.byKey(const Key('mobile_activity_address_scope_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pending'));
        await tester.pumpAndSettle();
        latestEvents.clear();

        // Start Receive from the pending row, then immediately switch back to
        // All filter so the pending row unmounts before Receive finishes.
        await tester.tap(
          find.byKey(
            Key('mobile_activity_receive_pending_${pendingBlock.hash}'),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        receiveCompleter.complete(null);
        await tester.pumpAndSettle();

        expect(
          latestEvents.whereType<InfiniteListRefreshRequested>().where(
            (InfiniteListRefreshRequested e) => e.address == null,
          ),
          isNotEmpty,
        );
      },
    );
  });

  group('MobileNodeManagementScreen status badge alignment', () {
    for (final Size viewport in phoneViewports) {
      final String label =
          '${viewport.width.toInt()}x${viewport.height.toInt()}';

      for (final bool isDisconnected in const <bool>[false, true]) {
        final String statusLabel = isDisconnected
            ? 'disconnected'
            : 'connected';
        testWidgets(
          'pins $statusLabel status badge flush on the right edge at $label',
          (WidgetTester tester) async {
            tester.view.physicalSize = viewport;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final _MockNodeManagementBloc nodeBloc = _MockNodeManagementBloc();
            final NodeManagementState state = NodeManagementState(
              nodes: const <String>['wss://my.hc1node.com:35998'],
              selectedNode: 'wss://my.hc1node.com:35998',
              confirmedNode: 'wss://my.hc1node.com:35998',
              clientChainId: 1,
              connectedNodeChainId: 1,
              autoReceive: true,
              isDisconnected: isDisconnected,
            );
            when(() => nodeBloc.state).thenReturn(state);
            whenListen(
              nodeBloc,
              const Stream<NodeManagementState>.empty(),
              initialState: state,
            );
            when(() => nodeBloc.isDefaultNode(any())).thenReturn(true);
            when(() => nodeBloc.isCommunityNode(any())).thenReturn(false);
            addTearDown(nodeBloc.close);

            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.darkTheme,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MobileNodeManagementScreen(bloc: nodeBloc),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            final Rect cardRect = tester.getRect(find.byType(SyriusCard).first);
            final Rect badgeRect = tester.getRect(
              find.byKey(const Key('mobile_node_status_badge')),
            );

            // Card border (1px) + card internal padding (16px).
            const double expectedInset = 17;
            expect(
              (cardRect.right - badgeRect.right - expectedInset).abs(),
              lessThanOrEqualTo(1.0),
            );
            expect(badgeRect.right, lessThanOrEqualTo(cardRect.right));
            if (!isDisconnected) {
              expect(badgeRect.left, greaterThan(cardRect.center.dx));
            }
          },
        );
      }
    }
  });
}
