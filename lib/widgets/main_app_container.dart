import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:clipboard_watcher/clipboard_watcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:nested/nested.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/blocs.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/redesign.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/clipboard_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/in_flight_tx_tracker.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_connect_uri_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Top-level navigation tabs available in [MainAppContainer].
enum Tabs {
  /// Overview dashboard tab.
  dashboard,

  /// Token transfer tab.
  transfer,

  /// Help and support information tab.
  help,

  /// Wallet notifications history tab (legacy slot routed to drawer).
  notifications,

  /// Application settings tab.
  settings,

  /// Wallet lock screen tab.
  lock,

  /// Sentinels management tab.
  sentinels,

  /// Pillars management tab.
  pillars,

  /// Staking management tab.
  staking,

  /// Plasma fusion management tab.
  plasma,

  /// ZTS tokens management tab.
  tokens,

  /// Peer-to-peer swap tab.
  p2pSwap,

  /// Proof-of-work plasma generation status indicator slot.
  generation,

  /// Node synchronization status indicator slot.
  sync,

  /// Accelerator-Z proposals tab.
  accelerator,

  /// WalletConnect sessions and pairings tab (routed to Settings -> Apps).
  walletConnect,
}

/// Dispatches the initial [InfiniteListRequested] event to the singleton
/// transaction BLoCs when a wallet address is selected.
@visibleForTesting
void requestInitialTransactionsForAddress(String? selectedAddress) {
  if (selectedAddress == null || selectedAddress.isEmpty) {
    return;
  }
  final Address address = Address.parse(selectedAddress);
  if (sl.isRegistered<LatestTransactionsBloc>()) {
    final LatestTransactionsBloc latestTransactionsBloc = sl
        .get<LatestTransactionsBloc>();
    if (!latestTransactionsBloc.isClosed) {
      latestTransactionsBloc.add(InfiniteListRequested(address: address));
    }
  }
  if (sl.isRegistered<PendingTransactionsBloc>()) {
    final PendingTransactionsBloc pendingTransactionsBloc = sl
        .get<PendingTransactionsBloc>();
    if (!pendingTransactionsBloc.isClosed) {
      pendingTransactionsBloc.add(InfiniteListRequested(address: address));
    }
  }
}

/// Returns the platform-appropriate shortcut activator for toggling balance
/// privacy (`Cmd+Shift+H` on macOS to avoid colliding with system `Cmd+H`
/// Hide App in `MainMenu.xib`, and `Ctrl+H` on Windows/Linux).
@visibleForTesting
SingleActivator hideBalancesShortcutActivator() {
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return const SingleActivator(
      LogicalKeyboardKey.keyH,
      meta: true,
      shift: true,
    );
  }
  return const SingleActivator(LogicalKeyboardKey.keyH, control: true);
}

/// Handles terminal [SendTransactionBloc] states at the root shell level,
/// matching each outcome strictly to the originating [PendingSendRecord] so
/// stale pre-lock sends finishing after unlock cannot hijack or corrupt a
/// newer send.
@visibleForTesting
void handleRootSendStateChanged({
  required BuildContext context,
  required ShellNavigationController shellNavigation,
  required AppUiPreferencesNotifier uiPrefs,
  required SendTransactionState state,
  InFlightTxTracker? tracker,
  NotificationsBloc? notificationsBloc,
  Future<void> Function(Object error, String title)? onErrorNotification,
  bool isWalletLocked = false,
}) {
  if (isWalletLocked) {
    return;
  }
  if (state.status == SendTransactionStatus.success) {
    final PendingSendRecord? summary = shellNavigation
        .takePendingSendForRequest(state.requestId);
    final AccountBlockTemplate? block = state.data;
    if (summary == null) {
      return;
    }
    if (summary.recipient.isNotEmpty) {
      unawaited(uiPrefs.recordRecipientUsed(summary.recipient));
    }
    if (block != null && tracker != null) {
      final String? trackerId = summary.trackerId;
      if (trackerId != null) {
        tracker.markBroadcast(trackerId, hash: block.hash);
      }
    }
    if (block != null && notificationsBloc != null) {
      unawaited(
        notificationsBloc.addNotification(
          WalletNotification(
            title: context.l10n.sentDetails(
              summary.amount,
              ZenonAddressUtils.getLabel(summary.recipient),
              ZenonAddressUtils.getLabel(summary.sender),
              summary.symbol,
            ),
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: context.l10n.hashValue(block.hash.toString()),
            type: NotificationType.paymentSent,
          ),
        ),
      );
    }
  } else if (state.status == SendTransactionStatus.failure) {
    final PendingSendRecord? summary = shellNavigation
        .takePendingSendForRequest(state.requestId);
    if (summary == null) {
      return;
    }
    if (tracker != null) {
      final String? trackerId = summary.trackerId;
      if (trackerId != null) {
        tracker.markFailed(trackerId, error: state.error);
      }
    }
    if (state.error != null) {
      final String title = context.l10n.couldNotSend(
        summary.amount,
        ZenonAddressUtils.getLabel(summary.recipient),
        summary.symbol,
      );
      unawaited(
        (onErrorNotification ?? NotificationUtils.sendNotificationError)(
          state.error!,
          title,
        ),
      );
    }
  }
}

/// Records a detected WalletConnect URI and navigates to Settings -> Apps only
/// if the shell stays mounted and unlocked across [addNotification].
@visibleForTesting
Future<bool> handleWalletConnectUriNavigation({
  required String uri,
  required bool Function() isMounted,
  required bool Function() isWalletLocked,
  required Future<void> Function() addNotification,
  required ShellNavigationController shellNavigation,
  required void Function(Tabs tab) navigateTo,
}) async {
  kLastWalletConnectUriNotifier.value = uri;
  if (isWalletLocked() || !isMounted()) {
    return false;
  }
  await addNotification();
  if (!isMounted() || isWalletLocked()) {
    return false;
  }
  shellNavigation.requestSettingsSection(SettingsSection.apps);
  navigateTo(Tabs.settings);
  return true;
}

/// Builds the [MultiBlocProvider] list for [MainAppContainer].
@visibleForTesting
List<SingleChildWidget> buildMainAppContainerBlocProviders() =>
    <SingleChildWidget>[
      BlocProvider<LatestTransactionsBloc>.value(
        value: sl.get<LatestTransactionsBloc>(),
      ),
      BlocProvider<SendTransactionBloc>(create: (_) => SendTransactionBloc()),
      BlocProvider<MultipleBalanceBloc>.value(
        value: sl.get<MultipleBalanceBloc>(),
      ),
      BlocProvider<PendingTransactionsBloc>.value(
        value: sl.get<PendingTransactionsBloc>(),
      ),
      BlocProvider<PillarRewardsHistoryBloc>(
        create: (_) => PillarRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<SentinelRewardsHistoryBloc>(
        create: (_) => SentinelRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<StakingRewardsHistoryBloc>(
        create: (_) => StakingRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<PillarsByOwnerBloc>(
        create: (_) => PillarsByOwnerBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<AllTokensBloc>(
        create: (_) =>
            AllTokensBloc(zenon: zenon!)..add(const AllTokensRequested()),
      ),
      BlocProvider<DelegationStatsBloc>(
        create: (_) => DelegationStatsBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
    ];

/// Primary application shell hosting desktop tab navigation and global BLoCs.
class MainAppContainer extends StatefulWidget {
  /// Creates a [MainAppContainer].
  const MainAppContainer({super.key, this.redirectedFromWalletSuccess = false});

  /// Whether navigation arrived immediately after wallet onboarding succeeded.
  final bool redirectedFromWalletSuccess;

  /// Named route identifier for [MainAppContainer].
  static const String route = 'main-app-container';

  @override
  State<MainAppContainer> createState() => _MainAppContainerState();
}

class _MainAppContainerState extends State<MainAppContainer>
    with TickerProviderStateMixin, ClipboardListener, WindowListener {
  static final NumberFormat _momentumFormat = NumberFormat.decimalPattern();

  late StreamSubscription<WalletLockState> _lockBlockStreamSubscription;
  StreamSubscription<Uri>? _incomingLinkSubscription;
  late LockBloc _lockBloc;

  Timer? _navigateToLockTimer;
  TabController? _tabController;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  bool _initialUriIsHandled = false;
  bool _notificationsDrawerOpen = false;
  bool _hasUnreadNotifications = false;
  int _lastReadNotificationRevision = 0;

  final AppLinks _appLinks = AppLinks();
  final ShellNavigationController _shellNavigation =
      ShellNavigationController();
  final NodeSyncStatusCubit _nodeSyncStatusCubit = NodeSyncStatusCubit(
    syncMonitor: sl<NodeSyncMonitor>(),
    zenon: zenon!,
  );

  @override
  void initState() {
    clipboardWatcher.addListener(this);
    windowManager.addListener(this);

    ClipboardUtils.toggleClipboardWatcherStatus();

    _initTabController();
    _shellNavigation.rootHandlesSendCompletion = true;
    _shellNavigation.transferRequest.addListener(
      _onTransferNavigationRequested,
    );
    kCurrentPage = kWalletInitCompleted ? Tabs.dashboard : Tabs.lock;
    if (kWalletInitCompleted) {
      requestInitialTransactionsForAddress(kSelectedAddress);
    }
    _initLockBlock();
    _handleIncomingLinks();
    if (kIsWeb || Platform.isLinux) {
      unawaited(_handleInitialUri());
    }
    if (sl.isRegistered<InFlightTxTracker>()) {
      sl<InFlightTxTracker>().onAnyConfirmed = _onInFlightTxConfirmed;
    }

    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppUiPreferencesNotifier? uiPrefs;
    try {
      uiPrefs = Provider.of<AppUiPreferencesNotifier>(context, listen: false);
    } on Object {
      uiPrefs = null;
    }
    if (!identical(uiPrefs, _uiPrefsNotifier)) {
      _uiPrefsNotifier?.removeListener(_syncAutoUpdateChecks);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_syncAutoUpdateChecks);
    }
    _syncAutoUpdateChecks();
  }

  void _syncAutoUpdateChecks() {
    if (!sl.isRegistered<ReleaseUpdateService>()) {
      return;
    }
    final ReleaseUpdateService updates = sl<ReleaseUpdateService>();
    if (_uiPrefsNotifier?.autoCheckUpdates ?? false) {
      updates.startPeriodicChecks();
    } else {
      updates.stopPeriodicChecks();
    }
  }

  void _onInFlightTxConfirmed(InFlightTx confirmed) {
    if (!mounted || _isWalletLocked()) {
      return;
    }
    _refreshCurrentData();
    if (sl.isRegistered<NotificationsBloc>() &&
        confirmed.momentumHeight != null &&
        context.mounted) {
      final String heightStr = _momentumFormat.format(confirmed.momentumHeight);
      final String recipientLabel = (confirmed.recipientLabel ?? '').isNotEmpty
          ? confirmed.recipientLabel!
          : (confirmed.recipientAddress != null &&
                    confirmed.recipientAddress!.isNotEmpty
                ? ZenonAddressUtils.getLabel(confirmed.recipientAddress!)
                : '');
      final String headline =
          confirmed.amountDisplay != null &&
              confirmed.symbol != null &&
              recipientLabel.isNotEmpty
          ? context.l10n.sentDetails(
              confirmed.amountDisplay!,
              recipientLabel,
              ZenonAddressUtils.getLabel(confirmed.fromAddress),
              confirmed.symbol!,
            )
          : confirmed.label;
      unawaited(
        sl<NotificationsBloc>().addNotification(
          WalletNotification(
            title: headline,
            details: context.l10n.confirmedInMomentum(heightStr),
            timestamp: DateTime.now().millisecondsSinceEpoch,
            type: NotificationType.paymentSent,
          ),
        ),
      );
    }
  }

  void _onRootSendStateChanged(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    SendTransactionState state,
  ) {
    handleRootSendStateChanged(
      context: context,
      shellNavigation: _shellNavigation,
      uiPrefs: uiPrefs,
      state: state,
      tracker: sl.isRegistered<InFlightTxTracker>()
          ? sl<InFlightTxTracker>()
          : null,
      notificationsBloc: sl.isRegistered<NotificationsBloc>()
          ? sl<NotificationsBloc>()
          : null,
      isWalletLocked: _isWalletLocked(),
    );
  }

  bool _hasPendingApprovals() {
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return false;
    }
    try {
      final IWeb3WalletService wc = sl<IWeb3WalletService>();
      return wc.getPendingSessionRequests().isNotEmpty ||
          wc.getPendingSessionProposals().isNotEmpty;
    } on Object {
      return false;
    }
  }

  void _openNotificationsDrawer() {
    if (!mounted) {
      return;
    }
    final int currentRev = sl.isRegistered<NotificationsBloc>()
        ? sl<NotificationsBloc>().state.revision
        : _lastReadNotificationRevision;
    setState(() {
      _notificationsDrawerOpen = true;
      _hasUnreadNotifications = false;
      _lastReadNotificationRevision = currentRev;
    });
  }

  void _closeNotificationsDrawer() {
    if (!mounted || !_notificationsDrawerOpen) {
      return;
    }
    setState(() => _notificationsDrawerOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        ...buildMainAppContainerBlocProviders(),
        BlocProvider<NodeSyncStatusCubit>.value(value: _nodeSyncStatusCubit),
        Provider<ShellNavigationController>.value(value: _shellNavigation),
      ],
      child: Consumer2<TextScalingNotifier, AppUiPreferencesNotifier>(
        builder:
            (
              BuildContext context,
              TextScalingNotifier textScalingNotifier,
              AppUiPreferencesNotifier uiPrefs,
              Widget? child,
            ) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(
                  textScalingNotifier.getTextScaleFactor(context),
                ),
              ),
              child: BlocListener<SendTransactionBloc, SendTransactionState>(
                listenWhen:
                    (SendTransactionState prev, SendTransactionState curr) =>
                        prev.status != curr.status ||
                        prev.requestId != curr.requestId ||
                        prev.data?.hash != curr.data?.hash,
                listener: (BuildContext ctx, SendTransactionState sendState) =>
                    _onRootSendStateChanged(ctx, uiPrefs, sendState),
                child: CallbackShortcuts(
                  bindings: _buildKeyboardShortcuts(context, uiPrefs),
                  child: Focus(
                    autofocus: true,
                    child: Scaffold(
                      backgroundColor: context.syriusTheme.shellBackground,
                      body: _buildShellBody(context, uiPrefs),
                    ),
                  ),
                ),
              ),
            ),
      ),
    );
  }

  Map<ShortcutActivator, VoidCallback> _buildKeyboardShortcuts(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    if (_isOnLockScreen()) {
      return const <ShortcutActivator, VoidCallback>{};
    }
    final Map<ShortcutActivator, VoidCallback> bindings =
        <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape):
              _closeNotificationsDrawer,
        };

    void bindCtrlAndCmd(LogicalKeyboardKey key, VoidCallback action) {
      bindings[SingleActivator(key, control: true)] = action;
      bindings[SingleActivator(key, meta: true)] = action;
    }

    bindCtrlAndCmd(
      LogicalKeyboardKey.keyK,
      () => unawaited(_openQuickNav(context)),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit1,
      () => _navigateFromShortcut(Tabs.dashboard),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit2,
      () => _navigateFromShortcut(Tabs.transfer),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit3,
      () => _navigateFromShortcut(Tabs.staking),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit4,
      () => _navigateFromShortcut(Tabs.pillars),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit5,
      () => _navigateFromShortcut(Tabs.plasma),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit6,
      () => _navigateFromShortcut(Tabs.tokens),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit7,
      () => _navigateFromShortcut(Tabs.p2pSwap),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit8,
      () => _navigateFromShortcut(Tabs.accelerator),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.comma,
      () => _navigateFromShortcut(Tabs.settings),
    );
    bindings[hideBalancesShortcutActivator()] = uiPrefs.toggleHideBalances;
    bindCtrlAndCmd(LogicalKeyboardKey.keyL, _lockNow);
    bindCtrlAndCmd(LogicalKeyboardKey.keyR, _refreshCurrentData);

    return bindings;
  }

  void _navigateFromShortcut(Tabs target) {
    if (!mounted || _isWalletLocked()) {
      return;
    }
    _closeNotificationsDrawer();
    _navigateTo(target);
  }

  bool _isOnLockScreen() {
    if (_tabController == null) {
      return !kWalletInitCompleted;
    }
    return kTabs[_tabController!.index] == Tabs.lock;
  }

  Widget _buildShellBody(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final Tabs currentTab = kTabs[_tabController!.index];

    // Render Lock screen full-window without the navigation rail
    // (Screens 40–42).
    if (currentTab == Tabs.lock) {
      return LockTabChild(_mainLockCallback, _afterAppInitCallback);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BlocConsumer<NotificationsBloc, NotificationsState>(
            listenWhen: (NotificationsState prev, NotificationsState curr) =>
                curr.revision > prev.revision && curr.hasActiveNotification,
            listener: (_, NotificationsState state) {
              if (!_notificationsDrawerOpen &&
                  state.revision > _lastReadNotificationRevision &&
                  !_hasUnreadNotifications) {
                setState(() => _hasUnreadNotifications = true);
              }
            },
            builder: (_, NotificationsState nState) {
              final bool showDot =
                  !_notificationsDrawerOpen &&
                  (_hasUnreadNotifications ||
                      nState.revision > _lastReadNotificationRevision ||
                      _hasPendingApprovals());
              return SyriusNavigationRail(
                activeTab: currentTab,
                isExpanded: uiPrefs.sidebarExpanded,
                hasUnreadNotifications: showDot,
                isNotificationsOpen: _notificationsDrawerOpen,
                onToggleExpanded: uiPrefs.toggleSidebarExpanded,
                onTabSelected: (Tabs target) {
                  _closeNotificationsDrawer();
                  _navigateTo(target);
                },
                onNotificationsPressed: () {
                  if (_notificationsDrawerOpen) {
                    _closeNotificationsDrawer();
                  } else {
                    _openNotificationsDrawer();
                  }
                },
                onLockPressed: _lockNow,
              );
            },
          ),
          Expanded(
            child: Stack(
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 16, 12),
                        child: _getCurrentPageContainer(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 16, 14),
                      child: SyriusStatusStrip(
                        onNodePressed: () {
                          _closeNotificationsDrawer();
                          _shellNavigation.requestSettingsSection(
                            SettingsSection.node,
                          );
                          _navigateTo(Tabs.settings);
                        },
                        onQuickNavPressed: () =>
                            unawaited(_openQuickNav(context)),
                        onUpdatePressed: () {
                          _closeNotificationsDrawer();
                          _shellNavigation.requestSettingsSection(
                            SettingsSection.about,
                          );
                          _navigateTo(Tabs.settings);
                        },
                      ),
                    ),
                  ],
                ),
                if (_notificationsDrawerOpen) ...<Widget>[
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _closeNotificationsDrawer,
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.25),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: SyriusNotificationDrawer(
                      onClose: _closeNotificationsDrawer,
                      onOpenAppsSettings: () {
                        _shellNavigation.requestSettingsSection(
                          SettingsSection.apps,
                        );
                        _navigateTo(Tabs.settings);
                      },
                    ),
                  ),
                ],
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: const Cubic(0.2, 0.8, 0.2, 1),
                  top: 12,
                  right: _notificationsDrawerOpen ? 404 : 24,
                  child: NotificationWidget(
                    floating: true,
                    onSeeMorePressed: _openNotificationsDrawer,
                    popBeforeSeeMoreIsPressed: false,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _lockNow() {
    _closeNotificationsDrawer();
    unawaited(_onNavigateToLock());
    _navigateTo(Tabs.lock);
  }

  void _refreshCurrentData() {
    if (_isWalletLocked()) {
      return;
    }
    if (_shellNavigation.dashboardAllAddressesFilter.value) {
      if (sl.isRegistered<LatestTransactionsBloc>()) {
        final LatestTransactionsBloc latestTransactionsBloc = sl
            .get<LatestTransactionsBloc>();
        if (!latestTransactionsBloc.isClosed) {
          latestTransactionsBloc.add(const InfiniteListRefreshRequested());
        }
      }
      if (kSelectedAddress != null &&
          kSelectedAddress!.isNotEmpty &&
          sl.isRegistered<PendingTransactionsBloc>()) {
        final PendingTransactionsBloc pendingTransactionsBloc = sl
            .get<PendingTransactionsBloc>();
        if (!pendingTransactionsBloc.isClosed) {
          pendingTransactionsBloc.add(
            InfiniteListRequested(address: Address.parse(kSelectedAddress!)),
          );
        }
      }
    } else if (kSelectedAddress != null && kSelectedAddress!.isNotEmpty) {
      requestInitialTransactionsForAddress(kSelectedAddress);
    }
    if (sl.isRegistered<MultipleBalanceBloc>() &&
        kDefaultAddressList.isNotEmpty) {
      sl<MultipleBalanceBloc>().add(
        MultipleBalanceFetch(
          addresses: kDefaultAddressList.whereType<String>().toList(),
        ),
      );
    }
  }

  Future<void> _openQuickNav(BuildContext context) async {
    if (_isWalletLocked()) {
      return;
    }
    final AppUiPreferencesNotifier uiPrefs = context
        .read<AppUiPreferencesNotifier>();
    final List<QuickNavCommand> commands = buildDefaultQuickNavCommands(
      context: context,
      contacts: uiPrefs.contacts,
    );
    final QuickNavCommand? selected = await showSyriusQuickNavDialog(
      context: context,
      commands: commands,
    );
    if (!mounted ||
        selected == null ||
        _isOnLockScreen() ||
        _isWalletLocked()) {
      return;
    }
    if (selected.id == 'action_toggle_privacy') {
      uiPrefs.toggleHideBalances();
      return;
    }
    if (selected.id == 'action_delete_cache') {
      _shellNavigation.requestSettingsSection(SettingsSection.wallet);
      _navigateTo(Tabs.settings);
      return;
    }
    if (selected.address != null) {
      _shellNavigation.requestTransfer(
        mode: TransferMode.send,
        recipientAddress: selected.address,
      );
      _navigateTo(Tabs.transfer);
      return;
    }
    if (selected.tab == Tabs.lock) {
      _lockNow();
      return;
    }
    if (selected.tab != null) {
      _navigateTo(selected.tab!);
    }
  }

  Future<void> _onNavigateToLock() async {
    _shellNavigation
      ..clearTransferRequest()
      ..clearPendingSend();
    _shellNavigation.dashboardAllAddressesFilter.value = false;
    if (sl.isRegistered<InFlightTxTracker>()) {
      sl<InFlightTxTracker>().clear();
    }
    final WalletFile? walletFile = kWalletFile;
    kWalletFile = null;
    _navigateToLockTimer?.cancel();
    if (walletFile != null) {
      await walletFile.close();
    }
  }

  bool _isWalletLocked() {
    return _isOnLockScreen() || kWalletFile == null;
  }

  Widget _getCurrentPageContainer() {
    return TabBarView(
      physics: const NeverScrollableScrollPhysics(),
      controller: _tabController,
      children: <Widget>[
        DashboardTabChild(changePage: _navigateTo),
        const TransferTabChild(),
        PillarsTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        SentinelsTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const StakingTabChild(),
        const PlasmaTabChild(),
        TokensTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const P2pSwapTabChild(),
        if (kWcProjectId.isNotEmpty) const SizedBox(),
        AcceleratorTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const HelpTabChild(),
        const SizedBox(),
        SettingsTabChild(
          _onChangeAutoLockTime,
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
          onNodeChangedCallback: () => _navigateTo(Tabs.dashboard),
        ),
        const SizedBox(),
        const SizedBox(),
        LockTabChild(_mainLockCallback, _afterAppInitCallback),
      ],
    );
  }

  Future<void> _mainLockCallback(String password) async {
    _navigateToLockTimer = _createAutoLockTimer();
    if (kLastWalletConnectUriNotifier.value != null) {
      _navigateTo(Tabs.walletConnect);
    } else {
      _lockBloc.add(const LockNavigateToPreviousTabRequested());
    }
  }

  @override
  void dispose() {
    _uiPrefsNotifier?.removeListener(_syncAutoUpdateChecks);
    windowManager.removeListener(this);
    _shellNavigation.transferRequest.removeListener(
      _onTransferNavigationRequested,
    );
    if (sl.isRegistered<InFlightTxTracker>() &&
        sl<InFlightTxTracker>().onAnyConfirmed == _onInFlightTxConfirmed) {
      sl<InFlightTxTracker>().onAnyConfirmed = null;
    }
    unawaited(_nodeSyncStatusCubit.close());
    _shellNavigation.dispose();
    _navigateToLockTimer?.cancel();
    unawaited(_lockBlockStreamSubscription.cancel());
    unawaited(_incomingLinkSubscription?.cancel());
    _tabController?.dispose();
    super.dispose();
  }

  Future<void> _onChangeAutoLockTime() async {
    final int minutes =
        kAutoLockWalletMinutes ?? kAutoLockWalletDefaultIntervalMinutes;
    await sl.get<NotificationsBloc>().addNotification(
      WalletNotification(
        title: 'Auto-lock interval changed successfully',
        details: minutes <= 0
            ? 'Auto-lock timer disabled (locks on close).'
            : 'Auto-lock interval changed successfully to $minutes minutes.',
        timestamp: DateTime.now().millisecondsSinceEpoch,
        type: NotificationType.autoLockIntervalChanged,
      ),
    );
    _lockBloc.add(const LockTimerResetRequested());
  }

  void _afterAppInitCallback() {
    unawaited(_nodeSyncStatusCubit.fetchDataPeriodically());
    requestInitialTransactionsForAddress(kSelectedAddress);
    _navigateToLockTimer = _createAutoLockTimer();
    if (kLastWalletConnectUriNotifier.value != null) {
      _navigateTo(Tabs.walletConnect);
    } else {
      _lockBloc.add(const LockNavigateToDashboardRequested());
    }
  }

  void _onTransferNavigationRequested() {
    if (_shellNavigation.transferRequest.value.nonce <= 0 ||
        !mounted ||
        _isWalletLocked()) {
      return;
    }
    _navigateTo(Tabs.transfer);
  }

  int _getTabChildIndex(Tabs page) => kTabs.indexOf(page);

  void _navigateTo(Tabs page) {
    if (page == Tabs.notifications) {
      _openNotificationsDrawer();
      return;
    }
    Tabs target = page;
    if (target == Tabs.walletConnect) {
      _shellNavigation.requestSettingsSection(SettingsSection.apps);
      target = Tabs.settings;
    } else if (target == Tabs.help) {
      _shellNavigation.requestSettingsSection(SettingsSection.about);
      target = Tabs.settings;
    }
    if (kCurrentPage != target) {
      kCurrentPage = target;
      setState(() {
        _tabController!.animateTo(kTabs.indexOf(target));
      });
    }
  }

  void _initTabController() {
    _tabController = TabController(
      initialIndex: kWalletInitCompleted ? 0 : kTabs.length - 1,
      length: kTabs.length,
      vsync: this,
    );

    _tabController!.addListener(() {
      if (kDisabledTabs.contains(kTabs[_tabController!.index])) {
        final int index = _tabController!.previousIndex;
        setState(() {
          _tabController!.index = index;
        });
      } else {
        final Tabs next = kTabs[_tabController!.index];
        if (kCurrentPage != next) {
          setState(() {
            kCurrentPage = next;
          });
        }
      }
    });
  }

  void _initLockBlock() {
    _lockBloc = context.read<LockBloc>();
    _lockBlockStreamSubscription = _lockBloc.stream.listen((
      WalletLockState state,
    ) {
      switch (state.action) {
        case LockAction.initial:
          break;
        case LockAction.countDown:
          if (kCurrentPage != Tabs.lock) {
            _navigateToLockTimer = _createAutoLockTimer();
          }
        case LockAction.navigateToDashboard:
          _tabController!.animateTo(_getTabChildIndex(Tabs.dashboard));
        case LockAction.navigateToLock:
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.popUntil(
              context,
              ModalRoute.withName(MainAppContainer.route),
            );
          }
          unawaited(_onNavigateToLock());
          _tabController!.animateTo(_getTabChildIndex(Tabs.lock));
        case LockAction.resetTimer:
          _navigateToLockTimer?.cancel();
          _navigateToLockTimer = _isOnLockScreen()
              ? null
              : _createAutoLockTimer();
        case LockAction.navigateToPreviousTab:
          _tabController!.animateTo(_tabController!.previousIndex);
      }
    });
    if (widget.redirectedFromWalletSuccess) {
      _lockBloc.add(const LockCountDownRequested());
    }
  }

  Timer? _createAutoLockTimer() {
    final int minutes =
        kAutoLockWalletMinutes ?? kAutoLockWalletDefaultIntervalMinutes;
    if (minutes <= 0) {
      return null;
    }
    return Timer.periodic(Duration(minutes: minutes), (Timer timer) async {
      final bool hasActiveIncomingSwaps = await sl<HtlcSwapSyncService>()
          .hasActiveIncomingSwaps();
      if (mounted &&
          identical(_navigateToLockTimer, timer) &&
          shouldAutoLockOnTimer(
            hasActiveIncomingSwaps: hasActiveIncomingSwaps,
            isLocked: kCurrentPage == Tabs.lock,
            timerActive: timer.isActive,
          )) {
        _lockBloc.add(const LockNavigateToLockRequested());
      }
    });
  }

  void _handleIncomingLinks() {
    if (!kIsWeb && !Platform.isLinux) {
      _incomingLinkSubscription = _appLinks.uriLinkStream.listen(
        (Uri? uri) async {
          if (uri != null) {
            await _handleIncomingUri(uri);
          }
        },
        onDone: () {
          Logger(
            'MainAppContainer',
          ).log(Level.INFO, '_handleIncomingLinks', 'done');
        },
        onError: (Object err) async {
          await NotificationUtils.sendNotificationError(
            err,
            'Handle incoming link failed',
          );
          Logger(
            'MainAppContainer',
          ).log(Level.WARNING, '_handleIncomingLinks', err);
          if (!mounted) return;
        },
      );
    }
  }

  Future<void> _handleIncomingUri(Uri uri) async {
    if (!await windowManager.isFocused() || !await windowManager.isVisible()) {
      await windowManager.show();
    }

    final String uriRaw = uri.toString();

    Logger('MainAppContainer').log(Level.INFO, '_handleIncomingUri $uriRaw');

    if (!context.mounted) {
      return;
    }

    final String? wcUri = extractWalletConnectUri(
      uriRaw,
      isWindows: Platform.isWindows,
    );
    if (wcUri != null) {
      await _updateWalletConnectUri(wcUri);
      return;
    }

    // Deep link query parameters
    String queryAddress = '';
    String queryAmount = ''; // with decimals
    int queryDuration = 0; // in months
    String queryZTS = '';
    String queryPillarName = '';
    Token? token;

    if (uri.hasQuery) {
      uri.queryParametersAll.forEach((String key, List<String> value) async {
        if (key == 'amount') {
          queryAmount = value.first;
        } else if (key == 'zts') {
          queryZTS = value.first;
        } else if (key == 'address') {
          queryAddress = value.first;
        } else if (key == 'duration') {
          queryDuration = int.parse(value.first);
        } else if (key == 'pillar') {
          queryPillarName = value.first;
        }
      });
    }

    if (queryZTS.isNotEmpty) {
      if (queryZTS == 'znn' || queryZTS == 'ZNN') {
        token = kZnnCoin;
      } else if (queryZTS == 'qsr' || queryZTS == 'QSR') {
        token = kQsrCoin;
      } else {
        token = await zenon!.embedded.token.getByZts(
          TokenStandard.parse(queryZTS),
        );
      }
    }

    final SendTransactionBloc sendTransactionBloc = SendTransactionBloc();
    final DelegationBloc delegationBloc = DelegationBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
    );
    final FusePlasmaBloc fusePlasmaBloc = FusePlasmaBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );

    if (context.mounted) {
      switch (uri.host) {
        case 'transfer':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Transfer action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );
          if (!mounted) return;

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.transfer);

            if (token != null) {
              final bool? actionAccepted = await showDialogWithNoAndYesOptions(
                context: context,
                title: 'Transfer action',
                isBarrierDismissible: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Are you sure you want transfer $queryAmount '
                      '${token.symbol} from $kSelectedAddress to '
                      '$queryAddress?',
                    ),
                  ],
                ),
              );
              if (!mounted) return;

              if (actionAccepted ?? false) {
                context.read<SendTransactionBloc>().add(
                  SendTransactionInitiate(
                    fromAddress: kSelectedAddress!,
                    toAddress: queryAddress,
                    amount: queryAmount.extractDecimals(token.decimals),
                    token: token,
                  ),
                );
              }
            }
          }
        case 'stake':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Stake action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );
          if (!mounted) return;

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.staking);

            final bool? actionAccepted = await showDialogWithNoAndYesOptions(
              context: context,
              title: 'Stake ${kZnnCoin.symbol} action',
              isBarrierDismissible: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Are you sure you want stake $queryAmount '
                    '${kZnnCoin.symbol} for $queryDuration month(s)?',
                  ),
                ],
              ),
            );
            if (!mounted) return;

            if (actionAccepted ?? false) {
              final AccountBlockTemplate block = zenon!.embedded.stake.stake(
                queryDuration * stakeTimeUnitSec,
                queryAmount.extractDecimals(kZnnCoin.decimals),
              );

              sendTransactionBloc.add(
                SendTransactionInitiateFromBlock(
                  block: block,
                  fromAddress: kSelectedAddress!,
                  reasonForGeneratingPlasma: context.l10n.createStake,
                ),
              );
            }
          }

        case 'delegate':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Delegate action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );
          if (!mounted) return;

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.pillars);

            final bool? actionAccepted = await showDialogWithNoAndYesOptions(
              context: context,
              title: 'Delegate ${kZnnCoin.symbol} action',
              isBarrierDismissible: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Are you sure you want delegate the ${kZnnCoin.symbol} '
                    'from $kSelectedAddress to Pillar $queryPillarName?',
                  ),
                ],
              ),
            );

            if (actionAccepted ?? false) {
              delegationBloc.add(
                DelegationRequested(
                  address: Address.parse(kSelectedAddress!),
                  pillarName: queryPillarName,
                ),
              );
            }
          }

        case 'fuse':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Fuse ${kQsrCoin.symbol} action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );
          if (!mounted) return;

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.plasma);

            final bool? actionAccepted = await showDialogWithNoAndYesOptions(
              context: context,
              title: 'Fuse ${kQsrCoin.symbol} action',
              isBarrierDismissible: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Are you sure you want fuse $queryAmount '
                    '${kQsrCoin.symbol} for address $queryAddress?',
                  ),
                ],
              ),
            );

            if (actionAccepted ?? false) {
              fusePlasmaBloc.add(
                FusePlasmaRequested(
                  beneficiaryAddress: queryAddress,
                  amount: queryAmount.extractDecimals(kQsrCoin.decimals),
                ),
              );
            }
          }

        case 'sentinel':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Deploy Sentinel action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.sentinels);
          }

        case 'pillar':
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Deploy Pillar action detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );

          if (kCurrentPage != Tabs.lock) {
            _navigateTo(Tabs.pillars);
          }

        default:
          await sl<NotificationsBloc>().addNotification(
            WalletNotification(
              title: 'Incoming link detected',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Deep link: $uriRaw',
              type: NotificationType.paymentReceived,
            ),
          );
      }
    }
  }

  Future<void> _handleInitialUri() async {
    if (!_initialUriIsHandled) {
      _initialUriIsHandled = true;
      try {
        final Uri? uri = await _appLinks.getInitialLink();
        if (!mounted) return;
        if (uri != null) {
          Logger('MainAppContainer').log(Level.INFO, '_handleInitialUri $uri');
          await _handleIncomingUri(uri);
        }
      } on PlatformException catch (e, stackTrace) {
        Logger('MainAppContainer').log(
          Level.WARNING,
          '_handleInitialUri PlatformException',
          e,
          stackTrace,
        );
      } on FormatException catch (e, stackTrace) {
        Logger('MainAppContainer').log(
          Level.WARNING,
          '_handleInitialUri FormatException',
          e,
          stackTrace,
        );
        if (!mounted) return;
      }
    }
  }

  @override
  Future<void> onClipboardChanged() async {
    final ClipboardData? newClipboardData = await Clipboard.getData(
      Clipboard.kTextPlain,
    );
    final String text = newClipboardData?.text ?? '';
    final String? wcUri = extractWalletConnectUri(
      text,
      isWindows: Platform.isWindows,
    );
    if (wcUri != null) {
      // This check is needed because onClipboardChanged is sometimes called
      // twice.
      if (kLastWalletConnectUriNotifier.value != wcUri) {
        await _updateWalletConnectUri(wcUri);
      }
    }
  }

  Future<void> _updateWalletConnectUri(String text) async {
    await handleWalletConnectUriNavigation(
      uri: text,
      isMounted: () => mounted,
      isWalletLocked: _isWalletLocked,
      addNotification: () {
        final String title = context.l10n.walletConnectLinkDetected;
        final String details = context.l10n.openSettingsAppsToConnect(text);
        return sl<NotificationsBloc>().addNotification(
          WalletNotification(
            title: title,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: details,
            type: NotificationType.copiedToClipboard,
          ),
        );
      },
      shellNavigation: _shellNavigation,
      navigateTo: _navigateTo,
    );
  }
}
