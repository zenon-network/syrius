import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/notifiers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockNotificationsBloc
    extends MockBloc<NotificationsEvent, NotificationsState>
    implements NotificationsBloc {}

class _FakeWalletFile extends Fake implements WalletFile {
  _FakeWalletFile({required this.isHardwareWallet});

  @override
  final bool isHardwareWallet;

  @override
  bool get isClosed => false;
}

class _FakeMobileAuthService implements MobileAuthService {
  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async => const BiometricAuthCancelled();

  @override
  Future<void> clearStoredCredential() async {}

  @override
  Future<void> disableBiometricUnlock() async {}

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async => true;

  @override
  Future<bool> isBiometricAvailable() async => false;

  @override
  Future<bool> isBiometricUnlockEnabled() async => false;
}

void main() {
  const String primaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';

  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late WalletFile? previousWalletFile;
  late SharedPrefsService? previousSharedPrefs;
  late _FakeSharedPrefsService fakePrefs;
  late _MockMultipleBalanceBloc balanceBloc;
  late _MockPendingTransactionsBloc pendingBloc;

  setUp(() async {
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.of(kDefaultAddressList);
    previousWalletFile = kWalletFile;
    previousSharedPrefs = sharedPrefsService;

    fakePrefs = _FakeSharedPrefsService();
    sharedPrefsService = fakePrefs;
    kSelectedAddress = primaryAddress;
    kDefaultAddressList = <String?>[primaryAddress];
    kWalletFile = _FakeWalletFile(isHardwareWallet: false);

    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
    sl.registerSingleton<PlatformCapabilities>(
      const RuntimePlatformCapabilities.ios(),
    );

    balanceBloc = _MockMultipleBalanceBloc();
    pendingBloc = _MockPendingTransactionsBloc();
    when(() => balanceBloc.state).thenReturn(
      MultipleBalanceState(
        status: MultipleBalanceStatus.success,
        data: <String, AccountInfo>{
          primaryAddress: AccountInfo(
            address: primaryAddress,
            blockCount: 2,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(2500000000),
              ),
              BalanceInfoListItem(token: kQsrCoin, balance: BigInt.zero),
            ],
          ),
        },
      ),
    );
    when(
      () => balanceBloc.stream,
    ).thenAnswer((_) => const Stream<MultipleBalanceState>.empty());
    when(() => pendingBloc.state).thenReturn(
      const InfiniteListState<AccountBlock>(status: InfiniteListStatus.initial),
    );
    when(
      () => pendingBloc.stream,
    ).thenAnswer((_) => const Stream<InfiniteListState<AccountBlock>>.empty());
  });

  tearDown(() async {
    await balanceBloc.close();
    await pendingBloc.close();
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kWalletFile = previousWalletFile;
    sharedPrefsService = previousSharedPrefs;
    if (sl.isRegistered<PlatformCapabilities>()) {
      await sl.unregister<PlatformCapabilities>();
    }
  });

  Widget wrapMobileView(Widget child, {SendTransactionBloc? sendBloc}) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<AppUiPreferencesNotifier>(
          create: (_) => AppUiPreferencesNotifier(),
        ),
        ChangeNotifierProvider<SelectedAddressNotifier>(
          create: (_) => SelectedAddressNotifier(),
        ),
        ChangeNotifierProvider<AppThemeNotifier>(
          create: (_) => AppThemeNotifier(),
        ),
      ],
      child: MultiBlocProvider(
        providers: <SingleChildWidget>[
          BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
          BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
          if (sendBloc != null)
            BlocProvider<SendTransactionBloc>.value(value: sendBloc),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
  }

  group('MobileWalletTab progressive backup nudges at 390x844', () {
    testWidgets(
      'renders critical funded backup banner at index 0 above Hero Banner '
      'with zero overflow, snoozes to gentle for 24h without marking backed '
      'up, and re-escalates after 24h',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        DateTime clock = DateTime.utc(2026, 11, 29, 10);
        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => '/wallets/funded_unbacked',
          now: () => clock,
        );
        await store.markCreatedUnbacked(createdAt: clock);

        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => false,
          now: () => clock,
        );
        addTearDown(backupCubit.close);

        bool backupPressed = false;
        await tester.pumpWidget(
          wrapMobileView(
            MobileWalletTab(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              onSendPressed: () {},
              onReceivePressed: () {},
              onScanQrPressed: () {},
              onPlasmaPressed: () {},
              onRefreshRequested: () async {},
              onBackUpPressed: () => backupPressed = true,
              backupStatusCubit: backupCubit,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Critical banner MUST render at index 0 of the ListView (above Hero
        // Banner and every other card/alert).
        final ListView listView = tester.widget<ListView>(
          find.byKey(const Key('mobile_wallet_tab_list_view')),
        );
        final SliverChildListDelegate delegate =
            listView.childrenDelegate as SliverChildListDelegate;
        expect(
          delegate.children.first.key,
          const Key('mobile_wallet_critical_backup_banner'),
        );

        final Offset bannerTop = tester.getTopLeft(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
        );
        final Offset heroTop = tester.getTopLeft(find.byType(SyriusHeroBanner));
        expect(bannerTop.dy, lessThan(heroTop.dy));

        expect(
          find.text('Back up your recovery phrase to protect your funds'),
          findsOneWidget,
        );

        // Primary CTA invokes backup callback.
        await tester.tap(
          find.byKey(const Key('mobile_wallet_backup_now_button')),
        );
        await tester.pump();
        expect(backupPressed, isTrue);

        // Snooze ("Later (24h)") transitions to gentle card without marking
        // backed up.
        await tester.tap(
          find.byKey(const Key('mobile_wallet_backup_snooze_button')),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(backupCubit.state.isBackedUp, isFalse);
        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('mobile_wallet_gentle_backup_banner')),
          findsOneWidget,
        );
        expect(find.text('Backup recommended · Takes 60s'), findsOneWidget);

        // Advance clock past 24h -> escalates back to critical banner at
        // index 0.
        clock = clock.add(const Duration(hours: 25));
        backupCubit.refresh();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsOneWidget,
        );

        // Marking backed up removes all backup banners cleanly.
        await backupCubit.markBackedUp();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_wallet_critical_backup_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('mobile_wallet_gentle_backup_banner')),
          findsNothing,
        );
      },
    );
  });

  group('MobileReceiveSheet first-receive non-blocking tip', () {
    testWidgets(
      'shows tip once on unbacked wallet without blocking Copy/Share and '
      'hides on subsequent opens',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => '/wallets/receive_unbacked',
        );
        await store.markCreatedUnbacked();

        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          isHardwareWalletProvider: () => false,
        );
        addTearDown(backupCubit.close);

        String? sharedAddress;
        bool backUpTapped = false;

        await tester.pumpWidget(
          wrapMobileView(
            Builder(
              builder: (BuildContext context) {
                return ElevatedButton(
                  key: const Key('open_receive_sheet_btn'),
                  onPressed: () {
                    unawaited(
                      showMobileReceiveSheet(
                        context: context,
                        address: primaryAddress,
                        addressLabel: 'Address 1',
                        backupStatusCubit: backupCubit,
                        onShareText: (String text) async =>
                            sharedAddress = text,
                        onBackUpPressed: () => backUpTapped = true,
                      ),
                    );
                  },
                  child: const Text('Open Receive'),
                );
              },
            ),
          ),
        );

        // First open: shows tip banner AND Share works unblocked.
        await tester.tap(find.byKey(const Key('open_receive_sheet_btn')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('mobile_receive_backup_tip_banner')),
          findsOneWidget,
        );
        expect(store.read()!.firstReceivePromptShown, isTrue);

        // Share button is immediately clickable (never blocked by the tip).
        final Finder shareBtn = find.byKey(
          const Key('mobile_receive_share_button'),
        );
        await tester.ensureVisible(shareBtn);
        await tester.tap(shareBtn);
        await tester.pumpAndSettle();
        expect(sharedAddress, primaryAddress);

        // Tapping "Back Up Now" pops the sheet and invokes callback.
        final Finder backUpBtn = find.byKey(
          const Key('mobile_receive_backup_now_button'),
        );
        await tester.ensureVisible(backUpBtn);
        await tester.tap(backUpBtn);
        await tester.pumpAndSettle();
        expect(backUpTapped, isTrue);

        // Second open: tip must NOT show again.
        await tester.tap(find.byKey(const Key('open_receive_sheet_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_receive_backup_tip_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'navigates cleanly to GuidedWalletBackupScreen via pushReplacement when '
      'onBackUpPressed is null in standalone modal sheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => '/wallets/receive_standalone_nav',
        );
        await store.markCreatedUnbacked();
        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          isHardwareWalletProvider: () => false,
        );
        addTearDown(backupCubit.close);

        await tester.pumpWidget(
          wrapMobileView(
            Builder(
              builder: (BuildContext context) {
                return ElevatedButton(
                  key: const Key('open_standalone_receive_btn'),
                  onPressed: () {
                    unawaited(
                      showMobileReceiveSheet(
                        context: context,
                        address: primaryAddress,
                        backupStatusCubit: backupCubit,
                      ),
                    );
                  },
                  child: const Text('Open Receive'),
                );
              },
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_standalone_receive_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_receive_backup_now_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('mobile_receive_backup_now_button')),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(MobileReceiveSheet), findsNothing);
        expect(find.byType(GuidedWalletBackupScreen), findsOneWidget);
      },
    );
  });

  group('MobileSettingsTab backup badge and re-auth gated export', () {
    testWidgets(
      'displays Not Backed Up -> Backed Up status badge and enforces fresh '
      're-auth on Export Encrypted Seed Vault',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => '/wallets/settings_unbacked',
        );
        await store.markCreatedUnbacked();
        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          isHardwareWalletProvider: () => false,
        );
        addTearDown(backupCubit.close);

        String? reauthSeedToReturn;
        int reauthCalls = 0;

        await tester.pumpWidget(
          wrapMobileView(
            MobileSettingsTab(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              onChangeAutoLockTime: () async {},
              mobileAuthService: _FakeMobileAuthService(),
              mobilePrivacyScreenService: MobilePrivacyScreenService(
                capabilities: const RuntimePlatformCapabilities.ios(),
                applyNativeFlag: ({required bool enabled}) async {},
              ),
              backupStatusCubit: backupCubit,
              authenticateAndLoadMnemonic: (_) async {
                reauthCalls += 1;
                return reauthSeedToReturn;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Shows Not Backed Up amber pill badge.
        final Finder listScrollable = find.byType(Scrollable).first;
        final Finder badgeFinder = find.byKey(
          const Key('mobile_settings_backup_status_badge'),
        );
        await tester.scrollUntilVisible(
          badgeFinder,
          200,
          scrollable: listScrollable,
        );
        expect(find.text('Not Backed Up'), findsOneWidget);

        // Scroll to Export Encrypted Seed Vault tile.
        final Finder exportTile = find.byKey(
          const Key('mobile_settings_export_seed_vault_tile'),
        );
        await tester.scrollUntilVisible(
          exportTile,
          200,
          scrollable: listScrollable,
        );

        // Denied re-auth must NOT push ExportWalletInfoScreen.
        await tester.tap(exportTile);
        await tester.pumpAndSettle();
        expect(reauthCalls, 1);
        expect(find.byType(ExportWalletInfoScreen), findsNothing);

        // Approved re-auth pushes ExportWalletInfoScreen.
        reauthSeedToReturn = 'alpha bravo charlie';
        await tester.tap(exportTile);
        await tester.pumpAndSettle();
        expect(reauthCalls, 2);
        expect(find.byType(ExportWalletInfoScreen), findsOneWidget);

        // Pop back and mark backed up -> badge switches to Backed Up.
        Navigator.of(tester.element(find.byType(ExportWalletInfoScreen))).pop();
        await tester.pumpAndSettle();
        await backupCubit.markBackedUp();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          badgeFinder,
          -200,
          scrollable: listScrollable,
        );
        expect(find.text('Backed Up'), findsOneWidget);
      },
    );
  });

  group('MobileSendScreen restrained haptic feedback', () {
    testWidgets(
      'triggers mediumImpact on tx sent and heavyImpact on tx failure',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<String> haptics = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall call,
            ) async {
              if (call.method == 'HapticFeedback.vibrate') {
                haptics.add(call.arguments?.toString() ?? 'default');
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
        when(
          () => notificationsBloc.addNotification(any()),
        ).thenAnswer((_) async {});
        when(
          () => notificationsBloc.addErrorNotification(any(), any()),
        ).thenAnswer((_) async {});
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(notificationsBloc);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
          await notificationsBloc.close();
        });

        final StreamController<SendTransactionState> controller =
            StreamController<SendTransactionState>.broadcast();
        addTearDown(controller.close);
        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        addTearDown(sendBloc.close);
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        when(() => sendBloc.stream).thenAnswer((_) => controller.stream);

        await tester.pumpWidget(
          wrapMobileView(
            MobileSendScreen(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
            ),
            sendBloc: sendBloc,
          ),
        );
        await tester.pumpAndSettle();

        controller.add(
          SendTransactionState(
            status: SendTransactionStatus.failure,
            error: FailureException(message: 'Insufficient plasma'),
          ),
        );
        await tester.pump();
        expect(haptics, contains('HapticFeedbackType.heavyImpact'));

        controller.add(
          const SendTransactionState(status: SendTransactionStatus.success),
        );
        await tester.pump();
        expect(haptics, contains('HapticFeedbackType.mediumImpact'));
      },
    );
  });
}
