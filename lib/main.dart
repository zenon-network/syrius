import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:layout/layout.dart';
import 'package:logging/logging.dart';
import 'package:nested/nested.dart';
import 'package:overlay_support/overlay_support.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:retry/retry.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/hive/hive_registrar.g.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_chain.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/in_memory_hydrated_storage.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

export 'package:zenon_syrius_wallet_flutter/utils/syrius_log_sink.dart'
    show
        SyriusFileLogSink,
        kMaxLogFileBytes,
        kMaxLogFiles,
        pruneSyriusLogDirectory,
        redactSensitiveLogText;

/// Global Zenon SDK client instance registered during app startup.
Zenon? zenon;

/// Global Hive-backed shared preferences service instance.
SharedPrefsService? sharedPrefsService;

/// Global WalletConnect Web3 wallet service instance.
IWeb3WalletService? web3WalletService;

const String _znnDataDirectoryName = String.fromEnvironment(
  'ZNN_DATA_DIRECTORY',
);

/// Global service locator used for dependency injection across the app.
final GetIt sl = GetIt.instance;

/// Plugin instance used to display native local notifications.
final FlutterLocalNotificationsPlugin localNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

/// Backwards-compatible alias for [localNotificationsPlugin].
FlutterLocalNotificationsPlugin get desktopNotificationsPlugin =>
    localNotificationsPlugin;

/// Root navigator key used for global navigation outside build contexts.
final GlobalKey<NavigatorState> globalNavigatorKey =
    GlobalKey<NavigatorState>();

/// Initializes platform-specific local notification settings for both desktop
/// and mobile platforms.
Future<void> initializeLocalNotifications({
  PlatformCapabilities? capabilities,
}) async {
  final PlatformCapabilities caps = capabilities ?? platformCapabilities;
  if (!caps.isDesktop && !caps.isMobile) {
    return;
  }

  const InitializationSettings initializationSettings = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
    macOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
    linux: LinuxInitializationSettings(defaultActionName: 'Open notification'),
    windows: WindowsInitializationSettings(
      appName: 's y r i u s',
      appUserModelId: 'Network.Zenon.Syrius',
      // Randomly generated
      guid: 'a796cf2f-0772-4ad3-b140-d44f0144fbc6',
      iconPath: 'assets/images/tray_app_icon.png',
    ),
  );

  await localNotificationsPlugin.initialize(settings: initializationSettings);
}

/// Backwards-compatible wrapper for [initializeLocalNotifications].
Future<void> initializeDesktopNotifications() => initializeLocalNotifications();

Future<void> main() async {
  PerfTrace.markProcessStart();

  final int bindingSpan = PerfTrace.beginSync('binding_init');
  try {
    WidgetsFlutterBinding.ensureInitialized();
  } finally {
    PerfTrace.endSync('binding_init', bindingSpan);
  }
  Bloc.observer = CustomBlocObserver();

  final PlatformCapabilities capabilities =
      RuntimePlatformCapabilities.current();
  final HostWindowService hostWindowService =
      capabilities.supportsWindowManagement
      ? DesktopHostWindowService()
      : const NoOpHostWindowService();

  if (capabilities.isWindows) {
    registerProtocolHandler(kDeepLinkingUrlScheme);
  }

  final ZnnPaths znnPaths;
  final PerfSpan? znnPathsSpan = PerfTrace.startAsyncSpan('znn_paths_init');
  try {
    znnPaths = await configureAppZnnDataDirectories(
      capabilities: capabilities,
      customDirectoryName: _znnDataDirectoryName,
    );
  } finally {
    znnPathsSpan?.finish();
  }

  // Scrub any legacy plaintext hydrated_bloc Hive files left on disk by earlier
  // releases, then back HydratedBloc with wallet-scoped in-memory storage so
  // financial state never touches disk in cleartext.
  final PerfSpan? purgeHydratedSpan = PerfTrace.startAsyncSpan(
    'purge_legacy_hydrated',
  );
  try {
    await purgeLegacyPlaintextHydratedStorage(
      capabilities: capabilities,
      paths: znnPaths,
      customDirectoryName: _znnDataDirectoryName,
    );
  } finally {
    purgeHydratedSpan?.finish();
  }
  HydratedBloc.storage = InMemoryHydratedStorage();
  Provider.debugCheckInvalidValueType = null;

  final int hiveAndLoggerSpan = PerfTrace.beginSync('hive_and_logger_init');
  try {
    Hive.init(znnPaths.cache.path);

    // Setup logger with redaction and bounded file rotation
    final SyriusFileLogSink fileLogSink = SyriusFileLogSink(
      logDirectory: Directory(path.join(znnPaths.cache.path, 'log')),
      mirrorToConsole: kDebugMode,
    );

    Logger.root.level = kDebugMode ? Level.ALL : Level.WARNING;
    Logger.root.onRecord.listen(fileLogSink.writeRecord);
  } finally {
    PerfTrace.endSync('hive_and_logger_init', hiveAndLoggerSpan);
  }

  final PerfSpan? hostWindowSpan = PerfTrace.startAsyncSpan('host_window_init');
  try {
    await hostWindowService.initialize();
  } finally {
    hostWindowSpan?.finish();
  }

  final int wcAndSetupSpan = PerfTrace.beginSync('wc_create_and_setup_sl');
  try {
    web3WalletService = Web3WalletService();
    web3WalletService!.create();

    // Setup services
    setup(capabilities: capabilities, hostWindowService: hostWindowService);
  } finally {
    PerfTrace.endSync('wc_create_and_setup_sl', wcAndSetupSpan);
  }

  unawaited(
    retry(
      () => web3WalletService!.init(),
      retryIf: (Exception e) => e is SocketException || e is TimeoutException,
      maxAttempts: 0x7FFFFFFFFFFFFFFF,
    ),
  );

  final PerfSpan? notificationsAndTraySpan = PerfTrace.startAsyncSpan(
    'notifications_and_tray',
  );
  try {
    await initializeLocalNotifications(capabilities: capabilities);

    // Setup tray manager on desktop platforms
    if (capabilities.supportsSystemTray) {
      hostWindowService.setupTray();
    }
  } finally {
    notificationsAndTraySpan?.finish();
  }

  final PerfSpan? communityNodesAndPrefsSpan = PerfTrace.startAsyncSpan(
    'community_nodes_and_prefs',
  );
  try {
    // Load default community nodes from assets
    await _loadDefaultCommunityNodes();

    // Register Hive adapters
    Hive.registerAdapters();

    if (sharedPrefsService == null) {
      sharedPrefsService = await sl.getAsync<SharedPrefsService>();
    } else {
      await sharedPrefsService!.checkIfBoxIsOpen();
    }
  } finally {
    communityNodesAndPrefsSpan?.finish();
  }

  unawaited(hostWindowService.configureInitialWindow(sharedPrefsService));

  final int runAppSpan = PerfTrace.beginSync('run_app');
  try {
    runApp(const MyApp());
  } finally {
    PerfTrace.endSync('run_app', runAppSpan);
  }
  if (kPerfTraceEnabled) {
    PerfTrace.milestone('run_app');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PerfTrace.milestone('first_frame');
      PerfTrace.maybeExitAfter('first_frame');
    });
  }
}

/// Loads default community nodes from `assets/community-nodes.json` and merges
/// them with [kDefaultPublicCommunityNodes] into [kDefaultCommunityNodes].
@visibleForTesting
Future<List<String>> loadDefaultCommunityNodes({
  Future<dynamic> Function(String assetPath)? loadAssetJson,
}) async {
  List<dynamic> assetNodes = const <dynamic>[];
  try {
    final dynamic decoded = await (loadAssetJson ?? loadJsonFromAssets)(
      'assets/community-nodes.json',
    );
    if (decoded is List<dynamic>) {
      assetNodes = decoded;
    }
  } on Object catch (e, stackTrace) {
    Logger(
      'main',
    ).log(Level.WARNING, '_loadDefaultCommunityNodes', e, stackTrace);
  }
  return kDefaultCommunityNodes = NodeUtils.mergeDefaultCommunityNodes(
    assetNodes,
  );
}

Future<void> _loadDefaultCommunityNodes() async {
  await loadDefaultCommunityNodes();
}

/// Registers core services, repositories, and BLoCs in the [sl] service
/// locator.
void setup({
  PlatformCapabilities? capabilities,
  HostWindowService? hostWindowService,
  MobileAuthService? mobileAuthService,
  MobilePrivacyScreenService? mobilePrivacyScreenService,
  WalletVault? walletVault,
}) {
  final PlatformCapabilities resolvedCapabilities =
      capabilities ?? RuntimePlatformCapabilities.current();
  if (!sl.isRegistered<PlatformCapabilities>()) {
    sl.registerSingleton<PlatformCapabilities>(resolvedCapabilities);
  }
  if (!sl.isRegistered<HostWindowService>()) {
    sl.registerSingleton<HostWindowService>(
      hostWindowService ??
          (resolvedCapabilities.supportsWindowManagement
              ? DesktopHostWindowService()
              : const NoOpHostWindowService()),
    );
  }
  if (!sl.isRegistered<MobileAuthService>()) {
    sl.registerSingleton<MobileAuthService>(
      mobileAuthService ??
          DefaultMobileAuthService(capabilities: resolvedCapabilities),
    );
  }
  if (!sl.isRegistered<MobilePrivacyScreenService>()) {
    sl.registerSingleton<MobilePrivacyScreenService>(
      mobilePrivacyScreenService ??
          MobilePrivacyScreenService(capabilities: resolvedCapabilities),
    );
  }
  if (!sl.isRegistered<WalletVault>()) {
    sl.registerSingleton<WalletVault>(walletVault ?? DefaultWalletVault());
  }
  sl.registerSingleton<Zenon>(Zenon());
  zenon = sl<Zenon>();
  sl.registerSingleton<NodeSyncMonitor>(NodeSyncMonitor(zenon: sl<Zenon>()));
  sl.registerLazySingletonAsync<SharedPrefsService>(
    () => SharedPrefsService.getInstance().then(
      (SharedPrefsService? value) => value!,
    ),
  );
  sl.registerLazySingleton<HtlcSwapLocalStorageApi>(
    HtlcSwapLocalStorageApi.new,
  );
  sl.registerLazySingleton<HtlcSwapRepository>(
    () => HtlcSwapRepository(
      chainIdProvider: () => kNodeChainId,
      dataProvider: sl<HtlcSwapLocalStorageApi>(),
    ),
  );
  sl.registerLazySingleton<LegacyHtlcSwapsMigrator>(
    () => LegacyHtlcSwapsMigrator(swapRepository: sl<HtlcSwapRepository>()),
  );

  // Initialize WalletConnect service
  sl.registerSingleton<IWeb3WalletService>(web3WalletService!);
  for (final NoMChainId chainId in NoMChainId.values) {
    sl.registerSingleton<IChain>(
      NoMService(reference: chainId),
      instanceName: chainId.chain(),
    );
  }

  sl
    ..registerSingleton<LatestTransactionsBloc>(
      LatestTransactionsBloc(zenon: zenon!),
    )
    ..registerSingleton<PendingTransactionsBloc>(
      PendingTransactionsBloc(zenon: zenon!),
    )
    ..registerSingleton<MultipleBalanceBloc>(MultipleBalanceBloc(zenon: zenon!))
    ..registerSingleton<AutoReceiveTxWorker>(AutoReceiveTxWorker())
    ..registerSingleton<NotificationsBloc>(NotificationsBloc());
  sl.registerSingleton<HtlcSwapUnlockService>(
    HtlcSwapUnlockService(
      accountBlockUtils: AccountBlockUtils(publishSuccessNotification: false),
      zenon: sl<Zenon>(),
    ),
  );
  sl.registerSingleton<HtlcSwapAutoUnlockService>(
    HtlcSwapAutoUnlockService(
      notificationsBloc: sl<NotificationsBloc>(),
      syncMonitor: sl<NodeSyncMonitor>(),
      unlockService: sl<HtlcSwapUnlockService>(),
    ),
  );

  sl.registerSingleton<HtlcSwapSyncService>(
    HtlcSwapSyncService(
      swapRepository: sl<HtlcSwapRepository>(),
      autoUnlockService: sl<HtlcSwapAutoUnlockService>(),
      zenon: sl<Zenon>(),
    ),
  );

  sl.registerSingleton<ReceivePort>(
    ReceivePort(),
    instanceName: 'embeddedStoppedPort',
  );
  sl.registerSingleton<Stream<dynamic>>(
    sl<ReceivePort>(instanceName: 'embeddedStoppedPort').asBroadcastStream(),
    instanceName: 'embeddedStoppedStream',
  );

  sl
    ..registerSingleton<PowGeneratingStatusBloc>(PowGeneratingStatusBloc())
    ..registerSingleton<AppUiPreferencesNotifier>(AppUiPreferencesNotifier())
    ..registerSingleton<FiatPriceService>(FiatPriceService())
    ..registerSingleton<InFlightTxTracker>(InFlightTxTracker())
    ..registerSingleton<ReleaseUpdateService>(ReleaseUpdateService());
}

/// Builds the root [MultiBlocProvider] list for [MyApp].
@visibleForTesting
List<SingleChildWidget> buildMyAppBlocProviders() => <SingleChildWidget>[
  BlocProvider<NotificationsBloc>.value(value: sl.get<NotificationsBloc>()),
  BlocProvider<LatestTransactionsBloc>.value(
    value: sl.get<LatestTransactionsBloc>(),
  ),
  BlocProvider<PendingTransactionsBloc>.value(
    value: sl.get<PendingTransactionsBloc>(),
  ),
  BlocProvider<SendTransactionBloc>(create: (_) => SendTransactionBloc()),
  BlocProvider<MultipleBalanceBloc>.value(value: sl.get<MultipleBalanceBloc>()),
  BlocProvider<AllTokensBloc>(
    create: (_) =>
        AllTokensBloc(zenon: zenon!)..add(const AllTokensRequested()),
  ),
  BlocProvider<PlasmaStatsBloc>(
    create: (_) =>
        PlasmaStatsBloc(zenon: zenon!)..add(const InfiniteListRequested()),
  ),
];

/// Root widget of the Syrius desktop wallet application.
class MyApp extends StatefulWidget {
  /// Creates the root [MyApp] widget.
  const MyApp({super.key});

  @override
  State<StatefulWidget> createState() {
    return _MyAppState();
  }
}

class _MyAppState extends State<MyApp>
    with WindowListener, WidgetsBindingObserver {
  final FocusNode _keyboardFocusNode = FocusNode();
  late final PlatformCapabilities _capabilities = platformCapabilities;
  late final HostWindowService _hostWindowService = resolveHostWindowService(
    capabilities: _capabilities,
  );
  late final MobilePrivacyScreenService _privacyScreenService =
      resolveMobilePrivacyScreenService(capabilities: _capabilities);
  AppLifecycleState _lastLifecycleState = AppLifecycleState.resumed;
  bool _privacyCurtainVisible = false;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    _hostWindowService.addWindowListener(this);
    _privacyScreenService.resumeEvaluationPending.addListener(
      _syncPrivacyCurtain,
    );
    unawaited(initPlatformState());
    super.initState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lastLifecycleState = state;
    _syncPrivacyCurtain();
  }

  void _syncPrivacyCurtain() {
    final bool shouldObscure = shouldShowPrivacyCurtainForLifecycle(
      state: _lastLifecycleState,
      isMobile: _capabilities.isMobile,
      privacyScreenEnabled: _privacyScreenService.isEnabled,
      resumeEvaluationPending: _privacyScreenService.isResumeEvaluationPending,
    );
    if (shouldObscure != _privacyCurtainVisible && mounted) {
      setState(() {
        _privacyCurtainVisible = shouldObscure;
      });
    }
  }

  // Platform messages are asynchronous, so we initialize in an async method
  Future<void> initPlatformState() async {
    kLocalIpAddress = await NetworkUtils.getLocalIpAddress(
      InternetAddressType.IPv4,
    );

    if (!mounted) return;
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: buildMyAppBlocProviders(),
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
          if (sl.isRegistered<AppUiPreferencesNotifier>())
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: sl<AppUiPreferencesNotifier>(),
            )
          else
            ChangeNotifierProvider<AppUiPreferencesNotifier>(
              create: (_) => AppUiPreferencesNotifier(),
            ),
          if (sl.isRegistered<FiatPriceService>())
            ChangeNotifierProvider<FiatPriceService>.value(
              value: sl<FiatPriceService>(),
            )
          else
            ChangeNotifierProvider<FiatPriceService>(
              create: (_) => FiatPriceService(),
            ),
          if (sl.isRegistered<InFlightTxTracker>())
            ChangeNotifierProvider<InFlightTxTracker>.value(
              value: sl<InFlightTxTracker>(),
            )
          else
            ChangeNotifierProvider<InFlightTxTracker>(
              create: (_) => InFlightTxTracker(),
            ),
          if (sl.isRegistered<ReleaseUpdateService>())
            ChangeNotifierProvider<ReleaseUpdateService>.value(
              value: sl<ReleaseUpdateService>(),
            )
          else
            ChangeNotifierProvider<ReleaseUpdateService>(
              create: (_) => ReleaseUpdateService(),
            ),
          ChangeNotifierProvider<ValueNotifier<List<String>>>(
            create: (_) => ValueNotifier<List<String>>(<String>[]),
          ),
          BlocProvider<LockBloc>(create: (_) => LockBloc()),
        ],
        child: Consumer<AppThemeNotifier>(
          builder:
              (BuildContext context, AppThemeNotifier appThemeNotifier, _) {
                final LockBloc lockBloc = context.read<LockBloc>();
                return OverlaySupport(
                  child: Listener(
                    onPointerSignal: (PointerSignalEvent event) {
                      if (event is PointerScrollEvent) {
                        lockBloc.add(const LockTimerResetRequested());
                      }
                    },
                    onPointerCancel: (_) =>
                        lockBloc.add(const LockTimerResetRequested()),
                    onPointerDown: (_) =>
                        lockBloc.add(const LockTimerResetRequested()),
                    onPointerHover: (_) =>
                        lockBloc.add(const LockTimerResetRequested()),
                    onPointerMove: (_) =>
                        lockBloc.add(const LockTimerResetRequested()),
                    onPointerUp: (_) =>
                        lockBloc.add(const LockTimerResetRequested()),
                    child: MouseRegion(
                      onEnter: (_) =>
                          lockBloc.add(const LockTimerResetRequested()),
                      onExit: (_) =>
                          lockBloc.add(const LockTimerResetRequested()),
                      child: KeyboardListener(
                        focusNode: _keyboardFocusNode,
                        onKeyEvent: (KeyEvent event) {
                          lockBloc.add(const LockTimerResetRequested());
                        },
                        child: MobilePrivacyCurtain(
                          visible: _privacyCurtainVisible,
                          child: Layout(
                            child: MaterialApp(
                              title: 's y r i u s',
                              navigatorKey: globalNavigatorKey,
                              debugShowCheckedModeBanner: false,
                              theme: AppTheme.lightTheme,
                              darkTheme: AppTheme.darkTheme,
                              themeMode: appThemeNotifier.currentThemeMode,
                              initialRoute: SplashScreen.route,
                              scrollBehavior: RemoveOverscrollEffect(),
                              localizationsDelegates:
                                  AppLocalizations.localizationsDelegates,
                              supportedLocales:
                                  AppLocalizations.supportedLocales,
                              routes: <String, WidgetBuilder>{
                                AccessWalletScreen.route:
                                    (BuildContext context) =>
                                        const AccessWalletScreen(),
                                SplashScreen.route: (BuildContext context) =>
                                    const SplashScreen(),
                                MainAppContainer.route:
                                    (BuildContext context) =>
                                        const MainAppContainer(),
                                NodeManagementScreen.route: (_) =>
                                    const NodeManagementScreen(),
                              },
                              onGenerateRoute: (RouteSettings settings) {
                                if (settings.name == SyriusErrorWidget.route) {
                                  final CustomSyriusErrorWidgetArguments args =
                                      settings.arguments!
                                          as CustomSyriusErrorWidgetArguments;
                                  return MaterialPageRoute<dynamic>(
                                    builder: (BuildContext context) =>
                                        SyriusErrorWidget(args.errorText),
                                  );
                                }
                                return null;
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
        ),
      ),
    );
  }

  @override
  Future<void> onWindowClose() async {
    await _hostWindowService.persistWindowBounds(sharedPrefsService);

    sl<Zenon>().wsClient.stop();
    unawaited(Future<void>.delayed(const Duration(seconds: 60), () => exit(0)));
    await sl<HtlcSwapSyncService>().stop();
    await sl<HtlcSwapLocalStorageApi>().close();
    if (sl.isRegistered<FiatPriceService>()) {
      sl<FiatPriceService>().dispose();
    }
    if (sl.isRegistered<InFlightTxTracker>()) {
      sl<InFlightTxTracker>().dispose();
    }
    if (sl.isRegistered<ReleaseUpdateService>()) {
      sl<ReleaseUpdateService>().dispose();
    }
    await NodeUtils.closeEmbeddedNode(isAppShutdown: true);
    await sl.reset();
    super.onWindowClose();
    deactivate();
    dispose();
    exit(0);
  }

  @override
  void dispose() {
    _privacyScreenService.resumeEvaluationPending.removeListener(
      _syncPrivacyCurtain,
    );
    WidgetsBinding.instance.removeObserver(this);
    _hostWindowService
      ..removeWindowListener(this)
      ..dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }
}
