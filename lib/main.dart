import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, visibleForTesting;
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
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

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
    linux: LinuxInitializationSettings(
      defaultActionName: 'Open notification',
    ),
    windows: WindowsInitializationSettings(
      appName: 's y r i u s',
      appUserModelId: 'Network.Zenon.Syrius',
      // Randomly generated
      guid: 'a796cf2f-0772-4ad3-b140-d44f0144fbc6',
      iconPath: 'assets/images/tray_app_icon.png',
    ),
  );

  await localNotificationsPlugin.initialize(
    settings: initializationSettings,
  );
}

/// Backwards-compatible wrapper for [initializeLocalNotifications].
Future<void> initializeDesktopNotifications() => initializeLocalNotifications();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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

  final ZnnPaths znnPaths = await configureAppZnnDataDirectories(
    capabilities: capabilities,
    customDirectoryName: _znnDataDirectoryName,
  );

  final Directory hydratedStorageDirectory =
      await resolveHydratedStorageDirectory(
        capabilities: capabilities,
        paths: znnPaths,
        customDirectoryName: _znnDataDirectoryName,
      );
  // Init hydrated bloc storage
  HydratedBloc.storage = await HydratedStorage.build(
    storageDirectory: kIsWeb
        ? HydratedStorageDirectory.web
        : HydratedStorageDirectory(hydratedStorageDirectory.path),
  );
  Provider.debugCheckInvalidValueType = null;

  Hive.init(znnPaths.cache.path);

  // Setup logger
  final Directory syriusLogDir = Directory(
    path.join(znnPaths.cache.path, 'log'),
  );
  if (!syriusLogDir.existsSync()) {
    syriusLogDir.createSync(recursive: true);
  }
  final File logFile = File(
    '${syriusLogDir.path}${path.separator}'
    'syrius-${DateTime.now().millisecondsSinceEpoch}.log',
  );
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((LogRecord record) {
    if (kDebugMode) {
      print(
        '${record.level.name} ${record.loggerName} ${record.message} '
        '${record.time}: ${record.error} ${record.stackTrace}\n',
      );
    }
    unawaited(
      logFile.writeAsString(
        '${record.level.name} ${record.loggerName} ${record.message} '
        '${record.time}: ${record.error} ${record.stackTrace}\n',
        mode: FileMode.append,
        flush: true,
      ),
    );
  });

  await hostWindowService.initialize();

  web3WalletService = Web3WalletService();
  web3WalletService!.create();

  // Setup services
  setup(capabilities: capabilities, hostWindowService: hostWindowService);

  unawaited(
    retry(
      () => web3WalletService!.init(),
      retryIf: (Exception e) => e is SocketException || e is TimeoutException,
      maxAttempts: 0x7FFFFFFFFFFFFFFF,
    ),
  );

  await initializeLocalNotifications(capabilities: capabilities);

  // Setup tray manager on desktop platforms
  if (capabilities.supportsSystemTray) {
    hostWindowService.setupTray();
  }

  // Load default community nodes from assets
  await _loadDefaultCommunityNodes();

  // Register Hive adapters
  Hive.registerAdapters();

  if (sharedPrefsService == null) {
    sharedPrefsService = await sl.getAsync<SharedPrefsService>();
  } else {
    await sharedPrefsService!.checkIfBoxIsOpen();
  }

  unawaited(hostWindowService.configureInitialWindow(sharedPrefsService));

  runApp(
    const MyApp(),
  );
}

Future<void> _loadDefaultCommunityNodes() async {
  try {
    final List<dynamic> nodes =
        await loadJsonFromAssets('assets/community-nodes.json')
            as List<dynamic>;
    kDefaultCommunityNodes = nodes
        .map((dynamic node) => node.toString())
        .where((String node) => InputValidators.node(node) == null)
        .toList();
  } on Object catch (e, stackTrace) {
    Logger(
      'main',
    ).log(Level.WARNING, '_loadDefaultCommunityNodes', e, stackTrace);
  }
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
  sl.registerSingleton<NodeSyncMonitor>(
    NodeSyncMonitor(zenon: sl<Zenon>()),
  );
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
    () => LegacyHtlcSwapsMigrator(
      swapRepository: sl<HtlcSwapRepository>(),
    ),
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
      LatestTransactionsBloc(
        zenon: zenon!,
      ),
    )
    ..registerSingleton<PendingTransactionsBloc>(
      PendingTransactionsBloc(
        zenon: zenon!,
      ),
    )
    ..registerSingleton<MultipleBalanceBloc>(
      MultipleBalanceBloc(zenon: zenon!),
    )
    ..registerSingleton<AutoReceiveTxWorker>(AutoReceiveTxWorker())
    ..registerSingleton<NotificationsBloc>(NotificationsBloc());
  sl.registerSingleton<HtlcSwapUnlockService>(
    HtlcSwapUnlockService(
      accountBlockUtils: AccountBlockUtils(
        publishSuccessNotification: false,
      ),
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

  sl.registerSingleton<PowGeneratingStatusBloc>(PowGeneratingStatusBloc());
}

/// Builds the root [MultiBlocProvider] list for [MyApp].
@visibleForTesting
List<SingleChildWidget> buildMyAppBlocProviders() => <SingleChildWidget>[
  BlocProvider<NotificationsBloc>.value(
    value: sl.get<NotificationsBloc>(),
  ),
  BlocProvider<LatestTransactionsBloc>.value(
    value: sl.get<LatestTransactionsBloc>(),
  ),
  BlocProvider<PendingTransactionsBloc>.value(
    value: sl.get<PendingTransactionsBloc>(),
  ),
  BlocProvider<SendTransactionBloc>(
    create: (_) => SendTransactionBloc(),
  ),
  BlocProvider<MultipleBalanceBloc>.value(
    value: sl.get<MultipleBalanceBloc>(),
  ),
  BlocProvider<AllTokensBloc>(
    create: (_) => AllTokensBloc(zenon: zenon!)
      ..add(
        const AllTokensRequested(),
      ),
  ),
  BlocProvider<PlasmaStatsBloc>(
    create: (_) => PlasmaStatsBloc(zenon: zenon!)
      ..add(
        const InfiniteListRequested(),
      ),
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
  bool _privacyCurtainVisible = false;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    _hostWindowService.addWindowListener(this);
    unawaited(initPlatformState());
    super.initState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool shouldObscure = shouldShowPrivacyCurtainForLifecycle(
      state: state,
      isMobile: _capabilities.isMobile,
      privacyScreenEnabled: _privacyScreenService.isEnabled,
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
          ChangeNotifierProvider<AppUiPreferencesNotifier>(
            create: (_) => AppUiPreferencesNotifier(),
          ),
          ChangeNotifierProvider<ValueNotifier<List<String>>>(
            create: (_) => ValueNotifier<List<String>>(
              <String>[],
            ),
          ),
          BlocProvider<LockBloc>(
            create: (_) => LockBloc(),
          ),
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
                  onEnter: (_) => lockBloc.add(const LockTimerResetRequested()),
                  onExit: (_) => lockBloc.add(const LockTimerResetRequested()),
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
                        supportedLocales: AppLocalizations.supportedLocales,
                        routes: <String, WidgetBuilder>{
                          AccessWalletScreen.route: (BuildContext context) =>
                              const AccessWalletScreen(),
                          SplashScreen.route: (BuildContext context) =>
                              const SplashScreen(),
                          MainAppContainer.route: (BuildContext context) =>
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
    unawaited(
      Future<void>.delayed(const Duration(seconds: 60), () => exit(0)),
    );
    await sl<HtlcSwapSyncService>().stop();
    await sl<HtlcSwapLocalStorageApi>().close();
    await NodeUtils.closeEmbeddedNode();
    await sl.reset();
    super.onWindowClose();
    deactivate();
    dispose();
    exit(0);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hostWindowService
      ..removeWindowListener(this)
      ..dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }
}
