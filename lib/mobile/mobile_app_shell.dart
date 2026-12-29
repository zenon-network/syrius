import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_activity_tab.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_earn_tab.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_node_management_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_notification_overlay.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_qr_scanner_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_receive_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_send_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_settings_tab.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_wallet_connect_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_wallet_tab.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Touch-first mobile shell adapting the Syrius desktop redesign
/// (`https://syrius.zenon.foo/`) to compact phone viewports while consuming
/// the exact same BLoCs and [SyriusThemeTokens].
class MobileAppShell extends StatefulWidget {
  /// Creates a [MobileAppShell].
  const MobileAppShell({
    required this.network,
    required this.onLockPressed,
    required this.onRefreshRequested,
    required this.onChangeAutoLockTime,
    this.onScopedRefreshRequested,
    this.initialTabIndex = 0,
    this.mobileAuthService,
    this.mobilePrivacyScreenService,
    this.deviceIntegrityService,
    this.walletBackupStatusCubit,
    this.backupSecurityHooks,
    this.confirmSeedBuilder,
    this.onShareText,
    this.onNodeChanged,
    this.listWalletFiles,
    this.selectWalletPath,
    this.onAddWalletPressed,
    super.key,
  });

  /// Active chain/network context (Zenon in v1.0; multi-chain ready).
  final WalletNetwork network;

  /// Invoked when the user taps the Lock action in the top bar.
  final VoidCallback onLockPressed;

  /// Invoked on pull-to-refresh inside wallet & activity tabs.
  final Future<void> Function() onRefreshRequested;

  /// Optional address-scoped pull-to-refresh callback used by Activity when
  /// filtered to a non-default wallet address.
  final Future<void> Function(String? activityAddressOverride)?
  onScopedRefreshRequested;

  /// Invoked after updating the auto-lock interval in Settings.
  final Future<void> Function() onChangeAutoLockTime;

  /// Initial selected bottom navigation index (`0`..`3`).
  final int initialTabIndex;

  /// Optional auth service override for widget testing.
  final MobileAuthService? mobileAuthService;

  /// Optional privacy screen service override for widget testing.
  final MobilePrivacyScreenService? mobilePrivacyScreenService;

  /// Optional device integrity service override for widget testing.
  final MobileDeviceIntegrityService? deviceIntegrityService;

  /// Optional wallet backup status cubit override for widget testing.
  final WalletBackupStatusCubit? walletBackupStatusCubit;

  /// Optional capture protection / screenshot detection hooks for the guided
  /// backup flow.
  final WalletBackupSecurityHooks? backupSecurityHooks;

  /// Optional 3-word confirmation quiz builder seam for the guided backup flow.
  final SeedSpotCheckQuizBuilder? confirmSeedBuilder;

  /// Optional share text override for widget testing.
  final Future<void> Function(String text)? onShareText;

  /// Optional callback invoked when the active node changes from Node
  /// Management.
  final VoidCallback? onNodeChanged;

  /// Optional wallet discovery override for widget testing.
  final Future<List<WalletFileEntry>> Function()? listWalletFiles;

  /// Optional wallet selection override for widget testing.
  final Future<void> Function(String walletPath)? selectWalletPath;

  /// Optional callback invoked when the user taps "Add a wallet".
  final VoidCallback? onAddWalletPressed;

  @override
  State<MobileAppShell> createState() => _MobileAppShellState();
}

class _MobileAppShellState extends State<MobileAppShell>
    with WidgetsBindingObserver {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  late int _currentIndex = widget.initialTabIndex.clamp(0, 3);
  late final Set<int> _mountedTabs = <int>{_currentIndex};
  late WalletNetwork _activeNetwork = widget.network;
  MobileEarnSection _earnSection = MobileEarnSection.staking;
  int _earnSectionRequestNonce = 0;
  WalletBackupStatusCubit? _ownedBackupStatusCubit;
  UncollectedPillarRewardsBloc? _ownedUncollectedPillarRewardsBloc;
  UncollectedSentinelRewardsBloc? _ownedUncollectedSentinelRewardsBloc;
  UncollectedStakingRewardsBloc? _ownedUncollectedStakingRewardsBloc;
  String? _lastUncollectedRewardsKey;
  int _lastReadNotificationRevision = 0;
  bool _notificationsSheetOpen = false;
  bool _isDeviceCompromised = false;
  bool _compromisedBannerDismissed = false;
  late MobileDeviceIntegrityService _deviceIntegrityService =
      widget.deviceIntegrityService ?? MobileDeviceIntegrityService();
  late MobilePrivacyScreenService _privacyScreenService =
      widget.mobilePrivacyScreenService ?? resolveMobilePrivacyScreenService();

  WalletBackupStatusCubit get _backupStatusCubit =>
      widget.walletBackupStatusCubit ?? _ownedBackupStatusCubit!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.walletBackupStatusCubit == null) {
      _ownedBackupStatusCubit = WalletBackupStatusCubit(
        multipleBalanceBloc: _tryReadBloc<MultipleBalanceBloc>(context),
        pendingTransactionsBloc: _tryReadBloc<PendingTransactionsBloc>(context),
      );
    }
    kLastWalletConnectUriNotifier.addListener(_onIncomingWalletConnectUri);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onIncomingWalletConnectUri();
    });
    unawaited(_checkDeviceIntegrity());
  }

  Future<void> _checkDeviceIntegrity() async {
    final bool compromised = await _deviceIntegrityService
        .isDeviceCompromised();
    if (mounted && compromised != _isDeviceCompromised) {
      setState(() => _isDeviceCompromised = compromised);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backupStatusCubit.refresh();
    }
  }

  @override
  void didUpdateWidget(covariant MobileAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.network != widget.network) {
      _activeNetwork = widget.network;
    }
    if (oldWidget.mobilePrivacyScreenService !=
        widget.mobilePrivacyScreenService) {
      _privacyScreenService =
          widget.mobilePrivacyScreenService ??
          resolveMobilePrivacyScreenService();
    }
    if (oldWidget.deviceIntegrityService != widget.deviceIntegrityService) {
      _deviceIntegrityService =
          widget.deviceIntegrityService ?? MobileDeviceIntegrityService();
      unawaited(_checkDeviceIntegrity());
    }
    if (oldWidget.walletBackupStatusCubit != widget.walletBackupStatusCubit) {
      if (widget.walletBackupStatusCubit == null &&
          _ownedBackupStatusCubit == null) {
        _ownedBackupStatusCubit = WalletBackupStatusCubit(
          multipleBalanceBloc: _tryReadBloc<MultipleBalanceBloc>(context),
          pendingTransactionsBloc: _tryReadBloc<PendingTransactionsBloc>(
            context,
          ),
        );
      } else if (widget.walletBackupStatusCubit != null &&
          _ownedBackupStatusCubit != null) {
        unawaited(_ownedBackupStatusCubit!.close());
        _ownedBackupStatusCubit = null;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    kLastWalletConnectUriNotifier.removeListener(_onIncomingWalletConnectUri);
    unawaited(_ownedBackupStatusCubit?.close());
    unawaited(_ownedUncollectedPillarRewardsBloc?.close());
    unawaited(_ownedUncollectedSentinelRewardsBloc?.close());
    unawaited(_ownedUncollectedStakingRewardsBloc?.close());
    super.dispose();
  }

  T? _tryReadBloc<T extends Object>(BuildContext context) {
    try {
      return context.read<T>();
    } on Object {
      return null;
    }
  }

  T? _tryReadAncestorOrSl<T extends Object>(BuildContext context) {
    final T? ancestor = _tryReadBloc<T>(context);
    if (ancestor != null) {
      return ancestor;
    }
    return sl.isRegistered<T>() ? sl<T>() : null;
  }

  void _ensureUncollectedRewardBlocs(BuildContext context) {
    final Zenon? sdk = zenon;
    if (sdk == null) {
      return;
    }
    if (_ownedUncollectedPillarRewardsBloc == null &&
        _tryReadAncestorOrSl<UncollectedPillarRewardsBloc>(context) == null) {
      _ownedUncollectedPillarRewardsBloc = UncollectedPillarRewardsBloc(
        zenon: sdk,
      );
    }
    if (_ownedUncollectedSentinelRewardsBloc == null &&
        _tryReadAncestorOrSl<UncollectedSentinelRewardsBloc>(context) == null) {
      _ownedUncollectedSentinelRewardsBloc = UncollectedSentinelRewardsBloc(
        zenon: sdk,
      );
    }
    if (_ownedUncollectedStakingRewardsBloc == null &&
        _tryReadAncestorOrSl<UncollectedStakingRewardsBloc>(context) == null) {
      _ownedUncollectedStakingRewardsBloc = UncollectedStakingRewardsBloc(
        zenon: sdk,
      );
    }
  }

  void _fetchUncollectedRewardsForAddress(
    BuildContext context,
    String? addressString,
  ) {
    if (addressString == null || addressString.isEmpty) {
      return;
    }
    final Address address;
    try {
      address = Address.parse(addressString);
    } on Object {
      return;
    }
    final UncollectedPillarRewardsBloc? pillarBloc =
        _ownedUncollectedPillarRewardsBloc ??
        _tryReadAncestorOrSl<UncollectedPillarRewardsBloc>(context);
    final UncollectedSentinelRewardsBloc? sentinelBloc =
        _ownedUncollectedSentinelRewardsBloc ??
        _tryReadAncestorOrSl<UncollectedSentinelRewardsBloc>(context);
    final UncollectedStakingRewardsBloc? stakeBloc =
        _ownedUncollectedStakingRewardsBloc ??
        _tryReadAncestorOrSl<UncollectedStakingRewardsBloc>(context);
    if (pillarBloc != null && !pillarBloc.isClosed) {
      pillarBloc.add(FetchRequestData(address: address));
    }
    if (sentinelBloc != null && !sentinelBloc.isClosed) {
      sentinelBloc.add(FetchRequestData(address: address));
    }
    if (stakeBloc != null && !stakeBloc.isClosed) {
      stakeBloc.add(FetchRequestData(address: address));
    }
  }

  NotificationsBloc? _tryReadNotificationsBloc(BuildContext context) {
    final NotificationsBloc? provided = _tryReadBloc<NotificationsBloc>(
      context,
    );
    if (provided != null) {
      return provided;
    }
    return sl.isRegistered<NotificationsBloc>()
        ? sl<NotificationsBloc>()
        : null;
  }

  bool _hasPendingWalletConnectApprovals() {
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

  Future<void> _openNotificationsSheet() async {
    if (!mounted || _notificationsSheetOpen) {
      return;
    }
    final NotificationsBloc? notifBloc = _tryReadNotificationsBloc(context);
    final int currentRev =
        notifBloc?.state.revision ?? _lastReadNotificationRevision;
    setState(() {
      _lastReadNotificationRevision = currentRev;
      _notificationsSheetOpen = true;
    });
    try {
      await showMobileNotificationsSheet(
        context: context,
        repository: notifBloc?.repository,
        onOpenAppsSettings: () {
          if (mounted) {
            NavigationUtils.push(context, const MobileWalletConnectScreen());
          }
        },
      );
    } finally {
      if (mounted) {
        final int afterRev =
            _tryReadNotificationsBloc(context)?.state.revision ??
            _lastReadNotificationRevision;
        setState(() {
          _lastReadNotificationRevision = afterRev;
          _notificationsSheetOpen = false;
        });
      }
    }
  }

  Future<void> _handleRefreshRequested({
    String? activityAddressOverride,
  }) async {
    _backupStatusCubit.refresh();
    if (mounted) {
      _fetchUncollectedRewardsForAddress(context, kSelectedAddress);
    }
    if (widget.onScopedRefreshRequested != null) {
      await widget.onScopedRefreshRequested!(activityAddressOverride);
    } else {
      await widget.onRefreshRequested();
    }
  }

  WalletBackupSecurityHooks _resolveBackupSecurityHooks() {
    return widget.backupSecurityHooks ??
        WalletBackupSecurityHooks.fromPrivacyService(_privacyScreenService);
  }

  Future<void> _openGuidedBackup() async {
    await openGuidedWalletBackup(
      context: context,
      backupStatusCubit: _backupStatusCubit,
      mobileAuthService: widget.mobileAuthService,
      securityHooks: _resolveBackupSecurityHooks(),
      confirmSeedBuilder: widget.confirmSeedBuilder,
    );
    if (mounted) {
      _backupStatusCubit.refresh();
    }
  }

  void _onIncomingWalletConnectUri() {
    final String? uri = kLastWalletConnectUriNotifier.value;
    if (!mounted || uri == null || uri.isEmpty) {
      return;
    }
    kLastWalletConnectUriNotifier.value = null;
    NavigationUtils.push(context, MobileWalletConnectScreen(initialUri: uri));
  }

  void _syncActiveNetwork({String? node, int? chainId}) {
    final String resolvedNode = (node != null && node.isNotEmpty)
        ? node
        : _activeNetwork.rpcUrl;
    final int resolvedChainId =
        chainId ??
        int.tryParse(_activeNetwork.chainId.split(':').last) ??
        getChainIdentifier();
    final WalletNetwork updated = WalletNetwork.zenon(
      rpcUrl: resolvedNode,
      chainIdentifier: resolvedChainId,
      explorerUrl: _activeNetwork.explorerUrl,
    );
    if (updated != _activeNetwork && mounted) {
      setState(() => _activeNetwork = updated);
    }
  }

  Future<void> _openNodeManagement() async {
    final String? nodeBefore = kCurrentNode;
    final int? chainIdBefore = kNodeChainId;
    bool switched = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MobileNodeManagementScreen(
          onNodeChanged: (String node, int chainId) {
            switched = true;
            _syncActiveNetwork(node: node, chainId: chainId);
            widget.onNodeChanged?.call();
          },
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (kCurrentNode != nodeBefore || kNodeChainId != chainIdBefore) {
      switched = true;
      _syncActiveNetwork(node: kCurrentNode, chainId: kNodeChainId);
    }
    if (switched) {
      unawaited(widget.onRefreshRequested());
    }
  }

  void _openSend({
    String? initialRecipient,
    String? initialTokenStandard,
    BigInt? initialAmount,
  }) {
    NavigationUtils.push(
      context,
      MobileSendScreen(
        network: _activeNetwork,
        initialRecipient: initialRecipient,
        initialTokenStandard: initialTokenStandard,
        initialAmount: initialAmount,
      ),
    );
  }

  void _openReceive() {
    final String address =
        kSelectedAddress ??
        kDefaultAddressList.whereType<String>().firstOrNull ??
        '';
    if (address.isEmpty) {
      return;
    }
    unawaited(
      showMobileReceiveSheet(
        context: context,
        address: address,
        addressLabel: ZenonAddressUtils.getLabel(address),
        onShareText: widget.onShareText,
        backupStatusCubit: _backupStatusCubit,
        onBackUpPressed: () => unawaited(_openGuidedBackup()),
      ),
    );
  }

  Future<void> _openQrScanner() async {
    final MobileQrScanResult? result = await Navigator.of(context)
        .push<MobileQrScanResult>(
          MaterialPageRoute<MobileQrScanResult>(
            builder: (_) => const MobileQrScannerScreen(),
          ),
        );
    if (!mounted || result == null) {
      return;
    }
    switch (result) {
      case MobileQrWalletConnect(:final String uri):
        NavigationUtils.push(
          context,
          MobileWalletConnectScreen(initialUri: uri),
        );
      case MobileQrPayment(
        :final String address,
        :final String? tokenStandard,
        :final BigInt? amount,
      ):
        _openSend(
          initialRecipient: address,
          initialTokenStandard: tokenStandard,
          initialAmount: amount,
        );
    }
  }

  void _selectTab(int index, {MobileEarnSection? earnSection}) {
    setState(() {
      _mountedTabs.add(index);
      _currentIndex = index;
      if (earnSection != null) {
        _earnSection = earnSection;
        _earnSectionRequestNonce += 1;
      }
    });
  }

  void _openEarnPlasma() {
    _selectTab(2, earnSection: MobileEarnSection.plasma);
  }

  Future<void> _handleSwitchWallet(WalletFileEntry entry) async {
    final Future<void> Function(String) select =
        widget.selectWalletPath ?? WalletUtils.selectWalletPath;
    try {
      await select(entry.path);
    } on Object catch (error) {
      if (mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.unlockFailed,
          ),
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    widget.onLockPressed();
  }

  void _handleAddWallet() {
    final VoidCallback? override = widget.onAddWalletPressed;
    if (override != null) {
      override();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: AccessWalletScreen.route),
        builder: (_) => const AccessWalletScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    try {
      context.watch<SelectedAddressNotifier>();
    } on ProviderNotFoundException {
      // Optional in isolated widget tests.
    }
    _ensureUncollectedRewardBlocs(context);
    final String? activeAddress = kSelectedAddress;
    if (activeAddress != null && activeAddress.isNotEmpty) {
      final String rewardsKey =
          '$activeAddress|${_activeNetwork.rpcUrl}|${_activeNetwork.chainId}';
      if (rewardsKey != _lastUncollectedRewardsKey) {
        _lastUncollectedRewardsKey = rewardsKey;
        _fetchUncollectedRewardsForAddress(context, activeAddress);
      }
    }

    final List<SingleChildWidget> shellProviders = <SingleChildWidget>[
      BlocProvider<WalletBackupStatusCubit>.value(value: _backupStatusCubit),
      if (_ownedUncollectedPillarRewardsBloc != null)
        BlocProvider<UncollectedPillarRewardsBloc>.value(
          value: _ownedUncollectedPillarRewardsBloc!,
        ),
      if (_ownedUncollectedSentinelRewardsBloc != null)
        BlocProvider<UncollectedSentinelRewardsBloc>.value(
          value: _ownedUncollectedSentinelRewardsBloc!,
        ),
      if (_ownedUncollectedStakingRewardsBloc != null)
        BlocProvider<UncollectedStakingRewardsBloc>.value(
          value: _ownedUncollectedStakingRewardsBloc!,
        ),
    ];

    return MultiBlocProvider(
      providers: shellProviders,
      child: Scaffold(
        backgroundColor: tokens.shellBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildTopBar(context, tokens),
              if (_isDeviceCompromised && !_compromisedBannerDismissed)
                _buildCompromisedDeviceBanner(context, tokens),
              _buildPowBanner(context, tokens),
              Expanded(
                child: MobileNotificationOverlay(
                  onSeeMorePressed: () => unawaited(_openNotificationsSheet()),
                  child: IndexedStack(
                    index: _currentIndex,
                    children: <Widget>[
                      if (_mountedTabs.contains(0))
                        MobileWalletTab(
                          network: _activeNetwork,
                          onSendPressed: _openSend,
                          onReceivePressed: _openReceive,
                          onScanQrPressed: () => unawaited(_openQrScanner()),
                          onPlasmaPressed: _openEarnPlasma,
                          onRefreshRequested: _handleRefreshRequested,
                          onBackUpPressed: () =>
                              unawaited(_openGuidedBackup()),
                          backupStatusCubit: _backupStatusCubit,
                          backupSecurityHooks: _resolveBackupSecurityHooks(),
                          confirmSeedBuilder: widget.confirmSeedBuilder,
                          onSwitchWalletRequested: _handleSwitchWallet,
                          onAddWalletPressed: _handleAddWallet,
                          listWalletFiles: widget.listWalletFiles,
                        )
                      else
                        const SizedBox.shrink(),
                      if (_mountedTabs.contains(1))
                        MobileActivityTab(
                          network: _activeNetwork,
                          onRefreshRequested: _handleRefreshRequested,
                          onScopedRefreshRequested:
                              widget.onScopedRefreshRequested == null
                              ? null
                              : (String? scopedAddress) =>
                                    _handleRefreshRequested(
                                      activityAddressOverride: scopedAddress,
                                    ),
                        )
                      else
                        const SizedBox.shrink(),
                      if (_mountedTabs.contains(2))
                        MobileEarnTab(
                          network: _activeNetwork,
                          initialSection: _earnSection,
                          sectionRequestNonce: _earnSectionRequestNonce,
                        )
                      else
                        const SizedBox.shrink(),
                      if (_mountedTabs.contains(3))
                        MobileSettingsTab(
                          network: _activeNetwork,
                          onChangeAutoLockTime: widget.onChangeAutoLockTime,
                          mobileAuthService: widget.mobileAuthService,
                          mobilePrivacyScreenService: _privacyScreenService,
                          backupStatusCubit: _backupStatusCubit,
                          backupSecurityHooks: _resolveBackupSecurityHooks(),
                          confirmSeedBuilder: widget.confirmSeedBuilder,
                          onOpenGuidedBackup: () =>
                              unawaited(_openGuidedBackup()),
                          onOpenNodeManagement: () =>
                              unawaited(_openNodeManagement()),
                          onSwitchWalletRequested: _handleSwitchWallet,
                          onAddWalletPressed: _handleAddWallet,
                          listWalletFiles: widget.listWalletFiles,
                          isActive: _currentIndex == 3,
                        )
                      else
                        const SizedBox.shrink(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: _buildBottomNavBar(context, tokens),
      ),
    );
  }

  Widget _buildCompromisedDeviceBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('mobile_compromised_device_banner'),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        border: Border(bottom: BorderSide(color: tokens.warningBorder)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.gpp_maybe_outlined,
              size: 16,
              color: tokens.warning,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.deviceSecurityWarning,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.warning,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.l10n.deviceAppearsRootedOrJailbroken,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('mobile_compromised_device_dismiss_button'),
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            color: tokens.textSecondary,
            tooltip: context.l10n.dismiss,
            onPressed: () =>
                setState(() => _compromisedBannerDismissed = true),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, SyriusThemeTokens tokens) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: BoxDecoration(
        color: tokens.shellBackground,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            'S Y R I U S',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 3.2,
              color: tokens.textMuted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _buildNodeTelemetryPill(context, tokens),
            ),
          ),
          _buildNotificationsBellButton(context, tokens),
          IconButton(
            key: const Key('mobile_shell_lock_button'),
            visualDensity: VisualDensity.compact,
            iconSize: 20,
            color: tokens.textSecondary,
            tooltip: context.l10n.lock,
            onPressed: widget.onLockPressed,
            icon: const Icon(Icons.lock_outline_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationsBellButton(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final NotificationsBloc? notifBloc = _tryReadNotificationsBloc(context);
    Widget buildBell({required bool hasUnread}) {
      return IconButton(
        key: const Key('mobile_shell_notifications_button'),
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        color: hasUnread ? tokens.textPrimary : tokens.textSecondary,
        tooltip: context.l10n.notifications,
        onPressed: () => unawaited(_openNotificationsSheet()),
        icon: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Icon(
              hasUnread
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_none_rounded,
            ),
            if (hasUnread)
              Positioned(
                top: -1,
                right: -1,
                child: Container(
                  key: const Key('mobile_shell_notifications_unread_dot'),
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: tokens.znnGreen,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tokens.shellBackground,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    if (notifBloc == null) {
      return buildBell(hasUnread: _hasPendingWalletConnectApprovals());
    }

    return BlocBuilder<NotificationsBloc, NotificationsState>(
      bloc: notifBloc,
      builder: (_, NotificationsState state) {
        final bool hasUnread =
            !_notificationsSheetOpen &&
            (state.revision > _lastReadNotificationRevision ||
                _hasPendingWalletConnectApprovals());
        return buildBell(hasUnread: hasUnread);
      },
    );
  }

  Widget _buildNodeTelemetryPill(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final NodeSyncStatusCubit? syncCubit = _tryReadSyncCubit(context);
    return ValueListenableBuilder<NodeConnectionSnapshot>(
      valueListenable: NodeUtils.connectionStateListenable,
      builder: (_, NodeConnectionSnapshot snapshot, _) {
        final int? liveNodeChainId =
            snapshot.connectedNodeChainId ?? kNodeChainId;
        final int clientChainId = snapshot.clientChainId;
        final bool chainMismatch =
            liveNodeChainId != null && liveNodeChainId != clientChainId;
        if (syncCubit == null) {
          return _nodeChip(
            context,
            tokens,
            label: chainMismatch
                ? context.l10n.chainAndClientNumber(
                    liveNodeChainId,
                    clientChainId,
                  )
                : _activeNetwork.name,
            tone: chainMismatch
                ? SyriusBadgeTone.warning
                : SyriusBadgeTone.neutral,
          );
        }

        return BlocBuilder<NodeSyncStatusCubit, NodeSyncStatusState>(
          bloc: syncCubit,
          builder: (BuildContext context, NodeSyncStatusState state) {
            final SyncInfo? info = state.data?.second;
            final SyncState syncState = info?.state ?? SyncState.unknown;
            final int height = info?.currentHeight ?? 0;
            final SyriusBadgeTone tone = switch (state.status) {
              TimerStatus.failure => SyriusBadgeTone.error,
              _ when chainMismatch => SyriusBadgeTone.warning,
              TimerStatus.success when syncState == SyncState.syncDone =>
                SyriusBadgeTone.success,
              TimerStatus.success when syncState == SyncState.syncing =>
                SyriusBadgeTone.warning,
              TimerStatus.success when height > 0 => SyriusBadgeTone.success,
              _ => SyriusBadgeTone.neutral,
            };
            final String label = chainMismatch
                ? context.l10n.chainAndClientNumber(
                    liveNodeChainId,
                    clientChainId,
                  )
                : (height > 0
                      ? '#${_intFormat.format(height)}'
                      : _activeNetwork.name);
            return _nodeChip(context, tokens, label: label, tone: tone);
          },
        );
      },
    );
  }

  Widget _nodeChip(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String label,
    required SyriusBadgeTone tone,
  }) {
    return InkWell(
      key: const Key('mobile_node_telemetry_pill'),
      borderRadius: BorderRadius.circular(999),
      onTap: () => unawaited(_openNodeManagement()),
      child: SyriusStatusBadge(label: label, tone: tone, leadingDot: true),
    );
  }

  NodeSyncStatusCubit? _tryReadSyncCubit(BuildContext context) {
    try {
      return context.read<NodeSyncStatusCubit>();
    } on Object {
      return null;
    }
  }

  Widget _buildPowBanner(BuildContext context, SyriusThemeTokens tokens) {
    if (!sl.isRegistered<PowGeneratingStatusBloc>()) {
      return const SizedBox.shrink();
    }
    final PowGeneratingStatusBloc powBloc = sl<PowGeneratingStatusBloc>();
    return BlocBuilder<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      bloc: powBloc,
      builder: (BuildContext context, PowGeneratingStatusState state) {
        if (!state.isGenerating) {
          return const SizedBox.shrink();
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: tokens.infoSurface,
          child: Row(
            children: <Widget>[
              Icon(Icons.bolt_rounded, size: 15, color: tokens.infoForeground),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.l10n.generatingPlasma,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.infoForeground,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBottomNavBar(BuildContext context, SyriusThemeTokens tokens) {
    final List<({IconData icon, IconData activeIcon, String label, Key key})>
    items = <({IconData icon, IconData activeIcon, String label, Key key})>[
      (
        icon: Icons.home_outlined,
        activeIcon: Icons.home_rounded,
        label: context.l10n.wallet,
        key: const Key('mobile_nav_wallet'),
      ),
      (
        icon: Icons.receipt_long_outlined,
        activeIcon: Icons.receipt_long_rounded,
        label: context.l10n.activity,
        key: const Key('mobile_nav_activity'),
      ),
      (
        icon: Icons.bolt_outlined,
        activeIcon: Icons.bolt_rounded,
        label: context.l10n.earn,
        key: const Key('mobile_nav_earn'),
      ),
      (
        icon: Icons.settings_outlined,
        activeIcon: Icons.settings_rounded,
        label: context.l10n.settings,
        key: const Key('mobile_nav_settings'),
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < items.length; i++)
                Expanded(
                  child: _buildNavDestination(
                    tokens,
                    key: items[i].key,
                    icon: _currentIndex == i
                        ? items[i].activeIcon
                        : items[i].icon,
                    label: items[i].label,
                    selected: _currentIndex == i,
                    onTap: () => _selectTab(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavDestination(
    SyriusThemeTokens tokens, {
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final Color fg = selected ? tokens.znnGreen : tokens.textSecondary;
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? tokens.railActiveSurface : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: selected ? Border.all(color: tokens.border) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 20, color: fg),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
