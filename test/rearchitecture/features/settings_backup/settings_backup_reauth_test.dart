import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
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
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockStorage extends Mock implements Storage {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockStatsApi extends Mock implements StatsApi {}

class _MockNodeSyncStatusCubit extends MockCubit<NodeSyncStatusState>
    implements NodeSyncStatusCubit {}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _FakeAddress extends Fake implements Address {}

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

class _FakeKeyStore extends Fake implements KeyStore {
  _FakeKeyStore(this.mnemonic);

  @override
  final String? mnemonic;
}

class _FakeWalletFile extends Fake implements WalletFile {
  _FakeWalletFile({
    required this.isHardwareWallet,
    this.mnemonic = 'alpha bravo charlie',
  });

  @override
  final bool isHardwareWallet;

  final String mnemonic;
  int accessCount = 0;
  bool closed = false;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) async {
    accessCount += 1;
    return await accessSection(_FakeKeyStore(mnemonic));
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  group('SettingsBackupCubit fresh re-authentication gate', () {
    late WalletFile? previousWalletFile;

    setUp(() {
      previousWalletFile = kWalletFile;
      kWalletFile = null;
    });

    tearDown(() {
      kWalletFile = previousWalletFile;
    });

    test(
      'preserves locked_wallet_blocks_sensitive_ops invariant: locked wallet '
      'never calls reauthenticate or loads seed',
      () async {
        bool reauthCalled = false;
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          reauthenticate: () async {
            reauthCalled = true;
            return true;
          },
        );
        addTearDown(cubit.close);

        expect(cubit.state, const SettingsBackupIdle(canBackup: false));
        await cubit.requestBackupSeed();
        expect(reauthCalled, isFalse);
        expect(cubit.state, const SettingsBackupIdle(canBackup: false));
      },
    );

    test('preserves hardware wallet block: hardware wallet never calls '
        'reauthenticate or loads seed', () async {
      bool reauthCalled = false;
      final _FakeWalletFile hwWallet = _FakeWalletFile(isHardwareWallet: true);
      final SettingsBackupCubit cubit = SettingsBackupCubit(
        walletFile: hwWallet,
        reauthenticate: () async {
          reauthCalled = true;
          return true;
        },
      );
      addTearDown(cubit.close);

      expect(cubit.state, const SettingsBackupIdle(canBackup: false));
      await cubit.requestBackupSeed();
      expect(reauthCalled, isFalse);
      expect(hwWallet.accessCount, 0);
    });

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'blocks seed access when reauthenticate callback returns false',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(isHardwareWallet: false),
        reauthenticate: () async => false,
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => const <SettingsBackupState>[],
    );

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'loads seed when reauthenticate callback returns true',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'verified seed phrase',
        ),
        reauthenticate: () async => true,
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => const <SettingsBackupState>[
        SettingsBackupLoading(canBackup: true),
        SettingsBackupSeedLoaded(seed: 'verified seed phrase', canBackup: true),
        SettingsBackupIdle(canBackup: true),
      ],
    );

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'fails closed on mobile when neither reauthenticate nor password is '
      'provided',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(isHardwareWallet: false),
        capabilities: const RuntimePlatformCapabilities.ios(),
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => <Object>[
        isA<SettingsBackupFailure>(),
        const SettingsBackupIdle(canBackup: true),
      ],
    );

    test(
      'verifies fresh password against keystore before accessing wallet seed',
      () async {
        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'fresh password seed',
        );
        final _FakeWalletFile tempDecrypted = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          walletFile: activeWallet,
          requireReauthentication: true,
          walletPathProvider: () => '/wallets/main',
          decryptWalletFile: (String path, String password) async {
            if (password != 'StrongPass1!') {
              throw IncorrectPasswordException();
            }
            return tempDecrypted;
          },
        );
        addTearDown(cubit.close);

        final List<SettingsBackupState> wrongStates = <SettingsBackupState>[];
        final StreamSubscription<SettingsBackupState> sub = cubit.stream.listen(
          wrongStates.add,
        );
        await cubit.requestBackupSeed(password: 'wrong');
        await Future<void>.delayed(Duration.zero);
        expect(activeWallet.accessCount, 0);
        expect(wrongStates, <Object>[
          isA<SettingsBackupLoading>(),
          isA<SettingsBackupFailure>(),
          const SettingsBackupIdle(canBackup: true),
        ]);

        wrongStates.clear();
        await cubit.requestBackupSeed(password: 'StrongPass1!');
        await Future<void>.delayed(Duration.zero);
        expect(activeWallet.accessCount, 1);
        expect(tempDecrypted.closed, isTrue);
        expect(wrongStates, const <SettingsBackupState>[
          SettingsBackupLoading(canBackup: true),
          SettingsBackupSeedLoaded(
            seed: 'fresh password seed',
            canBackup: true,
          ),
          SettingsBackupIdle(canBackup: true),
        ]);
        await sub.cancel();
      },
    );
  });

  group('SettingsTabChild Backup re-authentication widget test', () {
    setUpAll(() {
      registerFallbackValue(_FakeAddress());
    });

    testWidgets(
      'gates Seed vault Export action behind reauthenticate callback before '
      'pushing ExportWalletInfoScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';

        final _MockStorage mockStorage = _MockStorage();
        when(() => mockStorage.read(any())).thenReturn(null);
        when(
          () => mockStorage.write(any(), any<dynamic>()),
        ).thenAnswer((_) async {});
        when(() => mockStorage.delete(any())).thenAnswer((_) async {});
        when(mockStorage.clear).thenAnswer((_) async {});
        HydratedBloc.storage = mockStorage;

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWsClient = _MockWsClient();
        final _MockLedgerApi mockLedgerApi = _MockLedgerApi();
        final _MockStatsApi mockStatsApi = _MockStatsApi();
        when(() => mockZenon.wsClient).thenReturn(mockWsClient);
        when(() => mockZenon.ledger).thenReturn(mockLedgerApi);
        when(() => mockZenon.stats).thenReturn(mockStatsApi);
        when(mockWsClient.stop).thenReturn(null);
        when(
          () => mockWsClient.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedgerApi.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: const <BalanceInfoListItem>[],
          ),
        );
        when(
          () => mockLedgerApi.getAccountBlocksByHeight(any(), any(), any()),
        ).thenAnswer(
          (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
        );
        when(mockLedgerApi.getFrontierMomentum).thenAnswer(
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
        when(mockStatsApi.networkInfo).thenAnswer(
          (_) async => NetworkInfo.fromJson(const <String, dynamic>{
            'numPeers': 2,
            'self': <String, dynamic>{'publicKey': 'pk', 'ip': '127.0.0.1'},
            'peers': <dynamic>[],
          }),
        );
        when(mockStatsApi.processInfo).thenAnswer(
          (_) async => ProcessInfo.fromJson(const <String, dynamic>{
            'version': 'v0.0.8',
            'commit': 'abcdef12',
          }),
        );
        when(mockStatsApi.osInfo).thenAnswer(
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

        final Zenon? previousZenon = app.zenon;
        final SharedPrefsService? previousPrefs = app.sharedPrefsService;
        final String? previousSelectedAddress = kSelectedAddress;
        final List<String?> previousAddressList = List<String?>.from(
          kDefaultAddressList,
        );
        final Map<String, String> previousAddressLabels =
            Map<String, String>.from(kAddressLabelMap);
        final String? previousCurrentNode = kCurrentNode;

        app.zenon = mockZenon;
        app.sharedPrefsService = _FakeSharedPrefsService();
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};
        kCurrentNode = kEmbeddedNode;
        addTearDown(() {
          app.zenon = previousZenon;
          app.sharedPrefsService = previousPrefs;
          kSelectedAddress = previousSelectedAddress;
          kDefaultAddressList = previousAddressList;
          kAddressLabelMap = previousAddressLabels;
          kCurrentNode = previousCurrentNode;
        });

        bool allowReauth = false;
        final _FakeWalletFile walletFile = _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'card seed phrase',
        );
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          walletFile: walletFile,
          requireReauthentication: true,
          reauthenticate: () async => allowReauth,
        );
        addTearDown(cubit.close);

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
              ChangeNotifierProvider<AppThemeNotifier>.value(
                value: themeNotifier,
              ),
              ChangeNotifierProvider<TextScalingNotifier>.value(
                value: textScalingNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<NodeSyncStatusCubit>.value(value: syncCubit),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SettingsTabChild(
                  () {},
                  onStepperNotificationSeeMorePressed: () {},
                  onNodeChangedCallback: () {},
                  settingsBackupCubit: cubit,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Security'));
        await tester.pumpAndSettle();

        final Finder exportButton = find.widgetWithText(
          SyriusPillButton,
          'Export',
        );
        await tester.ensureVisible(exportButton);

        // Denied re-auth must NOT navigate to ExportWalletInfoScreen.
        await tester.tap(exportButton);
        await tester.pumpAndSettle();
        expect(walletFile.accessCount, 0);
        expect(find.byType(ExportWalletInfoScreen), findsNothing);

        // Approved re-auth navigates to ExportWalletInfoScreen.
        allowReauth = true;
        await tester.tap(exportButton);
        await tester.pumpAndSettle();
        expect(walletFile.accessCount, 1);
        expect(find.byType(ExportWalletInfoScreen), findsOneWidget);
      },
    );
  });
}
