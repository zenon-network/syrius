import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:layout/layout.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_theme_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/pair.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _FakeAddress extends Fake implements Address {}

void main() {
  initHydratedStorage();

  const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';

  late _MockZenon mockZenon;
  late _MockWsClient mockWsClient;
  late _MockLedgerApi mockLedgerApi;
  late _MockStatsApi mockStatsApi;
  late _MockSharedPrefsService mockPrefs;

  late Map<String, Object?> prefsStore;
  late Zenon? previousZenon;
  late SharedPrefsService? previousPrefs;
  late String? previousSelectedAddress;
  late List<String?> previousAddressList;
  late Map<String, String> previousAddressLabels;
  late String? previousCurrentNode;
  late String? previousWalletPath;
  late Directory previousWalletDirectory;
  late double? previousAutoEraseLimit;
  late bool? previousAutoEraseEnabled;
  late int? previousAutoLockMinutes;
  late bool previousWalletInitCompleted;

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
  });

  setUp(() {
    prefsStore = <String, Object?>{};
    mockZenon = _MockZenon();
    mockWsClient = _MockWsClient();
    mockLedgerApi = _MockLedgerApi();
    mockStatsApi = _MockStatsApi();
    mockPrefs = _MockSharedPrefsService();

    when(() => mockZenon.wsClient).thenReturn(mockWsClient);
    when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
    when(() => mockZenon.stats).thenReturn(mockStatsApi);
    when(() => mockWsClient.stop()).thenReturn(null);
    when(
      () => mockWsClient.restartedStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
    when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer(
      (_) async => AccountInfo(
        address: selfAddress,
        blockCount: 4,
        balanceInfoList: const <BalanceInfoListItem>[],
      ),
    );
    when(
      () => mockLedgerApi.getAccountBlocksByHeight(any(), any(), any()),
    ).thenAnswer(
      (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
    );
    when(() => mockLedgerApi.getFrontierMomentum()).thenAnswer(
      (_) async => Momentum.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'hash': emptyHash.toString(),
        'previousHash': emptyHash.toString(),
        'height': 100,
        'timestamp': 1700000000,
        'data': '',
        'content': const <dynamic>[],
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'producer': selfAddress,
      }),
    );
    when(() => mockStatsApi.networkInfo()).thenAnswer(
      (_) async => NetworkInfo.fromJson(const <String, dynamic>{
        'numPeers': 5,
        'self': <String, dynamic>{'publicKey': 'pk', 'ip': '127.0.0.1'},
        'peers': <dynamic>[],
      }),
    );
    when(() => mockStatsApi.processInfo()).thenAnswer(
      (_) async => ProcessInfo.fromJson(const <String, dynamic>{
        'version': 'v0.0.8',
        'commit': 'abcdef12',
      }),
    );
    when(() => mockStatsApi.osInfo()).thenAnswer(
      (_) async => OsInfo.fromJson(const <String, dynamic>{
        'os': 'macos',
        'platform': 'darwin',
        'platformFamily': 'darwin',
        'platformVersion': '15.0',
        'kernelVersion': '25.0',
        'memoryTotal': 16000000000,
        'memoryFree': 8000000000,
        'numCPU': 8,
        'numGoroutine': 20,
      }),
    );
    when(
      () => mockPrefs.get(any(), defaultValue: any(named: 'defaultValue')),
    ).thenAnswer((Invocation inv) {
      final String key = inv.positionalArguments.first as String;
      if (prefsStore.containsKey(key) && prefsStore[key] != null) {
        return prefsStore[key];
      }
      return inv.namedArguments[#defaultValue];
    });
    when(() => mockPrefs.put(any(), any<dynamic>())).thenAnswer((
      Invocation inv,
    ) async {
      final String key = inv.positionalArguments[0] as String;
      prefsStore[key] = inv.positionalArguments[1];
    });

    previousZenon = app.zenon;
    previousPrefs = app.sharedPrefsService;
    previousSelectedAddress = kSelectedAddress;
    previousAddressList = List<String?>.from(kDefaultAddressList);
    previousAddressLabels = Map<String, String>.from(kAddressLabelMap);
    previousCurrentNode = kCurrentNode;
    previousWalletPath = kWalletPath;
    previousWalletDirectory = znnDefaultWalletDirectory;
    previousAutoEraseLimit = kAutoEraseWalletLimit;
    previousAutoEraseEnabled = kAutoEraseWalletEnabled;
    previousAutoLockMinutes = kAutoLockWalletMinutes;
    previousWalletInitCompleted = kWalletInitCompleted;

    app.zenon = mockZenon;
    app.sharedPrefsService = mockPrefs;
    kSelectedAddress = selfAddress;
    kDefaultAddressList = <String?>[selfAddress];
    kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};
    kCurrentNode = kEmbeddedNode;
    kAutoEraseWalletLimit = 3.0;
    kAutoEraseWalletEnabled = true;
    kAutoLockWalletMinutes = 15;
    kWalletInitCompleted = true;
  });

  tearDown(() {
    app.zenon = previousZenon;
    app.sharedPrefsService = previousPrefs;
    kSelectedAddress = previousSelectedAddress;
    kDefaultAddressList = previousAddressList;
    kAddressLabelMap = previousAddressLabels;
    kCurrentNode = previousCurrentNode;
    kWalletPath = previousWalletPath;
    znnDefaultWalletDirectory = previousWalletDirectory;
    kAutoEraseWalletLimit = previousAutoEraseLimit;
    kAutoEraseWalletEnabled = previousAutoEraseEnabled;
    kAutoLockWalletMinutes = previousAutoLockMinutes;
    kWalletInitCompleted = previousWalletInitCompleted;
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    required Size viewportSize,
    ReleaseUpdateService? updateService,
    Map<String, WidgetBuilder>? routes,
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
    final ShellNavigationController shellNav = ShellNavigationController();
    final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
    final AppThemeNotifier themeNotifier = AppThemeNotifier();
    final TextScalingNotifier textScalingNotifier = TextScalingNotifier();
    final _MockNodeSyncStatusCubit syncCubit = _MockNodeSyncStatusCubit();
    final _MockMultipleBalanceBloc balanceBloc = _MockMultipleBalanceBloc();

    final SyncInfo synced = SyncInfo.fromJson(const <String, dynamic>{
      'state': 2,
      'currentHeight': 100,
      'targetHeight': 100,
    });
    when(() => syncCubit.state).thenReturn(
      NodeSyncStatusState(
        status: TimerStatus.success,
        data: Pair<SyncState, SyncInfo>(SyncState.syncDone, synced),
      ),
    );
    when(() => balanceBloc.state).thenReturn(const MultipleBalanceState());

    addTearDown(() {
      uiPrefs.dispose();
      shellNav.dispose();
      addrNotifier.dispose();
      themeNotifier.dispose();
      textScalingNotifier.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
            value: uiPrefs,
          ),
          Provider<ShellNavigationController>.value(value: shellNav),
          ChangeNotifierProvider<SelectedAddressNotifier>.value(
            value: addrNotifier,
          ),
          ChangeNotifierProvider<AppThemeNotifier>.value(value: themeNotifier),
          ChangeNotifierProvider<TextScalingNotifier>.value(
            value: textScalingNotifier,
          ),
          if (updateService != null)
            ChangeNotifierProvider<ReleaseUpdateService>.value(
              value: updateService,
            ),
          BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
          BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
        ],
        child: Layout(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routes: routes ?? const <String, WidgetBuilder>{},
            home: Scaffold(
              body: SettingsTabChild(
                () {},
                onStepperNotificationSeeMorePressed: () {},
                onNodeChangedCallback: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Settings Phase 4 fixes', () {
    testWidgets(
      'Security displays true legacy auto-erase (8) and auto-lock (20 min) '
      'values instead of misrepresenting them as nearest presets',
      (WidgetTester tester) async {
        kAutoEraseWalletLimit = 8.0;
        kAutoEraseWalletEnabled = true;
        kAutoLockWalletMinutes = 20;

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Security'));
        await tester.pumpAndSettle();

        expect(find.text('8'), findsOneWidget);
        expect(find.text('20 min'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Wallet Delete cache requires confirmation dialog and Modes wraps '
      'cleanly at narrow widths without overflow',
      (WidgetTester tester) async {
        await pumpSettings(tester, viewportSize: const Size(760, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pumpAndSettle();

        expect(find.text('Modes'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Delete').first);
        await tester.pumpAndSettle();

        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(find.textContaining('paired apps stay'), findsWidgets);
        expect(find.textContaining('close the application'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Still on Wallet settings after canceling.
        expect(find.text('Delete cache'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Node & About only report connected node version under Embedded node '
      'when connected to Embedded Node, and Embedded node update uses honest '
      'button labels',
      (WidgetTester tester) async {
        final ReleaseUpdateService updateService = ReleaseUpdateService(
          currentSyriusVersion: '0.2.5',
          currentEmbeddedNodeVersion: 'v0.0.8',
          fetcher: (String repo) async => ReleaseInfo(
            repo: repo,
            tagName: repo == ReleaseUpdateService.kSyriusRepo
                ? 'v0.3.0'
                : 'v0.0.10-alphanet',
            version: repo == ReleaseUpdateService.kSyriusRepo
                ? '0.3.0'
                : '0.0.10',
            htmlUrl: 'https://github.com/zenon-network/go-zenon/releases',
            isNewer: true,
          ),
        );
        await updateService.checkNow();
        addTearDown(updateService.dispose);

        // Connected to remote node: should NOT display remote v0.0.8 as
        // Embedded node version.
        kCurrentNode = 'wss://node.zenonhub.io:35998';
        when(
          () => mockPrefs.get(
            kSelectedNodeKey,
            defaultValue: any(named: 'defaultValue'),
          ),
        ).thenReturn('wss://node.zenonhub.io:35998');

        await pumpSettings(
          tester,
          viewportSize: const Size(1280, 900),
          updateService: updateService,
        );

        await tester.tap(find.text('Node'));
        await tester.pumpAndSettle();
        expect(find.text('v0.0.8'), findsNothing);
        expect(find.text('Open release page'), findsOneWidget);
        expect(find.text('Open data folder'), findsOneWidget);
        expect(find.text('Install, restart node'), findsNothing);
        expect(find.text('Install from file'), findsNothing);

        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();
        expect(find.text('v0.0.8'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M3: Removing an inactive wallet requires verifying the target wallet '
      'password before deleting from disk and cleaning up per-wallet state',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp('syrius_settings_m3_'),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'SpareWallet');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;
        final String failedAttemptsKey = unlockFailedAttemptsStorageKey(
          inactivePath,
        )!;
        prefsStore[failedAttemptsKey] = 2;

        final List<WalletFileMetadata> discovered = (await tester.runAsync(
          WalletUtils.discoverWallets,
        ))!;
        expect(discovered, hasLength(2));

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('SpareWallet').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('SpareWallet'), findsOneWidget);

        // Tap Remove on SpareWallet (second Remove button; sorted:
        // ActiveWallet, SpareWallet).
        await tester.tap(find.text('Remove').last);
        await tester.pumpAndSettle();

        // Must prompt for password via SyriusModalShell.
        expect(find.byType(TextField), findsOneWidget);

        // Enter wrong password -> rejected, file remains on disk.
        await tester.enterText(find.byType(TextField), 'WrongPass!');
        await tester.pump();
        await tester.tap(find.text('Remove wallet'));
        await tester.pump();
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (find.text('Incorrect password').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('Incorrect password'), findsOneWidget);
        expect(File(inactivePath).existsSync(), isTrue);

        // Enter target wallet's real password -> deletes file and cleans up
        // per-wallet failed attempt state.
        await tester.enterText(find.byType(TextField), 'SparePass456!');
        await tester.pump();
        await tester.tap(find.text('Remove wallet'));
        await tester.pump();
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (!File(inactivePath).existsSync() &&
              find.byType(SyriusModalShell).evaluate().isEmpty) {
            break;
          }
        }
        expect(File(inactivePath).existsSync(), isFalse);
        expect(File(activePath).existsSync(), isTrue);
        expect(prefsStore[failedAttemptsKey], isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M3/Rename: Renaming an inactive wallet enforces safe filename syntax '
      'and migrates its per-wallet failed unlock attempts counter',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp('syrius_settings_rename_'),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'OldSpare');
        final String renamedPath = p.join(tempDir.path, 'NewSpare');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;
        final String oldKey = unlockFailedAttemptsStorageKey(inactivePath)!;
        final String newKey = unlockFailedAttemptsStorageKey(renamedPath)!;
        prefsStore[oldKey] = 2;

        final List<WalletFileMetadata> discovered = (await tester.runAsync(
          WalletUtils.discoverWallets,
        ))!;
        expect(discovered, hasLength(2));

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('OldSpare').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('OldSpare'), findsOneWidget);

        await tester.tap(find.text('Rename').last);
        await tester.pumpAndSettle();

        // Hidden leading-dot filename rejected by WalletFile syntax rules.
        await tester.enterText(find.byType(TextField), '.hidden');
        await tester.pump();
        expect(find.textContaining('invalid characters'), findsOneWidget);

        // Valid rename migrates failed unlock attempts counter.
        await tester.enterText(find.byType(TextField), 'NewSpare');
        await tester.pump();
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (File(renamedPath).existsSync() &&
              find.byType(SyriusModalShell).evaluate().isEmpty) {
            break;
          }
        }
        expect(File(inactivePath).existsSync(), isFalse);
        expect(File(renamedPath).existsSync(), isTrue);
        expect(prefsStore[oldKey], isNull);
        expect(prefsStore[newKey], 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M3/Rename recovery: rolls back keystore and metadata on preference '
      'write failure and succeeds cleanly on retry',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () =>
              Directory.systemTemp.createTemp('syrius_settings_rename_retry_'),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'RetryOld');
        final String renamedPath = p.join(tempDir.path, 'RetryNew');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;

        final String oldKey = unlockFailedAttemptsStorageKey(inactivePath)!;
        final String newKey = unlockFailedAttemptsStorageKey(renamedPath)!;
        final String oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          inactivePath,
        )!;
        final String newUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          renamedPath,
        )!;
        prefsStore[oldKey] = 2;
        prefsStore[oldUnfinishedKey] = true;

        // Fail the first write to the new unfinished key, simulating a
        // mid-migration prefs write failure after File.rename succeeded.
        bool failUnfinishedWriteOnce = true;
        when(() => mockPrefs.put(any(), any())).thenAnswer((
          Invocation inv,
        ) async {
          final String key = inv.positionalArguments[0] as String;
          final Object? value = inv.positionalArguments[1];
          if (failUnfinishedWriteOnce && key == newUnfinishedKey) {
            failUnfinishedWriteOnce = false;
            throw StateError('transient prefs write error');
          }
          prefsStore[key] = value;
        });

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('RetryOld').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('RetryOld'), findsOneWidget);

        await tester.tap(find.text('Rename').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'RetryNew');
        await tester.pump();
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find
              .textContaining('transient prefs write error')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        // Keystore file and metadata must both be rolled back to RetryOld.
        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(File(inactivePath).existsSync(), isTrue);
        expect(File(renamedPath).existsSync(), isFalse);
        expect(prefsStore[oldKey], 2);
        expect(prefsStore[newKey], isNull);
        expect(prefsStore[oldUnfinishedKey], isTrue);
        expect(prefsStore[newUnfinishedKey], isNull);

        // Retrying Confirm now succeeds cleanly and closes the dialog.
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (File(renamedPath).existsSync() &&
              find.byType(SyriusModalShell).evaluate().isEmpty) {
            break;
          }
        }
        expect(File(inactivePath).existsSync(), isFalse);
        expect(File(renamedPath).existsSync(), isTrue);
        expect(prefsStore[oldKey], isNull);
        expect(prefsStore[newKey], 2);
        expect(prefsStore[oldUnfinishedKey], isNull);
        expect(prefsStore[newUnfinishedKey], isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M3/Rename no-replace rollback: preserves both keystores when a new '
      'file occupies the vacated path during a migration failure',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp(
            'syrius_settings_rename_noreplace_',
          ),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'VacatedSrc');
        final String renamedPath = p.join(tempDir.path, 'MovedDst');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;
        final String originalMovedBytes = File(inactivePath).readAsStringSync();

        final String oldKey = unlockFailedAttemptsStorageKey(inactivePath)!;
        final String newKey = unlockFailedAttemptsStorageKey(renamedPath)!;
        prefsStore[oldKey] = 2;

        // While preference writes are pending after File.rename(renamedPath),
        // another keystore appears at the vacated inactivePath, and migration
        // throws. Rollback MUST NOT overwrite the newly placed keystore.
        bool injectCollisionOnce = true;
        when(() => mockPrefs.put(any(), any())).thenAnswer((
          Invocation inv,
        ) async {
          final String key = inv.positionalArguments[0] as String;
          final Object? value = inv.positionalArguments[1];
          if (injectCollisionOnce && key == newKey) {
            injectCollisionOnce = false;
            File(inactivePath).writeAsStringSync('newly-restored-keystore');
            throw StateError('prefs write failed during collision');
          }
          prefsStore[key] = value;
        });

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('VacatedSrc').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('VacatedSrc'), findsOneWidget);

        await tester.tap(find.text('Rename').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'MovedDst');
        await tester.pump();
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find
              .textContaining('A wallet with that name already exists')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        // Both keystores are preserved intact without overwriting either!
        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(
          File(inactivePath).readAsStringSync(),
          'newly-restored-keystore',
        );
        expect(File(renamedPath).readAsStringSync(), originalMovedBytes);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M3/Rename incomplete rollback: retains original metadata snapshot and '
      'moved path across retry without losing failed attempt count',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp(
            'syrius_settings_rename_snapshot_',
          ),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'SnapOld');
        final String renamedPath = p.join(tempDir.path, 'SnapNew');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;

        final String oldKey = unlockFailedAttemptsStorageKey(inactivePath)!;
        final String newKey = unlockFailedAttemptsStorageKey(renamedPath)!;
        final String oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          inactivePath,
        )!;
        final String newUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          renamedPath,
        )!;
        prefsStore[oldKey] = 2;
        prefsStore[oldUnfinishedKey] = true;

        // Fail Phase 2 deletion of oldUnfinishedKey AND fail restoring oldKey
        // during rollback so metadata rollback is incomplete.
        bool failPhase2AndUndo = true;
        when(() => mockPrefs.put(any(), any())).thenAnswer((
          Invocation inv,
        ) async {
          final String key = inv.positionalArguments[0] as String;
          final Object? value = inv.positionalArguments[1];
          if (failPhase2AndUndo &&
              ((key == oldUnfinishedKey && value == null) ||
                  (key == oldKey && value == 2))) {
            throw StateError('incomplete metadata rollback');
          }
          prefsStore[key] = value;
        });

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('SnapOld').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('SnapOld'), findsOneWidget);

        await tester.tap(find.text('Rename').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'SnapNew');
        await tester.pump();
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find
              .textContaining('incomplete metadata rollback')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        // File stays at SnapNew (aligned with preserved destination count=2),
        // dialog stays open, and retry uses the original metadata snapshot.
        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(File(renamedPath).existsSync(), isTrue);
        expect(prefsStore[newKey], 2);

        // Storage recovers -> retry completes migration with zero data loss.
        failPhase2AndUndo = false;
        await tester.tap(find.text('Confirm'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.byType(SyriusModalShell).evaluate().isEmpty) {
            break;
          }
        }
        expect(File(inactivePath).existsSync(), isFalse);
        expect(File(renamedPath).existsSync(), isTrue);
        expect(prefsStore[oldKey], isNull);
        expect(prefsStore[newKey], 2);
        expect(prefsStore[oldUnfinishedKey], isNull);
        expect(prefsStore[newUnfinishedKey], isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'M5: Add a wallet tears down active wallet session and replaces root '
      'route with locked MainAppContainer beneath AccessWalletScreen',
      (WidgetTester tester) async {
        kWalletInitCompleted = true;

        await pumpSettings(
          tester,
          viewportSize: const Size(1280, 900),
          routes: <String, WidgetBuilder>{
            MainAppContainer.route: (_) =>
                const Scaffold(body: Text('LOCKED_MAIN_APP_STUB')),
            AccessWalletScreen.route: (BuildContext ctx) => Scaffold(
              body: Column(
                children: <Widget>[
                  const Text('ACCESS_WALLET_STUB'),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('BACK_FROM_ONBOARDING'),
                  ),
                ],
              ),
            ),
          },
        );

        await tester.tap(find.text('Wallet'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Add a wallet'));
        await tester.pumpAndSettle();

        expect(kWalletInitCompleted, isFalse);
        expect(find.text('ACCESS_WALLET_STUB'), findsOneWidget);
        verify(() => mockWsClient.stop()).called(1);

        // Navigating back from AccessWalletScreen lands on the fresh locked
        // MainAppContainer rather than the old unlocked Settings shell.
        await tester.tap(find.text('BACK_FROM_ONBOARDING'));
        await tester.pumpAndSettle();
        expect(find.text('LOCKED_MAIN_APP_STUB'), findsOneWidget);
        expect(find.text('Wallets on this computer'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phase 5 / Minor a: Renaming a default z1-named wallet prefills the '
      'full real file basename instead of the truncated z1 display name',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp('syrius_settings_z1rename_'),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        const String rawZ1Name = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String z1WalletPath = p.join(tempDir.path, rawZ1Name);
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            z1WalletPath,
            'SparePass456!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: rawZ1Name,
            },
          );
        });
        kWalletPath = activePath;

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        const String shortened = 'z1qqjn…sww7';
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text(shortened).evaluate().isNotEmpty) {
            break;
          }
        }
        // Row shows the shortened display name.
        expect(find.text(shortened), findsWidgets);

        await tester.tap(find.text('Rename').last);
        await tester.pumpAndSettle();

        // Dialog text field must be prefilled with the full basename, never
        // the truncated ellipsis display name.
        final TextField field = tester.widget<TextField>(
          find.byType(TextField),
        );
        expect(field.controller?.text, rawZ1Name);
        expect(field.controller?.text, isNot(contains('…')));

        // Confirming without edits leaves the original file untouched.
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(File(z1WalletPath).existsSync(), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phase 5 / Minor b: Case-only rename (main -> Main) is rejected when '
      'a distinct target file already exists instead of overwriting it',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp('syrius_settings_caserename_'),
        ))!;
        addTearDown(() async {
          debugWalletRenameIdenticalCheck = null;
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String lowerPath = p.join(tempDir.path, 'main');
        final String upperPath = p.join(tempDir.path, 'Main');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            lowerPath,
            'LowerPass1!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
          // On case-sensitive filesystems, create a real distinct `Main`
          // wallet; on case-insensitive hosts (e.g. macOS APFS), simulate
          // case-sensitive distinctness via debugWalletRenameIdenticalCheck.
          if (!File(upperPath).existsSync()) {
            await WalletFile.write(
              upperPath,
              'UpperPass2!',
              <int>[9, 10, 11, 12],
              metadata: <String, dynamic>{
                walletTypeKey: keyStoreWalletType,
                baseAddressKey: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
              },
            );
          } else {
            debugWalletRenameIdenticalCheck = (String a, String b) =>
                p.normalize(a) == p.normalize(b);
          }
        });
        kWalletPath = activePath;
        final String originalLowerContents = File(lowerPath).readAsStringSync();
        final String originalUpperContents = File(upperPath).readAsStringSync();

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('main').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('main'), findsOneWidget);

        // Open Rename for `main` (find the Rename button in the `main` row).
        final Finder mainRow = find.ancestor(
          of: find.text('main'),
          matching: find.byType(Row),
        );
        final Finder renameMain = find.descendant(
          of: mainRow,
          matching: find.text('Rename'),
        );
        await tester.tap(renameMain.first);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Main');
        await tester.pump();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();

        expect(
          find.text('A wallet with that name already exists'),
          findsOneWidget,
        );
        expect(find.byType(SyriusModalShell), findsOneWidget);
        expect(File(lowerPath).readAsStringSync(), originalLowerContents);
        expect(File(upperPath).readAsStringSync(), originalUpperContents);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phase 5 / Nit: Remove inactive wallet closes dialog after 3 wrong '
      'password guesses without deleting or incrementing unlock attempts',
      (WidgetTester tester) async {
        final Directory tempDir = (await tester.runAsync<Directory>(
          () => Directory.systemTemp.createTemp('syrius_settings_throttle_'),
        ))!;
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        znnDefaultWalletDirectory = tempDir;

        final String activePath = p.join(tempDir.path, 'ActiveWallet');
        final String inactivePath = p.join(tempDir.path, 'ProtectedSpare');
        await tester.runAsync(() async {
          await WalletFile.write(
            activePath,
            'ActivePass123!',
            <int>[1, 2, 3, 4],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: selfAddress,
            },
          );
          await WalletFile.write(
            inactivePath,
            'RealPass789!',
            <int>[5, 6, 7, 8],
            metadata: <String, dynamic>{
              walletTypeKey: keyStoreWalletType,
              baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            },
          );
        });
        kWalletPath = activePath;
        final String failedAttemptsKey =
            '${kNumUnlockFailedAttemptsKey}_${p.normalize(inactivePath)}';

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Wallet'));
        await tester.pump();
        await tester.tap(find.text('Wallets on this computer'));
        await tester.pump();
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.text('ProtectedSpare').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('ProtectedSpare'), findsOneWidget);

        await tester.tap(find.text('Remove').last);
        await tester.pumpAndSettle();

        // Attempts 1 and 2: show error and keep modal open.
        for (int attempt = 1; attempt <= 2; attempt++) {
          await tester.enterText(find.byType(TextField), 'Wrong$attempt!');
          await tester.pump();
          await tester.tap(find.text('Remove wallet'));
          await tester.pump();
          for (int i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump();
            if (find.text('Incorrect password').evaluate().isNotEmpty &&
                tester
                    .widget<TextField>(find.byType(TextField))
                    .controller!
                    .text
                    .isEmpty) {
              break;
            }
          }
          expect(find.text('Incorrect password'), findsOneWidget);
          expect(find.byType(SyriusModalShell), findsOneWidget);
          expect(File(inactivePath).existsSync(), isTrue);
        }

        // Attempt 3: modal closes safely, file stays intact, unlock counter
        // is untouched (never auto-erased via wrong remove-dialog guesses).
        await tester.enterText(find.byType(TextField), 'Wrong3!');
        await tester.pump();
        await tester.tap(find.text('Remove wallet'));
        await tester.pump();
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(SyriusModalShell).evaluate().isEmpty) {
            break;
          }
        }
        expect(find.byType(SyriusModalShell), findsNothing);
        expect(File(inactivePath).existsSync(), isTrue);
        expect(prefsStore[failedAttemptsKey], isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Node settings shows a single Embedded node row using production '
      'kDefaultNodes without a duplicate ws://127.0.0.1:35998 row',
      (WidgetTester tester) async {
        final List<String> savedCommunityNodes = List<String>.of(
          kDefaultCommunityNodes,
        );
        final List<String> savedDbNodes = List<String>.of(kDbNodes);
        addTearDown(() {
          kDefaultCommunityNodes = savedCommunityNodes;
          kDbNodes = savedDbNodes;
        });

        // Intentionally leave production kDefaultNodes untouched.
        kDefaultCommunityNodes = <String>[];
        kDbNodes = <String>[];
        kCurrentNode = kEmbeddedNode;

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Node'));
        await tester.pumpAndSettle();

        expect(kDefaultNodes, <String>[kEmbeddedNode]);
        expect(find.text(kLocalhostDefaultNodeUrl), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Node settings avoids duplicating URL text on remote/custom node rows',
      (WidgetTester tester) async {
        final List<String> savedCommunityNodes = List<String>.of(
          kDefaultCommunityNodes,
        );
        final List<String> savedDbNodes = List<String>.of(kDbNodes);
        addTearDown(() {
          kDefaultCommunityNodes = savedCommunityNodes;
          kDbNodes = savedDbNodes;
        });

        const String remoteNode = 'wss://node.zenonhub.io:35998';
        kDefaultCommunityNodes = <String>[remoteNode];
        kDbNodes = <String>[];
        kCurrentNode = kEmbeddedNode;

        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Node'));
        await tester.pumpAndSettle();

        // Remote URL node renders its URL once (not repeated as subtitle).
        expect(find.text(remoteNode), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phase 6 / Thread 6: Settings Apps hides unwired Web apps bridge card',
      (WidgetTester tester) async {
        await pumpSettings(tester, viewportSize: const Size(1280, 900));

        await tester.tap(find.text('Apps'));
        await tester.pumpAndSettle();

        expect(find.text('Web apps'), findsNothing);
        expect(find.textContaining('127.0.0.1:35996'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phase 6 / Thread 7: Node and About skip automatic GitHub release '
      'checks when opt-in is off, manual Check update works on demand, and '
      'Automatic update checks switch opts in cleanly',
      (WidgetTester tester) async {
        int fetchCalls = 0;
        final ReleaseUpdateService updateService = ReleaseUpdateService(
          currentSyriusVersion: '0.2.5',
          fetcher: (String repo) async {
            fetchCalls++;
            return ReleaseInfo(
              repo: repo,
              tagName: 'v0.3.0-alphanet',
              version: '0.3.0-alphanet',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases',
              isNewer: true,
            );
          },
        );
        addTearDown(updateService.dispose);

        await pumpSettings(
          tester,
          viewportSize: const Size(1280, 900),
          updateService: updateService,
        );

        // Fresh install default: autoCheckUpdates is false -> zero fetches.
        await tester.tap(find.text('Node'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();
        expect(fetchCalls, 0);

        // Manual Check update button still works on demand.
        await tester.tap(find.text('Check update'));
        await tester.pumpAndSettle();
        expect(fetchCalls, greaterThan(0));

        // Opt-in Automatic update checks switch starts OFF and toggles ON.
        final Finder switchFinder = find.descendant(
          of: find.ancestor(
            of: find.text('Automatic update checks'),
            matching: find.byType(SyriusCard),
          ),
          matching: find.byType(Switch),
        );
        expect(tester.widget<Switch>(switchFinder).value, isFalse);

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(switchFinder).value, isTrue);
        expect(prefsStore[kAutoCheckUpdatesKey], isTrue);

        // Toggle back OFF to cancel periodic timer cleanly.
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(switchFinder).value, isFalse);
        expect(prefsStore[kAutoCheckUpdatesKey], isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
