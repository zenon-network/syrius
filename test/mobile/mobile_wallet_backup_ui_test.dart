import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart'
    show PairingInfo, SessionData;
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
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

class _MockDelegationStatsBloc
    extends MockBloc<FetchEvent, FetchState<DelegationInfo>>
    implements DelegationStatsBloc {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _ThrowingPutSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  bool shouldThrow = true;

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (shouldThrow) {
      throw StateError('prefs write failed');
    }
    store[key] = value;
  }
}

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
  Future<void> clearStoredCredential({String? walletPath}) async {}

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

class _CountingBiometricAuthService extends _FakeMobileAuthService {
  int authCalls = 0;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> isBiometricUnlockEnabled() async => true;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    authCalls += 1;
    return const BiometricAuthSuccess('secret-pass');
  }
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

  Widget wrapMobileView(
    Widget child, {
    SendTransactionBloc? sendBloc,
    List<NavigatorObserver> navigatorObservers = const <NavigatorObserver>[],
  }) {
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
          navigatorObservers: navigatorObservers,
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

    testWidgets(
      'requires wallet password (no biometric bypass) for Seed Vault export '
      'once wallet is marked backed up',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => '/wallets/settings_backed_up',
        );
        await store.markBackedUp();
        final WalletBackupStatusCubit backupCubit = WalletBackupStatusCubit(
          store: store,
          isHardwareWalletProvider: () => false,
        );
        addTearDown(backupCubit.close);

        final _CountingBiometricAuthService bioAuth =
            _CountingBiometricAuthService();

        await tester.pumpWidget(
          wrapMobileView(
            MobileSettingsTab(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              onChangeAutoLockTime: () async {},
              mobileAuthService: bioAuth,
              mobilePrivacyScreenService: MobilePrivacyScreenService(
                capabilities: const RuntimePlatformCapabilities.ios(),
                applyNativeFlag: ({required bool enabled}) async {},
              ),
              backupStatusCubit: backupCubit,
              decryptWalletFile: (_, _) async =>
                  _FakeWalletFile(isHardwareWallet: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder listScrollable = find.byType(Scrollable).first;
        final Finder exportTile = find.byKey(
          const Key('mobile_settings_export_seed_vault_tile'),
        );
        await tester.scrollUntilVisible(
          exportTile,
          200,
          scrollable: listScrollable,
        );

        await tester.tap(exportTile);
        await tester.pumpAndSettle();

        // Must show password-only dialog with zero biometric prompt attempts.
        expect(bioAuth.authCalls, 0);
        expect(
          find.byKey(const Key('wallet_backup_reauth_password_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_backup_reauth_biometrics_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'clamps auto-lock 0 to mobile default (2 min), reverts Auto Receiver on '
      'save failure, and refreshes owning route BLoCs from Addresses sheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String secondaryAddress =
            'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';
        final int? previousAutoLock = kAutoLockWalletMinutes;
        final List<String?> previousAddresses = List<String?>.of(
          kDefaultAddressList,
        );
        addTearDown(() {
          kAutoLockWalletMinutes = previousAutoLock;
          kDefaultAddressList = previousAddresses;
        });

        kAutoLockWalletMinutes = 0;
        kDefaultAddressList = <String?>[primaryAddress, secondaryAddress];

        final _ThrowingPutSharedPrefsService throwingPrefs =
            _ThrowingPutSharedPrefsService()..store[kAutoReceiveKey] = true;
        sharedPrefsService = throwingPrefs;

        final _MockWeb3WalletService mockWeb3WalletService =
            _MockWeb3WalletService();
        when(
          () => mockWeb3WalletService.emitAddressChangeEvent(any()),
        ).thenAnswer((_) async {});
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(mockWeb3WalletService);
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
        });

        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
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

        final _MockDelegationStatsBloc delegationBloc =
            _MockDelegationStatsBloc();
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(
          () => delegationBloc.state,
        ).thenReturn(const FetchInitial<DelegationInfo>());
        whenListen(
          delegationBloc,
          const Stream<FetchState<DelegationInfo>>.empty(),
          initialState: const FetchInitial<DelegationInfo>(),
        );
        when(() => latestBloc.state).thenReturn(
          const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.initial,
          ),
        );
        whenListen(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: const InfiniteListState<AccountBlock>(
            status: InfiniteListStatus.initial,
          ),
        );
        addTearDown(() async {
          await delegationBloc.close();
          await latestBloc.close();
        });

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: <SingleChildWidget>[
              BlocProvider<DelegationStatsBloc>.value(value: delegationBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
            ],
            child: wrapMobileView(
              MobileSettingsTab(
                network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
                onChangeAutoLockTime: () async {},
                mobileAuthService: _FakeMobileAuthService(),
                mobilePrivacyScreenService: MobilePrivacyScreenService(
                  capabilities: const RuntimePlatformCapabilities.ios(),
                  applyNativeFlag: ({required bool enabled}) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder listScrollable = find.byType(Scrollable).first;

        // Auto-lock `0` (desktop "On close") clamps to mobile default 2 min.
        final Finder autoLockFinder = find.byKey(
          const Key('mobile_settings_auto_lock_control'),
        );
        await tester.scrollUntilVisible(
          autoLockFinder,
          200,
          scrollable: listScrollable,
        );
        final SyriusSegmentedControl<int> autoLockControl = tester
            .widget<SyriusSegmentedControl<int>>(autoLockFinder);
        expect(
          autoLockControl.selected,
          kMobileAutoLockWalletDefaultIntervalMinutes,
        );

        // Auto Receiver switch reverts to `true` when persistence throws.
        final Finder autoReceiveFinder = find.byKey(
          const Key('mobile_settings_auto_receive_switch'),
        );
        await tester.scrollUntilVisible(
          autoReceiveFinder,
          200,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(autoReceiveFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(autoReceiveFinder).value, isTrue);
        await tester.tap(autoReceiveFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(autoReceiveFinder).value, isTrue);

        // Selecting an address inside the bottom sheet refreshes owning route
        // BLoCs cleanly.
        throwingPrefs.shouldThrow = false;
        await tester.scrollUntilVisible(
          find.text('Addresses'),
          -200,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(find.text('Addresses'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Addresses'));
        await tester.pumpAndSettle();

        await tester.tap(find.text(secondaryAddress));
        await tester.pumpAndSettle();
        verify(
          () => delegationBloc.add(
            FetchRequestData(address: Address.parse(secondaryAddress)),
          ),
        ).called(1);
        verify(
          () => latestBloc.add(
            InfiniteListRefreshRequested(
              address: Address.parse(secondaryAddress),
            ),
          ),
        ).called(1);
      },
    );

    testWidgets(
      'MobileCreateWalletScreen renders iCloud exclusion and default public '
      'community node disclosures cleanly on 375x667',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileCreateWalletScreen(
              mobileAuthService: _FakeMobileAuthService(),
              capabilities: const RuntimePlatformCapabilities.ios(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final Finder card = find.byKey(
          const Key('mobile_create_disclosures_card'),
        );
        expect(card, findsOneWidget);
        expect(find.textContaining('iCloud or phone backups'), findsOneWidget);
        expect(find.textContaining('my.hc1node.com'), findsOneWidget);
        expect(find.textContaining('node.zenonhub.io'), findsOneWidget);
        expect(find.textContaining('node.atsocy.com'), findsOneWidget);
        expect(
          find.textContaining('Settings → Node Management'),
          findsOneWidget,
        );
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
          () => notificationsBloc.state,
        ).thenReturn(const NotificationsState());
        when(
          () => notificationsBloc.stream,
        ).thenAnswer((_) => const Stream<NotificationsState>.empty());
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

  group('Phase 2 cross-stream seams', () {
    test('WalletBackupSecurityHooks.fromPrivacyService propagates false when '
        'MobilePrivacyScreenService native secure capture fails', () async {
      final MobilePrivacyScreenService failingPrivacy =
          MobilePrivacyScreenService(
            capabilities: const RuntimePlatformCapabilities.ios(),
            applySecureCaptureProtection: ({required bool enabled}) async {
              throw PlatformException(
                code: 'CAPTURE_FAILED',
                message: 'native capture error',
              );
            },
          );
      final WalletBackupSecurityHooks hooks =
          WalletBackupSecurityHooks.fromPrivacyService(failingPrivacy);

      expect(await hooks.setSecureCaptureProtection(enabled: true), isFalse);
    });

    testWidgets(
      'MobileSettingsTab reverts privacy screen toggle and reports error when '
      'MobilePrivacyScreenService.setEnabled returns false',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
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

        final MobilePrivacyScreenService failingPrivacy =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.android(),
              prefsService: fakePrefs,
              applyNativeFlag: ({required bool enabled}) async {
                throw PlatformException(
                  code: 'FLAG_SECURE_FAILED',
                  message: 'native flag error',
                );
              },
            );

        await tester.pumpWidget(
          wrapMobileView(
            MobileSettingsTab(
              network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
              onChangeAutoLockTime: () async {},
              mobileAuthService: _FakeMobileAuthService(),
              mobilePrivacyScreenService: failingPrivacy,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder listScrollable = find.byType(Scrollable).first;
        final Finder privacySwitch = find.byKey(
          const Key('mobile_settings_privacy_switch'),
        );
        await tester.scrollUntilVisible(
          privacySwitch,
          200,
          scrollable: listScrollable,
        );
        expect(tester.widget<SwitchListTile>(privacySwitch).value, isTrue);

        await tester.tap(privacySwitch);
        await tester.pumpAndSettle();

        // Native failure returned false -> UI reverted to true and notified.
        expect(tester.widget<SwitchListTile>(privacySwitch).value, isTrue);
        verify(
          () => notificationsBloc.addErrorNotification(any(), any()),
        ).called(1);
      },
    );

    testWidgets('MobileSendScreen and MobileWalletConnectScreen push '
        'MobileQrScannerScreen with caller-scoped allowedTypes', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final List<Route<dynamic>> pushedRoutes = <Route<dynamic>>[];
      final _RecordingNavigatorObserver observer = _RecordingNavigatorObserver(
        pushedRoutes,
      );

      // 1. MobileSendScreen -> MobileQrPayloadType.payment only.
      final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
      addTearDown(sendBloc.close);
      when(() => sendBloc.state).thenReturn(const SendTransactionState());
      when(
        () => sendBloc.stream,
      ).thenAnswer((_) => const Stream<SendTransactionState>.empty());

      await tester.pumpWidget(
        wrapMobileView(
          MobileSendScreen(
            network: WalletNetwork.zenon(rpcUrl: 'wss://node.example'),
          ),
          sendBloc: sendBloc,
          navigatorObservers: <NavigatorObserver>[observer],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.qr_code_scanner_rounded).first);
      await tester.pump();
      final Route<dynamic> sendRoute = pushedRoutes.last;
      expect(sendRoute, isA<MaterialPageRoute<MobileQrScanResult>>());
      final Widget sendScannerWidget =
          (sendRoute as MaterialPageRoute<MobileQrScanResult>).builder(
            tester.element(find.byType(MobileSendScreen)),
          );
      expect(
        (sendScannerWidget as MobileQrScannerScreen).allowedTypes,
        <MobileQrPayloadType>{MobileQrPayloadType.payment},
      );

      // 2. MobileWalletConnectScreen -> MobileQrPayloadType.walletConnect.
      pushedRoutes.clear();
      final _MockWeb3WalletService wcService = _MockWeb3WalletService();
      final ValueNotifier<List<SessionData>> sessionsNotifier =
          ValueNotifier<List<SessionData>>(<SessionData>[]);
      final ValueNotifier<List<PairingInfo>> pairingsNotifier =
          ValueNotifier<List<PairingInfo>>(<PairingInfo>[]);
      addTearDown(sessionsNotifier.dispose);
      addTearDown(pairingsNotifier.dispose);
      when(() => wcService.sessions).thenReturn(sessionsNotifier);
      when(() => wcService.pairings).thenReturn(pairingsNotifier);
      when(wcService.getActiveSessions).thenReturn(<String, SessionData>{});

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: <NavigatorObserver>[observer],
          home: MobileWalletConnectScreen(web3WalletService: wcService),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.qr_code_scanner_rounded).first);
      await tester.pump();
      final Route<dynamic> wcRoute = pushedRoutes.last;
      expect(wcRoute, isA<MaterialPageRoute<MobileQrScanResult>>());
      final Widget wcScannerWidget =
          (wcRoute as MaterialPageRoute<MobileQrScanResult>).builder(
            tester.element(find.byType(MobileWalletConnectScreen)),
          );
      expect(
        (wcScannerWidget as MobileQrScannerScreen).allowedTypes,
        <MobileQrPayloadType>{MobileQrPayloadType.walletConnect},
      );
    });
  });
}

class _RecordingNavigatorObserver extends NavigatorObserver {
  _RecordingNavigatorObserver(this.pushedRoutes);

  final List<Route<dynamic>> pushedRoutes;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRoutes.add(route);
    super.didPush(route, previousRoute);
  }
}
