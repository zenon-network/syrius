import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show LicenseEntry, LicenseParagraph, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_contacts_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_node_management_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_wallet_connect_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_wallet_tab.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/metadata.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Mobile adaptation of the Syrius Settings screen (Screens 30–38) grouping
/// Connections, Security, Wallet & Display, and About into crisp hairline
/// [SyriusCard] panels while omitting desktop-only items.
class MobileSettingsTab extends StatefulWidget {
  /// Creates a [MobileSettingsTab].
  const MobileSettingsTab({
    required this.network,
    required this.onChangeAutoLockTime,
    this.mobileAuthService,
    this.mobilePrivacyScreenService,
    this.backupStatusCubit,
    this.backupStore,
    this.onOpenGuidedBackup,
    this.backupSecurityHooks,
    this.confirmSeedBuilder,
    this.decryptWalletFile,
    this.authenticateAndLoadMnemonic,
    this.onOpenNodeManagement,
    this.onNodeChanged,
    this.onSwitchWalletRequested,
    this.onAddWalletPressed,
    this.listWalletFiles,
    this.isActive = true,
    super.key,
  });

  /// Active network context shown in Node & About rows.
  final WalletNetwork network;

  /// Invoked after the auto-lock interval is updated.
  final Future<void> Function() onChangeAutoLockTime;

  /// Optional auth service override for testing.
  final MobileAuthService? mobileAuthService;

  /// Optional privacy screen service override for testing.
  final MobilePrivacyScreenService? mobilePrivacyScreenService;

  /// Optional wallet backup status cubit override for testing or shell wiring.
  final WalletBackupStatusCubit? backupStatusCubit;

  /// Optional backup store override when [backupStatusCubit] is not provided.
  final WalletBackupStore? backupStore;

  /// Optional callback invoked when the user taps the unified backup tile.
  final VoidCallback? onOpenGuidedBackup;

  /// Optional capture protection / screenshot listener hooks for guided backup.
  final WalletBackupSecurityHooks? backupSecurityHooks;

  /// Optional 3-word confirmation quiz builder seam for guided backup.
  final SeedSpotCheckQuizBuilder? confirmSeedBuilder;

  /// Optional keystore decryptor override for testing fresh re-authentication.
  final WalletBackupDecryptor? decryptWalletFile;

  /// Optional fresh re-authentication override for testing Seed Vault export.
  final Future<String?> Function(BuildContext context)?
  authenticateAndLoadMnemonic;

  /// Optional callback invoked when the user taps the Node Management row.
  ///
  /// When provided (for example by `MobileAppShell`), allows the shell to own
  /// navigation and keep its active [WalletNetwork] synchronized.
  final VoidCallback? onOpenNodeManagement;

  /// Optional callback invoked when a node switch completes from standalone
  /// navigation.
  final void Function(String node, int chainId)? onNodeChanged;

  /// Optional callback invoked when the user chooses a different wallet from
  /// the Wallets sheet.
  final Future<void> Function(WalletFileEntry entry)? onSwitchWalletRequested;

  /// Optional callback invoked when the user taps "Add a wallet".
  final VoidCallback? onAddWalletPressed;

  /// Optional wallet discovery override for widget testing.
  final Future<List<WalletFileEntry>> Function()? listWalletFiles;

  /// Whether Settings is currently the visible tab inside a retained shell.
  final bool isActive;

  @override
  State<MobileSettingsTab> createState() => _MobileSettingsTabState();
}

class _MobileSettingsTabState extends State<MobileSettingsTab> {
  late final MobileAuthService _authService =
      widget.mobileAuthService ?? resolveMobileAuthService();
  late final MobilePrivacyScreenService _privacyService =
      widget.mobilePrivacyScreenService ?? resolveMobilePrivacyScreenService();

  late WalletNetwork _activeNetwork = widget.network;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  bool _biometricBusy = false;
  bool _privacyEnabled = kMobilePrivacyScreenDefaultValue;

  /// The user's auto-erase choice, or `null` while the default applies.
  bool? _autoEraseChoice;
  bool _autoEraseBusy = false;
  double _autoEraseLimit = kAutoEraseNumAttemptsDefault;
  bool _autoReceiveEnabled = kAutoReceiveDefaultValue;
  bool _autoReceiveBusy = false;
  int _autoLockMinutes = kMobileAutoLockWalletDefaultIntervalMinutes;
  List<WalletFileEntry> _wallets = const <WalletFileEntry>[];
  bool _linksExpanded = false;
  bool _deviceExpanded = false;

  static const List<int> _kAutoLockOptions = <int>[1, 2, 5, 15, 30];
  static const List<int> _kAutoEraseAttemptOptions = <int>[3, 5, 10];
  static const List<MapEntry<String, String>> _kExplorers =
      <MapEntry<String, String>>[
        MapEntry<String, String>('explorer.zenon.network', kExplorer),
        MapEntry<String, String>(
          'zenonhub.io/explorer',
          kHubCommunityExplorer,
        ),
      ];

  @override
  void initState() {
    super.initState();
    _privacyEnabled = _privacyService.isEnabled;
    _autoLockMinutes = effectiveMobileAutoLockMinutes(kAutoLockWalletMinutes);
    _autoReceiveEnabled = _readAutoReceivePref();
    mobileAutoReceivePrefRevision.addListener(_syncAutoReceivePref);
    _loadAutoEraseState();
    unawaited(_loadBiometricState());
    unawaited(_loadWallets());
  }

  @override
  void dispose() {
    mobileAutoReceivePrefRevision.removeListener(_syncAutoReceivePref);
    super.dispose();
  }

  bool _readAutoReceivePref() {
    try {
      return sharedPrefsService?.get(
                kAutoReceiveKey,
                defaultValue: kAutoReceiveDefaultValue,
              )
              as bool? ??
          kAutoReceiveDefaultValue;
    } on Object {
      return kAutoReceiveDefaultValue;
    }
  }

  void _syncAutoReceivePref() {
    if (!mounted || _autoReceiveBusy) {
      return;
    }
    final bool stored = _readAutoReceivePref();
    if (stored != _autoReceiveEnabled) {
      setState(() => _autoReceiveEnabled = stored);
    }
  }

  Future<void> _loadWallets() async {
    final List<WalletFileEntry> wallets = await loadMobileWalletEntries(
      listWalletFiles: widget.listWalletFiles,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _wallets = wallets;
    });
  }

  String _walletsSubtitle(BuildContext context) {
    WalletFileEntry? active;
    for (final WalletFileEntry entry in _wallets) {
      if (WalletUtils.isSameWalletPath(entry.path, kWalletPath)) {
        active = entry;
        break;
      }
    }
    active ??= _wallets.isNotEmpty ? _wallets.first : null;
    final String activeName = active != null
        ? formatMobileWalletDisplayName(
            active,
            fallbackDisplayName: context.l10n.mainWallet,
          )
        : WalletUtils.walletDisplayName(
            kWalletPath,
            fallbackLabel: context.l10n.mainWallet,
          );
    final int count = _wallets.isNotEmpty
        ? _wallets.length
        : (kWalletPath != null && kWalletPath!.isNotEmpty ? 1 : 0);
    if (count <= 0) {
      return activeName;
    }
    return '$activeName · ${context.l10n.walletsCount(count)}';
  }

  Future<void> _openWalletsSheet(BuildContext context) async {
    await showMobileWalletSwitcherSheet(
      context: context,
      listWalletFiles: widget.listWalletFiles,
      onSwitchWalletRequested: widget.onSwitchWalletRequested,
      onAddWalletPressed: widget.onAddWalletPressed,
      backupStore: widget.backupStore,
    );
    if (mounted) {
      await _loadWallets();
    }
  }

  @override
  void didUpdateWidget(covariant MobileSettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.network != widget.network) {
      _activeNetwork = widget.network;
    }
    if (!oldWidget.isActive && widget.isActive) {
      _syncAutoReceivePref();
    }
  }

  void _loadAutoEraseState() {
    final dynamic storedLimit = sharedPrefsService?.get(
      kAutoEraseNumAttemptsKey,
    );
    final dynamic storedEnabled = sharedPrefsService?.get(kAutoEraseEnabledKey);
    _autoEraseLimit = storedLimit is num && storedLimit > 0
        ? storedLimit.toDouble()
        : ((kAutoEraseWalletLimit != null && kAutoEraseWalletLimit! > 0)
              ? kAutoEraseWalletLimit!
              : kAutoEraseNumAttemptsDefault);
    _autoEraseChoice = storedEnabled is bool
        ? storedEnabled
        : kAutoEraseWalletEnabled;
  }

  Future<void> _loadBiometricState() async {
    final bool available = await _authService.isBiometricAvailable();
    final bool enabled =
        available && await _authService.isBiometricUnlockEnabled();
    if (!mounted) {
      return;
    }
    setState(() {
      _biometricAvailable = available;
      _biometricEnabled = enabled;
    });
  }

  Future<void> _toggleBiometrics(bool nextValue) async {
    if (_biometricBusy) {
      return;
    }
    if (!nextValue) {
      setState(() => _biometricBusy = true);
      try {
        await _authService.disableBiometricUnlock();
        if (mounted) {
          setState(() => _biometricEnabled = false);
        }
      } on Object catch (error) {
        if (mounted) {
          unawaited(
            NotificationUtils.sendNotificationError(
              error,
              context.l10n.biometricAuthenticationFailed,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _biometricBusy = false);
        }
      }
      return;
    }

    final String? password = await showMaterialDialog<String>(
      context: context,
      builder: (_) => const _MobileBiometricPasswordDialog(),
    );
    if (!mounted || password == null || password.isEmpty) {
      return;
    }

    setState(() => _biometricBusy = true);
    try {
      final String? walletPath = kWalletPath;
      if (walletPath != null && walletPath.isNotEmpty) {
        final WalletFile verified = await WalletUtils.decryptWalletFile(
          walletPath,
          password,
        );
        await verified.close();
      }
      if (!mounted) {
        return;
      }
      final bool enabled = await _authService.enableBiometricUnlock(
        password: password,
        localizedReason: context.l10n.unlockYourSyriusWallet,
      );
      if (mounted) {
        setState(() => _biometricEnabled = enabled);
      }
    } on Object catch (error) {
      if (mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.biometricAuthenticationFailed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _biometricBusy = false);
      }
    }
  }

  Future<void> _togglePrivacyScreen(bool enabled) async {
    final bool previousEnabled = _privacyEnabled;
    setState(() => _privacyEnabled = enabled);
    try {
      final bool applied = await _privacyService.setEnabled(enabled: enabled);
      if (!mounted) {
        return;
      }
      if (!applied) {
        setState(() => _privacyEnabled = previousEnabled);
        if (sl.isRegistered<NotificationsBloc>()) {
          unawaited(
            NotificationUtils.sendNotificationError(
              enabled
                  ? context.l10n.couldNotEnableScreenProtection
                  : StateError('Failed to update privacy screen protection'),
              context.l10n.somethingWentWrong,
            ),
          );
        }
        return;
      }
      setState(() => _privacyEnabled = _privacyService.isEnabled);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _privacyEnabled = previousEnabled);
        if (sl.isRegistered<NotificationsBloc>()) {
          unawaited(
            NotificationUtils.sendNotificationError(
              error,
              context.l10n.somethingWentWrong,
            ),
          );
        }
      }
    }
  }

  Future<void> _toggleAutoErase(bool enabled) => _saveAutoErase(
    enabled: enabled,
    limit: _autoEraseLimit > 0 ? _autoEraseLimit : kAutoEraseNumAttemptsDefault,
  );

  Future<void> _updateAutoEraseAttemptLimit(int attempts) async {
    if (attempts > 0) {
      await _saveAutoErase(enabled: true, limit: attempts.toDouble());
    }
  }

  Future<void> _saveAutoErase({
    required bool enabled,
    required double limit,
  }) async {
    if (_autoEraseBusy) {
      return;
    }
    final bool? previousChoice = _autoEraseChoice;
    final double previousLimit = _autoEraseLimit;
    final Object? previousStoredLimit = sharedPrefsService?.get(
      kAutoEraseNumAttemptsKey,
    );
    final bool isFirstChoice =
        sharedPrefsService?.get(kAutoEraseEnabledKey) is! bool;
    setState(() {
      _autoEraseChoice = enabled;
      _autoEraseLimit = limit;
      _autoEraseBusy = true;
    });
    bool firstChoiceWritten = false;
    bool limitWritten = false;
    try {
      if (isFirstChoice) {
        // Save the first choice before the limit: a stored limit without a
        // choice counts as "on", so a save that stops halfway must not leave
        // one behind.
        await sharedPrefsService?.put(kAutoEraseEnabledKey, enabled);
        firstChoiceWritten = true;
      }
      // Match desktop SettingsSecurityBloc persistence semantics: never write 0
      // to kAutoEraseNumAttemptsKey so older releases cannot interpret Off as
      // an immediate-erase threshold on downgrade.
      if (enabled ||
          previousStoredLimit is! num ||
          previousStoredLimit.toDouble() != limit) {
        await sharedPrefsService?.put(kAutoEraseNumAttemptsKey, limit);
        limitWritten = true;
      }
      if (!isFirstChoice) {
        await sharedPrefsService?.put(kAutoEraseEnabledKey, enabled);
      }
      kAutoEraseWalletLimit = limit;
      kAutoEraseWalletEnabled = enabled;
    } on Object catch (error) {
      // If a rollback fails too, keep globals and UI aligned with what is
      // stored.
      bool? resolvedChoice = previousChoice;
      double resolvedLimit = previousLimit;
      if (firstChoiceWritten) {
        try {
          await sharedPrefsService?.put(kAutoEraseEnabledKey, null);
        } on Object {
          resolvedChoice = enabled;
          kAutoEraseWalletEnabled = enabled;
        }
      }
      if (limitWritten && sharedPrefsService != null) {
        try {
          await sharedPrefsService!.put(
            kAutoEraseNumAttemptsKey,
            previousStoredLimit,
          );
        } on Object {
          resolvedLimit = limit;
          kAutoEraseWalletLimit = limit;
        }
      }
      if (mounted) {
        setState(() {
          _autoEraseChoice = resolvedChoice;
          _autoEraseLimit = resolvedLimit;
        });
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.errorConfirmingAutoEraseLimit,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _autoEraseBusy = false);
      }
    }
  }

  Future<void> _confirmDeleteCache(BuildContext context) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.deleteCache,
      description:
          '${context.l10n.nodeDataAndNotificationsLabelsStay}\n\n'
          '${context.l10n.deleteWalletCacheAndRestartApp}',
      confirmLabel: context.l10n.delete,
      destructive: true,
      leadingIcon: Icons.warning_amber_rounded,
    );
    if ((confirmed ?? false) && context.mounted) {
      NavigationUtils.pushReplacement(
        context,
        const SplashScreen(deleteCacheFlow: true),
      );
    }
  }

  Future<void> _openManageWalletsSheet(BuildContext context) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (_) => _MobileManageWalletsSheet(
        listWalletFiles: widget.listWalletFiles,
        onSwitchWalletRequested: widget.onSwitchWalletRequested,
        onAddWalletPressed: widget.onAddWalletPressed,
        mobileAuthService: _authService,
      ),
    );
    if (mounted) {
      await _loadWallets();
    }
  }

  Future<void> _openLicencesSheet(BuildContext context) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (_) => const _MobileLicencesSheet(),
    );
  }

  TextScalingNotifier? _tryWatchTextScaling(BuildContext context) {
    try {
      return context.watch<TextScalingNotifier>();
    } on Object {
      return null;
    }
  }

  Future<void> _updateAutoLockMinutes(int minutes) async {
    final int clamped = effectiveMobileAutoLockMinutes(minutes);
    setState(() => _autoLockMinutes = clamped);
    kAutoLockWalletMinutes = clamped;
    await sharedPrefsService?.put(kAutoLockWalletMinutesKey, clamped);
    await sharedPrefsService?.put(kAutoLockEnabledKey, true);
    await widget.onChangeAutoLockTime();
  }

  Future<void> _toggleAutoReceive(bool enabled) async {
    if (_autoReceiveBusy) {
      return;
    }
    final bool previousEnabled = _autoReceiveEnabled;
    setState(() {
      _autoReceiveEnabled = enabled;
      _autoReceiveBusy = true;
    });
    try {
      await sharedPrefsService?.put(kAutoReceiveKey, enabled);
      mobileAutoReceivePrefRevision.value++;
      if (sl.isRegistered<AutoReceiveTxWorker>()) {
        if (enabled) {
          unawaited(sl<AutoReceiveTxWorker>().autoReceive());
        } else {
          sl<AutoReceiveTxWorker>().clearPool();
        }
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _autoReceiveEnabled = previousEnabled);
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.somethingWentWrong,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _autoReceiveBusy = false);
      }
    }
  }

  Future<void> _openChangePassword(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const MobileChangePasswordScreen(),
      ),
    );
    if (!mounted) {
      return;
    }
    await _loadBiometricState();
  }

  Future<void> _openNodeManagement(BuildContext context) async {
    if (widget.onOpenNodeManagement != null) {
      widget.onOpenNodeManagement!();
      return;
    }
    final String? nodeBefore = kCurrentNode;
    final int? chainIdBefore = kNodeChainId;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MobileNodeManagementScreen(
          onNodeChanged: (String node, int chainId) {
            _syncLocalNetwork(node: node, chainId: chainId);
            widget.onNodeChanged?.call(node, chainId);
          },
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (kCurrentNode != nodeBefore || kNodeChainId != chainIdBefore) {
      _syncLocalNetwork(node: kCurrentNode, chainId: kNodeChainId);
    }
  }

  void _syncLocalNetwork({String? node, int? chainId}) {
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

  WalletBackupStatusCubit? _resolveBackupCubit(BuildContext context) {
    if (widget.backupStatusCubit != null) {
      return widget.backupStatusCubit;
    }
    try {
      return context.read<WalletBackupStatusCubit>();
    } on Object {
      return null;
    }
  }

  Future<void> _openGuidedBackupFlow(BuildContext context) async {
    final VoidCallback? override = widget.onOpenGuidedBackup;
    if (override != null) {
      override();
      return;
    }
    await openGuidedWalletBackup(
      context: context,
      backupStatusCubit: _resolveBackupCubit(context),
      backupStore: widget.backupStore,
      mobileAuthService: _authService,
      decryptWalletFile: widget.decryptWalletFile,
      securityHooks:
          widget.backupSecurityHooks ??
          WalletBackupSecurityHooks.fromPrivacyService(_privacyService),
      confirmSeedBuilder: widget.confirmSeedBuilder,
    );
    if (mounted && context.mounted) {
      _resolveBackupCubit(context)?.refresh();
      setState(() {});
    }
  }

  Future<void> _markExportedBackupComplete(BuildContext context) async {
    final WalletBackupStatusCubit? cubit = _resolveBackupCubit(context);
    if (cubit != null) {
      await cubit.markBackedUp();
    } else {
      await (widget.backupStore ?? WalletBackupStore()).markBackedUp();
    }
    unawaited(HapticFeedback.mediumImpact());
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openExportSeedVault(BuildContext context) async {
    final WalletFile? walletFile = kWalletFile;
    if (walletFile == null || walletFile.isHardwareWallet) {
      return;
    }
    try {
      final WalletBackupStatusCubit? cubit = _resolveBackupCubit(context);
      final bool isBackedUp = cubit != null
          ? cubit.state.isBackedUp
          : await (widget.backupStore ?? WalletBackupStore())
                .isWalletBackedUp();
      if (!context.mounted) {
        return;
      }
      final Future<String?> Function(BuildContext)? authOverride =
          widget.authenticateAndLoadMnemonic;
      final String? mnemonic = authOverride != null
          ? await authOverride(context)
          : await authenticateAndLoadBackupMnemonic(
              context: context,
              walletFile: walletFile,
              mobileAuthService: _authService,
              decryptWalletFile: widget.decryptWalletFile,
              allowBiometrics: !isBackedUp,
            );
      if (!context.mounted || mnemonic == null || mnemonic.isEmpty) {
        return;
      }
      NavigationUtils.push(
        context,
        ExportWalletInfoScreen(
          mnemonic,
          backupWalletFlow: true,
          onExportSuccess: () => _markExportedBackupComplete(context),
        ),
      );
    } on Object catch (error) {
      if (context.mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.errorAccessingWalletForBackup,
          ),
        );
      }
    }
  }

  Future<void> _openAddressesSheet(BuildContext context) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (_) => BlocProvider<SettingsAddressesBloc>(
        create: (_) => SettingsAddressesBloc(),
        child: _MobileAddressesSheet(
          onAddressSelected: (String addr) {
            if (!mounted) {
              return;
            }
            this.context.read<SelectedAddressNotifier>().changeSelectedAddress(
              addr,
            );
            refreshMobileAddressScopedBlocs(this.context, addr);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppThemeNotifier themeNotifier = context.watch<AppThemeNotifier>();
    final TextScalingNotifier? scaleNotifier = _tryWatchTextScaling(context);
    final ThemeMode currentTheme =
        themeNotifier.currentThemeMode ?? kDefaultThemeMode;
    final TextScaling rawScale =
        scaleNotifier?.currentTextScaling ?? TextScaling.normal;
    final TextScaling normalizedScale = switch (rawScale) {
      TextScaling.small => TextScaling.small,
      TextScaling.large || TextScaling.huge => TextScaling.large,
      TextScaling.normal || TextScaling.system => TextScaling.normal,
    };
    final int clientChainId = getChainIdentifier();
    final bool onMainnet = clientChainId == kChainIdDefaultValue;
    final String shortCommit = gitCommitHash.length > 8
        ? gitCommitHash.substring(0, 8)
        : gitCommitHash;
    // Both are empty in builds made without the SYRIUS_GIT_* defines.
    final String commitSummary = <String>[
      shortCommit,
      gitCommitDate,
    ].where((String part) => part.isNotEmpty).join(' · ');
    final List<MapEntry<String, String>> communityLinks =
        <MapEntry<String, String>>[
          MapEntry<String, String>(context.l10n.zenonNetwork, kWebsite),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunityForum,
            kOrgCommunityForum,
          ),
          MapEntry<String, String>(context.l10n.zenonTools, kTools),
          MapEntry<String, String>(context.l10n.zenonHub, kHubCommunityWebsite),
          MapEntry<String, String>(context.l10n.zenonExplorer, kExplorer),
          MapEntry<String, String>(
            context.l10n.zenonHubExplorer,
            kHubCommunityExplorer,
          ),
          MapEntry<String, String>(context.l10n.zenonGithub, kGithub),
          MapEntry<String, String>(context.l10n.zenonDiscord, kDiscord),
          MapEntry<String, String>(context.l10n.zenonTelegram, kTelegram),
          MapEntry<String, String>(context.l10n.zenonWiki, kWiki),
          MapEntry<String, String>(context.l10n.zenonWhitepaper, kWhitepaper),
        ];

    return Selector<AppUiPreferencesNotifier, (bool, bool, String, int)>(
      selector: (_, AppUiPreferencesNotifier prefs) => (
        prefs.hideBalances,
        prefs.showFiatValues,
        prefs.selectedExplorer,
        prefs.contacts.length,
      ),
      builder:
          (
            BuildContext context,
            (bool, bool, String, int) uiSlice,
            _,
          ) {
            final bool hideBalances = uiSlice.$1;
            final bool showFiatValues = uiSlice.$2;
            final String selectedExplorer = uiSlice.$3;
            final int contactsCount = uiSlice.$4;

            return ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: <Widget>[
                _buildSectionTitle(tokens, context.l10n.network),
                const SizedBox(height: 6),
                _buildCardGroup(<Widget>[
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_wallet_connect_tile'),
                    icon: Icons.link_rounded,
                    title: context.l10n.walletConnect,
                    subtitle: context.l10n.apps,
                    onTap: () => NavigationUtils.push(
                      context,
                      const MobileWalletConnectScreen(),
                    ),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_node_tile'),
                    icon: Icons.language_rounded,
                    title: context.l10n.nodeManagement,
                    subtitle: _activeNetwork.rpcUrl.isNotEmpty
                        ? (_activeNetwork.rpcUrl.contains('://')
                              ? InputValidators.redactNodeUrlForDisplay(
                                  _activeNetwork.rpcUrl,
                                )
                              : _activeNetwork.rpcUrl)
                        : _activeNetwork.name,
                    onTap: () => unawaited(_openNodeManagement(context)),
                  ),
                ]),
                const SizedBox(height: 16),
                _buildSecuritySectionHeader(context, tokens),
                const SizedBox(height: 6),
                _buildCardGroup(<Widget>[
                  if (_biometricAvailable) ...<Widget>[
                    SwitchListTile(
                      key: const Key('mobile_settings_biometric_switch'),
                      value: _biometricEnabled,
                      title: Text(
                        context.l10n.biometricUnlock,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        context.l10n.biometricUnlockDescription,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: tokens.textMuted,
                        ),
                      ),
                      onChanged: _biometricBusy
                          ? null
                          : (bool val) => unawaited(_toggleBiometrics(val)),
                    ),
                    const SyriusDivider(),
                  ],
                  SwitchListTile(
                    key: const Key('mobile_settings_privacy_switch'),
                    value: _privacyEnabled,
                    title: Text(
                      context.l10n.privacyScreen,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      context.l10n.privacyScreenDescription,
                      style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                    ),
                    onChanged: (bool val) =>
                        unawaited(_togglePrivacyScreen(val)),
                  ),
                  const SyriusDivider(),
                  _buildAutoEraseControls(context, tokens),
                  const SyriusDivider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Builder(
                      builder: (BuildContext context) {
                        final int effectiveAutoLock =
                            effectiveMobileAutoLockMinutes(_autoLockMinutes);
                        final List<int> autoLockOptions =
                            _kAutoLockOptions.contains(effectiveAutoLock)
                            ? _kAutoLockOptions
                            : (<int>[..._kAutoLockOptions, effectiveAutoLock]
                                ..sort());
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              context.l10n.autoLockWallet,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SyriusSegmentedControl<int>(
                                key: const Key(
                                  'mobile_settings_auto_lock_control',
                                ),
                                compact: true,
                                selected: effectiveAutoLock,
                                onChanged: (int minutes) =>
                                    unawaited(_updateAutoLockMinutes(minutes)),
                                options: autoLockOptions
                                    .map(
                                      (int m) => SyriusSegmentOption<int>(
                                        value: m,
                                        label: context.l10n.minutesCount(m),
                                      ),
                                    )
                                    .toList(growable: false),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_change_password_tile'),
                    icon: Icons.password_rounded,
                    title: context.l10n.changePassword,
                    onTap: () => unawaited(_openChangePassword(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_backup_tile'),
                    icon: Icons.shield_outlined,
                    title: context.l10n.backUpRecoveryPhrase,
                    subtitle: context.l10n.recoveryPhraseOrEncryptedVault,
                    onTap: () => unawaited(_openGuidedBackupFlow(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_export_seed_vault_tile'),
                    icon: Icons.upload_file_rounded,
                    title: context.l10n.exportEncryptedSeedVault,
                    onTap: () => unawaited(_openExportSeedVault(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    icon: Icons.delete_forever_outlined,
                    title: context.l10n.resetWallet,
                    destructive: true,
                    onTap: () => NavigationUtils.push(
                      context,
                      const ResetWalletScreen(),
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                _buildSectionTitle(tokens, context.l10n.wallet),
                const SizedBox(height: 6),
                _buildCardGroup(<Widget>[
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_wallets_tile'),
                    icon: Icons.account_balance_wallet_outlined,
                    title: context.l10n.wallets,
                    subtitle: _walletsSubtitle(context),
                    onTap: () => unawaited(_openWalletsSheet(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_manage_wallets_tile'),
                    icon: Icons.tune_rounded,
                    title: context.l10n.renameRemoveAdd,
                    subtitle: context.l10n.walletsCount(
                      _wallets.isNotEmpty ? _wallets.length : 1,
                    ),
                    onTap: () => unawaited(_openManageWalletsSheet(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_addresses_tile'),
                    icon: Icons.bookmark_border_rounded,
                    title: context.l10n.addresses,
                    subtitle: '${kDefaultAddressList.length}',
                    onTap: () => unawaited(_openAddressesSheet(context)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_contacts_tile'),
                    icon: Icons.contacts_outlined,
                    title: context.l10n.contacts,
                    subtitle: '$contactsCount',
                    onTap: () => unawaited(
                      showMobileContactsSheet(context: context),
                    ),
                  ),
                  const SyriusDivider(),
                  SwitchListTile(
                    key: const Key('mobile_settings_auto_receive_switch'),
                    value: _autoReceiveEnabled,
                    title: Text(
                      context.l10n.autoReceiver,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      context.l10n.automaticallyReceiveTransactions,
                      style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                    ),
                    onChanged: _autoReceiveBusy
                        ? null
                        : (bool val) => unawaited(_toggleAutoReceive(val)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_delete_cache_tile'),
                    icon: Icons.cleaning_services_outlined,
                    title: context.l10n.deleteCache,
                    subtitle: context.l10n.nodeDataAndNotificationsLabelsStay,
                    onTap: () => unawaited(_confirmDeleteCache(context)),
                  ),
                ]),
                const SizedBox(height: 16),
                _buildSectionTitle(tokens, context.l10n.display),
                const SizedBox(height: 6),
                _buildCardGroup(<Widget>[
                  SwitchListTile(
                    value: hideBalances,
                    title: Text(
                      context.l10n.hideBalances,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    onChanged: (bool val) =>
                        context.read<AppUiPreferencesNotifier>().hideBalances =
                            val,
                  ),
                  const SyriusDivider(),
                  SwitchListTile(
                    key: const Key('mobile_settings_fiat_switch'),
                    value: showFiatValues,
                    title: Text(
                      context.l10n.dollarValues,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      context.l10n.znnAndQsrAtCoingeckoPrice,
                      style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                    ),
                    onChanged: (bool val) => context
                        .read<AppUiPreferencesNotifier>()
                        .showFiatValues = val,
                  ),
                  const SyriusDivider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          context.l10n.theme,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SyriusSegmentedControl<ThemeMode>(
                            compact: true,
                            selected: currentTheme,
                            onChanged: (ThemeMode mode) {
                              themeNotifier.changeThemeMode(mode);
                              unawaited(
                                sharedPrefsService?.put(
                                  kThemeModeKey,
                                  mode.name,
                                ),
                              );
                            },
                            options: <SyriusSegmentOption<ThemeMode>>[
                              SyriusSegmentOption<ThemeMode>(
                                value: ThemeMode.system,
                                label: context.l10n.system,
                              ),
                              SyriusSegmentOption<ThemeMode>(
                                value: ThemeMode.dark,
                                label: context.l10n.dark,
                              ),
                              SyriusSegmentOption<ThemeMode>(
                                value: ThemeMode.light,
                                label: context.l10n.light,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (scaleNotifier != null) ...<Widget>[
                    const SyriusDivider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            context.l10n.textSize,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SyriusSegmentedControl<TextScaling>(
                              key: const Key(
                                'mobile_settings_text_size_control',
                              ),
                              compact: true,
                              selected: normalizedScale,
                              onChanged: (TextScaling scale) {
                                scaleNotifier.changeTextScaling(scale);
                                unawaited(
                                  sharedPrefsService?.put(
                                    kTextScalingKey,
                                    scale.name,
                                  ),
                                );
                              },
                              options: <SyriusSegmentOption<TextScaling>>[
                                SyriusSegmentOption<TextScaling>(
                                  value: TextScaling.small,
                                  label: context.l10n.small,
                                ),
                                SyriusSegmentOption<TextScaling>(
                                  value: TextScaling.normal,
                                  label: context.l10n.defaultLabel,
                                ),
                                SyriusSegmentOption<TextScaling>(
                                  value: TextScaling.large,
                                  label: context.l10n.large,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SyriusDivider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          context.l10n.explorer,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          onMainnet
                              ? context.l10n.linksFollowChainNoneOffChainOne
                              : context.l10n.noneOffChainOne,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                        if (onMainnet) ...<Widget>[
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SyriusSegmentedControl<String>(
                              key: const Key(
                                'mobile_settings_explorer_control',
                              ),
                              compact: true,
                              selected: _kExplorers.any(
                                (MapEntry<String, String> e) =>
                                    e.value == selectedExplorer,
                              )
                                  ? selectedExplorer
                                  : _kExplorers.first.value,
                              onChanged: (String url) => context
                                  .read<AppUiPreferencesNotifier>()
                                  .setSelectedExplorer(url),
                              options: _kExplorers
                                  .map(
                                    (MapEntry<String, String> e) =>
                                        SyriusSegmentOption<String>(
                                          value: e.value,
                                          label: e.key,
                                        ),
                                  )
                                  .toList(growable: false),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                _buildSectionTitle(tokens, context.l10n.about),
                const SizedBox(height: 6),
                _buildCardGroup(<Widget>[
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Syrius $kWalletVersion',
                                key: const Key('mobile_about_version_text'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            SyriusStatusBadge(label: _activeNetwork.chainId),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _activeNetwork.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                        if (commitSummary.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            commitSummary,
                            key: const Key('mobile_about_commit_text'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SyriusDivider(),
                  ListTile(
                    key: const Key('mobile_about_device_tile'),
                    leading: Icon(
                      Icons.phone_iphone_rounded,
                      size: 20,
                      color: tokens.textSecondary,
                    ),
                    title: Text(
                      context.l10n.thisDevice,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    trailing: Icon(
                      _deviceExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                    onTap: () =>
                        setState(() => _deviceExpanded = !_deviceExpanded),
                  ),
                  if (_deviceExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SyriusKeyValueRow(
                            label: context.l10n.operatingSystem,
                            labelWidth: 130,
                            value: Text(
                              Platform.operatingSystem,
                              style: tokens.monoStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                          SyriusKeyValueRow(
                            label: context.l10n.osVersion,
                            labelWidth: 130,
                            value: Text(
                              Platform.operatingSystemVersion,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.monoStyle(
                                fontSize: 11.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SyriusDivider(),
                  ListTile(
                    key: const Key('mobile_about_links_tile'),
                    leading: Icon(
                      Icons.public_rounded,
                      size: 20,
                      color: tokens.textSecondary,
                    ),
                    title: Text(
                      context.l10n.zenonNetwork,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    trailing: Icon(
                      _linksExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                    onTap: () =>
                        setState(() => _linksExpanded = !_linksExpanded),
                  ),
                  if (_linksExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: communityLinks
                            .map(
                              (MapEntry<String, String> link) =>
                                  SyriusPillButton(
                                    label: link.key,
                                    compact: true,
                                    onPressed: () => unawaited(
                                      NavigationUtils.openUrl(link.value),
                                    ),
                                  ),
                            )
                            .toList(growable: false),
                      ),
                    ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_privacy_policy_tile'),
                    icon: Icons.privacy_tip_outlined,
                    title: context.l10n.privacyPolicy,
                    onTap: () => unawaited(
                      NavigationUtils.openUrl(kPrivacyPolicyLink),
                    ),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_support_tile'),
                    icon: Icons.help_outline_rounded,
                    title: context.l10n.support,
                    onTap: () =>
                        unawaited(NavigationUtils.openUrl(kSupportLink)),
                  ),
                  const SyriusDivider(),
                  _buildNavTile(
                    tokens,
                    key: const Key('mobile_settings_licences_tile'),
                    icon: Icons.description_outlined,
                    title: context.l10n.licences,
                    onTap: () => unawaited(_openLicencesSheet(context)),
                  ),
                ]),
              ],
            );
          },
    );
  }

  Widget _buildCardGroup(List<Widget> children) {
    return SyriusCard(
      child: Material(
        type: MaterialType.transparency,
        child: Column(children: children),
      ),
    );
  }

  Widget _buildSectionTitle(SyriusThemeTokens tokens, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(title.toUpperCase(), style: tokens.microLabelStyle()),
    );
  }

  /// Rebuilds [builder] whenever the active wallet's backup status changes.
  Widget _buildWithBackupStatus(
    BuildContext context,
    Widget Function({required bool isBackedUp}) builder,
  ) {
    final WalletBackupStatusCubit? cubit = _resolveBackupCubit(context);
    if (cubit == null) {
      return builder(
        isBackedUp: (widget.backupStore ?? WalletBackupStore())
            .isBackedUpSync(),
      );
    }
    return BlocBuilder<WalletBackupStatusCubit, WalletBackupStatusState>(
      bloc: cubit,
      builder: (_, WalletBackupStatusState state) =>
          builder(isBackedUp: state.isBackedUp),
    );
  }

  Widget _buildSecuritySectionHeader(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return _buildWithBackupStatus(context, ({required bool isBackedUp}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                context.l10n.security.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.microLabelStyle(),
              ),
            ),
            const SizedBox(width: 8),
            SyriusStatusBadge(
              key: const Key('mobile_settings_backup_status_badge'),
              label: isBackedUp
                  ? context.l10n.backedUp
                  : context.l10n.notBackedUp,
              tone: isBackedUp
                  ? SyriusBadgeTone.success
                  : SyriusBadgeTone.warning,
              icon: isBackedUp
                  ? Icons.check_circle_outline_rounded
                  : Icons.warning_amber_rounded,
            ),
          ],
        ),
      );
    });
  }

  Widget _buildAutoEraseControls(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return _buildWithBackupStatus(context, ({required bool isBackedUp}) {
      final bool isEnabled = _autoEraseChoice ?? isBackedUp;
      return Column(
        children: <Widget>[
          SwitchListTile(
            key: const Key('mobile_settings_auto_erase_switch'),
            value: isEnabled,
            title: Text(
              context.l10n.autoEraseWallet,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
            subtitle: Text(
              isEnabled
                  ? context.l10n.eraseAfterFailedPasswordAttempts(
                      _autoEraseLimit.toInt(),
                    )
                  : (_autoEraseChoice == null
                        ? context.l10n.offUntilWalletIsBackedUp
                        : context.l10n.off),
              style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            onChanged: _autoEraseBusy
                ? null
                : (bool val) => unawaited(_toggleAutoErase(val)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SyriusSegmentedControl<int>(
                  key: const Key(
                    'mobile_settings_auto_erase_attempts_control',
                  ),
                  compact: true,
                  selected: isEnabled ? _autoEraseLimit.toInt() : 0,
                  onChanged: _autoEraseBusy
                      ? (_) {}
                      : (int value) {
                          if (value <= 0) {
                            unawaited(_toggleAutoErase(false));
                          } else {
                            unawaited(_updateAutoEraseAttemptLimit(value));
                          }
                        },
                  options: <SyriusSegmentOption<int>>[
                    SyriusSegmentOption<int>(value: 0, label: context.l10n.off),
                    for (final int attempts in _kAutoEraseAttemptOptions)
                      SyriusSegmentOption<int>(
                        value: attempts,
                        label: '$attempts',
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildNavTile(
    SyriusThemeTokens tokens, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Key? key,
    String? subtitle,
    bool destructive = false,
  }) {
    final Color fg = destructive ? tokens.error : tokens.textPrimary;
    return ListTile(
      key: key,
      leading: Icon(
        icon,
        size: 20,
        color: destructive ? tokens.error : tokens.textSecondary,
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: fg,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
            )
          : null,
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: tokens.textMuted,
      ),
      onTap: onTap,
    );
  }
}

enum _MobileAddressSheetTab { addresses, contacts }

class _MobileAddressesSheet extends StatefulWidget {
  const _MobileAddressesSheet({required this._onAddressSelected});

  final void Function(String address) _onAddressSelected;

  @override
  State<_MobileAddressesSheet> createState() => _MobileAddressesSheetState();
}

class _MobileAddressesSheetState extends State<_MobileAddressesSheet> {
  static final NumberFormat _balFmt = NumberFormat('#,##0.##');
  _MobileAddressSheetTab _tab = _MobileAddressSheetTab.addresses;

  void _onLabelError(BuildContext context, SettingsAddressesState state) {
    final SettingsAddressLabelError? error = state.labelError;
    if (error == null) {
      return;
    }
    final String failedLabel = state.failedLabel ?? '';
    switch (error) {
      case SettingsAddressLabelError.empty:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelCannotBeEmpty,
            context.l10n.errorChangingAddressLabel,
          ),
        );
      case SettingsAddressLabelError.tooLong:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelExceedsMaxLength(
              failedLabel,
              failedLabel.length,
              kAddressLabelMaxLength,
            ),
            context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength),
          ),
        );
      case SettingsAddressLabelError.alreadyExists:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelAlreadyExistsInDatabase(failedLabel),
            context.l10n.labelAlreadyExists,
          ),
        );
      case SettingsAddressLabelError.unexpected:
        unawaited(
          NotificationUtils.sendNotificationError(
            state.labelErrorCause ?? Exception('Failed to update label'),
            context.l10n.errorChangingAddressLabel,
          ),
        );
    }
  }

  Future<void> _showRenameAddressLabelDialog(
    BuildContext context, {
    required String address,
    required String currentLabel,
  }) async {
    final SettingsAddressesBloc bloc = context.read<SettingsAddressesBloc>();
    final String? nextLabel = await showSyriusBlurredDialog<String>(
      context: context,
      maxWidth: 400,
      builder: (_) =>
          _MobileRenameAddressLabelDialog(initialLabel: currentLabel),
    );
    if (nextLabel != null && nextLabel.isNotEmpty) {
      bloc.add(
        SettingsAddressesLabelUpdated(address: address, label: nextLabel),
      );
    }
  }

  Future<void> _copyAddress(BuildContext context, String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.l10n.addressCopied)));
    }
  }

  Map<String, AccountInfo> _tryReadBalances(BuildContext context) {
    try {
      return context.watch<MultipleBalanceBloc>().state.data ??
          const <String, AccountInfo>{};
    } on Object {
      return const <String, AccountInfo>{};
    }
  }

  bool _tryReadHideBalances(BuildContext context) {
    try {
      return context.select<AppUiPreferencesNotifier, bool>(
        (AppUiPreferencesNotifier p) => p.hideBalances,
      );
    } on Object {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final Map<String, AccountInfo> balances = _tryReadBalances(context);
    final bool hideBalances = _tryReadHideBalances(context);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: BlocConsumer<SettingsAddressesBloc, SettingsAddressesState>(
          listenWhen:
              (SettingsAddressesState prev, SettingsAddressesState curr) =>
                  curr.labelError != null &&
                  (prev.labelError != curr.labelError ||
                      prev.failedLabel != curr.failedLabel),
          listener: _onLabelError,
          builder: (BuildContext context, SettingsAddressesState state) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                20 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: tokens.borderStrong,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: SyriusSegmentedControl<_MobileAddressSheetTab>(
                      key: const Key('mobile_addresses_sheet_segment'),
                      compact: true,
                      selected: _tab,
                      onChanged: (_MobileAddressSheetTab next) =>
                          setState(() => _tab = next),
                      options: <SyriusSegmentOption<_MobileAddressSheetTab>>[
                        SyriusSegmentOption<_MobileAddressSheetTab>(
                          value: _MobileAddressSheetTab.addresses,
                          label: context.l10n.yourAddresses,
                        ),
                        SyriusSegmentOption<_MobileAddressSheetTab>(
                          value: _MobileAddressSheetTab.contacts,
                          label: context.l10n.contacts,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_tab == _MobileAddressSheetTab.contacts)
                    const Flexible(child: MobileContactsSection())
                  else ...<Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            context.l10n.yourAddresses,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SyriusPillButton(
                          label: context.l10n.addAddress,
                          icon: Icons.add_rounded,
                          compact: true,
                          isLoading:
                              state.status == SettingsAddressesStatus.loading,
                          onPressed:
                              state.status == SettingsAddressesStatus.loading
                              ? null
                              : () {
                                  context.read<SettingsAddressesBloc>().add(
                                    const SettingsAddressesGenerateRequested(
                                      count: 1,
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const SyriusDivider(),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: state.addresses.length,
                        separatorBuilder: (_, _) => const SyriusDivider(),
                        itemBuilder: (_, int index) {
                          final String addr = state.addresses[index];
                          final bool selected = addr == state.selectedAddress;
                          final String label =
                              state.addressLabels[addr] ??
                              context.l10n.addressNumber(index + 1);
                          final AccountInfo? info = balances[addr];
                          String? balanceLine;
                          if (info != null) {
                            final BigInt znnRaw = info.znn() ?? BigInt.zero;
                            final BigInt qsrRaw = info.qsr() ?? BigInt.zero;
                            final String znn = hideBalances
                                ? '••••'
                                : _balFmt.format(
                                    double.tryParse(
                                          znnRaw.addDecimals(kZnnCoin.decimals),
                                        ) ??
                                        0,
                                  );
                            final String qsr = hideBalances
                                ? '••••'
                                : _balFmt.format(
                                    double.tryParse(
                                          qsrRaw.addDecimals(kQsrCoin.decimals),
                                        ) ??
                                        0,
                                  );
                            balanceLine =
                                '$znn ${kZnnCoin.symbol} · '
                                '$qsr ${kQsrCoin.symbol}';
                          }
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            leading: Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: selected
                                  ? tokens.znnGreen
                                  : tokens.textMuted,
                            ),
                            title: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: tokens.textPrimary,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  addr,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.monoStyle(
                                    fontSize: 11.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                                if (balanceLine != null)
                                  Text(
                                    balanceLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.monoStyle(
                                      fontSize: 11,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                IconButton(
                                  key: Key('mobile_address_rename_$addr'),
                                  tooltip: context.l10n.rename,
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  color: tokens.textSecondary,
                                  onPressed: () => unawaited(
                                    _showRenameAddressLabelDialog(
                                      context,
                                      address: addr,
                                      currentLabel: label,
                                    ),
                                  ),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                                IconButton(
                                  key: Key('mobile_address_copy_$addr'),
                                  tooltip: context.l10n.copyAddress,
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  color: tokens.textSecondary,
                                  onPressed: () =>
                                      unawaited(_copyAddress(context, addr)),
                                  icon: const Icon(Icons.copy_rounded),
                                ),
                              ],
                            ),
                            onTap: () {
                              context.read<SettingsAddressesBloc>().add(
                                SettingsAddressesDefaultChanged(address: addr),
                              );
                              unawaited(
                                ZenonAddressUtils.persistDefaultAddress(addr),
                              );
                              widget._onAddressSelected(addr);
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MobileManageWalletsSheet extends StatefulWidget {
  const _MobileManageWalletsSheet({
    this.listWalletFiles,
    this.onSwitchWalletRequested,
    this.onAddWalletPressed,
    this.mobileAuthService,
  });

  final Future<List<WalletFileEntry>> Function()? listWalletFiles;
  final Future<void> Function(WalletFileEntry entry)? onSwitchWalletRequested;
  final VoidCallback? onAddWalletPressed;
  final MobileAuthService? mobileAuthService;

  @override
  State<_MobileManageWalletsSheet> createState() =>
      _MobileManageWalletsSheetState();
}

class _MobileManageWalletsSheetState extends State<_MobileManageWalletsSheet> {
  List<WalletFileEntry> _wallets = const <WalletFileEntry>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final List<WalletFileEntry> found = await loadMobileWalletEntries(
      listWalletFiles: widget.listWalletFiles,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _wallets = found;
      _loading = false;
    });
  }

  Future<void> _renameInactiveWallet(
    BuildContext context,
    WalletFileEntry entry,
  ) async {
    final bool? renamed = await showSyriusBlurredDialog<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 400,
      builder: (_) => _MobileRenameWalletDialog(
        entry: entry,
        mobileAuthService: widget.mobileAuthService,
      ),
    );
    if ((renamed ?? false) && mounted) {
      await _refresh();
    }
  }

  Future<void> _removeInactiveWallet(
    BuildContext context,
    WalletFileEntry entry,
  ) async {
    const int maxAttempts = 3;
    int failedAttempts = 0;
    final NavigatorState rootNavigator = Navigator.of(
      context,
      rootNavigator: true,
    );
    final String errorTitle = context.l10n.errorRemovingWalletFile;
    final String displayName = formatMobileWalletDisplayName(
      entry,
      fallbackDisplayName: context.l10n.mainWallet,
    );
    String? verifiedBaseAddress = entry.baseAddress;
    final bool confirmed = await showSyriusPasswordConfirmDialog(
      context: context,
      title: context.l10n.removeName(displayName),
      description: context.l10n.deletesEncryptedWalletFileFromDevice,
      confirmLabel: context.l10n.removeWallet,
      passwordHint: context.l10n.password,
      wrongPasswordText: context.l10n.incorrectPassword,
      verifyPassword: (String password) async {
        if (failedAttempts >= maxAttempts) {
          return false;
        }
        WalletFile? decrypted;
        try {
          decrypted = await WalletUtils.decryptWalletFile(entry.path, password);
          if ((verifiedBaseAddress == null || verifiedBaseAddress!.isEmpty) &&
              !decrypted.isHardwareWallet) {
            try {
              verifiedBaseAddress = await decrypted.access<String>(
                (Wallet wallet) async =>
                    (await (await wallet.getAccount()).getAddress()).toString(),
              );
            } on Object catch (_) {}
          }
          return true;
        } on Object catch (_) {
          failedAttempts++;
          if (failedAttempts >= maxAttempts &&
              mounted &&
              rootNavigator.canPop()) {
            rootNavigator.pop(false);
          }
          return false;
        } finally {
          if (decrypted != null) {
            try {
              await decrypted.close();
            } on Object catch (_) {}
          }
        }
      },
    );
    if (!confirmed) {
      return;
    }
    try {
      final String? baseAddress =
          verifiedBaseAddress ??
          (await WalletFile.peekMetadata(entry.path))?.baseAddress;
      final File file = File(entry.path);
      if (file.existsSync()) {
        await file.delete();
      }
      Object? biometricError;
      final MobileAuthService authService =
          widget.mobileAuthService ?? resolveMobileAuthService();
      try {
        await authService.clearStoredCredential(walletPath: entry.path);
      } on Object catch (error) {
        biometricError = error;
      }
      await WalletUtils.cleanupRemovedWalletData(
        entry.path,
        baseAddress: baseAddress,
      );
      if (mounted) {
        await _refresh();
      }
      if (biometricError != null) {
        await NotificationUtils.sendNotificationError(
          biometricError,
          errorTitle,
        );
      }
    } on Object catch (error) {
      await NotificationUtils.sendNotificationError(error, errorTitle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      context.l10n.wallets,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusPillButton(
                    label: context.l10n.addAWallet,
                    icon: Icons.add_rounded,
                    compact: true,
                    onPressed: () {
                      Navigator.of(context).pop();
                      if (widget.onAddWalletPressed != null) {
                        widget.onAddWalletPressed!();
                      } else {
                        NavigationUtils.push(
                          context,
                          const AccessWalletScreen(),
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const SyriusDivider(),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _wallets.length,
                    separatorBuilder: (_, _) => const SyriusDivider(),
                    itemBuilder: (_, int index) {
                      final WalletFileEntry entry = _wallets[index];
                      final bool isActive = WalletUtils.isSameWalletPath(
                        entry.path,
                        kWalletPath,
                      );
                      final String name = formatMobileWalletDisplayName(
                        entry,
                        fallbackDisplayName: context.l10n.mainWallet,
                      );
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        title: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            if (isActive) ...<Widget>[
                              const SizedBox(width: 6),
                              SyriusStatusBadge(
                                label: context.l10n.active,
                                tone: SyriusBadgeTone.success,
                              ),
                            ],
                          ],
                        ),
                        subtitle: entry.baseAddress != null &&
                                entry.baseAddress!.isNotEmpty
                            ? Text(
                                WalletUtils.shortenAddress(entry.baseAddress!),
                                style: tokens.monoStyle(
                                  fontSize: 11.5,
                                  color: tokens.textMuted,
                                ),
                              )
                            : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              key: Key(
                                'mobile_wallet_rename_${entry.fileName}',
                              ),
                              tooltip: isActive
                                  ? context
                                        .l10n
                                        .switchOrLockToRenameActiveWallet
                                  : context.l10n.renameWalletFile,
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: isActive
                                  ? tokens.textMuted
                                  : tokens.textSecondary,
                              onPressed: isActive
                                  ? null
                                  : () => unawaited(
                                      _renameInactiveWallet(context, entry),
                                    ),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: Key(
                                'mobile_wallet_remove_${entry.fileName}',
                              ),
                              tooltip: context.l10n.remove,
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: tokens.error,
                              onPressed: isActive
                                  ? () {
                                      Navigator.of(context).pop();
                                      NavigationUtils.push(
                                        context,
                                        const ResetWalletScreen(),
                                      );
                                    }
                                  : () => unawaited(
                                      _removeInactiveWallet(context, entry),
                                    ),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ),
                        onTap: isActive
                            ? null
                            : () async {
                                Navigator.of(context).pop();
                                if (widget.onSwitchWalletRequested != null) {
                                  await widget.onSwitchWalletRequested!(entry);
                                } else {
                                  await WalletUtils.selectWalletPath(
                                    entry.path,
                                  );
                                }
                              },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileLicenseEntry {
  const _MobileLicenseEntry({
    required this.name,
    required this.spdxLabel,
    required this.text,
  });

  final String name;
  final String spdxLabel;
  final String text;
}

String _detectMobileSpdx(String text) {
  final String lower = text.toLowerCase();
  if (lower.contains('apache license') ||
      lower.contains('apache-2.0') ||
      lower.contains('version 2.0, january 2004')) {
    return 'Apache-2.0';
  }
  if (lower.contains('neither the name of') ||
      lower.contains('specific prior written permission')) {
    return 'BSD-3-Clause';
  }
  if (lower.contains('redistribution and use in source and binary forms')) {
    return 'BSD-2-Clause';
  }
  if (lower.contains('permission is hereby granted, free of charge') ||
      lower.contains('mit license')) {
    return 'MIT';
  }
  if (lower.contains('mozilla public license')) {
    return 'MPL-2.0';
  }
  if (lower.contains('isc license')) {
    return 'ISC';
  }
  return 'Custom';
}

List<_MobileLicenseEntry> _processMobileLicenses(
  List<(List<String>, List<String>)> rawEntries,
) {
  final Map<String, Set<String>> grouped = <String, Set<String>>{};
  for (final (List<String> packages, List<String> paragraphs) in rawEntries) {
    final String body = paragraphs.join('\n\n');
    for (final String pkg in packages) {
      grouped.putIfAbsent(pkg, () => <String>{}).add(body);
    }
  }
  final List<_MobileLicenseEntry> entries = grouped.entries.map((
    MapEntry<String, Set<String>> e,
  ) {
    final String body = e.value.join('\n').trim();
    return _MobileLicenseEntry(
      name: e.key,
      spdxLabel: _detectMobileSpdx(body),
      text: body,
    );
  }).toList()
    ..sort((_MobileLicenseEntry a, _MobileLicenseEntry b) {
      return a.name.compareTo(b.name);
    });
  return entries;
}

class _MobileLicencesSheet extends StatefulWidget {
  const _MobileLicencesSheet();

  @override
  State<_MobileLicencesSheet> createState() => _MobileLicencesSheetState();
}

class _MobileLicencesSheetState extends State<_MobileLicencesSheet> {
  late final Future<List<_MobileLicenseEntry>> _future = _loadLicenses();
  final TextEditingController _searchController = TextEditingController();

  static Future<List<_MobileLicenseEntry>> _loadLicenses() async {
    final List<(List<String>, List<String>)> rawEntries =
        <(List<String>, List<String>)>[];
    await for (final LicenseEntry entry in LicenseRegistry.licenses) {
      rawEntries.add((
        entry.packages.toList(growable: false),
        <String>[
          for (final LicenseParagraph p in entry.paragraphs) p.text,
        ],
      ));
    }
    return await Isolate.run<List<_MobileLicenseEntry>>(
      () => _processMobileLicenses(rawEntries),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.84,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      context.l10n.licences,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusGhostButton(
                    label: context.l10n.close,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceElevated,
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                  hintText: context.l10n.searchPlaceholder,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const SyriusDivider(),
              Flexible(
                child: FutureBuilder<List<_MobileLicenseEntry>>(
                  future: _future,
                  builder: (
                    BuildContext context,
                    AsyncSnapshot<List<_MobileLicenseEntry>> snapshot,
                  ) {
                    if (!snapshot.hasData) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final String query = _searchController.text
                        .trim()
                        .toLowerCase();
                    final List<_MobileLicenseEntry> filtered = query.isEmpty
                        ? snapshot.data!
                        : snapshot.data!
                              .where(
                                (_MobileLicenseEntry e) =>
                                    e.name.toLowerCase().contains(query) ||
                                    e.spdxLabel.toLowerCase().contains(query),
                              )
                              .toList(growable: false);
                    if (filtered.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          context.l10n.noResults,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: tokens.textMuted),
                        ),
                      );
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SyriusDivider(),
                      itemBuilder: (_, int index) {
                        final _MobileLicenseEntry item = filtered[index];
                        return ExpansionTile(
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          title: Text(
                            item.name,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          trailing: SyriusStatusBadge(label: item.spdxLabel),
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                              child: SelectableText(
                                item.text,
                                style: tokens.monoStyle(
                                  fontSize: 11,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Touch-first mobile Change Wallet Password screen consuming
/// [ChangeWalletPasswordBloc] with SafeArea and keyboard-safe scrolling.
class MobileChangePasswordScreen extends StatelessWidget {
  /// Creates a [MobileChangePasswordScreen].
  const MobileChangePasswordScreen({this.bloc, super.key});

  /// Optional injected BLoC for testing.
  final ChangeWalletPasswordBloc? bloc;

  @override
  Widget build(BuildContext context) {
    final ChangeWalletPasswordBloc? injected = bloc;
    if (injected != null) {
      return BlocProvider<ChangeWalletPasswordBloc>.value(
        value: injected,
        child: const _MobileChangePasswordView(),
      );
    }
    return BlocProvider<ChangeWalletPasswordBloc>(
      create: (_) => ChangeWalletPasswordBloc(),
      child: const _MobileChangePasswordView(),
    );
  }
}

class _MobileChangePasswordView extends StatefulWidget {
  const _MobileChangePasswordView();

  @override
  State<_MobileChangePasswordView> createState() =>
      _MobileChangePasswordViewState();
}

class _MobileChangePasswordViewState extends State<_MobileChangePasswordView> {
  final TextEditingController _currentController = TextEditingController();
  final TextEditingController _newController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  InputDecoration _decoration(
    SyriusThemeTokens tokens, {
    required String hintText,
    required bool obscured,
    required VoidCallback onToggleObscure,
    String? errorText,
  }) {
    return InputDecoration(
      filled: true,
      fillColor: tokens.surfaceElevated,
      hintText: hintText,
      errorText: errorText,
      errorMaxLines: 2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.error),
      ),
      suffixIcon: IconButton(
        color: tokens.textSecondary,
        onPressed: onToggleObscure,
        icon: Icon(
          obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          size: 19,
        ),
      ),
    );
  }

  void _submit(BuildContext context) {
    context.read<ChangeWalletPasswordBloc>().add(
      ChangeWalletPasswordSubmitted(
        currentPassword: _currentController.text,
        newPassword: _newController.text,
        decryptErrorTitle: context.l10n.errorDecryptingWallet,
        changePasswordErrorTitle: context.l10n.errorChangingPassword,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      listener: (BuildContext context, ChangeWalletPasswordState state) {
        if (state is ChangeWalletPasswordSuccess &&
            Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      builder: (BuildContext context, ChangeWalletPasswordState state) {
        final bool isLoading = state is ChangeWalletPasswordLoading;
        final String? currentError =
            state is ChangeWalletPasswordIncorrectCurrentPassword
            ? context.l10n.incorrectPassword
            : null;
        final String? newError = _newController.text.isNotEmpty
            ? InputValidators.validatePassword(
                _newController.text,
                l10n: context.l10n,
              )
            : null;
        final String? confirmError = _confirmController.text.isNotEmpty
            ? InputValidators.checkPasswordMatch(
                _newController.text,
                _confirmController.text,
                l10n: context.l10n,
              )
            : null;
        final bool canSubmit =
            !isLoading &&
            currentError == null &&
            _currentController.text.isNotEmpty &&
            _newController.text.isNotEmpty &&
            _confirmController.text.isNotEmpty &&
            newError == null &&
            confirmError == null;

        return PopScope(
          canPop: !isLoading,
          child: Scaffold(
            backgroundColor: tokens.shellBackground,
            appBar: AppBar(
              backgroundColor: tokens.shellBackground,
              elevation: 0,
              title: Text(
                context.l10n.changeWalletPassword,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                child: SyriusCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        context.l10n.currentPassword.toUpperCase(),
                        style: tokens.microLabelStyle(),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('mobile_current_password_field'),
                        controller: _currentController,
                        obscureText: _obscureCurrent,
                        onChanged: (_) {
                          if (currentError != null) {
                            context.read<ChangeWalletPasswordBloc>().add(
                              const ChangeWalletPasswordErrorCleared(),
                            );
                          }
                          setState(() {});
                        },
                        decoration: _decoration(
                          tokens,
                          hintText: context.l10n.currentPassword,
                          errorText: currentError,
                          obscured: _obscureCurrent,
                          onToggleObscure: () => setState(
                            () => _obscureCurrent = !_obscureCurrent,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        context.l10n.newPassword.toUpperCase(),
                        style: tokens.microLabelStyle(),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('mobile_new_password_field'),
                        controller: _newController,
                        obscureText: _obscureNew,
                        onChanged: (_) => setState(() {}),
                        decoration: _decoration(
                          tokens,
                          hintText: context.l10n.newPassword,
                          errorText: newError,
                          obscured: _obscureNew,
                          onToggleObscure: () =>
                              setState(() => _obscureNew = !_obscureNew),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        context.l10n.repeatNewPassword.toUpperCase(),
                        style: tokens.microLabelStyle(),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('mobile_confirm_password_field'),
                        controller: _confirmController,
                        obscureText: _obscureConfirm,
                        onChanged: (_) => setState(() {}),
                        decoration: _decoration(
                          tokens,
                          hintText: context.l10n.repeatNewPassword,
                          errorText: confirmError,
                          obscured: _obscureConfirm,
                          onToggleObscure: () => setState(
                            () => _obscureConfirm = !_obscureConfirm,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        context.l10n.useStrongPasswordRequirements,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 18),
                      SyriusGradientButton(
                        key: const Key('mobile_change_password_submit_button'),
                        label: context.l10n.changePassword,
                        height: 44,
                        expanded: true,
                        isLoading: isLoading,
                        onPressed: canSubmit ? () => _submit(context) : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Asks for the wallet password before enrolling biometric unlock.
///
/// Owns its controller so the field stays usable until the dialog's closing
/// animation has finished.
class _MobileBiometricPasswordDialog extends StatefulWidget {
  const _MobileBiometricPasswordDialog();

  @override
  State<_MobileBiometricPasswordDialog> createState() =>
      _MobileBiometricPasswordDialogState();
}

class _MobileBiometricPasswordDialogState
    extends State<_MobileBiometricPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_passwordController.text);

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return AlertDialog(
      backgroundColor: tokens.surface,
      title: Text(
        context.l10n.biometricUnlock,
        style: TextStyle(color: tokens.textPrimary, fontSize: 16),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              context.l10n.enterPasswordToEnableBiometrics,
              style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
            ),
            const SizedBox(height: 12),
            PasswordInputField(
              controller: _passwordController,
              hintText: context.l10n.password,
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        SyriusGhostButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          onPressed: _submit,
        ),
      ],
    );
  }
}

class _MobileRenameAddressLabelDialog extends StatefulWidget {
  const _MobileRenameAddressLabelDialog({required this._initialLabel});

  final String _initialLabel;

  @override
  State<_MobileRenameAddressLabelDialog> createState() =>
      _MobileRenameAddressLabelDialogState();
}

class _MobileRenameAddressLabelDialogState
    extends State<_MobileRenameAddressLabelDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget._initialLabel,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String trimmed = _ctrl.text.trim();
    final String? err = trimmed.length > kAddressLabelMaxLength
        ? context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength)
        : null;
    return SyriusModalShell(
      title: context.l10n.rename,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          key: const Key('mobile_address_rename_save_button'),
          label: context.l10n.save,
          height: 36,
          onPressed: trimmed.isNotEmpty && err == null
              ? () => Navigator.of(context).pop(trimmed)
              : null,
        ),
      ],
      child: TextField(
        key: const Key('mobile_address_rename_field'),
        controller: _ctrl,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          filled: true,
          fillColor: tokens.surfaceElevated,
          hintText: context.l10n.name,
          errorText: err,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}

class _MobileRenameWalletDialog extends StatefulWidget {
  const _MobileRenameWalletDialog({
    required this._entry,
    this._mobileAuthService,
  });

  final WalletFileEntry _entry;
  final MobileAuthService? _mobileAuthService;

  @override
  State<_MobileRenameWalletDialog> createState() =>
      _MobileRenameWalletDialogState();
}

class _MobileRenameWalletDialogState extends State<_MobileRenameWalletDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: p.basename(widget._entry.path),
  );
  String? _errorText;
  bool _saving = false;
  String? _movedFilePath;
  WalletRenameMetadataSnapshot? _pendingMetadataSnapshot;
  final Set<String> _pendingIntermediateCleanupPaths = <String>{};
  bool _migrationCompletedForCurrentPath = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool _isSameFile(String pathA, String pathB) {
    try {
      return FileSystemEntity.identicalSync(pathA, pathB);
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _submit() async {
    final String trimmed = _ctrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _errorText = context.l10n.walletNameCannotBeEmpty);
      return;
    }
    if (WalletFile.validateWalletNameSyntax(trimmed) != null) {
      setState(() => _errorText = context.l10n.walletNameInvalidCharacters);
      return;
    }
    if (_saving) {
      return;
    }
    final String oldPath = widget._entry.path;
    final String currentFilePath = _movedFilePath ?? oldPath;
    final String dir = p.dirname(oldPath);
    final String targetPath = p.join(dir, trimmed);
    if (p.normalize(targetPath) == p.normalize(oldPath) &&
        _movedFilePath == null &&
        _pendingMetadataSnapshot == null &&
        _pendingIntermediateCleanupPaths.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      _saving = true;
      _errorText = null;
    });
    final bool needsFileMove =
        p.normalize(currentFilePath) != p.normalize(targetPath);
    if (needsFileMove) {
      final bool targetExists =
          FileSystemEntity.typeSync(targetPath) !=
          FileSystemEntityType.notFound;
      if (targetExists && !_isSameFile(currentFilePath, targetPath)) {
        if (mounted) {
          setState(() {
            _saving = false;
            _errorText = context.l10n.walletNameAlreadyExists;
          });
        }
        return;
      }
      final Directory walletDir = Directory(dir);
      if (walletDir.existsSync()) {
        final String targetLower = trimmed.toLowerCase();
        try {
          await for (final FileSystemEntity entity in walletDir.list()) {
            if (p.basename(entity.path).toLowerCase() == targetLower &&
                !_isSameFile(currentFilePath, entity.path)) {
              if (mounted) {
                setState(() {
                  _saving = false;
                  _errorText = context.l10n.walletNameAlreadyExists;
                });
              }
              return;
            }
          }
        } on FileSystemException {
          // Proceed to rename if directory listing fails.
        }
      }
    }
    if (!mounted) {
      return;
    }
    final String normalizedTarget = p.normalize(targetPath);
    final String normalizedOld = p.normalize(oldPath);
    final String? previousMovedPath = _movedFilePath;
    final bool needsMetadataMigration =
        !_migrationCompletedForCurrentPath || needsFileMove;
    final String migrationSourcePath =
        _migrationCompletedForCurrentPath && _movedFilePath != null
        ? _movedFilePath!
        : oldPath;
    if (needsMetadataMigration) {
      if (_migrationCompletedForCurrentPath && _movedFilePath != null) {
        _pendingMetadataSnapshot = WalletUtils.snapshotRenameMetadata(
          _movedFilePath!,
        );
      } else {
        // Capture the original metadata snapshot before moving the keystore or
        // mutating preferences, and retain it across retries until either
        // migration completes or full metadata + file rollback succeeds.
        _pendingMetadataSnapshot ??= WalletUtils.snapshotRenameMetadata(
          oldPath,
        );
      }
    }
    bool movedInThisAttempt = false;
    bool metadataRollbackComplete = true;
    try {
      if (needsFileMove) {
        await File(currentFilePath).rename(targetPath);
        _movedFilePath = targetPath;
        _migrationCompletedForCurrentPath = false;
        movedInThisAttempt = true;
        if (previousMovedPath != null) {
          final String normalizedPrevious = p.normalize(previousMovedPath);
          if (normalizedPrevious != normalizedTarget &&
              normalizedPrevious != normalizedOld) {
            _pendingIntermediateCleanupPaths.add(previousMovedPath);
          }
        }
      }
      if (needsMetadataMigration) {
        await WalletUtils.migrateFailedUnlockAttemptsOnRename(
          migrationSourcePath,
          targetPath,
          snapshot: _pendingMetadataSnapshot,
          onRollbackCompleted: ({required bool rollbackComplete}) {
            metadataRollbackComplete = rollbackComplete;
          },
        );
        _migrationCompletedForCurrentPath = true;
        _pendingMetadataSnapshot = null;
      }
      final MobileAuthService authService =
          widget._mobileAuthService ?? resolveMobileAuthService();
      final String? biometricErrorTitle = mounted
          ? context.l10n.biometricAuthenticationFailed
          : null;
      Object? biometricError;
      _pendingIntermediateCleanupPaths.removeWhere(
        (String candidate) => p.normalize(candidate) == normalizedTarget,
      );
      for (final String stalePath in _pendingIntermediateCleanupPaths.toList(
        growable: false,
      )) {
        await WalletUtils.clearFailedUnlockAttemptsForWallet(stalePath);
        await WalletUtils.clearBackupStatusForWallet(stalePath);
        try {
          await authService.clearStoredCredential(walletPath: stalePath);
        } on Object catch (error) {
          biometricError ??= error;
        }
        _pendingIntermediateCleanupPaths.remove(stalePath);
      }
      if (normalizedOld != normalizedTarget) {
        try {
          await authService.clearStoredCredential(walletPath: oldPath);
        } on Object catch (error) {
          biometricError ??= error;
        }
      }
      _movedFilePath = null;
      _pendingMetadataSnapshot = null;
      _migrationCompletedForCurrentPath = false;
      if (biometricError != null) {
        unawaited(
          NotificationUtils.sendNotificationError(
            biometricError,
            biometricErrorTitle ?? 'Biometric credential cleanup failed',
          ),
        );
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      String errorMessage = e.toString();
      bool fileRollbackComplete = !movedInThisAttempt;
      if (movedInThisAttempt &&
          !_migrationCompletedForCurrentPath &&
          metadataRollbackComplete) {
        // Use no-replace semantics for rollback: never overwrite a keystore
        // that appeared at currentFilePath while preference writes were
        // pending.
        final bool rollbackPathOccupied =
            FileSystemEntity.typeSync(currentFilePath, followLinks: false) !=
                FileSystemEntityType.notFound &&
            !_isSameFile(targetPath, currentFilePath);
        if (rollbackPathOccupied) {
          fileRollbackComplete = false;
          if (mounted) {
            errorMessage =
                '${context.l10n.walletNameAlreadyExists} ($errorMessage)';
          }
        } else {
          try {
            await File(targetPath).rename(currentFilePath);
            fileRollbackComplete = true;
            _movedFilePath =
                p.normalize(currentFilePath) == normalizedOld
                ? null
                : currentFilePath;
          } on Object {
            fileRollbackComplete = false;
            // Leave _movedFilePath at targetPath so a retry resumes metadata
            // migration without failing on the missing source file.
          }
        }
      }
      if (metadataRollbackComplete &&
          fileRollbackComplete &&
          _movedFilePath == null &&
          !_migrationCompletedForCurrentPath) {
        _pendingMetadataSnapshot = null;
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _errorText = errorMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return PopScope(
      canPop: !_saving,
      child: SyriusModalShell(
        title: context.l10n.renameWallet,
        showCloseButton: !_saving,
        actions: <Widget>[
          SyriusPillButton(
            label: context.l10n.cancel,
            onPressed: _saving
                ? null
                : () => Navigator.of(context).pop(_movedFilePath != null),
          ),
          SyriusGradientButton(
            key: const Key('mobile_wallet_rename_confirm_button'),
            label: context.l10n.save,
            height: 36,
            isLoading: _saving,
            onPressed: _saving ? null : () => unawaited(_submit()),
          ),
        ],
        child: TextField(
          key: const Key('mobile_wallet_rename_field'),
          controller: _ctrl,
          autofocus: true,
          enabled: !_saving,
          onChanged: (_) => setState(() => _errorText = null),
          decoration: InputDecoration(
            filled: true,
            fillColor: tokens.surfaceElevated,
            hintText: context.l10n.walletName,
            errorText: _errorText,
            errorMaxLines: 2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
    );
  }
}
