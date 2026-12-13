import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart' hide Address, Wallet;
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import 'benchmark_fake_ws_client.dart';

/// Pure-Dart in-memory [SharedPrefsService] for deterministic benchmarks
/// without disk I/O or mocktail overhead (safe in `--profile` runs).
class InMemorySharedPrefsService implements SharedPrefsService {
  /// Creates an [InMemorySharedPrefsService] pre-populated with [initial].
  InMemorySharedPrefsService([Map<String, dynamic>? initial])
    : _values = Map<String, dynamic>.of(initial ?? const <String, dynamic>{});

  final Map<String, dynamic> _values;

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      _values.containsKey(key) ? _values[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    _values[key] = value;
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> checkIfBoxIsOpen() async {}
}

/// Lightweight unlocked [WalletFile] handle for read-only benchmarks.
class BenchmarkWalletFile extends WalletFile {
  /// Creates a [BenchmarkWalletFile] bound to [_path].
  BenchmarkWalletFile([super._path = '/tmp/syrius_benchmark_wallet']);

  bool _closed = false;

  @override
  String get walletType => keyStoreWalletType;

  @override
  bool get isOpen => false;

  @override
  bool get isClosed => _closed;

  @override
  bool get isHardwareWallet => false;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) {
    throw UnsupportedError('BenchmarkWalletFile does not sign transactions.');
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}

/// Counting [HtlcSwapRepository] stub (0 swaps stored) that records every
/// SQLCipher-equivalent read query issued by [HtlcSwapSyncService].
class CountingHtlcSwapRepository implements HtlcSwapRepository {
  /// Number of `getSwapsByState` / repository read queries executed.
  int queryCount = 0;

  /// Number of `getSwapsByState` calls executed specifically.
  int getSwapsByStateCalls = 0;

  /// Resets all query counters to zero.
  void resetCounters() {
    queryCount = 0;
    getSwapsByStateCalls = 0;
  }

  @override
  Future<List<HtlcSwap>> getAllSwaps() async {
    queryCount += 1;
    return const <HtlcSwap>[];
  }

  @override
  Stream<List<HtlcSwap>> watchAllSwaps() =>
      const Stream<List<HtlcSwap>>.empty();

  @override
  Future<List<HtlcSwap>> getSwapsByState(List<P2pSwapState> states) async {
    queryCount += 1;
    getSwapsByStateCalls += 1;
    return const <HtlcSwap>[];
  }

  @override
  Future<HtlcSwap?> getSwapByHashLock(String hashLock) async {
    queryCount += 1;
    return null;
  }

  @override
  Future<HtlcSwap?> getSwapByHtlcId(String htlcId) async {
    queryCount += 1;
    return null;
  }

  @override
  Future<HtlcSwap?> getSwapById(String id) async {
    queryCount += 1;
    return null;
  }

  @override
  Future<int> getLastCheckedHtlcBlockHeight() async {
    queryCount += 1;
    return 0;
  }

  @override
  Future<int> getLastAppliedHtlcWipeGeneration({int? chainId}) async {
    queryCount += 1;
    return 0;
  }

  @override
  Future<void> resetLastCheckedHtlcBlockHeightForGeneration({
    required int chainId,
    required int wipeGeneration,
  }) async {}

  @override
  Future<void> storeSwap(HtlcSwap swap) async {}

  @override
  Future<void> storeMissingSwaps(List<HtlcSwap> swaps) async {}

  @override
  Future<void> storeLastCheckedHtlcBlockHeight(
    int height, {
    int? chainId,
  }) async {}

  @override
  Future<void> storeProcessedHtlcBlock({
    required int height,
    required HtlcSwap? updatedSwap,
  }) async {}

  @override
  Future<void> deleteSwap(String swapId) async {}

  @override
  Future<void> deleteInactiveSwaps() async {}
}

/// No-op [IWeb3WalletService] stub so address switches and Settings Apps panes
/// never touch OS keychain or WalletConnect relay sockets during benchmarks.
class NoOpWeb3WalletService implements IWeb3WalletService {
  @override
  ValueNotifier<List<PairingInfo>> pairings = ValueNotifier<List<PairingInfo>>(
    <PairingInfo>[],
  );

  @override
  ValueNotifier<List<SessionData>> sessions = ValueNotifier<List<SessionData>>(
    <SessionData>[],
  );

  @override
  ValueListenable<bool>? get isUsingInsecureFallbackStorage => null;

  @override
  ValueListenable<bool>? get hasPendingKeychainKeyDeletion => null;

  @override
  ValueListenable<bool>? get hasPausedLegacyKeychainImport => null;

  @override
  Future<bool> retrySecureStorage() async => true;

  @override
  Future<bool> retryLegacyKeychainImport() async => true;

  @override
  String? get activeWalletId => null;

  @override
  String? get unavailableStoreWalletId => null;

  @override
  Future<void> unlockForWallet({
    required String walletId,
    required List<int> encryptionKey,
    Directory? cacheDirectory,
    bool allowLegacyPlaintextMigration = false,
    bool startBackgroundInit = true,
    bool Function()? isSessionStillValid,
  }) async {}

  @override
  Future<void> lockWalletSession() async {}

  @override
  Future<LegacyWalletConnectCleanupStatus> deleteWalletStore(
    String walletId, {
    Directory? cacheDirectory,
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
  }) async => LegacyWalletConnectCleanupStatus.completed;

  @override
  Future<LegacyWalletConnectCleanupStatus> purgeAllWalletStores({
    Directory? cacheDirectory,
  }) async => LegacyWalletConnectCleanupStatus.completed;

  @override
  Future<void> beginRekeyActiveWalletStore({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
    String? expectedWalletId,
  }) async {}

  @override
  Future<void> rollbackRekeyActiveWalletStore(
    List<int> oldEncryptionKey,
  ) async {}

  @override
  Future<void> commitRekeyActiveWalletStore() async {}

  @override
  void create() {}

  @override
  Future<void> init() async {}

  @override
  void registerAccountsIfNeeded() {}

  @override
  ReownWalletKit getWeb3Wallet() =>
      throw UnsupportedError('NoOpWeb3WalletService has no ReownWalletKit.');

  @override
  Future<PairingInfo> pair(Uri uri) =>
      throw UnsupportedError('NoOpWeb3WalletService does not pair.');

  @override
  Future<void> activatePairing({required String topic}) async {}

  @override
  Future<void> deactivatePairing({required String topic}) async {}

  @override
  Map<String, SessionData> getSessionsForPairing(String pairingTopic) =>
      const <String, SessionData>{};

  @override
  Map<String, SessionData> getActiveSessions() => const <String, SessionData>{};

  @override
  Map<String, SessionRequest> getPendingSessionRequests() =>
      const <String, SessionRequest>{};

  @override
  Map<String, ProposalData> getPendingSessionProposals() =>
      const <String, ProposalData>{};

  @override
  Future<bool> reviewPendingSessionRequest(String requestId) async => false;

  @override
  Future<bool> declinePendingSessionRequest(String requestId) async => false;

  @override
  Future<bool> reviewPendingSessionProposal(String proposalId) async => false;

  @override
  Future<bool> declinePendingSessionProposal(String proposalId) async => false;

  @override
  Future<void> disconnectSessions() async {}

  @override
  Future<void> disconnectAllPairings() async {}

  @override
  Future<void> disconnectEverything() async {}

  @override
  Future<void> disconnectSession({required String topic}) async {}

  @override
  Future<void> emitAddressChangeEvent(String newAddress) async {}

  @override
  Future<void> emitChainIdChangeEvent(String newChainId) async {}

  @override
  FutureOr<void> onDispose() {
    pairings.dispose();
    sessions.dispose();
  }
}

/// Manages deterministic DI singletons, wallet globals, isolated Hive storage,
/// and [BenchmarkFakeWsClient] wiring for RPC, UI micro, and `--profile`
/// integration benchmarks.
class BenchmarkAppHarness {
  BenchmarkAppHarness._({
    required this.fixtures,
    required this.fakeWs,
    required this.zenonClient,
    required this.prefs,
    required this.walletFile,
    required this.htlcSwapRepository,
    required this.htlcSwapSyncService,
    required this.nodeSyncMonitor,
    required this.latestTransactionsBloc,
    required this.pendingTransactionsBloc,
    required this.multipleBalanceBloc,
    required this.notificationsBloc,
    required this.autoReceiveTxWorker,
    required this.uiPrefs,
    required this.fiatPriceService,
    required this.inFlightTxTracker,
    required this.releaseUpdateService,
    required this.tempDir,
    required this._previousWalletDir,
    required this._previousZenon,
    required this._previousPrefs,
    required this._previousSelectedAddress,
    required this._previousAddressList,
    required this._previousAddressLabels,
    required this._previousWalletInitCompleted,
    required this._previousWalletFile,
    required this._previousWalletPath,
    required this._previousCurrentNode,
    required this._previousNodeChainId,
    required this._previousAutoLockMinutes,
    required this._previousCurrentPage,
    required this._previousDbNodes,
    required this._previousCommunityNodes,
    required this._previousLocalIp,
    required this._mockChannelsInstalled,
  });

  /// Deterministic seeded fixture dataset.
  final BenchmarkFixtures fixtures;

  /// Fake WebSocket client attached to singleton [Zenon].
  final BenchmarkFakeWsClient fakeWs;

  /// Singleton [Zenon] client wired to [fakeWs].
  final Zenon zenonClient;

  /// In-memory preferences service.
  final InMemorySharedPrefsService prefs;

  /// Read-only unlocked wallet file handle.
  final BenchmarkWalletFile walletFile;

  /// Counting HTLC swap repository (0 swaps stored).
  final CountingHtlcSwapRepository htlcSwapRepository;

  /// Real [HtlcSwapSyncService] backed by [htlcSwapRepository].
  final HtlcSwapSyncService htlcSwapSyncService;

  /// Real [NodeSyncMonitor] backed by [zenonClient].
  final NodeSyncMonitor nodeSyncMonitor;

  /// Singleton [LatestTransactionsBloc] registered in `sl`.
  final LatestTransactionsBloc latestTransactionsBloc;

  /// Singleton [PendingTransactionsBloc] registered in `sl`.
  final PendingTransactionsBloc pendingTransactionsBloc;

  /// Singleton [MultipleBalanceBloc] registered in `sl`.
  final MultipleBalanceBloc multipleBalanceBloc;

  /// Singleton [NotificationsBloc] registered in `sl`.
  final NotificationsBloc notificationsBloc;

  /// Singleton [AutoReceiveTxWorker] registered in `sl`.
  final AutoReceiveTxWorker autoReceiveTxWorker;

  /// Pre-populated [AppUiPreferencesNotifier] with 30 deterministic contacts.
  final AppUiPreferencesNotifier uiPrefs;

  /// Deterministic [FiatPriceService] with zero network I/O.
  final FiatPriceService fiatPriceService;

  /// Deterministic [InFlightTxTracker] with zero background polling.
  final InFlightTxTracker inFlightTxTracker;

  /// Deterministic [ReleaseUpdateService] with zero GitHub requests.
  final ReleaseUpdateService releaseUpdateService;

  /// Isolated temp directory for Hive boxes and empty wallet directory.
  final Directory tempDir;

  final Directory _previousWalletDir;
  final Zenon? _previousZenon;
  final SharedPrefsService? _previousPrefs;
  final String? _previousSelectedAddress;
  final List<String?> _previousAddressList;
  final Map<String, String> _previousAddressLabels;
  final bool _previousWalletInitCompleted;
  final WalletFile? _previousWalletFile;
  final String? _previousWalletPath;
  final String? _previousCurrentNode;
  final int? _previousNodeChainId;
  final int? _previousAutoLockMinutes;
  final Tabs? _previousCurrentPage;
  final List<String> _previousDbNodes;
  final List<String> _previousCommunityNodes;
  final String? _previousLocalIp;
  final bool _mockChannelsInstalled;

  static const MethodChannel _appLinksMethodChannel = MethodChannel(
    'com.llfbandit.app_links/messages',
  );
  static const MethodChannel _appLinksEventChannel = MethodChannel(
    'com.llfbandit.app_links/events',
  );
  static const MethodChannel _clipboardWatcherChannel = MethodChannel(
    'clipboard_watcher',
  );
  static const MethodChannel _wakelockChannel = MethodChannel(
    'dev.fluttercommunity.plus/wakelock',
  );

  static Directory? _sharedHiveDir;

  /// Initializes isolated Hive boxes (`kFavoriteTokensBox`, `kNodesBox`) once
  /// outside `FakeAsync` (call from `setUpAll`).
  static Future<void> initSharedHive() async {
    if (_sharedHiveDir != null &&
        Hive.isBoxOpen(kFavoriteTokensBox) &&
        Hive.isBoxOpen(kNodesBox)) {
      return;
    }
    final Directory hiveDir = Directory.systemTemp.createTempSync(
      'syrius_bench_hive_',
    );
    _sharedHiveDir = hiveDir;
    Hive.init(hiveDir.path);
    if (!Hive.isBoxOpen(kFavoriteTokensBox)) {
      await Hive.openBox<dynamic>(kFavoriteTokensBox);
    }
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
  }

  /// Closes isolated Hive boxes and removes the temp Hive directory (call from
  /// `tearDownAll`, outside `FakeAsync`).
  static Future<void> closeSharedHive() async {
    try {
      if (Hive.isBoxOpen(kFavoriteTokensBox)) {
        await Hive.box<dynamic>(kFavoriteTokensBox).close();
      }
      if (Hive.isBoxOpen(kNodesBox)) {
        await Hive.box<String>(kNodesBox).close();
      }
    } on Object {
      // Ignore close races during teardown.
    }
    final Directory? hiveDir = _sharedHiveDir;
    _sharedHiveDir = null;
    if (hiveDir != null && hiveDir.existsSync()) {
      try {
        hiveDir.deleteSync(recursive: true);
      } on Object {
        // Best-effort temp cleanup.
      }
    }
  }

  /// Creates and registers a complete deterministic benchmark environment.
  ///
  /// Call [initSharedHive] once in `setUpAll` before invoking [create] inside
  /// `testWidgets` so no disk I/O runs inside `FakeAsync`.
  static Future<BenchmarkAppHarness> create({
    BenchmarkFixtures? fixtures,
    Duration syntheticLatency = const Duration(milliseconds: 20),
    int addressCount = 5,
    bool useZeroUnreceived = false,
    int autoLockMinutes = 5,
    int Function()? nowUsProvider,
    bool installPlatformChannelMocks = true,
  }) async {
    final BenchmarkFixtures resolvedFixtures = fixtures ?? BenchmarkFixtures();

    final Directory tempDir = Directory.systemTemp.createTempSync(
      'syrius_bench_env_',
    );
    final Directory walletDir = Directory('${tempDir.path}/wallet')
      ..createSync(recursive: true);

    bool mockChannelsInstalled = false;
    if (installPlatformChannelMocks) {
      mockChannelsInstalled = _installChannelMocks();
    }

    // Snapshot previous global state.
    final Directory previousWalletDir = znnDefaultWalletDirectory;
    final Zenon? previousZenon = app.zenon;
    final SharedPrefsService? previousPrefs = app.sharedPrefsService;
    final String? previousSelectedAddress = kSelectedAddress;
    final List<String?> previousAddressList = List<String?>.from(
      kDefaultAddressList,
    );
    final Map<String, String> previousAddressLabels = Map<String, String>.from(
      kAddressLabelMap,
    );
    final bool previousWalletInitCompleted = kWalletInitCompleted;
    final WalletFile? previousWalletFile = kWalletFile;
    final String? previousWalletPath = kWalletPath;
    final String? previousCurrentNode = kCurrentNode;
    final int? previousNodeChainId = kNodeChainId;
    final int? previousAutoLockMinutes = kAutoLockWalletMinutes;
    final Tabs? previousCurrentPage = kCurrentPage;
    final List<String> previousDbNodes = List<String>.from(kDbNodes);
    final List<String> previousCommunityNodes = List<String>.from(
      kDefaultCommunityNodes,
    );
    final String? previousLocalIp = kLocalIpAddress;

    znnDefaultWalletDirectory = walletDir;

    final BenchmarkFakeWsClient fakeWs = BenchmarkFakeWsClient(
      fixtures: resolvedFixtures,
      syntheticLatency: syntheticLatency,
      useZeroUnreceived: useZeroUnreceived,
      nowUsProvider: nowUsProvider,
    );
    final Zenon zenonClient = await fakeWs.attachToSingleton();

    final InMemorySharedPrefsService prefs =
        InMemorySharedPrefsService(<String, dynamic>{
          kAutoReceiveKey: true,
          kAutoLockWalletMinutesKey: autoLockMinutes,
          kEnableClipboardWatcherKey: false,
          kSelectedNodeKey: fakeWs.url,
        });
    app.sharedPrefsService = prefs;

    final List<String> activeAddresses = resolvedFixtures.addressStrings(
      addressCount,
    );
    kDefaultAddressList = List<String?>.from(activeAddresses);
    kSelectedAddress = activeAddresses.first;
    kAddressLabelMap = <String, String>{
      for (final String addr in activeAddresses)
        addr: resolvedFixtures.walletAddressLabels[addr] ?? addr,
    };
    kWalletInitCompleted = true;
    final BenchmarkWalletFile walletFile = BenchmarkWalletFile(
      '${walletDir.path}/bench_wallet',
    );
    kWalletFile = walletFile;
    kWalletPath = walletFile.walletPath;
    kCurrentNode = fakeWs.url;
    kNodeChainId = 1;
    kAutoLockWalletMinutes = autoLockMinutes;
    kCurrentPage = Tabs.dashboard;
    kDbNodes = <String>[];
    kDefaultCommunityNodes = <String>[];
    kLocalIpAddress = '127.0.0.1';
    NodeUtils.setConnectedNodeChainId(1);
    NodeUtils.notifyNodeStateChanged();

    await _unregisterIfPresent<HostWindowService>();
    app.sl.registerSingleton<HostWindowService>(const NoOpHostWindowService());

    final NodeSyncMonitor nodeSyncMonitor = NodeSyncMonitor(
      zenon: zenonClient,
      nowMsProvider: () => fakeWs.nowUs() ~/ 1000,
    );
    await _unregisterIfPresent<NodeSyncMonitor>();
    app.sl.registerSingleton<NodeSyncMonitor>(nodeSyncMonitor);

    final LatestTransactionsBloc latestTransactionsBloc =
        LatestTransactionsBloc(zenon: zenonClient);
    await _unregisterIfPresent<LatestTransactionsBloc>();
    app.sl.registerSingleton<LatestTransactionsBloc>(latestTransactionsBloc);

    final PendingTransactionsBloc pendingTransactionsBloc =
        PendingTransactionsBloc(zenon: zenonClient);
    await _unregisterIfPresent<PendingTransactionsBloc>();
    app.sl.registerSingleton<PendingTransactionsBloc>(pendingTransactionsBloc);

    final MultipleBalanceBloc multipleBalanceBloc = MultipleBalanceBloc(
      zenon: zenonClient,
    );
    await _unregisterIfPresent<MultipleBalanceBloc>();
    app.sl.registerSingleton<MultipleBalanceBloc>(multipleBalanceBloc);

    final NotificationsBloc notificationsBloc = NotificationsBloc();
    await _unregisterIfPresent<NotificationsBloc>();
    app.sl.registerSingleton<NotificationsBloc>(notificationsBloc);

    final AutoReceiveTxWorker autoReceiveTxWorker = AutoReceiveTxWorker(
      zenonProvider: () => zenonClient,
    );
    await _unregisterIfPresent<AutoReceiveTxWorker>();
    app.sl.registerSingleton<AutoReceiveTxWorker>(autoReceiveTxWorker);

    final CountingHtlcSwapRepository htlcSwapRepository =
        CountingHtlcSwapRepository();
    await _unregisterIfPresent<HtlcSwapRepository>();
    app.sl.registerSingleton<HtlcSwapRepository>(htlcSwapRepository);

    final NoOpWeb3WalletService noOpWeb3 = NoOpWeb3WalletService();
    await _unregisterIfPresent<IWeb3WalletService>();
    app.sl.registerSingleton<IWeb3WalletService>(noOpWeb3);

    final HtlcSwapAutoUnlockService htlcAutoUnlock = HtlcSwapAutoUnlockService(
      notificationsBloc: notificationsBloc,
      syncMonitor: nodeSyncMonitor,
      unlockService: HtlcSwapUnlockService(
        accountBlockUtils: AccountBlockUtils(publishSuccessNotification: false),
        zenon: zenonClient,
      ),
    );
    final HtlcSwapSyncService htlcSwapSyncService = HtlcSwapSyncService(
      swapRepository: htlcSwapRepository,
      autoUnlockService: htlcAutoUnlock,
      zenon: zenonClient,
    );
    await _unregisterIfPresent<HtlcSwapSyncService>();
    app.sl.registerSingleton<HtlcSwapSyncService>(htlcSwapSyncService);

    final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
    for (final MapEntry<String, String> entry
        in resolvedFixtures.contacts.entries) {
      await uiPrefs.saveContact(entry.key, entry.value);
    }
    await _unregisterIfPresent<AppUiPreferencesNotifier>();
    app.sl.registerSingleton<AppUiPreferencesNotifier>(uiPrefs);

    final FiatPriceService fiatPriceService = FiatPriceService(
      fetcher: () async => FiatPriceSnapshot(
        znnUsd: 1.25,
        qsrUsd: 0.12,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          BenchmarkFixtures.baseTimestampSec * 1000,
        ),
      ),
    );
    await _unregisterIfPresent<FiatPriceService>();
    app.sl.registerSingleton<FiatPriceService>(fiatPriceService);

    final InFlightTxTracker inFlightTxTracker = InFlightTxTracker(
      pollInterval: const Duration(hours: 1),
      blockFetcher: (_) async => null,
    );
    await _unregisterIfPresent<InFlightTxTracker>();
    app.sl.registerSingleton<InFlightTxTracker>(inFlightTxTracker);

    final ReleaseUpdateService releaseUpdateService = ReleaseUpdateService(
      currentEmbeddedNodeVersion: 'v0.0.8',
      isLockedProvider: () => kCurrentPage == Tabs.lock,
      fetcher: (String repo) async => ReleaseInfo(
        repo: repo,
        tagName: repo == ReleaseUpdateService.kSyriusRepo ? 'v0.3.0' : 'v0.0.8',
        version: repo == ReleaseUpdateService.kSyriusRepo ? '0.3.0' : '0.0.8',
        htmlUrl: 'https://github.com/zenon-network/syrius/releases',
        isNewer: false,
      ),
    );
    await _unregisterIfPresent<ReleaseUpdateService>();
    app.sl.registerSingleton<ReleaseUpdateService>(releaseUpdateService);

    return BenchmarkAppHarness._(
      fixtures: resolvedFixtures,
      fakeWs: fakeWs,
      zenonClient: zenonClient,
      prefs: prefs,
      walletFile: walletFile,
      htlcSwapRepository: htlcSwapRepository,
      htlcSwapSyncService: htlcSwapSyncService,
      nodeSyncMonitor: nodeSyncMonitor,
      latestTransactionsBloc: latestTransactionsBloc,
      pendingTransactionsBloc: pendingTransactionsBloc,
      multipleBalanceBloc: multipleBalanceBloc,
      notificationsBloc: notificationsBloc,
      autoReceiveTxWorker: autoReceiveTxWorker,
      uiPrefs: uiPrefs,
      fiatPriceService: fiatPriceService,
      inFlightTxTracker: inFlightTxTracker,
      releaseUpdateService: releaseUpdateService,
      tempDir: tempDir,
      previousWalletDir: previousWalletDir,
      previousZenon: previousZenon,
      previousPrefs: previousPrefs,
      previousSelectedAddress: previousSelectedAddress,
      previousAddressList: previousAddressList,
      previousAddressLabels: previousAddressLabels,
      previousWalletInitCompleted: previousWalletInitCompleted,
      previousWalletFile: previousWalletFile,
      previousWalletPath: previousWalletPath,
      previousCurrentNode: previousCurrentNode,
      previousNodeChainId: previousNodeChainId,
      previousAutoLockMinutes: previousAutoLockMinutes,
      previousCurrentPage: previousCurrentPage,
      previousDbNodes: previousDbNodes,
      previousCommunityNodes: previousCommunityNodes,
      previousLocalIp: previousLocalIp,
      mockChannelsInstalled: mockChannelsInstalled,
    );
  }

  /// Wraps [home] with the same root providers as [app.MyApp], exposing
  /// [lockBloc] when supplied so callers can inspect or drive lock events.
  Widget buildShellApp({
    Widget? home,
    LockBloc? lockBloc,
    ThemeMode themeMode = ThemeMode.dark,
  }) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<NotificationsBloc>.value(value: notificationsBloc),
        BlocProvider<LatestTransactionsBloc>.value(
          value: latestTransactionsBloc,
        ),
        BlocProvider<PendingTransactionsBloc>.value(
          value: pendingTransactionsBloc,
        ),
        BlocProvider<SendTransactionBloc>(create: (_) => SendTransactionBloc()),
        BlocProvider<MultipleBalanceBloc>.value(value: multipleBalanceBloc),
        BlocProvider<AllTokensBloc>(
          create: (_) =>
              AllTokensBloc(zenon: zenonClient)
                ..add(const AllTokensRequested()),
        ),
        BlocProvider<PlasmaStatsBloc>(
          create: (_) =>
              PlasmaStatsBloc(zenon: zenonClient)
                ..add(const InfiniteListRequested()),
        ),
      ],
      child: MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<SelectedAddressNotifier>(
            create: (_) => SelectedAddressNotifier(),
          ),
          BlocProvider<PlasmaBeneficiaryAddressCubit>(
            create: (_) => PlasmaBeneficiaryAddressCubit(),
          ),
          ChangeNotifierProvider<PlasmaGeneratedNotifier>(
            create: (_) => PlasmaGeneratedNotifier(),
          ),
          ChangeNotifierProvider<TextScalingNotifier>(
            create: (_) => TextScalingNotifier(),
          ),
          ChangeNotifierProvider<AppThemeNotifier>(
            create: (_) => AppThemeNotifier(),
          ),
          ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
            value: uiPrefs,
          ),
          ChangeNotifierProvider<FiatPriceService>.value(
            value: fiatPriceService,
          ),
          ChangeNotifierProvider<InFlightTxTracker>.value(
            value: inFlightTxTracker,
          ),
          ChangeNotifierProvider<ReleaseUpdateService>.value(
            value: releaseUpdateService,
          ),
          ChangeNotifierProvider<ValueNotifier<List<String>>>(
            create: (_) => ValueNotifier<List<String>>(<String>[]),
          ),
          if (lockBloc != null)
            BlocProvider<LockBloc>.value(value: lockBloc)
          else
            BlocProvider<LockBloc>(create: (_) => LockBloc()),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: themeMode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home:
              home ?? const MainAppContainer(redirectedFromWalletSuccess: true),
        ),
      ),
    );
  }

  /// Pumps frames in [step] increments until `fakeWs.inFlight` drops to 0 and
  /// stays settled for [settleSteps] consecutive frames, bounded by [maxSteps].
  ///
  /// Throws a [StateError] if RPC activity fails to settle within [maxSteps].
  Future<void> pumpUntilRpcSettled(
    WidgetTester tester, {
    Duration step = const Duration(milliseconds: 20),
    int settleSteps = 3,
    int maxSteps = 80,
  }) async {
    int quietSteps = 0;
    bool settled = false;
    for (int i = 0; i < maxSteps; i += 1) {
      await tester.pump(step);
      if (fakeWs.inFlight == 0) {
        quietSteps += 1;
        if (quietSteps >= settleSteps) {
          settled = true;
          break;
        }
      } else {
        quietSteps = 0;
      }
    }
    if (!settled) {
      throw StateError(
        'BenchmarkAppHarness.pumpUntilRpcSettled did not settle within '
        '$maxSteps steps (step=$step, inFlight=${fakeWs.inFlight}, '
        'totalRpcCalls=${fakeWs.totalRpcCalls}, '
        'unhandledMethods=${fakeWs.unhandledMethods}).',
      );
    }
  }

  /// Closes all registered services/BLoCs, restores globals, and removes the
  /// isolated temp directory.
  Future<void> dispose() async {
    await NodeUtils.resetWebSocketSession(stopClient: false);
    if (htlcSwapSyncService.isRunning) {
      unawaited(htlcSwapSyncService.stop());
    }
    await _unregisterIfPresent<HtlcSwapSyncService>();
    await _unregisterIfPresent<HtlcSwapRepository>();
    await _unregisterIfPresent<IWeb3WalletService>();
    await _unregisterIfPresent<AutoReceiveTxWorker>();
    await _unregisterIfPresent<NotificationsBloc>();
    await _unregisterIfPresent<MultipleBalanceBloc>();
    await _unregisterIfPresent<PendingTransactionsBloc>();
    await _unregisterIfPresent<LatestTransactionsBloc>();
    await _unregisterIfPresent<NodeSyncMonitor>();
    await _unregisterIfPresent<AppUiPreferencesNotifier>();
    await _unregisterIfPresent<FiatPriceService>();
    await _unregisterIfPresent<InFlightTxTracker>();
    await _unregisterIfPresent<ReleaseUpdateService>();
    await _unregisterIfPresent<HostWindowService>();
    await _unregisterIfPresent<Zenon>();

    // Close BLoCs without blocking FakeAsync on `throttleDroppable` timers
    // held open by `InfiniteListBloc` (`PendingTransactionsBloc`,
    // `LatestTransactionsBloc`).
    unawaited(autoReceiveTxWorker.close());
    unawaited(notificationsBloc.close());
    unawaited(multipleBalanceBloc.close());
    unawaited(pendingTransactionsBloc.close());
    unawaited(latestTransactionsBloc.close());
    uiPrefs.dispose();
    fiatPriceService.dispose();
    inFlightTxTracker.dispose();
    releaseUpdateService.dispose();
    fakeWs.dispose();

    // Restore globals.
    znnDefaultWalletDirectory = _previousWalletDir;
    app.zenon = _previousZenon;
    app.sharedPrefsService = _previousPrefs;
    kSelectedAddress = _previousSelectedAddress;
    kDefaultAddressList = _previousAddressList;
    kAddressLabelMap = _previousAddressLabels;
    kWalletInitCompleted = _previousWalletInitCompleted;
    kWalletFile = _previousWalletFile;
    kWalletPath = _previousWalletPath;
    kCurrentNode = _previousCurrentNode;
    kNodeChainId = _previousNodeChainId;
    kAutoLockWalletMinutes = _previousAutoLockMinutes;
    kCurrentPage = _previousCurrentPage;
    kDbNodes = _previousDbNodes;
    kDefaultCommunityNodes = _previousCommunityNodes;
    kLocalIpAddress = _previousLocalIp;

    if (_mockChannelsInstalled) {
      _removeChannelMocks();
    }

    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } on Object {
      // Best-effort temp cleanup.
    }
  }

  static Future<void> _unregisterIfPresent<T extends Object>() async {
    if (app.sl.isRegistered<T>()) {
      await app.sl.unregister<T>();
    }
  }

  static bool _installChannelMocks() {
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(_appLinksMethodChannel, (_) async => null)
        ..setMockMethodCallHandler(_appLinksEventChannel, (_) async => null)
        ..setMockMethodCallHandler(_clipboardWatcherChannel, (_) async => null)
        ..setMockMethodCallHandler(_wakelockChannel, (_) async => null);
      return true;
    } on Object {
      return false;
    }
  }

  static void _removeChannelMocks() {
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(_appLinksMethodChannel, null)
        ..setMockMethodCallHandler(_appLinksEventChannel, null)
        ..setMockMethodCallHandler(_clipboardWatcherChannel, null)
        ..setMockMethodCallHandler(_wakelockChannel, null);
    } on Object {
      // Ignore when running outside TestDefaultBinaryMessengerBinding.
    }
  }
}
