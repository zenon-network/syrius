import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Full-window lock screen matching mockups Screens 41–43.
class LockTabChild extends StatelessWidget {
  /// Creates a [LockTabChild].
  const LockTabChild(
    this._afterUnlockCallback,
    this._afterInitCallback, {
    this._unlockBloc,
    this._mobileAuthService,
    this._listWalletFiles,
    this._selectWalletPath,
    this._backupStore,
    super.key,
  });

  final Future<void> Function(String) _afterUnlockCallback;
  final void Function() _afterInitCallback;
  final WalletUnlockBloc? _unlockBloc;
  final MobileAuthService? _mobileAuthService;
  final Future<List<WalletFileEntry>> Function()? _listWalletFiles;
  final Future<void> Function(String walletPath)? _selectWalletPath;
  final WalletBackupStore? _backupStore;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      _mobileAuthService,
      _listWalletFiles,
      _selectWalletPath,
      _backupStore,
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
  const _SelectWalletResult(this._entry);

  final WalletFileEntry _entry;
}

final class _AddWalletResult extends _LockWalletPickerResult {
  const _AddWalletResult();
}

class _View extends StatefulWidget {
  const _View(
    this._mobileAuthService,
    this._listWalletFiles,
    this._selectWalletPath,
    this._backupStore,
  );

  final MobileAuthService? _mobileAuthService;
  final Future<List<WalletFileEntry>> Function()? _listWalletFiles;
  final Future<void> Function(String walletPath)? _selectWalletPath;
  final WalletBackupStore? _backupStore;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _passwordController = TextEditingController();
  late final MobileAuthService _mobileAuthService =
      widget._mobileAuthService ?? resolveMobileAuthService();
  late final WalletBackupStore _backupStore =
      widget._backupStore ?? WalletBackupStore();
  bool _biometricEnabled = false;
  bool _biometricInProgress = false;
  String? _biometricNotice;
  int _biometricLoadGeneration = 0;
  List<WalletFileEntry> _wallets = const <WalletFileEntry>[];
  String? _activeWalletPath;

  @override
  void initState() {
    super.initState();
    _activeWalletPath = kWalletPath;
    unawaited(_loadWallets());
    unawaited(_loadBiometricAvailability());
  }

  Future<List<WalletFileEntry>> _discoverWallets({
    String fallbackWalletName = '',
  }) async {
    List<WalletFileEntry> discovered;
    try {
      final Future<List<WalletFileEntry>> Function() lister =
          widget._listWalletFiles ?? WalletUtils.listWalletFiles;
      discovered = List<WalletFileEntry>.of(await lister());
    } on Object {
      discovered = <WalletFileEntry>[];
    }

    final String? currentPath = _effectiveActiveWalletPath();
    if (currentPath != null && currentPath.isNotEmpty) {
      final bool hasActive = discovered.any(
        (WalletFileEntry entry) =>
            WalletUtils.isSameWalletPath(entry.path, currentPath),
      );
      if (!hasActive) {
        WalletFileEntry? fallbackEntry = await WalletUtils.readWalletFileEntry(
          currentPath,
        );
        if (fallbackEntry == null) {
          final String fileName = p.basename(currentPath);
          final String displayName = p.basenameWithoutExtension(currentPath);
          fallbackEntry = WalletFileEntry(
            path: currentPath,
            fileName: fileName.isNotEmpty ? fileName : currentPath,
            displayName: displayName.isNotEmpty
                ? displayName
                : (fileName.isNotEmpty ? fileName : fallbackWalletName),
            baseAddress: kWalletInitCompleted ? kSelectedAddress : null,
            isHardwareWallet: false,
          );
        }
        discovered.insert(0, fallbackEntry);
      }
    }

    discovered.sort((WalletFileEntry a, WalletFileEntry b) {
      final bool aActive = WalletUtils.isSameWalletPath(a.path, currentPath);
      final bool bActive = WalletUtils.isSameWalletPath(b.path, currentPath);
      if (aActive != bActive) {
        return aActive ? -1 : 1;
      }
      final int byLower = a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      );
      if (byLower != 0) {
        return byLower;
      }
      return a.fileName.compareTo(b.fileName);
    });

    return discovered;
  }

  Future<void> _loadWallets() async {
    final List<WalletFileEntry> wallets = await _discoverWallets();
    if (!mounted) {
      return;
    }
    setState(() {
      _wallets = wallets;
      _activeWalletPath = _effectiveActiveWalletPath();
    });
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

  String? _effectiveActiveWalletPath() {
    final String? selected = _activeWalletPath;
    if (selected != null && selected.isNotEmpty) {
      return selected;
    }
    final String? globalPath = kWalletPath;
    if (globalPath != null && globalPath.isNotEmpty) {
      return globalPath;
    }
    return null;
  }

  WalletFileEntry? _activeWalletEntry() {
    final String? currentPath = _effectiveActiveWalletPath();
    if (currentPath != null && currentPath.isNotEmpty) {
      for (final WalletFileEntry entry in _wallets) {
        if (WalletUtils.isSameWalletPath(entry.path, currentPath)) {
          return entry;
        }
      }
    }
    return _wallets.isNotEmpty ? _wallets.first : null;
  }

  Future<void> _onBiometricUnlockPressed(
    BuildContext context,
    WalletUnlockState state,
  ) async {
    if (_biometricInProgress || state.isBusy) {
      return;
    }
    setState(() {
      _biometricInProgress = true;
      _biometricNotice = null;
    });
    try {
      final BiometricAuthResult result = await _mobileAuthService
          .authenticateAndRetrievePassword(
            localizedReason: context.l10n.unlockYourSyriusWallet,
          );
      if (!context.mounted) {
        return;
      }
      switch (result) {
        case BiometricAuthSuccess(:final String password):
          context.read<WalletUnlockBloc>().add(
            WalletUnlockSubmitted(
              password: password,
              incorrectPasswordTitle: context.l10n.incorrectPassword,
              unlockFailedTitle: context.l10n.unlockFailed,
              ledgerErrorTitleBuilder: context.l10n.ledgerWithDetails,
              fromBiometrics: true,
            ),
          );
        case BiometricAuthCancelled():
          break;
        case BiometricAuthInvalidated():
          setState(() {
            _biometricEnabled = false;
            _biometricNotice =
                context.l10n.biometricCredentialsInvalidatedEnterPassword;
          });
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

  String _formatShortAddress(String? address) {
    if (address == null || address.length < 14) {
      return '';
    }
    final String prefix = address.substring(0, 6);
    final String suffix = address.substring(address.length - 4);
    return '$prefix…$suffix';
  }

  String _formatWalletTitle(BuildContext context, WalletFileEntry entry) {
    if (entry.displayName.isEmpty) {
      return context.l10n.mainWallet;
    }
    if (entry.baseAddress != null &&
        entry.displayName == entry.baseAddress &&
        entry.displayName.length >= 14) {
      return _formatShortAddress(entry.displayName);
    }
    return entry.displayName;
  }

  String _currentWalletLabel(BuildContext context) {
    final WalletFileEntry? active = _activeWalletEntry();
    if (active != null) {
      return _formatWalletTitle(context, active);
    }
    final String? path = _effectiveActiveWalletPath();
    if (path != null && path.isNotEmpty) {
      final String base = p.basenameWithoutExtension(path);
      if (base.startsWith('z1') && base.length >= 30) {
        return _formatShortAddress(base);
      }
      final String fileName = p.basename(path);
      return base.isNotEmpty
          ? base
          : (fileName.isNotEmpty ? fileName : context.l10n.mainWallet);
    }
    return context.l10n.mainWallet;
  }

  String _currentWalletShortAddress() {
    final WalletFileEntry? active = _activeWalletEntry();
    if (active != null) {
      if (active.baseAddress != null &&
          active.baseAddress!.isNotEmpty &&
          active.displayName != active.baseAddress) {
        return _formatShortAddress(active.baseAddress);
      }
      return '';
    }
    if (kWalletInitCompleted) {
      return _formatShortAddress(kSelectedAddress);
    }
    return '';
  }

  Future<void> _openWalletPicker(
    BuildContext context, {
    required bool isCompact,
  }) async {
    final List<WalletFileEntry> wallets = await _discoverWallets(
      fallbackWalletName: context.l10n.mainWallet,
    );
    if (!context.mounted) {
      return;
    }
    setState(() {
      _wallets = wallets;
      _activeWalletPath = _effectiveActiveWalletPath();
    });

    final String? currentPath = _effectiveActiveWalletPath();
    final _LockWalletPickerResult? result;
    if (isCompact) {
      final SyriusThemeTokens tokens = context.syriusTheme;
      result = await showModalBottomSheet<_LockWalletPickerResult>(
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
          currentPath,
          _backupStore,
          showBackupBadge: platformCapabilities.isMobile,
          isBottomSheet: true,
        ),
      );
    } else {
      final SyriusThemeTokens tokens = context.syriusTheme;
      result = await showDialog<_LockWalletPickerResult>(
        context: context,
        builder: (BuildContext dialogContext) => Dialog(
          backgroundColor: tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: tokens.border),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400, maxHeight: 520),
            child: _LockWalletPickerContent(
              wallets,
              currentPath,
              _backupStore,
              showBackupBadge: platformCapabilities.isMobile,
              isBottomSheet: false,
            ),
          ),
        ),
      );
    }

    if (!context.mounted || result == null) {
      return;
    }

    switch (result) {
      case _AddWalletResult():
        await _openAccessWallet(context);
      case _SelectWalletResult():
        await _handleWalletSelected(context, result._entry);
    }
  }

  Future<void> _handleWalletSelected(
    BuildContext context,
    WalletFileEntry entry,
  ) async {
    final String? currentPath = _effectiveActiveWalletPath();
    if (WalletUtils.isSameWalletPath(entry.path, currentPath)) {
      return;
    }

    final Future<void> Function(String) select =
        widget._selectWalletPath ?? WalletUtils.selectWalletPath;
    try {
      await select(entry.path);
    } on Object catch (error) {
      if (context.mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.unlockFailed,
          ),
        );
      }
      return;
    }

    if (!context.mounted) {
      return;
    }

    _passwordController.clear();
    context.read<WalletUnlockBloc>().add(const WalletUnlockWalletChanged());

    final List<WalletFileEntry> reordered = List<WalletFileEntry>.of(_wallets)
      ..sort((WalletFileEntry a, WalletFileEntry b) {
        final bool aActive = WalletUtils.isSameWalletPath(a.path, entry.path);
        final bool bActive = WalletUtils.isSameWalletPath(b.path, entry.path);
        if (aActive != bActive) {
          return aActive ? -1 : 1;
        }
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
      });

    setState(() {
      _activeWalletPath = entry.path;
      _wallets = reordered;
      _biometricNotice = null;
      _biometricEnabled = false;
    });

    await _loadBiometricAvailability();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<WalletUnlockBloc, WalletUnlockState>(
      listener: _onUnlockStateChanged,
      builder: (BuildContext context, WalletUnlockState state) {
        final bool isInitializing =
            state.status == WalletUnlockStatus.initializing;
        final bool hasError = state.status == WalletUnlockStatus.failure;

        final bool isCompact =
            MediaQuery.sizeOf(context).width < 700 ||
            platformCapabilities.isMobile;

        return SyriusAmbientBackdrop(
          showBrandHeader: false,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (!isCompact) const SizedBox(height: 24),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompact ? 16 : 24,
                        vertical: isCompact ? 12 : 24,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: SyriusCard(
                          borderRadius: 14,
                          padding: EdgeInsets.zero,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                _buildBrandBanner(
                                  tokens,
                                  hasError: hasError,
                                  isCompact: isCompact,
                                ),
                                Padding(
                                  padding: EdgeInsets.all(isCompact ? 18 : 24),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      Text(
                                        context.l10n.welcomeBack,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        context
                                            .l10n
                                            .enterPasswordToAccessWallet,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: tokens.textMuted,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        context.l10n.wallet.toUpperCase(),
                                        style: tokens.microLabelStyle(),
                                      ),
                                      const SizedBox(height: 6),
                                      _buildActiveWalletTile(
                                        context,
                                        tokens,
                                        state,
                                        isCompact: isCompact,
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        context.l10n.password.toUpperCase(),
                                        style: tokens.microLabelStyle(),
                                      ),
                                      const SizedBox(height: 6),
                                      PasswordInputField(
                                        key: const Key('wallet_password_field'),
                                        controller: _passwordController,
                                        hintText: context.l10n.password,
                                        onSubmitted: (_) =>
                                            _onSubmitPressed(context, state),
                                      ),
                                      const SizedBox(height: 10),
                                      _buildStatusMessage(
                                        context,
                                        tokens,
                                        isInitializing: isInitializing,
                                        hasError: hasError,
                                        autoEraseEnabled:
                                            state.autoEraseEnabled,
                                        remainingAttempts:
                                            state.remainingAttempts,
                                      ),
                                      const SizedBox(height: 16),
                                      SyriusGradientButton(
                                        key: const Key('wallet_unlock_button'),
                                        label: context.l10n.unlock,
                                        icon: Icons.lock_open_rounded,
                                        height: 44,
                                        isLoading: state.isBusy,
                                        onPressed: state.isBusy
                                            ? null
                                            : () => _onSubmitPressed(
                                                context,
                                                state,
                                              ),
                                      ),
                                      if (_biometricEnabled) ...<Widget>[
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          key: const Key(
                                            'wallet_biometric_unlock_button',
                                          ),
                                          onPressed:
                                              state.isBusy ||
                                                  _biometricInProgress
                                              ? null
                                              : () => unawaited(
                                                  _onBiometricUnlockPressed(
                                                    context,
                                                    state,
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
                                          _biometricNotice!,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: tokens.warning,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 16),
                                      Row(
                                        children: <Widget>[
                                          Flexible(
                                            child: SyriusGhostButton(
                                              label: context.l10n.addAWallet,
                                              onPressed: state.isBusy
                                                  ? null
                                                  : () => unawaited(
                                                      _openAccessWallet(
                                                        context,
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Align(
                                              alignment: Alignment.centerRight,
                                              child: SyriusGhostButton(
                                                label: context
                                                    .l10n
                                                    .forgotThePassword,
                                                onPressed: state.isBusy
                                                    ? null
                                                    : () => _openResetWallet(
                                                        context,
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
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: _buildFooterStrip(context, tokens),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBrandBanner(
    SyriusThemeTokens tokens, {
    required bool hasError,
    required bool isCompact,
  }) {
    return Container(
      height: isCompact ? 80 : 108,
      color: Colors.black,
      alignment: Alignment.center,
      child: hasError
          ? Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: tokens.znnGreen.withValues(alpha: 0.7),
                  width: 2,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                'ZN',
                style: tokens.monoStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: tokens.znnGreen,
                ),
              ),
            )
          : const Text(
              'S  Y  R  I  U  S',
              style: TextStyle(
                fontSize: 19,
                letterSpacing: 7,
                fontWeight: FontWeight.w500,
                color: Colors.white70,
              ),
            ),
    );
  }

  Widget _buildActiveWalletTile(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletUnlockState state, {
    required bool isCompact,
  }) {
    final String walletLabel = _currentWalletLabel(context);
    final String shortAddr = _currentWalletShortAddress();
    final bool isHardwareWallet =
        _activeWalletEntry()?.isHardwareWallet ?? false;
    final bool disabled = state.isBusy || _biometricInProgress;

    return Tooltip(
      message: context.l10n.switchWallet,
      child: Material(
        color: tokens.surfaceSubtle,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('lock_wallet_switcher_tile'),
          onTap: disabled
              ? null
              : () =>
                    unawaited(_openWalletPicker(context, isCompact: isCompact)),
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: <Widget>[
                Icon(
                  isHardwareWallet ? Icons.usb_rounded : Icons.key_rounded,
                  size: 15,
                  color: tokens.textMuted,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    walletLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                if (shortAddr.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      shortAddr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                const SizedBox(width: 6),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusMessage(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isInitializing,
    required bool hasError,
    required bool autoEraseEnabled,
    required int remainingAttempts,
  }) {
    if (isInitializing) {
      return Text(
        context.l10n.initializingWalletPleaseWait,
        style: TextStyle(fontSize: 12.5, color: tokens.znnGreen),
      );
    }

    if (!autoEraseEnabled) {
      if (!hasError) {
        return const SizedBox.shrink();
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 15, color: tokens.error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              context.l10n.incorrectPassword,
              style: TextStyle(fontSize: 12, color: tokens.error, height: 1.35),
            ),
          ),
        ],
      );
    }

    final String message = remainingAttempts == 1
        ? context.l10n.lastAttemptWalletWillReset
        : context.l10n.attemptsLeft(remainingAttempts);

    if (hasError || remainingAttempts == 1) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 15, color: tokens.error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: tokens.error, height: 1.35),
            ),
          ),
        ],
      );
    }

    return Text(
      message,
      style: TextStyle(fontSize: 12, color: tokens.textMuted),
    );
  }

  Widget _buildFooterStrip(BuildContext context, SyriusThemeTokens tokens) {
    final String nodeLabel = kCurrentNode == kEmbeddedNode
        ? context.l10n.embeddedNode
        : (kCurrentNode ??
              (platformCapabilities.supportsEmbeddedNode
                  ? context.l10n.embeddedNode
                  : context.l10n.node));
    return SyriusCard(
      borderRadius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: tokens.znnGreen,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              nodeLabel,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 11.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SyriusGhostButton(
            label: context.l10n.whatChanged,
            onPressed: () =>
                unawaited(NavigationUtils.openUrl(kGithubReleasesLink)),
          ),
        ],
      ),
    );
  }

  Future<void> _openAccessWallet(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: AccessWalletScreen.route),
        builder: (_) => const AccessWalletScreen(),
      ),
    );
    if (!mounted) {
      return;
    }
    _activeWalletPath = kWalletPath ?? _activeWalletPath;
    await _loadWallets();
    await _loadBiometricAvailability();
  }

  void _openResetWallet(BuildContext context) {
    NavigationUtils.push(context, const ResetWalletScreen());
  }

  void _onSubmitPressed(BuildContext context, WalletUnlockState state) {
    if (_passwordController.text.isEmpty || state.isBusy) {
      return;
    }

    context.read<WalletUnlockBloc>().add(
      WalletUnlockSubmitted(
        password: _passwordController.text,
        incorrectPasswordTitle: context.l10n.incorrectPassword,
        unlockFailedTitle: context.l10n.unlockFailed,
        ledgerErrorTitleBuilder: context.l10n.ledgerWithDetails,
      ),
    );
  }

  void _onUnlockStateChanged(BuildContext context, WalletUnlockState state) {
    switch (state.status) {
      case WalletUnlockStatus.success:
        _passwordController.clear();
      case WalletUnlockStatus.autoEraseTriggered:
        NavigationUtils.pushReplacement(
          context,
          const SplashScreen(resetWalletFlow: true),
        );
      case WalletUnlockStatus.initial:
      case WalletUnlockStatus.decrypting:
      case WalletUnlockStatus.initializing:
      case WalletUnlockStatus.failure:
        break;
    }
  }

  @override
  void dispose() {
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
    required this._isBottomSheet,
  });

  final List<WalletFileEntry> _wallets;
  final String? _activeWalletPath;
  final WalletBackupStore _backupStore;
  final bool _showBackupBadge;
  final bool _isBottomSheet;

  String _shortenAddress(String address) {
    if (address.length < 14) {
      return address;
    }
    final String prefix = address.substring(0, 6);
    final String suffix = address.substring(address.length - 4);
    return '$prefix…$suffix';
  }

  String _displayTitle(BuildContext context, WalletFileEntry entry) {
    if (entry.displayName.isEmpty) {
      return context.l10n.mainWallet;
    }
    if (entry.baseAddress != null &&
        entry.displayName == entry.baseAddress &&
        entry.displayName.length >= 14) {
      return _shortenAddress(entry.displayName);
    }
    return entry.displayName;
  }

  String? _displaySubtitle(BuildContext context, WalletFileEntry entry) {
    if (entry.baseAddress != null &&
        entry.baseAddress!.isNotEmpty &&
        entry.displayName != entry.baseAddress) {
      return _shortenAddress(entry.baseAddress!);
    }
    if (entry.isHardwareWallet) {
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
            _isBottomSheet ? 12 : 18,
            16,
            (_isBottomSheet ? 20 : 16) +
                MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_isBottomSheet) ...<Widget>[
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
              ],
              _buildHeader(context, tokens),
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

  Widget _buildHeader(BuildContext context, SyriusThemeTokens tokens) {
    return Row(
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
        if (!_isBottomSheet)
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: tokens.textMuted,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }

  Widget _buildWalletTile(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletFileEntry entry,
  ) {
    final bool isActive = WalletUtils.isSameWalletPath(
      entry.path,
      _activeWalletPath,
    );
    final String? subtitle = _displaySubtitle(context, entry);
    final WalletBackupRecord? backupRecord =
        _showBackupBadge && !entry.isHardwareWallet
        ? _backupStore.read(walletPath: entry.path)
        : null;

    return ListTile(
      key: Key('lock_wallet_picker_item_${entry.fileName}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Icon(
        isActive
            ? Icons.check_circle_rounded
            : (entry.isHardwareWallet
                  ? Icons.usb_rounded
                  : Icons.radio_button_unchecked_rounded),
        color: isActive ? tokens.znnGreen : tokens.textMuted,
        size: 20,
      ),
      title: Text(
        _displayTitle(context, entry),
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
      onTap: () => Navigator.of(context).pop(_SelectWalletResult(entry)),
    );
  }
}
