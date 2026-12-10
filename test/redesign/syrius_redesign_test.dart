import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:zenon_syrius_wallet_flutter/screens/screens.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/pair.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockTokenApi extends Mock implements TokenApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockRefreshProjectBloc
    extends MockBloc<RefreshProjectEvent, RefreshProjectState>
    implements RefreshProjectBloc {}

class _MockStartP2pSwapBloc
    extends MockBloc<StartP2pSwapEvent, StartP2pSwapState>
    implements StartP2pSwapBloc {}

class _MockDeployPillarBloc
    extends MockBloc<DeployPillarEvent, DeployPillarState>
    implements DeployPillarBloc {}

class _MockPillarDepositQsrBloc
    extends MockBloc<PillarDepositQsrEvent, PillarDepositQsrState>
    implements PillarDepositQsrBloc {}

class _MockPillarWithdrawQsrBloc
    extends MockBloc<PillarWithdrawQsrEvent, PillarWithdrawQsrState>
    implements PillarWithdrawQsrBloc {}

class _MockIssueTokenBloc extends MockBloc<IssueTokenEvent, IssueTokenState>
    implements IssueTokenBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _MockHtlcSwapRepository extends Mock implements HtlcSwapRepository {}

class _MockHtlcSwapUnlockService extends Mock
    implements HtlcSwapUnlockService {}

class _MockInitialHtlcValidationBloc
    extends MockBloc<InitialHtlcValidationEvent, InitialHtlcValidationState>
    implements InitialHtlcValidationBloc {}

class _MockJoinP2pSwapBloc extends MockBloc<JoinP2pSwapEvent, JoinP2pSwapState>
    implements JoinP2pSwapBloc {}

class _FakeAddress extends Fake implements Address {}

class _FakeAccountBlockTemplate extends Fake implements AccountBlockTemplate {}

class _DelayedFavoriteTokensRepository implements FavoriteTokensRepository {
  _DelayedFavoriteTokensRepository(this.addCompleter);

  final Completer<void> addCompleter;

  @override
  bool contains(TokenStandard tokenStandard) => false;

  @override
  Future<void> add(TokenStandard tokenStandard) => addCompleter.future;

  @override
  Future<void> remove(TokenStandard tokenStandard) async {}
}

Token _buildTestToken({
  required String name,
  required String symbol,
  required String owner,
  required int seedByte,
}) => Token(
  name,
  symbol,
  'zenon.network',
  BigInt.from(1000),
  0,
  Address.parse(owner),
  TokenStandard.fromBytes(List<int>.filled(TokenStandard.coreSize, seedByte)),
  BigInt.from(10000),
  true,
  true,
  true,
);

PillarInfo _buildTestPillar({
  required String name,
  required String owner,
  required String producer,
  int rank = 1,
}) => PillarInfo.fromJson(<String, dynamic>{
  'name': name,
  'rank': rank,
  'type': PillarInfo.regularPillarType,
  'ownerAddress': owner,
  'producerAddress': producer,
  'withdrawAddress': owner,
  'giveMomentumRewardPercentage': 0,
  'giveDelegateRewardPercentage': 50,
  'isRevocable': false,
  'revokeCooldown': 3600,
  'revokeTimestamp': 0,
  'currentStats': const <String, dynamic>{
    'producedMomentums': 10,
    'expectedMomentums': 10,
  },
  'weight': '1500000000000',
});

Widget _wrapThemed(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme ?? AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  initHydratedStorage();

  group('AppUiPreferencesNotifier', () {
    test('exposes sensible defaults and notifies on updates', () async {
      final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
      int notifications = 0;
      notifier.addListener(() => notifications += 1);

      expect(notifier.hideBalances, isFalse);
      expect(notifier.sidebarExpanded, isFalse);
      expect(notifier.showFiatValues, isFalse);
      expect(notifier.autoCheckUpdates, isFalse);
      expect(notifier.pillarMode, FeatureDisplayMode.auto);
      expect(notifier.sentinelMode, FeatureDisplayMode.auto);
      expect(notifier.sporksMode, FeatureDisplayMode.off);
      expect(notifier.contacts, isEmpty);

      notifier.toggleHideBalances();
      expect(notifier.hideBalances, isTrue);
      notifier.toggleSidebarExpanded();
      expect(notifier.sidebarExpanded, isTrue);
      notifier.showFiatValues = true;
      expect(notifier.showFiatValues, isTrue);
      await notifier.setAutoCheckUpdates(true);
      expect(notifier.autoCheckUpdates, isTrue);
      notifier.setSelectedExplorer('https://zenonhub.io/explorer/');
      expect(notifier.selectedExplorer, 'https://zenonhub.io/explorer/');
      notifier.setPillarMode(FeatureDisplayMode.on);
      expect(notifier.pillarMode, FeatureDisplayMode.on);
      notifier.setSentinelMode(FeatureDisplayMode.off);
      expect(notifier.sentinelMode, FeatureDisplayMode.off);
      notifier.setSporksMode(FeatureDisplayMode.auto);
      expect(notifier.sporksMode, FeatureDisplayMode.auto);

      expect(
        await notifier.saveContact(
          'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
          'Alice',
        ),
        isTrue,
      );
      expect(
        notifier.contactLabelFor('z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a'),
        'Alice',
      );
      expect(
        await notifier.saveContact(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          'Bob',
        ),
        isTrue,
      );
      // Replacing into an existing different contact address must fail cleanly.
      expect(
        await notifier.replaceContact(
          originalAddress: 'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
          newAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          name: 'Alice Updated',
        ),
        isFalse,
      );
      expect(
        notifier.contactLabelFor('z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a'),
        'Alice',
      );
      expect(
        notifier.contactLabelFor('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'),
        'Bob',
      );
      // Replacing into a fresh address removes the old key in a single update.
      final int beforeReplace = notifications;
      expect(
        await notifier.replaceContact(
          originalAddress: 'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
          newAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          name: 'Alice New',
        ),
        isTrue,
      );
      expect(notifications, beforeReplace + 1);
      expect(
        notifier.contactLabelFor('z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a'),
        isNull,
      );
      expect(
        notifier.contactLabelFor('z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d'),
        'Alice New',
      );
      expect(
        await notifier.removeContact(
          'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        ),
        isTrue,
      );
      expect(
        await notifier.removeContact(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        ),
        isTrue,
      );
      expect(notifier.contacts, isEmpty);
      expect(notifications, greaterThanOrEqualTo(10));
    });

    test(
      'keeps contacts unchanged and rolls back toggle writes on storage errors',
      () async {
        final SharedPrefsService? previousPrefs = app.sharedPrefsService;
        final _MockSharedPrefsService mockPrefs = _MockSharedPrefsService();
        app.sharedPrefsService = mockPrefs;
        addTearDown(() => app.sharedPrefsService = previousPrefs);

        when(
          () => mockPrefs.put(kContactsMapKey, any<dynamic>()),
        ).thenAnswer((_) => Future<void>.error(Exception('disk full')));

        final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
        expect(
          await notifier.saveContact(
            'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
            'Alice',
          ),
          isFalse,
        );
        expect(notifier.contacts, isEmpty);

        // First hideBalances write fails asynchronously -> rolls back to false.
        final Completer<void> failedWrite = Completer<void>();
        int hideWrites = 0;
        when(() => mockPrefs.put(kHideBalancesKey, any<dynamic>())).thenAnswer((
          _,
        ) {
          hideWrites += 1;
          if (hideWrites == 1) {
            return failedWrite.future;
          }
          return Future<void>.value();
        });

        notifier.hideBalances = true;
        expect(notifier.hideBalances, isTrue);
        failedWrite.completeError(Exception('disk error'));
        await Future<void>.delayed(Duration.zero);
        expect(notifier.hideBalances, isFalse);

        // Stale failed write must not clobber a newer write on the same key.
        final Completer<void> staleFailedWrite = Completer<void>();
        hideWrites = 0;
        when(() => mockPrefs.put(kHideBalancesKey, any<dynamic>())).thenAnswer((
          _,
        ) {
          hideWrites += 1;
          if (hideWrites == 1) {
            return staleFailedWrite.future;
          }
          return Future<void>.value();
        });
        notifier
          ..hideBalances = true
          ..hideBalances = false;
        staleFailedWrite.completeError(Exception('stale error'));
        await Future<void>.delayed(Duration.zero);
        expect(notifier.hideBalances, isFalse);
      },
    );
  });

  group('ShellNavigationController', () {
    test('updates transfer requests with monotonic nonce, consumes once, and '
        'tracks dashboard all-addresses filter', () {
      final ShellNavigationController controller = ShellNavigationController();
      addTearDown(controller.dispose);

      expect(controller.transferRequest.value.nonce, -1);
      expect(controller.dashboardAllAddressesFilter.value, isFalse);

      controller.requestTransfer(
        mode: TransferMode.zap,
        recipientAddress: 'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
      );
      expect(controller.transferRequest.value.mode, TransferMode.zap);
      expect(
        controller.transferRequest.value.recipientAddress,
        'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a',
      );
      expect(controller.transferRequest.value.nonce, 1);

      // Consuming a non-matching nonce does not clear the current request.
      controller.consumeTransferRequest(999);
      expect(controller.transferRequest.value.nonce, 1);

      // Consuming the matching nonce resets the request so remounts ignore it.
      controller.consumeTransferRequest(1);
      expect(controller.transferRequest.value.nonce, -1);
      expect(controller.transferRequest.value.recipientAddress, isNull);

      controller.dashboardAllAddressesFilter.value = true;
      expect(controller.dashboardAllAddressesFilter.value, isTrue);

      controller.requestTransfer(mode: TransferMode.zap, token: kQsrCoin);
      expect(controller.transferRequest.value.nonce, 2);
      expect(controller.transferRequest.value.token, kQsrCoin);

      int sectionChanges = 0;
      controller.settingsSection.addListener(() => sectionChanges += 1);
      controller
        ..requestSettingsSection(SettingsSection.about)
        ..requestSettingsSection(SettingsSection.about);
      expect(controller.settingsSection.value, SettingsSection.about);
      expect(sectionChanges, 1);
    });
  });

  group('SyriusThemeTokens', () {
    test('provides dark and light extensions with copyWith and lerp', () {
      final SyriusThemeTokens? dark = AppTheme.darkTheme
          .extension<SyriusThemeTokens>();
      final SyriusThemeTokens? light = AppTheme.lightTheme
          .extension<SyriusThemeTokens>();
      expect(dark, isNotNull);
      expect(light, isNotNull);
      expect(dark!.shellBackground, isNot(light!.shellBackground));

      final SyriusThemeTokens overridden = dark.copyWith(znnGreen: Colors.teal);
      expect(overridden.znnGreen, Colors.teal);

      final SyriusThemeTokens mid = dark.lerp(light, 0.5);
      expect(mid.surface, isNot(dark.surface));
      expect(mid.surface, isNot(light.surface));
    });
  });

  group('Redesign UI kit widgets', () {
    testWidgets('SyriusNavigationRail toggles expansion and selects tabs', (
      WidgetTester tester,
    ) async {
      Tabs? selected;
      bool toggled = false;
      bool notificationsOpened = false;
      bool locked = false;

      await tester.pumpWidget(
        _wrapThemed(
          SizedBox(
            height: 760,
            child: SyriusNavigationRail(
              activeTab: Tabs.dashboard,
              isExpanded: true,
              hasUnreadNotifications: true,
              isNotificationsOpen: false,
              onToggleExpanded: () => toggled = true,
              onTabSelected: (Tabs tab) => selected = tab,
              onNotificationsPressed: () => notificationsOpened = true,
              onLockPressed: () => locked = true,
            ),
          ),
        ),
      );

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Transfer'), findsOneWidget);
      expect(find.text('Staking'), findsOneWidget);
      expect(find.text('Nodes'), findsOneWidget);
      expect(find.text('Plasma'), findsOneWidget);
      expect(find.text('Tokens'), findsOneWidget);

      await tester.tap(find.text('Transfer'));
      expect(selected, Tabs.transfer);

      await tester.tap(find.text('Notifications'));
      expect(notificationsOpened, isTrue);

      await tester.tap(find.text('Lock'));
      expect(locked, isTrue);

      await tester.tap(find.byIcon(Icons.chevron_left));
      expect(toggled, isTrue);
    });

    testWidgets('SyriusSegmentedControl and SyriusHorizontalStepper render '
        'in light and dark themes without overflow', (
      WidgetTester tester,
    ) async {
      String picked = 'a';
      await tester.pumpWidget(
        _wrapThemed(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return Column(
                children: <Widget>[
                  SyriusSegmentedControl<String>(
                    selected: picked,
                    onChanged: (String v) => setState(() => picked = v),
                    options: const <SyriusSegmentOption<String>>[
                      SyriusSegmentOption<String>(value: 'a', label: 'Alpha'),
                      SyriusSegmentOption<String>(value: 'b', label: 'Beta'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const SizedBox(
                    width: 420,
                    child: SyriusHorizontalStepper(
                      steps: <String>['Seed', 'Confirm', 'Password', 'Ready'],
                      currentStep: 2,
                    ),
                  ),
                ],
              );
            },
          ),
          theme: AppTheme.lightTheme,
        ),
      );

      await tester.tap(find.text('Beta'));
      await tester.pump();
      expect(picked, 'b');
    });

    testWidgets(
      'SyriusModalShell renders inside showCustomDialog (unbounded height) '
      'without layout assertions',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapThemed(
            Builder(
              builder: (BuildContext context) {
                return ElevatedButton(
                  onPressed: () {
                    unawaited(
                      showCustomDialog<void>(
                        context: context,
                        content: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: const SyriusModalShell(
                            title: 'Start swap',
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text('Swap form body'),
                                SizedBox(height: 24),
                                Text('Footer content'),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open modal'),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Open modal'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Start swap'), findsOneWidget);
        expect(find.text('Swap form body'), findsOneWidget);
      },
    );

    testWidgets(
      'SyriusModalShell keeps Cancel and primary SyriusGradientButton '
      'side-by-side without stretching',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapThemed(
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: SyriusModalShell(
                  title: 'Send 1 ZNN?',
                  showCloseButton: false,
                  actions: <Widget>[
                    SyriusPillButton(
                      key: const Key('modal_cancel_button'),
                      label: 'Cancel',
                      onPressed: () {},
                    ),
                    SyriusGradientButton(
                      key: const Key('modal_send_button'),
                      label: 'Send',
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      onPressed: () {},
                    ),
                  ],
                  child: const Text('Confirmation body'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final Rect modalRect = tester.getRect(find.byType(SyriusModalShell));
        final Rect cancelRect = tester.getRect(
          find.byKey(const Key('modal_cancel_button')),
        );
        final Rect sendRect = tester.getRect(
          find.byKey(const Key('modal_send_button')),
        );

        // Both buttons share a single horizontal row (not stacked vertically).
        expect(cancelRect.center.dy, closeTo(sendRect.center.dy, 1.0));
        // Primary button sits to the right of Cancel with 8 px Wrap spacing.
        expect(sendRect.left - cancelRect.right, closeTo(8.0, 0.5));
        // Primary button uses intrinsic content width rather than full width.
        expect(sendRect.width, lessThan(200));
        // Footer row is right-aligned with 20 px modal padding (+1 px border).
        expect(modalRect.right - sendRect.right, closeTo(21.0, 2.0));
      },
    );

    testWidgets('SyriusGradientButton sizes intrinsically in Wrap/Column when '
        'expanded is false and fills width when expanded is true', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _wrapThemed(
          SizedBox(
            width: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SyriusGradientButton(
                  key: const Key('compact_gradient_button'),
                  label: 'Send',
                  height: 36,
                  onPressed: () {},
                ),
                const SizedBox(height: 8),
                SyriusGradientButton(
                  key: const Key('expanded_gradient_button'),
                  label: 'Send',
                  height: 36,
                  expanded: true,
                  onPressed: () {},
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 240,
                  child: SyriusGradientButton(
                    key: const Key('tight_gradient_button'),
                    label: 'Send',
                    height: 36,
                    onPressed: () {},
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    SyriusPillButton(
                      key: const Key('wrap_cancel_button'),
                      label: 'Cancel',
                      onPressed: () {},
                    ),
                    SyriusGradientButton(
                      key: const Key('wrap_loading_button'),
                      label: 'Start swap',
                      height: 36,
                      isLoading: true,
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final Rect compactRect = tester.getRect(
        find.byKey(const Key('compact_gradient_button')),
      );
      final Rect expandedRect = tester.getRect(
        find.byKey(const Key('expanded_gradient_button')),
      );
      final Rect tightRect = tester.getRect(
        find.byKey(const Key('tight_gradient_button')),
      );
      final Rect wrapCancelRect = tester.getRect(
        find.byKey(const Key('wrap_cancel_button')),
      );
      final Rect wrapLoadingRect = tester.getRect(
        find.byKey(const Key('wrap_loading_button')),
      );

      expect(compactRect.width, lessThan(200));
      expect(expandedRect.width, closeTo(400.0, 0.5));
      expect(tightRect.width, closeTo(240.0, 0.5));
      expect(wrapCancelRect.center.dy, closeTo(wrapLoadingRect.center.dy, 1.0));
      expect(wrapLoadingRect.left, greaterThanOrEqualTo(wrapCancelRect.right));
      expect(wrapLoadingRect.width, lessThan(150));
    });

    testWidgets(
      'SyriusModalShell wraps long actions cleanly on narrow widths without '
      'overflow',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapThemed(
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: SyriusModalShell(
                  title: 'Confirm',
                  actions: <Widget>[
                    SyriusPillButton(
                      key: const Key('narrow_cancel_button'),
                      label: 'Keep data',
                      onPressed: () {},
                    ),
                    SyriusGradientButton(
                      key: const Key('narrow_confirm_button'),
                      label: 'Resync',
                      height: 36,
                      onPressed: () {},
                    ),
                  ],
                  child: const Text('Body'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final Rect modalRect = tester.getRect(find.byType(SyriusModalShell));
        final Rect cancelRect = tester.getRect(
          find.byKey(const Key('narrow_cancel_button')),
        );
        final Rect confirmRect = tester.getRect(
          find.byKey(const Key('narrow_confirm_button')),
        );

        // When combined width exceeds the narrow modal, Wrap stacks cleanly
        // without stretching the gradient button to the full inner width.
        expect(confirmRect.top, greaterThanOrEqualTo(cancelRect.bottom));
        expect(confirmRect.width, lessThan(modalRect.width - 42));
      },
    );

    testWidgets(
      'SyriusPaginatedListView auto-requests more when viewport is unfilled '
      'and deduplicates requests until itemCount updates',
      (WidgetTester tester) async {
        int loadMoreCalls = 0;

        await tester.pumpWidget(
          _wrapThemed(
            SizedBox(
              height: 400,
              child: SyriusPaginatedListView(
                itemCount: 2,
                hasReachedMax: false,
                onLoadMore: () => loadMoreCalls += 1,
                itemBuilder: (_, int i) =>
                    SizedBox(height: 40, child: Text('Row $i')),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(loadMoreCalls, 1);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Updating itemCount allows another fetch when still not max.
        await tester.pumpWidget(
          _wrapThemed(
            SizedBox(
              height: 400,
              child: SyriusPaginatedListView(
                itemCount: 4,
                hasReachedMax: true,
                onLoadMore: () => loadMoreCalls += 1,
                itemBuilder: (_, int i) =>
                    SizedBox(height: 40, child: Text('Row $i')),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(loadMoreCalls, 1);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'SyriusPaginatedListView releases request guard after failed or '
      'filtered-empty load-more completions',
      (WidgetTester tester) async {
        final ValueNotifier<bool> isLoadingMore = ValueNotifier<bool>(false);
        addTearDown(isLoadingMore.dispose);
        int loadMoreCalls = 0;
        List<int> snapshot = <int>[0, 1, 2];

        Widget buildTree({required List<int> dataIdentity}) => _wrapThemed(
          SizedBox(
            height: 200,
            child: SyriusPaginatedListView(
              itemCount: 10,
              hasReachedMax: false,
              isLoadingMore: isLoadingMore,
              dataIdentity: dataIdentity,
              onLoadMore: () {
                loadMoreCalls += 1;
                isLoadingMore.value = true;
              },
              itemBuilder: (_, int i) =>
                  SizedBox(height: 40, child: Text('Row $i')),
            ),
          ),
        );

        await tester.pumpWidget(buildTree(dataIdentity: snapshot));
        await tester.pump();
        expect(loadMoreCalls, 0);

        // Scroll to bottom -> triggers load-more #1.
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump();
        expect(loadMoreCalls, 1);

        // Simulate failure / discarded request: isLoadingMore returns false
        // without changing itemCount, hasReachedMax, or dataIdentity.
        isLoadingMore.value = false;
        await tester.pump();

        // Scrolling again must retry cleanly (flag was released).
        await tester.drag(find.byType(ListView), const Offset(0, 80));
        await tester.pump();
        await tester.drag(find.byType(ListView), const Offset(0, -120));
        await tester.pump();
        expect(loadMoreCalls, 2);

        // Simulate filtered-empty page: dataIdentity changes while itemCount
        // stays unchanged, then isLoadingMore settles.
        snapshot = <int>[0, 1, 2, 3, 4];
        await tester.pumpWidget(buildTree(dataIdentity: snapshot));
        isLoadingMore.value = false;
        await tester.pump();

        await tester.drag(find.byType(ListView), const Offset(0, 80));
        await tester.pump();
        await tester.drag(find.byType(ListView), const Offset(0, -120));
        await tester.pump();
        expect(loadMoreCalls, 3);
      },
    );
  });

  group('Redesigned BDD modals and steppers', () {
    const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
    const String counterpartyAddress =
        'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
    const String producerAddress = 'z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0m3';

    late _MockZenon mockZenon;
    late _MockWsClient mockWsClient;
    late _MockLedgerApi mockLedgerApi;
    late _MockEmbeddedApi mockEmbeddedApi;
    late _MockPlasmaApi mockPlasmaApi;
    late _MockPillarApi mockPillarApi;
    late _MockSentinelApi mockSentinelApi;
    late _MockTokenApi mockTokenApi;

    late Zenon? previousZenon;
    late String? previousSelectedAddress;
    late List<String?> previousAddressList;
    late Map<String, String> previousAddressLabels;
    late bool hadMultipleBalanceBloc;
    late MultipleBalanceBloc? previousMultipleBalanceBloc;

    Future<MultipleBalanceBloc> createTestBalanceBloc() async {
      if (app.sl.isRegistered<MultipleBalanceBloc>()) {
        await app.sl.unregister<MultipleBalanceBloc>();
      }
      final MultipleBalanceBloc bloc = MultipleBalanceBloc(zenon: mockZenon);
      app.sl.registerSingleton<MultipleBalanceBloc>(bloc);
      addTearDown(() async {
        await bloc.close();
        if (app.sl.isRegistered<MultipleBalanceBloc>()) {
          await app.sl.unregister<MultipleBalanceBloc>();
        }
      });
      return bloc;
    }

    setUpAll(() {
      registerFallbackValue(_FakeAddress());
      registerFallbackValue(
        SendTransactionInitiate(
          fromAddress: selfAddress,
          toAddress: counterpartyAddress,
          amount: BigInt.one,
          token: kZnnCoin,
        ),
      );
      registerFallbackValue(
        DeployPillarRequested(
          pillarName: 'PillarA',
          rewardAddress: emptyAddress,
          blockProducingAddress: emptyAddress,
          giveBlockRewardPercentage: 0,
          giveDelegateRewardPercentage: 0,
        ),
      );
      registerFallbackValue(
        StartP2pSwapRequested(
          selfAddress: emptyAddress,
          counterpartyAddress: emptyAddress,
          fromToken: kZnnCoin,
          fromAmount: BigInt.one,
        ),
      );
    });

    setUp(() async {
      mockZenon = _MockZenon();
      mockWsClient = _MockWsClient();
      mockLedgerApi = _MockLedgerApi();
      mockEmbeddedApi = _MockEmbeddedApi();
      mockPlasmaApi = _MockPlasmaApi();
      mockPillarApi = _MockPillarApi();
      mockSentinelApi = _MockSentinelApi();
      mockTokenApi = _MockTokenApi();

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
      when(() => mockZenon.embedded).thenReturn(mockEmbeddedApi);
      when(() => mockEmbeddedApi.plasma).thenReturn(mockPlasmaApi);
      when(() => mockEmbeddedApi.pillar).thenReturn(mockPillarApi);
      when(() => mockEmbeddedApi.sentinel).thenReturn(mockSentinelApi);
      when(() => mockEmbeddedApi.token).thenReturn(mockTokenApi);
      when(
        () => mockWsClient.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());

      final AccountInfo fundedAccount = AccountInfo(
        address: selfAddress,
        blockCount: 5,
        balanceInfoList: <BalanceInfoListItem>[
          BalanceInfoListItem(
            token: kZnnCoin,
            balance: BigInt.from(20000) * BigInt.from(10).pow(coinDecimals),
          ),
          BalanceInfoListItem(
            token: kQsrCoin,
            balance: BigInt.from(200000) * BigInt.from(10).pow(coinDecimals),
          ),
        ],
      );
      when(
        () => mockLedgerApi.getAccountInfoByAddress(any()),
      ).thenAnswer((_) async => fundedAccount);
      when(() => mockPlasmaApi.get(any())).thenAnswer(
        (_) async => PlasmaInfo(
          currentPlasma: 1000000,
          maxPlasma: 1000000,
          qsrAmount: BigInt.from(500) * BigInt.from(10).pow(coinDecimals),
        ),
      );
      when(() => mockPillarApi.getQsrRegistrationCost()).thenAnswer(
        (_) async => BigInt.from(150000) * BigInt.from(10).pow(coinDecimals),
      );
      when(() => mockPillarApi.getDepositedQsr(any())).thenAnswer(
        (_) async => BigInt.from(50000) * BigInt.from(10).pow(coinDecimals),
      );

      previousZenon = app.zenon;
      previousSelectedAddress = kSelectedAddress;
      previousAddressList = List<String?>.from(kDefaultAddressList);
      previousAddressLabels = Map<String, String>.from(kAddressLabelMap);

      app.zenon = mockZenon;
      kSelectedAddress = selfAddress;
      kDefaultAddressList = <String?>[selfAddress];
      kAddressLabelMap = <String, String>{selfAddress: 'Primary Devnet Wallet'};

      hadMultipleBalanceBloc = app.sl.isRegistered<MultipleBalanceBloc>();
      previousMultipleBalanceBloc = hadMultipleBalanceBloc
          ? app.sl<MultipleBalanceBloc>()
          : null;
      if (hadMultipleBalanceBloc) {
        await app.sl.unregister<MultipleBalanceBloc>();
      }
    });

    tearDown(() async {
      if (app.sl.isRegistered<MultipleBalanceBloc>()) {
        await app.sl.unregister<MultipleBalanceBloc>();
      }
      if (hadMultipleBalanceBloc && previousMultipleBalanceBloc != null) {
        app.sl.registerSingleton<MultipleBalanceBloc>(
          previousMultipleBalanceBloc!,
        );
      }
      app.zenon = previousZenon;
      kSelectedAddress = previousSelectedAddress;
      kDefaultAddressList = previousAddressList;
      kAddressLabelMap = previousAddressLabels;
    });

    testWidgets(
      'StartP2pSwapModal renders inside showCustomDialog without overflow and '
      'submits a valid swap request',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        final _MockStartP2pSwapBloc startSwapBloc = _MockStartP2pSwapBloc();
        when(() => startSwapBloc.state).thenReturn(const StartP2pSwapInitial());
        whenListen<StartP2pSwapState>(
          startSwapBloc,
          const Stream<StartP2pSwapState>.empty(),
          initialState: const StartP2pSwapInitial(),
        );

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: <SingleChildWidget>[
              BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
              ),
              BlocProvider<StartP2pSwapBloc>.value(value: startSwapBloc),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (BuildContext context) {
                    return ElevatedButton(
                      onPressed: () {
                        unawaited(
                          showCustomDialog<void>(
                            context: context,
                            content: const StartP2pSwapModal(),
                          ),
                        );
                      },
                      child: const Text('Open Start Swap'),
                    );
                  },
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Start Swap'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('<highlight>'), findsNothing);

        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_counterparty_address_field')),
          counterpartyAddress,
        );
        await tester.enterText(
          find.byKey(const Key('start_p2p_swap_amount_field')),
          '5',
        );
        await tester.pumpAndSettle();

        final Finder submitButton = find.byKey(
          const Key('start_p2p_swap_submit_button'),
        );
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await tester.pump();

        expect(tester.takeException(), isNull);
        verify(
          () => startSwapBloc.add(any(that: isA<StartP2pSwapRequested>())),
        ).called(1);
      },
    );

    testWidgets(
      'CreateTokenStepperPage steps through all forms and reactive checkboxes '
      'at 800x600 without overflow',
      (WidgetTester tester) async {
        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
                child: BlocProvider<AllTokensBloc>(
                  create: (_) => AllTokensBloc(zenon: mockZenon),
                  child: const CreateTokenStepperPage(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('token_plasma_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('token_znn_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('token_name_field')),
          'DevnetToken',
        );
        await tester.enterText(
          find.byKey(const Key('token_symbol_field')),
          'DEVT',
        );
        await tester.enterText(
          find.byKey(const Key('token_domain_field')),
          'zenon.network',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('token_details_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Verify reactive checkboxes rebuild via ValueListenableBuilder.
        final Finder mintableCheckbox = find.byKey(
          const Key('token_mintable_checkbox'),
        );
        final Finder burnableCheckbox = find.byKey(
          const Key('token_burnable_checkbox'),
        );
        final bool initialMintable = tester
            .widget<Checkbox>(mintableCheckbox)
            .value!;
        await tester.tap(mintableCheckbox);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Checkbox>(mintableCheckbox).value,
          !initialMintable,
        );
        // Ensure mintable is true so max supply field is shown next.
        if (!tester.widget<Checkbox>(mintableCheckbox).value!) {
          await tester.tap(mintableCheckbox);
          await tester.pumpAndSettle();
        }
        final bool initialBurnable = tester
            .widget<Checkbox>(burnableCheckbox)
            .value!;
        await tester.tap(burnableCheckbox);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Checkbox>(burnableCheckbox).value,
          !initialBurnable,
        );

        await tester.tap(find.byKey(const Key('token_options_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Slider decimalsSlider = tester.widget<Slider>(
          find.byKey(const Key('token_decimals_slider')),
        );
        decimalsSlider.onChanged!(8);
        await tester.pumpAndSettle();
        expect(find.textContaining('8'), findsWidgets);

        await tester.enterText(
          find.byKey(const Key('token_max_supply_field')),
          '1000',
        );
        await tester.enterText(
          find.byKey(const Key('token_total_supply_field')),
          '500',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('token_metrics_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Go back from Issue -> decimals slider must preserve draft value (8).
        await tester.tap(find.text('Go back'));
        await tester.pumpAndSettle();
        final Slider restoredSlider = tester.widget<Slider>(
          find.byKey(const Key('token_decimals_slider')),
        );
        expect(restoredSlider.value, 8.0);
        await tester.tap(find.byKey(const Key('token_metrics_next_button')));
        await tester.pumpAndSettle();

        final Finder utilityCheckbox = find.byKey(
          const Key('token_utility_checkbox'),
        );
        final bool initialUtility = tester
            .widget<Checkbox>(utilityCheckbox)
            .value!;
        await tester.tap(utilityCheckbox);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(utilityCheckbox).value, !initialUtility);

        final Finder createButton = find.byKey(
          const Key('token_create_button'),
        );
        expect(createButton, findsOneWidget);
        expect(
          tester.widget<SyriusGradientButton>(createButton).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CreatePillarStepperPage steps through plasma, partial & full QSR '
      'deposit, ZNN, and deploy at 800x600 without overflow',
      (WidgetTester tester) async {
        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
                child: const CreatePillarStepperPage(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Step 1 -> Step 2 (partial QSR deposit shows both form and pie card).
        await tester.tap(find.byKey(const Key('pillar_plasma_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('pillar_qsr_amount_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('pillar_qsr_deposit_button')),
          findsOneWidget,
        );

        // Simulate full QSR deposit covered and refresh QSR info bloc.
        when(() => mockPillarApi.getDepositedQsr(any())).thenAnswer(
          (_) async => BigInt.from(150000) * BigInt.from(10).pow(coinDecimals),
        );
        tester
            .element(find.byKey(const Key('pillar_qsr_deposit_button')))
            .read<CreatePillarQsrInfoBloc>()
            .add(FetchRequestData(address: Address.parse(selfAddress)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Step 2 -> Step 3 -> Step 4.
        await tester.tap(find.byKey(const Key('pillar_qsr_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('pillar_znn_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('pillar_name_field')),
          'testPillar',
        );
        await tester.enterText(
          find.byKey(const Key('pillar_reward_address_field')),
          selfAddress,
        );
        await tester.enterText(
          find.byKey(const Key('pillar_producer_address_field')),
          producerAddress,
        );
        await tester.pumpAndSettle();

        final Finder registerButton = find.byKey(
          const Key('pillar_register_button'),
        );
        await tester.ensureVisible(registerButton);
        await tester.pumpAndSettle();
        expect(registerButton, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CreatePillarStepperPage renders desktop split-pane rail at 1280x900 '
      'without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier()
          ..toggleHideBalances();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
            value: uiPrefs,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: BlocProvider<MultipleBalanceBloc>.value(
                  value: multipleBalanceBloc,
                  child: const CreatePillarStepperPage(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SyriusVerticalStepRail), findsOneWidget);
        expect(find.text('•••••• ZNN'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pillar_plasma_next_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('150000 QSR'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CreateTokenStepperPage renders desktop split-pane rail at 1280x900 '
      'and masks ZNN balance when Hide Balances is enabled',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier()
          ..toggleHideBalances();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
            value: uiPrefs,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: BlocProvider<MultipleBalanceBloc>.value(
                  value: multipleBalanceBloc,
                  child: BlocProvider<AllTokensBloc>(
                    create: (_) => AllTokensBloc(zenon: mockZenon),
                    child: const CreateTokenStepperPage(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SyriusVerticalStepRail), findsOneWidget);
        expect(find.text('•••••• ZNN'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CreateTokenStepperPage steps through all 6 forms at 1280x720 desktop '
      'viewport without overflow or exception',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
                child: BlocProvider<AllTokensBloc>(
                  create: (_) => AllTokensBloc(zenon: mockZenon),
                  child: const CreateTokenStepperPage(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(SyriusVerticalStepRail), findsOneWidget);

        await tester.tap(find.byKey(const Key('token_plasma_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('token_znn_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('token_name_field')),
          'newToken',
        );
        await tester.enterText(
          find.byKey(const Key('token_symbol_field')),
          'TKK',
        );
        await tester.enterText(
          find.byKey(const Key('token_domain_field')),
          'testing.com',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('token_details_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final Key key in const <Key>[
          Key('token_mintable_checkbox'),
          Key('token_burnable_checkbox'),
        ]) {
          final Finder finder = find.byKey(key);
          if (tester.widget<Checkbox>(finder).value != true) {
            await tester.tap(finder);
            await tester.pumpAndSettle();
          }
          expect(tester.widget<Checkbox>(finder).value, isTrue);
        }
        await tester.tap(find.byKey(const Key('token_options_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Slider decimalsSlider = tester.widget<Slider>(
          find.byKey(const Key('token_decimals_slider')),
        );
        decimalsSlider.onChanged!(3);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('token_max_supply_field')),
          '100',
        );
        await tester.enterText(
          find.byKey(const Key('token_total_supply_field')),
          '90',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('token_metrics_next_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Finder utilityFinder = find.byKey(
          const Key('token_utility_checkbox'),
        );
        if (tester.widget<Checkbox>(utilityFinder).value != false) {
          await tester.tap(utilityFinder);
          await tester.pumpAndSettle();
        }
        expect(tester.widget<Checkbox>(utilityFinder).value, isFalse);

        final Finder createButton = find.byKey(
          const Key('token_create_button'),
        );
        await tester.ensureVisible(createButton);
        await tester.pumpAndSettle();
        expect(createButton, findsOneWidget);
        expect(
          tester.widget<SyriusGradientButton>(createButton).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CreateProjectStepperPage steps through all 3 BDD steps at 800x600 and '
      '1280x720 with SyriusGradientButton submit and zero overflow',
      (WidgetTester tester) async {
        for (final Size size in const <Size>[Size(800, 600), Size(1280, 720)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final MultipleBalanceBloc multipleBalanceBloc =
              await createTestBalanceBloc();

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: BlocProvider<MultipleBalanceBloc>.value(
                  value: multipleBalanceBloc,
                  child: const CreateProjectStepperPage(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final Finder step1Continue = find.byKey(
            const Key('create_project_step1_continue_button'),
          );
          await tester.ensureVisible(step1Continue);
          await tester.tap(step1Continue);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.enterText(
            find.byKey(const Key('create_project_name_field')),
            'Devnet Accel Z',
          );
          await tester.enterText(
            find.byKey(const Key('create_project_description_field')),
            'Verify Accelerator-Z create and vote',
          );
          await tester.enterText(
            find.byKey(const Key('create_project_url_field')),
            'https://zenon.network',
          );
          await tester.enterText(
            find.byKey(const Key('create_project_znn_amount_field')),
            '10',
          );
          await tester.enterText(
            find.byKey(const Key('create_project_qsr_amount_field')),
            '100',
          );
          await tester.pumpAndSettle();

          final Finder step2Continue = find.byKey(
            const Key('create_project_step2_continue_button'),
          );
          await tester.ensureVisible(step2Continue);
          await tester.tap(step2Continue);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final Finder submitButton = find.byKey(
            const Key('create_project_submit_button'),
          );
          expect(submitButton, findsOneWidget);
          expect(tester.widget(submitButton), isA<SyriusGradientButton>());
          expect(
            tester.widget<SyriusGradientButton>(submitButton).onPressed,
            isNotNull,
          );
          expect(
            tester.element(submitButton).read<CreateProjectBloc>(),
            isA<CreateProjectBloc>(),
          );
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
        }
        tester.view.reset();
      },
    );

    testWidgets(
      'JoinP2pSwapModal, JoinP2pSwapForm, P2pSwapModal, and TransferTabChild '
      'BDD widget paths render inside dialogs without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        if (!Hive.isBoxOpen(kFavoriteTokensBox)) {
          await Hive.openBox<dynamic>(kFavoriteTokensBox, bytes: Uint8List(0));
          addTearDown(() async {
            if (Hive.isBoxOpen(kFavoriteTokensBox)) {
              await Hive.box<dynamic>(kFavoriteTokensBox).close();
            }
          });
        }

        final _MockHtlcSwapRepository mockSwapRepo = _MockHtlcSwapRepository();
        final _MockHtlcSwapUnlockService mockUnlockService =
            _MockHtlcSwapUnlockService();
        final bool hadSwapRepo = app.sl.isRegistered<HtlcSwapRepository>();
        final HtlcSwapRepository? prevSwapRepo = hadSwapRepo
            ? app.sl<HtlcSwapRepository>()
            : null;
        final bool hadUnlockService = app.sl
            .isRegistered<HtlcSwapUnlockService>();
        final HtlcSwapUnlockService? prevUnlockService = hadUnlockService
            ? app.sl<HtlcSwapUnlockService>()
            : null;
        if (hadSwapRepo) {
          await app.sl.unregister<HtlcSwapRepository>();
        }
        if (hadUnlockService) {
          await app.sl.unregister<HtlcSwapUnlockService>();
        }
        app.sl.registerSingleton<HtlcSwapRepository>(mockSwapRepo);
        app.sl.registerSingleton<HtlcSwapUnlockService>(mockUnlockService);
        addTearDown(() async {
          if (app.sl.isRegistered<HtlcSwapRepository>()) {
            await app.sl.unregister<HtlcSwapRepository>();
          }
          if (hadSwapRepo && prevSwapRepo != null) {
            app.sl.registerSingleton<HtlcSwapRepository>(prevSwapRepo);
          }
          if (app.sl.isRegistered<HtlcSwapUnlockService>()) {
            await app.sl.unregister<HtlcSwapUnlockService>();
          }
          if (hadUnlockService && prevUnlockService != null) {
            app.sl.registerSingleton<HtlcSwapUnlockService>(prevUnlockService);
          }
        });

        final Hash initialHtlcId = Hash.digest(<int>[1, 2, 3]);
        final Hash counterHtlcId = Hash.digest(<int>[4, 5, 6]);
        final Hash hashLock = Hash.digest(<int>[7, 8, 9]);
        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final HtlcInfo initialHtlc = HtlcInfo(
          id: initialHtlcId,
          timeLocked: Address.parse(counterpartyAddress),
          hashLocked: Address.parse(selfAddress),
          tokenStandard: kZnnCoin.tokenStandard,
          amount: BigInt.from(25000000),
          expirationTime: nowSec + const Duration(hours: 8).inSeconds,
          hashType: htlcHashTypeSha3,
          keyMaxSize: htlcPreimageMaxLength,
          hashLock: hashLock.getBytes()!,
        );
        final HtlcSwap activeSwap = HtlcSwap(
          id: initialHtlcId.toString(),
          chainId: 69,
          type: P2pSwapType.native,
          direction: P2pSwapDirection.outgoing,
          selfAddress: selfAddress,
          counterpartyAddress: counterpartyAddress,
          fromAmount: BigInt.from(25000000),
          fromToken: kZnnCoin,
          toAmount: BigInt.from(15000000),
          toToken: kZnnCoin,
          fromChain: P2pSwapChain.nom,
          toChain: P2pSwapChain.nom,
          startTime: nowSec,
          state: P2pSwapState.active,
          hashLock: hashLock.toString(),
          initialHtlcId: initialHtlcId.toString(),
          initialHtlcExpirationTime:
              nowSec + const Duration(hours: 8).inSeconds,
          counterHtlcId: counterHtlcId.toString(),
          counterHtlcExpirationTime:
              nowSec + const Duration(hours: 4).inSeconds,
          hashType: htlcHashTypeSha3,
        );
        final HtlcSwap completedSwap = activeSwap.copyWith(
          state: P2pSwapState.completed,
        );

        // 1. JoinP2pSwapModal initial validation form inside showCustomDialog.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => ElevatedButton(
                  onPressed: () {
                    unawaited(
                      showCustomDialog<void>(
                        context: context,
                        content: const JoinP2pSwapModal(),
                      ),
                    );
                  },
                  child: const Text('Open Join Swap'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Join Swap'));
        await tester.pumpAndSettle();
        expect(find.byType(InitialHtlcValidationForm), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('join_p2p_swap_deposit_id_field')),
          initialHtlcId.toString(),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SyriusGradientButton>(
                find.byKey(const Key('join_p2p_swap_validate_button')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());

        // 2. JoinP2pSwapForm step 2 inside 480px modal constraints.
        final _MockJoinP2pSwapBloc joinBloc = _MockJoinP2pSwapBloc();
        when(() => joinBloc.state).thenReturn(const JoinP2pSwapInitial());
        final _MockInitialHtlcValidationBloc validationBloc =
            _MockInitialHtlcValidationBloc();
        when(
          () => validationBloc.state,
        ).thenReturn(const InitialHtlcValidationInitial());
        final AccountInfo counterpartyInfo = AccountInfo(
          address: selfAddress,
          blockCount: 1,
          balanceInfoList: <BalanceInfoListItem>[
            BalanceInfoListItem(
              token: kZnnCoin,
              balance: BigInt.from(10) * BigInt.from(10).pow(coinDecimals),
            ),
          ],
        );
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: <SingleChildWidget>[
              BlocProvider<JoinP2pSwapBloc>.value(value: joinBloc),
              BlocProvider<InitialHtlcValidationBloc>.value(
                value: validationBloc,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: SingleChildScrollView(
                      child: SyriusModalShell(
                        title: 'Join Swap',
                        child: JoinP2pSwapForm(
                          accountInfo: counterpartyInfo,
                          initialHtlc: initialHtlc,
                          token: kZnnCoin,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('join_p2p_swap_amount_field')),
          '0.15',
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SyriusGradientButton>(
                find.byKey(const Key('join_p2p_swap_submit_button')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());

        // 3. P2pSwapModal active & completed views inside showCustomDialog.
        when(
          () => mockSwapRepo.getSwapById(activeSwap.id),
        ).thenAnswer((_) async => activeSwap);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => ElevatedButton(
                  onPressed: () {
                    unawaited(
                      showCustomDialog<void>(
                        context: context,
                        content: P2pSwapModal(swapId: activeSwap.id),
                      ),
                    );
                  },
                  child: const Text('Open Active Swap'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Active Swap'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        final Finder completeBtn = find.byKey(
          const Key('complete_p2p_swap_button'),
        );
        expect(completeBtn, findsOneWidget);
        expect(
          tester.widget<SyriusGradientButton>(completeBtn).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());

        when(
          () => mockSwapRepo.getSwapById(completedSwap.id),
        ).thenAnswer((_) async => completedSwap);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => ElevatedButton(
                  onPressed: () {
                    unawaited(
                      showCustomDialog<void>(
                        context: context,
                        content: P2pSwapModal(swapId: completedSwap.id),
                      ),
                    );
                  },
                  child: const Text('Open Completed Swap'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Completed Swap'));
        await tester.pumpAndSettle();
        expect(find.byType(CompletedSwapView), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());

        // 4. TransferTabChild confirmation dialog key
        // ('send_confirm_dialog_button').
        final _MockSharedPrefsService mockPrefs = _MockSharedPrefsService();
        when(
          () => mockPrefs.get(any(), defaultValue: any(named: 'defaultValue')),
        ).thenAnswer((Invocation inv) => inv.namedArguments[#defaultValue]);
        when(() => mockPrefs.put(any(), any<dynamic>())).thenAnswer(
          (_) async {},
        );
        final SharedPrefsService? prevPrefs = app.sharedPrefsService;
        app.sharedPrefsService = mockPrefs;
        addTearDown(() => app.sharedPrefsService = prevPrefs);

        final MultipleBalanceBloc balanceBloc = await createTestBalanceBloc();
        balanceBloc.add(
          const MultipleBalanceFetch(addresses: <String>[selfAddress]),
        );
        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );
        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        when(() => pendingBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.success,
            data: <AccountBlock>[],
            hasReachedMax: true,
          ),
        );
        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>(
                create: (_) => AppUiPreferencesNotifier(),
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: TransferTabChild()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          counterpartyAddress,
        );
        await tester.enterText(find.byKey(const Key('send_amount_field')), '1');
        await tester.pump();
        await tester.tap(find.byKey(const Key('send_submit_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('send_confirm_dialog_button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('send_confirm_dialog_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        verify(
          () => sendBloc.add(any(that: isA<SendTransactionInitiate>())),
        ).called(1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DeployPillarStep passes the submitted Pillar name on completion even '
      'if the text field is edited while deployment is in flight',
      (WidgetTester tester) async {
        final _MockDeployPillarBloc deployBloc = _MockDeployPillarBloc();
        final StreamController<DeployPillarState> stateController =
            StreamController<DeployPillarState>.broadcast();
        addTearDown(stateController.close);

        when(() => deployBloc.state).thenReturn(const DeployPillarInitial());
        whenListen<DeployPillarState>(
          deployBloc,
          stateController.stream,
          initialState: const DeployPillarInitial(),
        );

        String? completedName;
        bool deployDoneCalled = false;

        await tester.pumpWidget(
          _wrapThemed(
            SingleChildScrollView(
              child: BlocProvider<DeployPillarBloc>.value(
                value: deployBloc,
                child: DeployPillarStep(
                  onDeployDone: () => deployDoneCalled = true,
                  onDeployDoneWithName: (String name) => completedName = name,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('pillar_name_field')),
          'PillarA',
        );
        await tester.enterText(
          find.byKey(const Key('pillar_reward_address_field')),
          selfAddress,
        );
        await tester.enterText(
          find.byKey(const Key('pillar_producer_address_field')),
          counterpartyAddress,
        );
        await tester.pumpAndSettle();

        final Finder registerButton = find.byKey(
          const Key('pillar_register_button'),
        );
        await tester.ensureVisible(registerButton);
        await tester.pumpAndSettle();
        await tester.tap(registerButton);
        await tester.pump();
        verify(
          () => deployBloc.add(
            any(
              that: isA<DeployPillarRequested>().having(
                (DeployPillarRequested e) => e.pillarName,
                'pillarName',
                'PillarA',
              ),
            ),
          ),
        ).called(1);
        stateController.add(const DeployPillarLoading());
        await tester.pump();

        // User edits the name field while deployment is still in flight.
        await tester.enterText(
          find.byKey(const Key('pillar_name_field')),
          'PillarB',
        );
        await tester.pump();

        stateController.add(
          DeployPillarDone(accountBlock: _FakeAccountBlockTemplate()),
        );
        await tester.pumpAndSettle();

        expect(deployDoneCalled, isTrue);
        expect(completedName, 'PillarA');
      },
    );

    testWidgets(
      'IssueTokenStep keeps Go Back, Create, and utility checkbox disabled '
      'while favorites persistence is still pending after IssueTokenDone',
      (WidgetTester tester) async {
        final _MockIssueTokenBloc issueBloc = _MockIssueTokenBloc();
        final StreamController<IssueTokenState> stateController =
            StreamController<IssueTokenState>.broadcast();
        addTearDown(stateController.close);

        when(() => issueBloc.state).thenReturn(const IssueTokenInitial());
        whenListen<IssueTokenState>(
          issueBloc,
          stateController.stream,
          initialState: const IssueTokenInitial(),
        );

        final Completer<void> addCompleter = Completer<void>();
        final _DelayedFavoriteTokensRepository favoritesRepo =
            _DelayedFavoriteTokensRepository(addCompleter);
        final ValueNotifier<NewTokenData> tokenData =
            ValueNotifier<NewTokenData>(
              NewTokenData.initial(
                address: selfAddress,
              ).copyWith(tokenName: 'DevToken', tokenSymbol: 'DEV'),
            );
        addTearDown(tokenData.dispose);

        bool backPressed = false;
        bool issuePressed = false;
        bool issueDone = false;

        await tester.pumpWidget(
          _wrapThemed(
            RepositoryProvider<FavoriteTokensRepository>.value(
              value: favoritesRepo,
              child: BlocProvider<IssueTokenBloc>.value(
                value: issueBloc,
                child: IssueTokenStep(
                  onBackPressed: () => backPressed = true,
                  onIssueDone: () => issueDone = true,
                  onIssuePressed: () => issuePressed = true,
                  tokenData: tokenData,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder utilityCheckbox = find.byKey(
          const Key('token_utility_checkbox'),
        );
        final Finder createButton = find.byKey(
          const Key('token_create_button'),
        );

        expect(find.text('Go back'), findsOneWidget);
        expect(tester.widget<Checkbox>(utilityCheckbox).onChanged, isNotNull);
        expect(
          tester.widget<SyriusGradientButton>(createButton).onPressed,
          isNotNull,
        );

        stateController.add(const IssueTokenLoading());
        await tester.pump();
        await tester.pump();
        expect(find.text('Go back'), findsNothing);
        expect(tester.widget<Checkbox>(utilityCheckbox).onChanged, isNull);
        expect(
          tester.widget<SyriusGradientButton>(createButton).onPressed,
          isNull,
        );

        stateController.add(
          IssueTokenDone(
            accountBlock: _FakeAccountBlockTemplate(),
            newTokenStandard: kZnnCoin.tokenStandard,
          ),
        );
        await tester.pump();
        await tester.pump();

        // Favorites write is still pending: controls must remain locked.
        expect(find.text('Go back'), findsNothing);
        expect(tester.widget<Checkbox>(utilityCheckbox).onChanged, isNull);
        expect(
          tester.widget<SyriusGradientButton>(createButton).onPressed,
          isNull,
        );
        expect(issueDone, isFalse);
        expect(backPressed, isFalse);
        expect(issuePressed, isFalse);

        addCompleter.complete();
        await tester.pumpAndSettle();

        expect(issueDone, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TokensTabChild keeps loaded rows visible after a load-more failure and '
      'loads the next page when inline Retry is tapped',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 620);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await Hive.openBox<dynamic>(kFavoriteTokensBox, bytes: Uint8List(0));
        addTearDown(() async {
          if (Hive.isBoxOpen(kFavoriteTokensBox)) {
            await Hive.box<dynamic>(kFavoriteTokensBox).close();
          }
        });

        final List<Token> page0Tokens = List<Token>.generate(
          kPageSize,
          (int index) => _buildTestToken(
            name: 'Token$index',
            symbol: 'TK$index',
            owner: counterpartyAddress,
            seedByte: index + 1,
          ),
        );
        final List<Token> page1Tokens = <Token>[
          _buildTestToken(
            name: 'Token10',
            symbol: 'TK10',
            owner: counterpartyAddress,
            seedByte: 11,
          ),
          _buildTestToken(
            name: 'Token11',
            symbol: 'TK11',
            owner: counterpartyAddress,
            seedByte: 12,
          ),
        ];

        int page1Calls = 0;
        when(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation invocation) async {
          final int pageIndex = invocation.namedArguments[#pageIndex]! as int;
          if (pageIndex == 0) {
            return TokenList(count: 12, list: page0Tokens);
          }
          page1Calls += 1;
          if (page1Calls == 1) {
            throw Exception('transient page 1 failure');
          }
          return TokenList(count: 12, list: page1Tokens);
        });

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        final SelectedAddressNotifier addressNotifier =
            SelectedAddressNotifier();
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
              BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
              ),
            ],
            child: _wrapThemed(
              TokensTabChild(onStepperNotificationSeeMorePressed: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch from Held to All so the 10 page-0 network tokens are listed.
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        expect(find.text('Token0'), findsOneWidget);
        expect(find.byType(SyriusErrorWidget), findsNothing);

        // Scroll to the bottom to trigger page 1 (which fails once).
        await tester.drag(find.byType(ListView), const Offset(0, -1200));
        await tester.pumpAndSettle();

        expect(page1Calls, 1);
        expect(find.byType(SyriusErrorWidget), findsNothing);
        expect(find.text('Token9'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // Tapping inline Retry fetches page 1 and appends the new rows.
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(page1Calls, 2);
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.text('Token10'), findsOneWidget);
        expect(find.text('Token11'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'NodesWorkspaceView shows a waiting/retry panel when a newly registered '
      'Pillar is not yet returned by PillarsByOwnerBloc, then opens it on '
      'retry',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final String validProducerAddress = Address.fromPublicKey(
          List<int>.filled(32, 3),
        ).toString();
        final PillarInfo existingPillar = _buildTestPillar(
          name: 'ExistingPillar',
          owner: selfAddress,
          producer: validProducerAddress,
        );
        final PillarInfo newPillar = _buildTestPillar(
          name: 'NewPillar',
          owner: selfAddress,
          producer: counterpartyAddress,
          rank: 2,
        );

        List<PillarInfo> ownedPillars = <PillarInfo>[existingPillar];
        List<PillarInfo> allPillars = <PillarInfo>[existingPillar];

        when(
          () => mockPillarApi.getByOwner(any()),
        ).thenAnswer((_) async => List<PillarInfo>.from(ownedPillars));
        when(
          () => mockPillarApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => PillarInfoList.fromJson(<String, dynamic>{
            'count': allPillars.length,
            'list': allPillars.map((PillarInfo p) => p.toJson()).toList(),
          }),
        );
        when(
          () => mockPillarApi.getDelegatedPillar(any()),
        ).thenAnswer((_) async => null);
        when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
          (_) async => UncollectedReward.fromJson(const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          }),
        );
        when(
          () => mockSentinelApi.getAllActive(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => SentinelInfoList(count: 0, list: const <SentinelInfo>[]),
        );
        when(
          () => mockSentinelApi.getByOwner(any()),
        ).thenAnswer((_) async => null);
        when(() => mockSentinelApi.getUncollectedReward(any())).thenAnswer(
          (_) async => UncollectedReward.fromJson(const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          }),
        );

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        final PillarsByOwnerBloc pillarsByOwnerBloc = PillarsByOwnerBloc(
          zenon: mockZenon,
        )..add(FetchRequestData(address: Address.parse(selfAddress)));
        final DelegationStatsBloc delegationStatsBloc = DelegationStatsBloc(
          zenon: mockZenon,
        )..add(FetchRequestData(address: Address.parse(selfAddress)));
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(pillarsByOwnerBloc.close);
        addTearDown(delegationStatsBloc.close);
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
              ),
              BlocProvider<PillarsByOwnerBloc>.value(value: pillarsByOwnerBloc),
              BlocProvider<DelegationStatsBloc>.value(
                value: delegationStatsBloc,
              ),
            ],
            child: _wrapThemed(
              NodesWorkspaceView(
                initialTab: NodesSubTab.pillars,
                onStepperNotificationSeeMorePressed: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Launch Spawn Pillar stepper and simulate returning via View Pillar.
        await tester.tap(find.byIcon(Icons.more_horiz));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Spawn a pillar'));
        await tester.pumpAndSettle();

        expect(find.byType(StepperScreen), findsOneWidget);
        Navigator.of(
          tester.element(find.byType(StepperScreen)),
        ).pop('NewPillar');
        await tester.pumpAndSettle();

        // While PillarsByOwnerBloc only has ExistingPillar, the panel must
        // show the waiting/retry state for NewPillar instead of falling back.
        expect(find.text('NewPillar'), findsOneWidget);
        expect(find.text('Waiting'), findsOneWidget);
        expect(find.text('Producing'), findsNothing);
        expect(find.text('Retry'), findsOneWidget);

        // Once the RPC returns NewPillar, tapping Retry populates its panel.
        ownedPillars = <PillarInfo>[existingPillar, newPillar];
        allPillars = <PillarInfo>[existingPillar, newPillar];

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Waiting'), findsNothing);
        expect(find.text('Producing'), findsOneWidget);
        expect(find.text('NewPillar'), findsWidgets);
        expect(find.text('15,000 ZNN'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TransferTabChild blocks sending without throwing when the node falls '
      'behind while the Send confirmation dialog is open',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bool hadNotificationsBloc = app.sl
            .isRegistered<NotificationsBloc>();
        final NotificationsBloc? previousNotificationsBloc =
            hadNotificationsBloc ? app.sl<NotificationsBloc>() : null;
        if (hadNotificationsBloc) {
          await app.sl.unregister<NotificationsBloc>();
        }
        final _MockNotificationsBloc mockNotificationsBloc =
            _MockNotificationsBloc();
        when(
          () => mockNotificationsBloc.addErrorNotification(any(), any()),
        ).thenAnswer((_) async {});
        app.sl.registerSingleton<NotificationsBloc>(mockNotificationsBloc);
        addTearDown(() async {
          if (app.sl.isRegistered<NotificationsBloc>()) {
            await app.sl.unregister<NotificationsBloc>();
          }
          if (hadNotificationsBloc && previousNotificationsBloc != null) {
            app.sl.registerSingleton<NotificationsBloc>(
              previousNotificationsBloc,
            );
          }
        });

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        multipleBalanceBloc.add(
          const MultipleBalanceFetch(addresses: <String>[selfAddress]),
        );

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPendingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPendingState);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPendingState,
        );

        final NodeSyncStatusState syncedState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncDone,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 2,
              'currentHeight': 100,
              'targetHeight': 100,
            }),
          ),
        );
        final NodeSyncStatusState behindState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: Pair<SyncState, SyncInfo>(
            SyncState.syncing,
            SyncInfo.fromJson(const <String, dynamic>{
              'state': 1,
              'currentHeight': 100,
              'targetHeight': 110,
            }),
          ),
        );
        final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
        final StreamController<NodeSyncStatusState> syncController =
            StreamController<NodeSyncStatusState>.broadcast();
        addTearDown(syncController.close);
        when(() => syncCubit.state).thenReturn(syncedState);
        whenListen<NodeSyncStatusState>(
          syncCubit,
          syncController.stream,
          initialState: syncedState,
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
              ),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
            ],
            child: _wrapThemed(const TransferTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          counterpartyAddress,
        );
        await tester.enterText(find.byKey(const Key('send_amount_field')), '5');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('send_submit_button')));
        await tester.pumpAndSettle();
        expect(find.text('Send 5 ZNN?'), findsOneWidget);

        // Node falls behind while the confirmation dialog is still open.
        syncController.add(behindState);
        await tester.pump();
        expect(syncCubit.state.data?.second.targetHeight, 110);

        final Finder confirmSendButton = find.descendant(
          of: find.byType(SyriusModalShell),
          matching: find.text('Send'),
        );
        await tester.tap(confirmSendButton);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        verifyNever(() => sendBloc.add(any()));
        verify(
          () => mockNotificationsBloc.addErrorNotification(any(), any()),
        ).called(1);
      },
    );

    testWidgets(
      'TransferTabChild honors token transfer requests, exposes unheld '
      'network tokens in Receive, and validates Zap amounts in base units',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Token unheldNetworkToken = _buildTestToken(
          name: 'Orbital',
          symbol: 'ORB',
          owner: counterpartyAddress,
          seedByte: 42,
        );

        when(
          () => mockTokenApi.getAll(
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => TokenList(
            count: 3,
            list: <Token>[kZnnCoin, kQsrCoin, unheldNetworkToken],
          ),
        );

        final MultipleBalanceBloc multipleBalanceBloc =
            await createTestBalanceBloc();
        multipleBalanceBloc.add(
          const MultipleBalanceFetch(addresses: <String>[selfAddress]),
        );

        final AllTokensBloc allTokensBloc = AllTokensBloc(zenon: mockZenon)
          ..add(const AllTokensRequested());
        addTearDown(allTokensBloc.close);

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPendingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPendingState);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPendingState,
        );

        final ShellNavigationController nav = ShellNavigationController();
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(nav.dispose);
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              Provider<ShellNavigationController>.value(value: nav),
              BlocProvider<MultipleBalanceBloc>.value(
                value: multipleBalanceBloc,
              ),
              BlocProvider<AllTokensBloc>.value(value: allTokensBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapThemed(const TransferTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        // Requesting Send with a specific token selects it in the Send form.
        nav.requestTransfer(mode: TransferMode.send, token: unheldNetworkToken);
        await tester.pumpAndSettle();
        expect(find.text('ORB'), findsOneWidget);

        // Switching to Receive -> QR -> Request specific amount exposes the
        // unheld network token ORB in the token picker.
        await tester.tap(find.text('Receive'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Request a specific amount'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ZNN').last);
        await tester.pumpAndSettle();
        expect(find.text('ORB'), findsOneWidget);
        await tester.tap(find.text('ORB'));
        await tester.pumpAndSettle();

        // Switching to Zap validates base-unit balance and rejects amounts
        // above available balance.
        await tester.tap(find.text('Zap'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          counterpartyAddress,
        );
        await tester.enterText(
          find.byKey(const Key('zap_znn_field')),
          '999999',
        );
        await tester.pumpAndSettle();
        final SyriusGradientButton zapBtn = tester.widget<SyriusGradientButton>(
          find.byKey(const Key('zap_submit_button')),
        );
        expect(zapBtn.onPressed, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'LatestTransactionsBloc merges and sorts across all wallet addresses '
      'when address is null, and FetchBloc ignores superseded requests',
      () async {
        const String secondAddress = counterpartyAddress;
        kDefaultAddressList = <String?>[selfAddress, secondAddress];

        final AccountBlock olderBlock = AccountBlock.fromJson(<String, dynamic>{
          'version': 1,
          'chainIdentifier': 1,
          'blockType': 2,
          'hash': Hash.digest(List<int>.filled(32, 1)).toString(),
          'previousHash': emptyHash.toString(),
          'height': 1,
          'momentumAcknowledged': <String, dynamic>{
            'hash': emptyHash.toString(),
            'height': 1,
          },
          'address': selfAddress,
          'toAddress': secondAddress,
          'amount': '100',
          'tokenStandard': kZnnCoin.tokenStandard.toString(),
          'fromBlockHash': emptyHash.toString(),
          'descendantBlocks': const <dynamic>[],
          'data': '',
          'fusedPlasma': 0,
          'difficulty': 0,
          'nonce': '0000000000000000',
          'basePlasma': 0,
          'usedPlasma': 0,
          'changesHash': emptyHash.toString(),
          'publicKey': '',
          'signature': '',
          'confirmationDetail': <String, dynamic>{
            'numConfirmations': 1,
            'momentumHeight': 10,
            'momentumHash': emptyHash.toString(),
            'momentumTimestamp': 1000,
          },
        });
        final AccountBlock newerBlock = AccountBlock.fromJson(<String, dynamic>{
          'version': 1,
          'chainIdentifier': 1,
          'blockType': 2,
          'hash': Hash.digest(List<int>.filled(32, 2)).toString(),
          'previousHash': emptyHash.toString(),
          'height': 2,
          'momentumAcknowledged': <String, dynamic>{
            'hash': emptyHash.toString(),
            'height': 2,
          },
          'address': secondAddress,
          'toAddress': selfAddress,
          'amount': '200',
          'tokenStandard': kZnnCoin.tokenStandard.toString(),
          'fromBlockHash': emptyHash.toString(),
          'descendantBlocks': const <dynamic>[],
          'data': '',
          'fusedPlasma': 0,
          'difficulty': 0,
          'nonce': '0000000000000000',
          'basePlasma': 0,
          'usedPlasma': 0,
          'changesHash': emptyHash.toString(),
          'publicKey': '',
          'signature': '',
          'confirmationDetail': <String, dynamic>{
            'numConfirmations': 1,
            'momentumHeight': 20,
            'momentumHash': emptyHash.toString(),
            'momentumTimestamp': 2000,
          },
        });

        when(
          () => mockLedgerApi.getAccountBlocksByPage(
            any(),
            pageIndex: any(named: 'pageIndex'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((Invocation inv) async {
          final Address addr = inv.positionalArguments.first as Address;
          final int pageIndex = inv.namedArguments[#pageIndex]! as int;
          if (pageIndex > 0) {
            return AccountBlockList(list: <AccountBlock>[], count: 0);
          }
          if (addr.toString() == selfAddress) {
            return AccountBlockList(list: <AccountBlock>[olderBlock], count: 1);
          }
          return AccountBlockList(list: <AccountBlock>[newerBlock], count: 1);
        });

        final LatestTransactionsBloc txBloc = LatestTransactionsBloc(
          zenon: mockZenon,
        );
        addTearDown(txBloc.close);

        txBloc.add(const InfiniteListRequested());
        await txBloc.stream.firstWhere(
          (InfiniteListState<AccountBlock> s) =>
              s.status == InfiniteListStatus.success,
        );
        expect(txBloc.state.data, hasLength(2));
        expect(txBloc.state.data!.first.hash, newerBlock.hash);
        expect(txBloc.state.data!.last.hash, olderBlock.hash);

        // FetchBloc discards a slow superseded response for address A after
        // address B completes.
        final Completer<List<PillarInfo>> slowAddressA =
            Completer<List<PillarInfo>>();
        final Address addrA = Address.parse(selfAddress);
        final Address addrB = Address.parse(secondAddress);
        when(
          () => mockPillarApi.getByOwner(addrA),
        ).thenAnswer((_) => slowAddressA.future);
        when(
          () => mockPillarApi.getByOwner(addrB),
        ).thenAnswer((_) async => <PillarInfo>[]);

        final PillarsByOwnerBloc ownerBloc = PillarsByOwnerBloc(
          zenon: mockZenon,
        );
        addTearDown(ownerBloc.close);

        ownerBloc
          ..add(FetchRequestData(address: addrA))
          ..add(FetchRequestData(address: addrB));
        await ownerBloc.stream.firstWhere(
          (FetchState<List<PillarInfo>> s) => s is FetchPopulated,
        );
        expect(ownerBloc.loadedAddress, addrB);

        slowAddressA.complete(<PillarInfo>[
          _buildTestPillar(
            name: 'StalePillar',
            owner: selfAddress,
            producer: secondAddress,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(ownerBloc.loadedAddress, addrB);
        expect(
          (ownerBloc.state as FetchPopulated<List<PillarInfo>>).data,
          isEmpty,
        );
      },
    );

    testWidgets(
      'CreatePillarStepperView stays mounted during MultipleBalanceBloc '
      'loading refreshes so PillarDepositQsrDone still refreshes QSR info',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final BigInt qsrCost = BigInt.from(150000) * BigInt.from(100000000);
        BigInt depositedQsr = BigInt.zero;
        final AccountInfo accountInfo = AccountInfo.fromJson(<String, dynamic>{
          'address': selfAddress,
          'accountHeight': 1,
          'balanceInfoMap': <String, dynamic>{
            kZnnCoin.tokenStandard.toString(): <String, dynamic>{
              'token': kZnnCoin.toJson(),
              'balance': (pillarRegisterZnnAmount * BigInt.two).toString(),
            },
            kQsrCoin.tokenStandard.toString(): <String, dynamic>{
              'token': kQsrCoin.toJson(),
              'balance': (qsrCost * BigInt.two).toString(),
            },
          },
        });

        Completer<AccountInfo>? pendingBalanceFetch;
        when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer((
          _,
        ) {
          final Completer<AccountInfo>? pending = pendingBalanceFetch;
          if (pending != null) {
            return pending.future;
          }
          return Future<AccountInfo>.value(accountInfo);
        });
        when(() => mockPlasmaApi.get(any())).thenAnswer(
          (_) async => PlasmaInfo(
            currentPlasma: kPillarPlasmaAmountNeeded,
            maxPlasma: kPillarPlasmaAmountNeeded,
            qsrAmount: BigInt.from(120) * BigInt.from(100000000),
          ),
        );
        when(
          () => mockPillarApi.getDepositedQsr(any()),
        ).thenAnswer((_) async => depositedQsr);
        when(
          () => mockPillarApi.getQsrRegistrationCost(),
        ).thenAnswer((_) async => qsrCost);

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        );
        final CreatePillarQsrInfoBloc qsrInfoBloc = CreatePillarQsrInfoBloc(
          zenon: mockZenon,
        );
        final _MockPillarDepositQsrBloc depositBloc =
            _MockPillarDepositQsrBloc();
        final _MockPillarWithdrawQsrBloc withdrawBloc =
            _MockPillarWithdrawQsrBloc();
        final _MockDeployPillarBloc deployBloc = _MockDeployPillarBloc();
        final StreamController<PillarDepositQsrState> depositController =
            StreamController<PillarDepositQsrState>.broadcast();

        addTearDown(() async {
          await depositController.close();
          await balanceBloc.close();
          await qsrInfoBloc.close();
        });

        whenListen<PillarDepositQsrState>(
          depositBloc,
          depositController.stream,
          initialState: const PillarDepositQsrInitial(),
        );
        whenListen<PillarWithdrawQsrState>(
          withdrawBloc,
          const Stream<PillarWithdrawQsrState>.empty(),
          initialState: const PillarWithdrawQsrInitial(),
        );
        whenListen<DeployPillarState>(
          deployBloc,
          const Stream<DeployPillarState>.empty(),
          initialState: const DeployPillarInitial(),
        );

        if (app.sl.isRegistered<MultipleBalanceBloc>()) {
          await app.sl.unregister<MultipleBalanceBloc>();
        }
        app.sl.registerSingleton<MultipleBalanceBloc>(balanceBloc);

        await tester.pumpWidget(
          _wrapThemed(
            MultiBlocProvider(
              providers: <SingleChildWidget>[
                BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
                BlocProvider<CreatePillarQsrInfoBloc>.value(value: qsrInfoBloc),
                BlocProvider<PillarDepositQsrBloc>.value(value: depositBloc),
                BlocProvider<PillarWithdrawQsrBloc>.value(value: withdrawBloc),
                BlocProvider<DeployPillarBloc>.value(value: deployBloc),
              ],
              child: const CreatePillarStepperView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pillar_plasma_next_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('pillar_qsr_deposit_button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('pillar_qsr_next_button')), findsNothing);

        // Simulate a background MultipleBalanceFetch staying in `loading`
        // while PillarDepositQsrDone arrives.
        pendingBalanceFetch = Completer<AccountInfo>();
        balanceBloc.add(
          const MultipleBalanceFetch(addresses: <String>[selfAddress]),
        );
        await tester.pump();
        expect(balanceBloc.state.status, MultipleBalanceStatus.loading);
        expect(
          find.byKey(const Key('pillar_qsr_deposit_button')),
          findsOneWidget,
        );

        depositedQsr = qsrCost;
        depositController.add(
          PillarDepositQsrDone(
            accountBlock: AccountBlockTemplate(blockType: 2),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const Key('pillar_qsr_next_button')), findsOneWidget);
        pendingBalanceFetch.complete(accountInfo);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'SyriusSegmentedControl options are keyboard focusable and activatable',
      (WidgetTester tester) async {
        String selected = 'send';
        await tester.pumpWidget(
          _wrapThemed(
            StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) {
                return Center(
                  child: SyriusSegmentedControl<String>(
                    selected: selected,
                    onChanged: (String next) => setState(() => selected = next),
                    options: const <SyriusSegmentOption<String>>[
                      SyriusSegmentOption<String>(value: 'send', label: 'Send'),
                      SyriusSegmentOption<String>(
                        value: 'receive',
                        label: 'Receive',
                      ),
                      SyriusSegmentOption<String>(value: 'zap', label: 'Zap'),
                    ],
                  ),
                );
              },
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        expect(selected, 'receive');
      },
    );

    test('LatestTransactionsBloc does not mark addresses exhausted on failed '
        'merged pages or advance cursor on stale load-more', () async {
      const String secondAddress = counterpartyAddress;
      final List<String?> prevList = List<String?>.of(kDefaultAddressList);
      kDefaultAddressList = <String?>[selfAddress, secondAddress];
      addTearDown(() => kDefaultAddressList = prevList);

      AccountBlock block(String addr, int height) =>
          AccountBlock.fromJson(<String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'blockType': 2,
            'hash': Hash.digest(
              Uint8List.fromList(<int>[...addr.codeUnits, height]),
            ).toString(),
            'previousHash': emptyHash.toString(),
            'height': height,
            'momentumAcknowledged': <String, dynamic>{
              'hash': emptyHash.toString(),
              'height': height,
            },
            'address': addr,
            'toAddress': secondAddress,
            'amount': '100',
            'tokenStandard': kZnnCoin.tokenStandard.toString(),
            'fromBlockHash': emptyHash.toString(),
            'descendantBlocks': const <dynamic>[],
            'data': '',
            'fusedPlasma': 0,
            'difficulty': 0,
            'nonce': '0000000000000000',
            'basePlasma': 0,
            'usedPlasma': 0,
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'confirmationDetail': <String, dynamic>{
              'numConfirmations': 1,
              'momentumHeight': height,
              'momentumHash': emptyHash.toString(),
              'momentumTimestamp': 1700000000 + height,
            },
          });

      bool failSecondPageOnB = true;
      Completer<AccountBlockList>? stalePageOneA;

      when(
        () => mockLedgerApi.getAccountBlocksByPage(
          any(),
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((Invocation inv) {
        final Address addr = inv.positionalArguments.first as Address;
        final int page = inv.namedArguments[#pageIndex] as int;
        if (page == 0) {
          return Future<AccountBlockList>.value(
            AccountBlockList(
              count: 3,
              list: <AccountBlock>[
                block(addr.toString(), 30),
                block(addr.toString(), 20),
              ],
            ),
          );
        }
        final Completer<AccountBlockList>? pendingA = stalePageOneA;
        if (addr.toString() == selfAddress && pendingA != null) {
          return pendingA.future;
        }
        if (addr.toString() == secondAddress && failSecondPageOnB) {
          return Future<AccountBlockList>.error(
            Exception('transient RPC error'),
          );
        }
        return Future<AccountBlockList>.value(
          AccountBlockList(
            count: 3,
            list: <AccountBlock>[block(addr.toString(), 10)],
          ),
        );
      });

      final LatestTransactionsBloc bloc = LatestTransactionsBloc(
        zenon: mockZenon,
        pageSize: 2,
      );
      addTearDown(bloc.close);

      bloc.add(const InfiniteListRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.success,
      );
      expect(bloc.state.data!.length, 4);

      // Page 1 fails on B after A returns its final block; retrying must
      // still include A's final block.
      bloc.add(const InfiniteListMoreRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.failure,
      );
      failSecondPageOnB = false;
      bloc.add(const InfiniteListMoreRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.success && s.data!.length == 6,
      );
      expect(bloc.state.data!.length, 6);

      // Start a refresh, then start a slow page-1 load-more, then interrupt
      // with another refresh so the slow load-more completes stale.
      bloc.add(const InfiniteListRefreshRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.success && s.data!.length == 4,
      );

      final Completer<AccountBlockList> capturedStale =
          Completer<AccountBlockList>();
      stalePageOneA = capturedStale;
      bloc.add(const InfiniteListMoreRequested());
      await Future<void>.delayed(Duration.zero);

      stalePageOneA = null;
      bloc.add(const InfiniteListRefreshRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.success && s.data!.length == 4,
      );

      // Complete the stale load-more; it must NOT advance the cursor.
      capturedStale.complete(
        AccountBlockList(
          count: 3,
          list: <AccountBlock>[block(selfAddress, 10)],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Next load-more must still fetch page 1 and receive both final blocks.
      bloc.add(const InfiniteListMoreRequested());
      await bloc.stream.firstWhere(
        (InfiniteListState<AccountBlock> s) =>
            s.status == InfiniteListStatus.success && s.data!.length == 6,
      );
      expect(bloc.state.data!.length, 6);
    });

    test('StakesBloc and FusedPlasmaBloc ignore stale load-more totals after '
        'refresh', () async {
      final _MockStakeApi mockStakeApi = _MockStakeApi();
      when(() => mockEmbeddedApi.stake).thenReturn(mockStakeApi);
      final Address addr = Address.parse(selfAddress);

      StakeEntry stakeEntry(int idx) => StakeEntry.fromJson(<String, dynamic>{
        'amount': '100000000',
        'weightedAmount': '100000000',
        'startTimestamp': 1700000000 + idx,
        'expirationTimestamp': 1702592000 + idx,
        'address': selfAddress,
        'id': Hash.digest(Uint8List.fromList(<int>[idx, 1, 2])).toString(),
      });

      Completer<StakeList>? staleStakePage1;
      int stakePage0Calls = 0;
      when(
        () => mockStakeApi.getEntriesByAddress(
          any(),
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((Invocation inv) {
        final int page = inv.namedArguments[#pageIndex] as int;
        if (page == 0) {
          stakePage0Calls += 1;
          return Future<StakeList>.value(
            StakeList(
              totalAmount: BigInt.from(stakePage0Calls == 1 ? 100 : 80),
              totalWeightedAmount: BigInt.from(100),
              count: 2,
              list: <StakeEntry>[stakeEntry(1)],
            ),
          );
        }
        return staleStakePage1!.future;
      });

      final StakesBloc stakesBloc = StakesBloc(zenon: mockZenon, pageSize: 1);
      addTearDown(stakesBloc.close);

      stakesBloc.add(InfiniteListRequested(address: addr));
      await stakesBloc.stream.firstWhere(
        (InfiniteListState<StakeEntry> s) =>
            s.status == InfiniteListStatus.success,
      );
      expect(stakesBloc.totalStakedAmount, BigInt.from(100));

      staleStakePage1 = Completer<StakeList>();
      stakesBloc.add(InfiniteListMoreRequested(address: addr));
      await Future<void>.delayed(Duration.zero);

      stakesBloc.add(InfiniteListRefreshRequested(address: addr));
      await stakesBloc.stream.firstWhere(
        (InfiniteListState<StakeEntry> s) =>
            s.status == InfiniteListStatus.success &&
            stakesBloc.totalStakedAmount == BigInt.from(80),
      );

      staleStakePage1.complete(
        StakeList(
          totalAmount: BigInt.from(100),
          totalWeightedAmount: BigInt.from(100),
          count: 2,
          list: <StakeEntry>[stakeEntry(2)],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stakesBloc.totalStakedAmount, BigInt.from(80));

      // Same check for FusedPlasmaBloc totalFusedQsr.
      Map<String, dynamic> fusionEntryJson(int idx) => <String, dynamic>{
        'qsrAmount': '1000000000',
        'beneficiary': selfAddress,
        'expirationHeight': 100 + idx,
        'id': Hash.digest(Uint8List.fromList(<int>[idx, 9, 8])).toString(),
      };
      final Momentum momentum = Momentum.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': 50,
        'timestamp': 1700000000,
        'data': '',
        'content': const <dynamic>[],
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'producer': selfAddress,
      });
      when(
        () => mockLedgerApi.getFrontierMomentum(),
      ).thenAnswer((_) async => momentum);

      Completer<FusionEntryList>? stalePlasmaPage1;
      int plasmaPage0Calls = 0;
      when(
        () => mockPlasmaApi.getEntriesByAddress(
          any(),
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((Invocation inv) {
        final int page = inv.namedArguments[#pageIndex] as int;
        if (page == 0) {
          plasmaPage0Calls += 1;
          return Future<FusionEntryList>.value(
            FusionEntryList.fromJson(<String, dynamic>{
              'qsrAmount': plasmaPage0Calls == 1 ? '100' : '80',
              'count': 2,
              'list': <Map<String, dynamic>>[fusionEntryJson(1)],
            }),
          );
        }
        return stalePlasmaPage1!.future;
      });

      final FusedPlasmaBloc plasmaBloc = FusedPlasmaBloc(
        zenon: mockZenon,
        pageSize: 1,
      );
      addTearDown(plasmaBloc.close);

      plasmaBloc.add(InfiniteListRequested(address: addr));
      await plasmaBloc.stream.firstWhere(
        (InfiniteListState<FusionEntryWrapper> s) =>
            s.status == InfiniteListStatus.success,
      );
      expect(plasmaBloc.totalFusedQsr, BigInt.from(100));

      stalePlasmaPage1 = Completer<FusionEntryList>();
      plasmaBloc.add(InfiniteListMoreRequested(address: addr));
      await Future<void>.delayed(Duration.zero);

      plasmaBloc.add(InfiniteListRefreshRequested(address: addr));
      await plasmaBloc.stream.firstWhere(
        (InfiniteListState<FusionEntryWrapper> s) =>
            s.status == InfiniteListStatus.success &&
            plasmaBloc.totalFusedQsr == BigInt.from(80),
      );

      stalePlasmaPage1.complete(
        FusionEntryList.fromJson(<String, dynamic>{
          'qsrAmount': '100',
          'count': 2,
          'list': <Map<String, dynamic>>[fusionEntryJson(2)],
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(plasmaBloc.totalFusedQsr, BigInt.from(80));
    });

    testWidgets(
      'ProjectDetailsScreen keeps Projects back button and Retry on failure',
      (WidgetTester tester) async {
        registerFallbackValue(RefreshProjectRequested(projectId: emptyHash));
        final _MockRefreshProjectBloc refreshBloc = _MockRefreshProjectBloc();
        final Hash projectId = Hash.digest(Uint8List.fromList(<int>[1, 2, 3]));
        final Project project = Project.fromJson(<String, dynamic>{
          'id': projectId.toString(),
          'name': 'Demo Project',
          'owner': selfAddress,
          'description': 'Desc',
          'url': 'https://zenon.network',
          'znnFundsNeeded': '100000000',
          'qsrFundsNeeded': '100000000',
          'creationTimestamp': 1700000000,
          'lastUpdateTimestamp': 1700000000,
          'status': 0,
          'phaseIds': const <String>[],
          'votes': <String, dynamic>{
            'id': emptyHash.toString(),
            'total': 0,
            'yes': 0,
            'no': 0,
          },
          'phases': const <dynamic>[],
        });

        whenListen<RefreshProjectState>(
          refreshBloc,
          const Stream<RefreshProjectState>.empty(),
          initialState: RefreshProjectFailure(
            exception: SyriusException('network error'),
          ),
        );
        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
        when(
          () => notificationsBloc.state,
        ).thenReturn(const NotificationsState());
        when(
          () => notificationsBloc.stream,
        ).thenAnswer((_) => const Stream<NotificationsState>.empty());
        if (app.sl.isRegistered<NotificationsBloc>()) {
          await app.sl.unregister<NotificationsBloc>();
        }
        app.sl.registerSingleton<NotificationsBloc>(notificationsBloc);

        final Zenon? prevZenon = app.zenon;
        app.zenon = null;
        addTearDown(() => app.zenon = prevZenon);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: TextButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => ProjectDetailsScreen(
                            project: project,
                            pillarInfo: null,
                            onStepperNotificationSeeMorePressed: () {},
                            refreshProjectBloc: refreshBloc,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Project'),
                  ),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Open Project'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Projects'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pump();
        verify(
          () => refreshBloc.add(
            any(
              that: isA<RefreshProjectRequested>().having(
                (RefreshProjectRequested e) => e.projectId,
                'projectId',
                projectId,
              ),
            ),
          ),
        ).called(1);

        await tester.tap(find.text('Projects'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Open Project'), findsOneWidget);
      },
    );
  });
}
