import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:lottie/lottie.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Full-window lock screen matching mockups Screens 40–42 (`#lock-screen`,
/// `#lock-wrong`, `#lock-pick`) with mobile biometric unlock and bottom-sheet
/// wallet picker support.
class LockTabChild extends StatelessWidget {
  /// Creates a [LockTabChild].
  const LockTabChild(
    this._afterUnlockCallback,
    this._afterInitCallback, {
    this._unlockBloc,
    this._discoverWallets,
    this._splashCompositionFuture,
    this._releaseUpdateService,
    this._uiPreferences,
    this._mobileAuthService,
    this._listWalletFiles,
    this._selectWalletPath,
    this._backupStore,
    super.key,
  });

  final Future<void> Function(String) _afterUnlockCallback;
  final void Function() _afterInitCallback;
  final WalletUnlockBloc? _unlockBloc;
  final Future<List<WalletFileMetadata>> Function()? _discoverWallets;
  final Future<LottieComposition>? _splashCompositionFuture;
  final ReleaseUpdateService? _releaseUpdateService;
  final AppUiPreferencesNotifier? _uiPreferences;
  final MobileAuthService? _mobileAuthService;
  final Future<List<WalletFileEntry>> Function()? _listWalletFiles;
  final Future<void> Function(String walletPath)? _selectWalletPath;
  final WalletBackupStore? _backupStore;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      discoverWallets: _discoverWallets,
      splashCompositionFuture: _splashCompositionFuture,
      releaseUpdateService: _releaseUpdateService,
      uiPreferences: _uiPreferences,
      mobileAuthService: _mobileAuthService,
      listWalletFiles: _listWalletFiles,
      selectWalletPath: _selectWalletPath,
      backupStore: _backupStore,
    );
    final WalletUnlockBloc? injectedBloc = _unlockBloc;
    if (injectedBloc != null) {
      return BlocProvider<WalletUnlockBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<WalletUnlockBloc>(
      create: (_) => WalletUnlockBloc(
        afterUnlockCallback: _afterUnlockCallback,
        afterInitCallback: _afterInitCallback,
      ),
      child: view,
    );
  }
}

sealed class _LockWalletPickerResult {
  const _LockWalletPickerResult();
}

final class _SelectWalletResult extends _LockWalletPickerResult {
  const _SelectWalletResult(this._wallet);

  final WalletFileMetadata _wallet;
}

final class _AddWalletResult extends _LockWalletPickerResult {
  const _AddWalletResult();
}

class _View extends StatefulWidget {
  const _View({
    this.discoverWallets,
    this.splashCompositionFuture,
    this.releaseUpdateService,
    this.uiPreferences,
    this.mobileAuthService,
    this.listWalletFiles,
    this.selectWalletPath,
    this.backupStore,
  });

  final Future<List<WalletFileMetadata>> Function()? discoverWallets;
  final Future<LottieComposition>? splashCompositionFuture;
  final ReleaseUpdateService? releaseUpdateService;
  final AppUiPreferencesNotifier? uiPreferences;
  final MobileAuthService? mobileAuthService;
  final Future<List<WalletFileEntry>> Function()? listWalletFiles;
  final Future<void> Function(String walletPath)? selectWalletPath;
  final WalletBackupStore? backupStore;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> with SingleTickerProviderStateMixin {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();

  final TextEditingController _passwordController = TextEditingController();
  final FocusNode _passwordFocusNode = FocusNode();

  late final AnimationController _shakeController;
  late final Future<LottieComposition> _splashComposition;
  late final MobileAuthService _mobileAuthService =
      widget.mobileAuthService ?? resolveMobileAuthService();
  late final WalletBackupStore _backupStore =
      widget.backupStore ?? WalletBackupStore();

  List<WalletFileMetadata> _discoveredWallets = const <WalletFileMetadata>[];
  bool _walletPickerOpen = false;
  bool _isSwitchingWallet = false;
  int _wellReplayNonce = 0;

  bool _biometricEnabled = false;
  bool _biometricInProgress = false;
  int _biometricUnlockGeneration = 0;
  bool _rekeyDialogOpen = false;
  String? _biometricNotice;
  int _biometricLoadGeneration = 0;
  bool _lockReadyReported = false;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _splashComposition =
        widget.splashCompositionFuture ??
        syriusAssetLottie(kSplashLottieAssetPath).load();
    unawaited(_loadWallets(reportLockReady: true));
    unawaited(_loadBiometricAvailability());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final WalletUnlockBloc unlockBloc = context.read<WalletUnlockBloc>();
      final WalletUnlockState unlockState = unlockBloc.state;
      if (unlockState.status == WalletUnlockStatus.autoEraseTriggered) {
        NavigationUtils.pushReplacement(
          context,
          const SplashScreen(resetWalletFlow: true),
        );
        return;
      }
      final bool isExhaustedAtMount =
          unlockState.autoEraseEnabled && unlockState.remainingAttempts == 0;
      if (!unlockBloc.isClosed &&
          (unlockBloc.hasPendingPostAuthState || isExhaustedAtMount)) {
        unlockBloc.add(const WalletUnlockMountChecked());
        if (isExhaustedAtMount) {
          return;
        }
      }
      if (platformCapabilities.isMobile) {
        return;
      }
      final AppUiPreferencesNotifier? uiPrefs =
          widget.uiPreferences ?? _maybeReadUiPreferences(context);
      if (uiPrefs?.autoCheckUpdates != true) {
        return;
      }
      final ReleaseUpdateService? updateService =
          widget.releaseUpdateService ??
          _maybeReadReleaseUpdateService(context);
      if (updateService != null) {
        unawaited(updateService.checkNow());
      }
    });
  }

  Future<List<WalletFileMetadata>> _fetchWallets() async {
    if (widget.discoverWallets != null) {
      return await widget.discoverWallets!();
    }
    if (widget.listWalletFiles != null) {
      final List<WalletFileEntry> entries = await widget.listWalletFiles!();
      return entries
          .map(
            (WalletFileEntry e) => WalletFileMetadata(
              walletPath: e.path,
              displayName: WalletFileMetadata.formatDisplayName(e.displayName),
              baseAddress: e.baseAddress,
              walletType: e.isHardwareWallet
                  ? ledgerWalletType
                  : keyStoreWalletType,
            ),
          )
          .toList(growable: false);
    }
    return await WalletUtils.discoverWallets();
  }

  Future<void> _loadWallets({bool reportLockReady = false}) async {
    try {
      final List<WalletFileMetadata> wallets = await _fetchWallets();
      if (!mounted) {
        return;
      }
      setState(() {
        _discoveredWallets = wallets;
      });
    } on Object catch (_) {
      // Fall back silently to kWalletPath / kSelectedAddress.
    } finally {
      if (kPerfTraceEnabled &&
          reportLockReady &&
          !_lockReadyReported &&
          mounted) {
        _lockReadyReported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          PerfTrace.milestone('lock_ready');
          PerfTrace.maybeExitAfter('lock_ready');
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  Future<void> _loadBiometricAvailability() async {
    if (!platformCapabilities.supportsBiometricUnlock) {
      return;
    }
    final int generation = ++_biometricLoadGeneration;
    final bool available = await _mobileAuthService.isBiometricAvailable();
    final bool enabled =
        available && await _mobileAuthService.isBiometricUnlockEnabled();
    if (!mounted || generation != _biometricLoadGeneration) {
      return;
    }
    setState(() {
      _biometricEnabled = enabled;
    });
  }

  String? _resolveActiveWalletPath(WalletUnlockState state) {
    final String? blocPath = state.selectedWalletPath;
    if (blocPath != null && blocPath.isNotEmpty) {
      return blocPath;
    }
    if (kWalletPath != null && kWalletPath!.isNotEmpty) {
      return kWalletPath;
    }
    return _discoveredWallets.firstOrNull?.walletPath;
  }

  WalletFileMetadata? _activeWalletMetadataFor(String? activeWalletPath) {
    if (activeWalletPath == null) {
      return _discoveredWallets.firstOrNull;
    }
    for (final WalletFileMetadata wallet in _discoveredWallets) {
      if (WalletUtils.isSameWalletPath(wallet.walletPath, activeWalletPath)) {
        return wallet;
      }
    }
    return null;
  }

  String _currentWalletLabel(BuildContext context, String? activeWalletPath) {
    final WalletFileMetadata? meta = _activeWalletMetadataFor(activeWalletPath);
    if (meta != null && meta.displayName.isNotEmpty) {
      return meta.displayName;
    }
    if (activeWalletPath != null && activeWalletPath.isNotEmpty) {
      final String base = p.basenameWithoutExtension(activeWalletPath);
      final String raw = base.isNotEmpty ? base : p.basename(activeWalletPath);
      return WalletFileMetadata.formatDisplayName(raw);
    }
    return context.l10n.main;
  }

  String _shortActiveAddressFor(String? activeWalletPath) {
    final String? metaShort = _activeWalletMetadataFor(
      activeWalletPath,
    )?.shortBaseAddress;
    if (metaShort != null && metaShort.isNotEmpty) {
      return metaShort;
    }
    final String? addr = kSelectedAddress;
    if (kWalletInitCompleted && addr != null && addr.length >= 14) {
      return '${addr.substring(0, 6)}…${addr.substring(addr.length - 4)}';
    }
    return '';
  }

  bool _isHardwareWalletFor(String? activeWalletPath) =>
      _activeWalletMetadataFor(activeWalletPath)?.isHardwareWallet ??
      (kWalletFile?.isHardwareWallet ?? false);

  Future<void> _openAddWallet(BuildContext context) async {
    setState(() => _walletPickerOpen = false);
    final WalletUnlockBloc unlockBloc = context.read<WalletUnlockBloc>();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: AccessWalletScreen.route),
        builder: (_) => const AccessWalletScreen(),
      ),
    );
    if (!mounted) {
      return;
    }
    await _loadWallets();
    if (!mounted) {
      return;
    }
    final String? currentPath = kWalletPath;
    final String? blocPath = unlockBloc.state.selectedWalletPath;
    if (currentPath != null &&
        currentPath.isNotEmpty &&
        (blocPath == null ||
            !WalletUtils.isSameWalletPath(currentPath, blocPath))) {
      unlockBloc.add(WalletUnlockWalletSelected(walletPath: currentPath));
    }
    await _loadBiometricAvailability();
  }

  void _openResetWallet(BuildContext context, String? activeWalletPath) {
    final String? targetPath = activeWalletPath ?? kWalletPath;
    final String walletName = _currentWalletLabel(context, activeWalletPath);
    final bool? hasOtherWallets = _discoveredWallets.isNotEmpty
        ? _discoveredWallets.any(
            (WalletFileMetadata meta) =>
                targetPath == null ||
                !WalletUtils.isSameWalletPath(meta.walletPath, targetPath),
          )
        : null;
    NavigationUtils.push(
      context,
      ResetWalletScreen(
        walletPath: targetPath,
        walletDisplayName: walletName,
        hasOtherWallets: hasOtherWallets,
      ),
    );
  }

  Future<void> _selectWallet(
    BuildContext context,
    WalletFileMetadata wallet,
    WalletUnlockState state,
  ) async {
    if (state.isBusy || _isSwitchingWallet) {
      return;
    }
    final String? currentPath = _resolveActiveWalletPath(state);
    if (WalletUtils.isSameWalletPath(wallet.walletPath, currentPath)) {
      if (_walletPickerOpen) {
        setState(() => _walletPickerOpen = false);
      }
      return;
    }
    final WalletUnlockBloc unlockBloc = context.read<WalletUnlockBloc>();
    final String unlockFailedTitle = context.l10n.unlockFailed;
    final bool hasCustomSelect = widget.selectWalletPath != null;
    setState(() {
      _walletPickerOpen = false;
      _passwordController.clear();
      _biometricNotice = null;
      _biometricEnabled = false;
      if (hasCustomSelect) {
        _isSwitchingWallet = true;
      }
    });
    if (hasCustomSelect) {
      try {
        await widget.selectWalletPath!(wallet.walletPath);
        if (!mounted) {
          return;
        }
        unlockBloc.add(const WalletUnlockWalletChanged());
      } on Object catch (error) {
        if (mounted) {
          unawaited(
            NotificationUtils.sendNotificationError(error, unlockFailedTitle),
          );
        }
        return;
      } finally {
        if (mounted) {
          setState(() => _isSwitchingWallet = false);
        }
      }
    } else {
      unlockBloc.add(WalletUnlockWalletSelected(walletPath: wallet.walletPath));
    }
    if (!platformCapabilities.isMobile) {
      _passwordFocusNode.requestFocus();
    }
    await _loadBiometricAvailability();
  }

  Future<void> _openMobileWalletPicker(
    BuildContext context,
    WalletUnlockState state,
    String? activeWalletPath,
  ) async {
    if (state.isBusy || _isSwitchingWallet) {
      return;
    }
    await _loadWallets();
    if (!context.mounted) {
      return;
    }
    final List<WalletFileMetadata> wallets = List<WalletFileMetadata>.of(
      _discoveredWallets,
    );
    if (activeWalletPath != null &&
        activeWalletPath.isNotEmpty &&
        !wallets.any(
          (WalletFileMetadata w) =>
              WalletUtils.isSameWalletPath(w.walletPath, activeWalletPath),
        )) {
      wallets.insert(
        0,
        WalletFileMetadata(
          walletPath: activeWalletPath,
          displayName: _currentWalletLabel(context, activeWalletPath),
          baseAddress: kWalletInitCompleted ? kSelectedAddress : null,
          walletType: _isHardwareWalletFor(activeWalletPath)
              ? ledgerWalletType
              : keyStoreWalletType,
        ),
      );
    }

    final SyriusThemeTokens tokens = context.syriusTheme;
    final _LockWalletPickerResult? result =
        await showModalBottomSheet<_LockWalletPickerResult>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            side: BorderSide(color: tokens.border),
          ),
          builder: (BuildContext sheetContext) => _LockWalletPickerContent(
            wallets,
            activeWalletPath,
            _backupStore,
            showBackupBadge: platformCapabilities.isMobile,
          ),
        );
    if (!context.mounted || result == null) {
      return;
    }
    switch (result) {
      case _AddWalletResult():
        await _openAddWallet(context);
      case _SelectWalletResult():
        await _selectWallet(
          context,
          result._wallet,
          context.read<WalletUnlockBloc>().state,
        );
    }
  }

  Future<void> _onBiometricUnlockPressed(
    BuildContext context,
    WalletUnlockState state,
    String? activeWalletPath,
  ) async {
    if (_biometricInProgress || state.isBusy || _isSwitchingWallet) {
      return;
    }
    final int generation = ++_biometricUnlockGeneration;
    setState(() {
      _biometricInProgress = true;
      _biometricNotice = null;
    });
    try {
      final BiometricAuthResult result = await _mobileAuthService
          .authenticateAndRetrievePassword(
            localizedReason: context.l10n.unlockYourSyriusWallet,
          );
      if (!context.mounted || _isSwitchingWallet) {
        return;
      }
      if (result is BiometricAuthInvalidated) {
        // The auth service deletes the stored credential before returning this
        // result, so keep the button in sync even when manual submission
        // superseded the request while the OS prompt was open.
        setState(() {
          _biometricEnabled = false;
          _biometricNotice =
              context.l10n.biometricCredentialsInvalidatedEnterPassword;
        });
        return;
      }
      if (generation != _biometricUnlockGeneration) {
        return;
      }
      switch (result) {
        case BiometricAuthSuccess(:final String password):
          context.read<WalletUnlockBloc>().add(
            WalletUnlockSubmitted(
              password: password,
              walletPath: activeWalletPath,
              incorrectPasswordTitle: context.l10n.incorrectPassword,
              unlockFailedTitle: context.l10n.unlockFailed,
              ledgerErrorTitleBuilder: context.l10n.ledgerWithDetails,
              fromBiometrics: true,
            ),
          );
        case BiometricAuthCancelled() || BiometricAuthInvalidated():
          break;
        case BiometricAuthFailure():
          setState(() {
            _biometricNotice = context.l10n.biometricAuthenticationFailed;
          });
      }
    } finally {
      if (mounted) {
        setState(() {
          _biometricInProgress = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isMobile = platformCapabilities.isMobile;
    final bool isCompact = MediaQuery.sizeOf(context).width < 700 || isMobile;

    return BlocConsumer<WalletUnlockBloc, WalletUnlockState>(
      listener: _onUnlockStateChanged,
      builder: (BuildContext context, WalletUnlockState state) {
        final String? activeWalletPath = _resolveActiveWalletPath(state);
        final bool isBusy = state.isBusy || _isSwitchingWallet;
        final bool isInitializing =
            state.status == WalletUnlockStatus.initializing;
        final bool hasError = state.status == WalletUnlockStatus.failure;
        final bool canUnlock = _passwordController.text.isNotEmpty && !isBusy;

        return SyriusAmbientBackdrop(
          showBrandHeader: false,
          child: SafeArea(
            child: Stack(
              children: <Widget>[
                Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      isCompact ? 16 : 24,
                      isCompact ? 12 : 36,
                      isCompact ? 16 : 24,
                      72,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: SyriusGlassCard(
                        blurSigma: 12,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Hero(
                              tag: kSplashBrandHeroTag,
                              child: _SplashWellBanner(
                                compositionFuture: _splashComposition,
                                replayNonce: _wellReplayNonce,
                                height: isCompact ? 86 : 118,
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                isCompact ? 18 : 28,
                                isCompact ? 16 : 20,
                                isCompact ? 18 : 28,
                                isCompact ? 18 : 22,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Text(
                                    context.l10n.wallet.toUpperCase(),
                                    style: tokens.microLabelStyle(),
                                  ),
                                  const SizedBox(height: 6),
                                  _buildActiveWalletSelector(
                                    context,
                                    tokens,
                                    state: state,
                                    activeWalletPath: activeWalletPath,
                                    enabled: !isBusy && !_biometricInProgress,
                                    useBottomSheet: isMobile,
                                  ),
                                  if (!isMobile)
                                    AnimatedSize(
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      alignment: Alignment.topCenter,
                                      child: _walletPickerOpen && !isBusy
                                          ? Padding(
                                              padding: const EdgeInsets.only(
                                                top: 6,
                                              ),
                                              child: _buildWalletPickerMenu(
                                                context,
                                                tokens,
                                                state: state,
                                                activeWalletPath:
                                                    activeWalletPath,
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  const SizedBox(height: 14),
                                  Text(
                                    context.l10n.password.toUpperCase(),
                                    style: tokens.microLabelStyle(),
                                  ),
                                  const SizedBox(height: 6),
                                  AnimatedBuilder(
                                    animation: _shakeController,
                                    builder:
                                        (BuildContext context, Widget? child) {
                                          final double offset =
                                              math.sin(
                                                _shakeController.value *
                                                    math.pi *
                                                    4,
                                              ) *
                                              4 *
                                              (1 - _shakeController.value);
                                          return Transform.translate(
                                            offset: Offset(offset, 0),
                                            child: child,
                                          );
                                        },
                                    child: PasswordInputField(
                                      key: const Key('wallet_password_field'),
                                      controller: _passwordController,
                                      focusNode: _passwordFocusNode,
                                      expand: true,
                                      hasError: hasError,
                                      hintText: context.l10n.password,
                                      onChanged: (_) => setState(() {}),
                                      onSubmitted: (_) =>
                                          _onSubmitPressed(context, state),
                                    ),
                                  ),
                                  if (isInitializing ||
                                      hasError ||
                                      state.lastAttemptUnfinished ||
                                      (state.autoEraseEnabled &&
                                          state.remainingAttempts ==
                                              1)) ...<Widget>[
                                    const SizedBox(height: 10),
                                    _buildStatusMessage(
                                      context,
                                      tokens,
                                      isInitializing: isInitializing,
                                      hasError: hasError,
                                      isIncorrectPassword:
                                          state.isIncorrectPassword,
                                      lastAttemptUnfinished:
                                          state.lastAttemptUnfinished,
                                      autoEraseEnabled: state.autoEraseEnabled,
                                      remainingAttempts:
                                          state.remainingAttempts,
                                    ),
                                  ],
                                  const SizedBox(height: 16),
                                  SyriusGradientButton(
                                    key: const Key('wallet_unlock_button'),
                                    label: context.l10n.unlock,
                                    icon: Icons.lock_outline_rounded,
                                    height: 46,
                                    fontSize: 15.5,
                                    expanded: true,
                                    isLoading: isBusy,
                                    onPressed: canUnlock
                                        ? () => _onSubmitPressed(context, state)
                                        : null,
                                  ),
                                  if (_biometricEnabled) ...<Widget>[
                                    const SizedBox(height: 10),
                                    OutlinedButton.icon(
                                      key: const Key(
                                        'wallet_biometric_unlock_button',
                                      ),
                                      onPressed: isBusy || _biometricInProgress
                                          ? null
                                          : () => unawaited(
                                              _onBiometricUnlockPressed(
                                                context,
                                                state,
                                                activeWalletPath,
                                              ),
                                            ),
                                      icon: const Icon(
                                        Icons.fingerprint_rounded,
                                        size: 20,
                                      ),
                                      label: Text(
                                        context.l10n.unlockWithBiometrics,
                                      ),
                                    ),
                                  ],
                                  if (_biometricNotice != null) ...<Widget>[
                                    const SizedBox(height: 8),
                                    Text(
                                      key: state.rekeyCurrentPasswordRequired
                                          ? const Key(
                                              'rekey_current_password_'
                                              'required_notice',
                                            )
                                          : null,
                                      _biometricNotice!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: tokens.warning,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 14),
                                  Row(
                                    children: <Widget>[
                                      Flexible(
                                        child: SyriusGhostButton(
                                          label: context.l10n.addAWallet,
                                          onPressed: isBusy
                                              ? null
                                              : () => unawaited(
                                                  _openAddWallet(context),
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Align(
                                          alignment: Alignment.centerRight,
                                          child: SyriusGhostButton(
                                            label:
                                                context.l10n.forgotThePassword,
                                            onPressed: isBusy
                                                ? null
                                                : () => _openResetWallet(
                                                    context,
                                                    activeWalletPath,
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 14,
                  child: _buildFooterStrip(context, tokens),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildActiveWalletSelector(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletUnlockState state,
    required String? activeWalletPath,
    required bool enabled,
    required bool useBottomSheet,
  }) {
    final String walletLabel = _currentWalletLabel(context, activeWalletPath);
    final String shortAddr = _shortActiveAddressFor(activeWalletPath);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('lock_wallet_picker_trigger'),
        onTap: enabled
            ? () {
                if (useBottomSheet) {
                  unawaited(
                    _openMobileWalletPicker(context, state, activeWalletPath),
                  );
                } else {
                  setState(() => _walletPickerOpen = !_walletPickerOpen);
                }
              }
            : null,
        borderRadius: BorderRadius.circular(8),
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _walletPickerOpen && enabled
                  ? tokens.borderStrong
                  : tokens.border,
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                _isHardwareWalletFor(activeWalletPath)
                    ? Icons.usb_rounded
                    : Icons.key_rounded,
                size: 15,
                color: tokens.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildWalletLabelAndAddress(
                  label: walletLabel,
                  shortAddress: shortAddr,
                  labelStyle: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                  addressStyle: tokens.monoStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                  expandLabel: false,
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: !useBottomSheet && _walletPickerOpen && enabled
                    ? 0.5
                    : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWalletPickerMenu(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletUnlockState state,
    required String? activeWalletPath,
  }) {
    final bool enabled = !state.isBusy && !_isSwitchingWallet;

    return Container(
      key: const Key('lock_wallet_picker_menu'),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(
              alpha: context.isDarkMode ? 0.35 : 0.1,
            ),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final WalletFileMetadata wallet in _discoveredWallets)
            _buildWalletPickerRow(
              context,
              tokens,
              wallet: wallet,
              state: state,
              enabled: enabled,
              selected: WalletUtils.isSameWalletPath(
                wallet.walletPath,
                activeWalletPath,
              ),
            ),
          if (_discoveredWallets.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Divider(height: 1, color: tokens.border),
            ),
          ],
          InkWell(
            key: const Key('lock_wallet_picker_add_wallet_button'),
            onTap: enabled ? () => unawaited(_openAddWallet(context)) : null,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.add_rounded,
                    size: 15,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.addAWallet,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWalletPickerRow(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletFileMetadata wallet,
    required WalletUnlockState state,
    required bool enabled,
    required bool selected,
  }) {
    final String shortAddr = wallet.shortBaseAddress;
    final String fileName = p.basename(wallet.walletPath);
    return InkWell(
      key: Key('lock_wallet_picker_item_$fileName'),
      onTap: enabled
          ? () => unawaited(_selectWallet(context, wallet, state))
          : null,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? tokens.surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              wallet.isHardwareWallet ? Icons.usb_rounded : Icons.key_rounded,
              size: 15,
              color: selected ? tokens.znnGreen : tokens.textMuted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildWalletLabelAndAddress(
                label: wallet.displayName,
                shortAddress: shortAddr,
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? tokens.textPrimary : tokens.textSecondary,
                ),
                addressStyle: tokens.monoStyle(
                  fontSize: 11.5,
                  color: tokens.textMuted,
                ),
                expandLabel: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWalletLabelAndAddress({
    required String label,
    required String shortAddress,
    required TextStyle labelStyle,
    required TextStyle addressStyle,
    required bool expandLabel,
  }) {
    final bool showShortAddress =
        shortAddress.isNotEmpty && shortAddress != label;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double maxWidth = constraints.maxWidth;
        final double maxShortAddrWidth = maxWidth.isFinite
            ? math.max(0, (maxWidth - 8) * 0.5)
            : double.infinity;
        final bool canFitShortAddr =
            showShortAddress && maxShortAddrWidth >= 24;

        final Widget labelText = Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: labelStyle,
        );

        return Row(
          children: <Widget>[
            if (expandLabel)
              Expanded(child: labelText)
            else
              Flexible(child: labelText),
            if (canFitShortAddr) ...<Widget>[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxShortAddrWidth),
                child: Text(
                  shortAddress,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: addressStyle,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildStatusMessage(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isInitializing,
    required bool hasError,
    required bool isIncorrectPassword,
    required bool lastAttemptUnfinished,
    required bool autoEraseEnabled,
    required int remainingAttempts,
  }) {
    if (isInitializing) {
      return Text(
        context.l10n.initializingWalletPleaseWait,
        style: TextStyle(fontSize: 12.5, color: tokens.znnGreen),
      );
    }

    if (!hasError && lastAttemptUnfinished) {
      final bool isLastAttempt = autoEraseEnabled && remainingAttempts == 1;
      final String message = isLastAttempt
          ? '${context.l10n.previousUnlockAttemptDidNotFinish} '
                '${context.l10n.lastAttemptWalletWillReset}'
          : context.l10n.previousUnlockAttemptDidNotFinish;
      final Color tone = isLastAttempt ? tokens.error : tokens.warning;
      return Row(
        key: const Key('lock_unfinished_attempt_notice'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.warning_amber_rounded, size: 15, color: tone),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: tone, height: 1.35),
            ),
          ),
        ],
      );
    }

    if (!autoEraseEnabled) {
      if (!hasError) {
        return const SizedBox.shrink();
      }
      return Row(
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 15, color: tokens.error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              isIncorrectPassword
                  ? context.l10n.incorrectPassword
                  : context.l10n.unlockFailed,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.error,
                height: 1.35,
              ),
            ),
          ),
        ],
      );
    }

    final List<InlineSpan> spans;
    if (hasError && isIncorrectPassword) {
      final String fullMessage = platformCapabilities.isMobile
          ? context.l10n.incorrectPasswordTriesLeftRemovedFromDevice(
              remainingAttempts,
            )
          : context.l10n.incorrectPasswordTriesLeftRemoved(remainingAttempts);
      final String boldPrefix = '${context.l10n.incorrectPassword}.';
      if (fullMessage.startsWith(boldPrefix)) {
        spans = <InlineSpan>[
          TextSpan(
            text: boldPrefix,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(text: fullMessage.substring(boldPrefix.length)),
        ];
      } else {
        spans = <InlineSpan>[TextSpan(text: fullMessage)];
      }
    } else if (hasError) {
      final String triesDetail = remainingAttempts == 1
          ? context.l10n.lastAttemptWalletWillReset
          : '${context.l10n.attemptsLeft(remainingAttempts)} — '
                '${context.l10n.eraseWalletFilesMakeSureBackup}';
      spans = <InlineSpan>[
        TextSpan(
          text: '${context.l10n.unlockFailed}. ',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        TextSpan(text: triesDetail),
      ];
    } else {
      final String triesDetail = remainingAttempts == 1
          ? context.l10n.lastAttemptWalletWillReset
          : '${context.l10n.attemptsLeft(remainingAttempts)} — '
                '${context.l10n.eraseWalletFilesMakeSureBackup}';
      spans = <InlineSpan>[TextSpan(text: triesDetail)];
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.warning_amber_rounded,
            size: 15,
            color: tokens.error,
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.error,
                height: 1.35,
              ),
              children: spans,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooterStrip(BuildContext context, SyriusThemeTokens tokens) {
    final NodeSyncStatusCubit? syncCubit = _maybeReadSyncCubit(context);
    final ReleaseUpdateService? updateService = platformCapabilities.isMobile
        ? null
        : (widget.releaseUpdateService ??
              _maybeReadReleaseUpdateService(context));
    final String rawNodeLabel = kCurrentNode == kEmbeddedNode
        ? context.l10n.embeddedNode
        : (kCurrentNode ??
              (platformCapabilities.supportsEmbeddedNode
                  ? context.l10n.embeddedNode
                  : context.l10n.node));
    final String nodeLabel = rawNodeLabel.contains('://')
        ? InputValidators.redactNodeUrlForDisplay(rawNodeLabel)
        : rawNodeLabel;

    Widget buildStripRow(Color dotColor, int height) {
      return SyriusCard(
        bordered: true,
        borderRadius: 12,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: <Widget>[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      nodeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  if (height > 0) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      '#${_intFormat.format(height)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (updateService != null) ...<Widget>[
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: _buildReleaseUpdatePill(context, tokens, updateService),
              ),
            ],
          ],
        ),
      );
    }

    if (syncCubit == null) {
      return buildStripRow(tokens.znnGreen, 0);
    }

    return BlocBuilder<NodeSyncStatusCubit, NodeSyncStatusState>(
      bloc: syncCubit,
      builder: (BuildContext context, NodeSyncStatusState state) {
        final SyncInfo? info = state.data?.second;
        final SyncState syncState = info?.state ?? SyncState.unknown;
        final int height = info?.currentHeight ?? 0;
        final Color dotColor = switch (state.status) {
          TimerStatus.failure => tokens.error,
          TimerStatus.success when syncState == SyncState.syncDone =>
            tokens.znnGreen,
          TimerStatus.success when syncState == SyncState.syncing =>
            tokens.warning,
          TimerStatus.success when height > 0 => tokens.znnGreen,
          _ => tokens.textMuted,
        };
        return buildStripRow(dotColor, height);
      },
    );
  }

  Widget _buildReleaseUpdatePill(
    BuildContext context,
    SyriusThemeTokens tokens,
    ReleaseUpdateService updateService,
  ) {
    return ListenableBuilder(
      listenable: updateService,
      builder: (BuildContext context, _) {
        final ReleaseInfo? release = updateService.syriusRelease;
        if (!updateService.hasSyriusUpdate || release == null) {
          return const SizedBox.shrink();
        }
        final String releaseUrl = release.htmlUrl.isNotEmpty
            ? release.htmlUrl
            : kGithubReleasesLink;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.download_outlined, size: 14, color: tokens.warning),
            const SizedBox(width: 6),
            Text(
              context.l10n.syriusVersionIsOut(release.version),
              style: TextStyle(fontSize: 12.5, color: tokens.warning),
            ),
            const SizedBox(width: 8),
            SyriusPillButton(
              key: const Key('lock_footer_what_changed_button'),
              label: context.l10n.whatChanged,
              compact: true,
              height: 28,
              onPressed: () => unawaited(NavigationUtils.openUrl(releaseUrl)),
            ),
          ],
        );
      },
    );
  }

  ReleaseUpdateService? _maybeReadReleaseUpdateService(BuildContext context) {
    try {
      return Provider.of<ReleaseUpdateService>(context, listen: false);
    } on ProviderNotFoundException {
      return sl.isRegistered<ReleaseUpdateService>()
          ? sl<ReleaseUpdateService>()
          : null;
    }
  }

  AppUiPreferencesNotifier? _maybeReadUiPreferences(BuildContext context) {
    try {
      return Provider.of<AppUiPreferencesNotifier>(context, listen: false);
    } on ProviderNotFoundException {
      return sl.isRegistered<AppUiPreferencesNotifier>()
          ? sl<AppUiPreferencesNotifier>()
          : null;
    }
  }

  NodeSyncStatusCubit? _maybeReadSyncCubit(BuildContext context) {
    try {
      return context.read<NodeSyncStatusCubit>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _onSubmitPressed(BuildContext context, WalletUnlockState state) {
    if (_passwordController.text.isEmpty ||
        state.isBusy ||
        _isSwitchingWallet) {
      return;
    }

    // Manual submission takes over from any biometric request still awaiting
    // an OS credential result; that late result must not replace this recovery.
    _biometricUnlockGeneration++;
    setState(() => _biometricNotice = null);
    context.read<WalletUnlockBloc>().add(
      WalletUnlockSubmitted(
        password: _passwordController.text,
        walletPath: state.selectedWalletPath ?? kWalletPath,
        incorrectPasswordTitle: context.l10n.incorrectPassword,
        unlockFailedTitle: context.l10n.unlockFailed,
        ledgerErrorTitleBuilder: context.l10n.ledgerWithDetails,
      ),
    );
  }

  Future<void> _showRekeyDialog(
    BuildContext context,
    WalletUnlockState initialState,
  ) async {
    final WalletUnlockBloc bloc = context.read<WalletUnlockBloc>();
    _rekeyDialogOpen = true;
    try {
      await showMaterialDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext dialogContext) {
          return BlocProvider<WalletUnlockBloc>.value(
            value: bloc,
            child: const _RekeyPasswordDialog(),
          );
        },
      );
    } finally {
      _rekeyDialogOpen = false;
      if (!bloc.isClosed &&
          bloc.state.status == WalletUnlockStatus.rekeyRequired) {
        bloc.add(const WalletUnlockRekeyDismissed());
      }
    }
  }

  void _onUnlockStateChanged(BuildContext context, WalletUnlockState state) {
    switch (state.status) {
      case WalletUnlockStatus.success:
        _passwordController.clear();
        // An earlier failed attempt no longer matters once unlocked.
        unawaited(
          NotificationUtils.dismissErrorNotification(<String>{
            context.l10n.incorrectPassword,
            context.l10n.unlockFailed,
          }),
        );
      case WalletUnlockStatus.rekeyRequired:
        if (state.rekeyCurrentPasswordRequired) {
          setState(() {
            _biometricEnabled = false;
            _biometricNotice =
                context.l10n.enterCurrentPasswordToRestoreSwapAccess;
          });
          _passwordFocusNode.requestFocus();
        } else if (!_rekeyDialogOpen) {
          unawaited(_showRekeyDialog(context, state));
        }
      case WalletUnlockStatus.failure:
        if (state.isIncorrectPassword) {
          _passwordController.clear();
          _shakeController.forward(from: 0);
          setState(() => _wellReplayNonce += 1);
          _passwordFocusNode.requestFocus();
        }
      case WalletUnlockStatus.autoEraseTriggered:
        NavigationUtils.pushReplacement(
          context,
          const SplashScreen(resetWalletFlow: true),
        );
      case WalletUnlockStatus.switching:
      case WalletUnlockStatus.decrypting:
      case WalletUnlockStatus.initializing:
        if (_walletPickerOpen) {
          setState(() => _walletPickerOpen = false);
        }
      case WalletUnlockStatus.initial:
        break;
    }
  }

  @override
  void dispose() {
    _shakeController.dispose();
    _passwordFocusNode.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}

class _LockWalletPickerContent extends StatelessWidget {
  const _LockWalletPickerContent(
    this._wallets,
    this._activeWalletPath,
    this._backupStore, {
    required this._showBackupBadge,
  });

  final List<WalletFileMetadata> _wallets;
  final String? _activeWalletPath;
  final WalletBackupStore _backupStore;
  final bool _showBackupBadge;

  String? _displaySubtitle(BuildContext context, WalletFileMetadata wallet) {
    final String shortAddr = wallet.shortBaseAddress;
    if (shortAddr.isNotEmpty && shortAddr != wallet.displayName) {
      return shortAddr;
    }
    if (wallet.isHardwareWallet) {
      return context.l10n.hardwareWallet;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Padding(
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
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      context.l10n.selectWallet,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const SyriusDivider(),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _wallets.length,
                  separatorBuilder: (_, _) => const SyriusDivider(),
                  itemBuilder: (BuildContext itemContext, int index) =>
                      _buildWalletTile(itemContext, tokens, _wallets[index]),
                ),
              ),
              const SyriusDivider(),
              const SizedBox(height: 12),
              SyriusPillButton(
                key: const Key('lock_wallet_picker_add_wallet_button'),
                label: context.l10n.addAWallet,
                icon: Icons.add_rounded,
                height: 42,
                onPressed: () =>
                    Navigator.of(context).pop(const _AddWalletResult()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWalletTile(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletFileMetadata wallet,
  ) {
    final bool isActive = WalletUtils.isSameWalletPath(
      wallet.walletPath,
      _activeWalletPath,
    );
    final String? subtitle = _displaySubtitle(context, wallet);
    final WalletBackupRecord? backupRecord =
        _showBackupBadge && !wallet.isHardwareWallet
        ? _backupStore.read(walletPath: wallet.walletPath)
        : null;
    final String fileName = p.basename(wallet.walletPath);

    return ListTile(
      key: Key('lock_wallet_picker_item_$fileName'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Icon(
        isActive
            ? Icons.check_circle_rounded
            : (wallet.isHardwareWallet
                  ? Icons.usb_rounded
                  : Icons.radio_button_unchecked_rounded),
        color: isActive ? tokens.znnGreen : tokens.textMuted,
        size: 20,
      ),
      title: Text(
        wallet.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
          color: tokens.textPrimary,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
            )
          : null,
      trailing: backupRecord != null
          ? SyriusStatusBadge(
              label: backupRecord.isBackedUp
                  ? context.l10n.backedUp
                  : context.l10n.notBackedUp,
              tone: backupRecord.isBackedUp
                  ? SyriusBadgeTone.success
                  : SyriusBadgeTone.warning,
            )
          : null,
      onTap: () => Navigator.of(context).pop(_SelectWalletResult(wallet)),
    );
  }
}

/// 118px black header well displaying the settled final frame of the splash
/// Lottie, replaying from frame 14 on hover or wrong password.
class _SplashWellBanner extends StatefulWidget {
  const _SplashWellBanner({
    required this.compositionFuture,
    required this.replayNonce,
    this.height = 118,
  });

  final Future<LottieComposition> compositionFuture;
  final int replayNonce;
  final double height;

  @override
  State<_SplashWellBanner> createState() => _SplashWellBannerState();
}

class _SplashWellBannerState extends State<_SplashWellBanner>
    with SingleTickerProviderStateMixin {
  static const double _restProgress = 0.99;
  static const double _replayStartProgress = 14 / 56;

  late final AnimationController _controller;
  LottieComposition? _composition;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
      value: _restProgress,
    );
    unawaited(_loadComposition());
  }

  Future<void> _loadComposition() async {
    try {
      final LottieComposition composition = await widget.compositionFuture;
      if (!mounted) {
        return;
      }
      setState(() {
        _composition = composition;
      });
      _controller.value = _restProgress;
    } on Object catch (_) {
      // Keep fallback wordmark when animation asset cannot be decoded.
    }
  }

  @override
  void didUpdateWidget(covariant _SplashWellBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replayNonce != widget.replayNonce) {
      _replayMark();
    }
  }

  void _replayMark() {
    if (_composition == null) {
      return;
    }
    _controller
      ..value = _replayStartProgress
      ..animateTo(
        _restProgress,
        duration: const Duration(milliseconds: 1400),
        curve: Curves.easeOutCubic,
      );
  }

  @override
  Widget build(BuildContext context) {
    final LottieComposition? composition = _composition;
    return MouseRegion(
      onEnter: (_) => _replayMark(),
      child: Material(
        color: Colors.black,
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: ClipRect(
            child: composition != null
                ? LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final double targetWidth = math.max(
                            constraints.maxWidth.isFinite
                                ? constraints.maxWidth
                                : 0,
                            640,
                          );
                          final double targetHeight = math.max(
                            constraints.maxHeight.isFinite
                                ? constraints.maxHeight
                                : 0,
                            360,
                          );
                          return OverflowBox(
                            minWidth: 0,
                            minHeight: 0,
                            maxWidth: targetWidth,
                            maxHeight: targetHeight,
                            child: SizedBox(
                              width: targetWidth,
                              height: targetHeight,
                              child: Lottie(
                                composition: composition,
                                controller: _controller,
                                fit: BoxFit.cover,
                              ),
                            ),
                          );
                        },
                  )
                : const Center(
                    child: Text(
                      'S  Y  R  I  U  S',
                      style: TextStyle(
                        fontSize: 19,
                        letterSpacing: 7,
                        fontWeight: FontWeight.w500,
                        color: Colors.white70,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// Modal prompt asking for the previous wallet password when an older Syrius
/// build changed the outer password without re-wrapping `htlcDbKey`.
///
/// Owns its [TextEditingController] so the controller outlives the dialog's
/// exit transition.
class _RekeyPasswordDialog extends StatefulWidget {
  const _RekeyPasswordDialog();

  @override
  State<_RekeyPasswordDialog> createState() => _RekeyPasswordDialogState();
}

class _RekeyPasswordDialogState extends State<_RekeyPasswordDialog> {
  final TextEditingController _previousPasswordController =
      TextEditingController();
  bool _dismissalRequested = false;

  void _dismiss(BuildContext context) {
    if (_dismissalRequested || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _dismissalRequested = true;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _previousPasswordController.dispose();
    super.dispose();
  }

  void _submit(WalletUnlockBloc bloc) {
    final String? walletPath = bloc.state.selectedWalletPath ?? kWalletPath;
    final String previousPassword = _previousPasswordController.text;
    if (walletPath == null || previousPassword.isEmpty || bloc.state.isBusy) {
      return;
    }
    bloc.add(
      WalletUnlockRekeySubmitted(
        previousPassword: previousPassword,
        walletPath: walletPath,
        incorrectPasswordTitle: context.l10n.incorrectPassword,
        unlockFailedTitle: context.l10n.unlockFailed,
        ledgerErrorTitleBuilder: context.l10n.ledgerWithDetails,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final WalletUnlockBloc bloc = context.read<WalletUnlockBloc>();
    return BlocConsumer<WalletUnlockBloc, WalletUnlockState>(
      listenWhen: (WalletUnlockState previous, WalletUnlockState next) =>
          next.status == WalletUnlockStatus.success ||
          next.status == WalletUnlockStatus.initial ||
          next.status == WalletUnlockStatus.failure ||
          next.status == WalletUnlockStatus.autoEraseTriggered,
      listener: (BuildContext ctx, WalletUnlockState state) {
        _dismiss(ctx);
      },
      builder: (BuildContext ctx, WalletUnlockState state) {
        final SyriusThemeTokens tokens = ctx.syriusTheme;
        final bool isBusy = state.isBusy;
        return PopScope(
          canPop: !isBusy,
          child: AlertDialog(
            key: const Key('rekey_previous_password_dialog'),
            backgroundColor: tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: tokens.border),
            ),
            title: Text(
              ctx.l10n.rekeyPreviousPasswordTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      ctx.l10n.rekeyPreviousPasswordBody,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    PasswordInputField(
                      key: const Key('rekey_previous_password_field'),
                      controller: _previousPasswordController,
                      autofocus: true,
                      hasError:
                          state.rekeyPreviousPasswordIncorrect ||
                          state.rekeyRecoveryFailed,
                      errorText: state.rekeyPreviousPasswordIncorrect
                          ? ctx.l10n.rekeyPreviousPasswordIncorrect
                          : null,
                      hintText: ctx.l10n.rekeyPreviousPasswordLabel,
                      onSubmitted: (_) {
                        if (!isBusy) {
                          _submit(bloc);
                        }
                      },
                    ),
                    if (state.rekeyRecoveryFailed) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        key: const Key('rekey_recovery_error'),
                        ctx.l10n.swapEncryptionKeyUpdateFailed,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.error,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    AnimatedBuilder(
                      animation: _previousPasswordController,
                      builder: (BuildContext context, Widget? child) {
                        return SyriusGradientButton(
                          key: const Key('rekey_confirm_button'),
                          label: ctx.l10n.confirm,
                          expanded: true,
                          isLoading: isBusy,
                          onPressed:
                              isBusy || _previousPasswordController.text.isEmpty
                              ? null
                              : () => _submit(bloc),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: SyriusGhostButton(
                        key: const Key('rekey_cancel_button'),
                        label: ctx.l10n.cancel,
                        onPressed: isBusy ? null : () => _dismiss(ctx),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
