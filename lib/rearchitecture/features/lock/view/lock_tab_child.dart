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
    super.key,
  });

  final Future<void> Function(String) _afterUnlockCallback;
  final void Function() _afterInitCallback;
  final WalletUnlockBloc? _unlockBloc;
  final MobileAuthService? _mobileAuthService;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(mobileAuthService: _mobileAuthService);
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

class _View extends StatefulWidget {
  const _View({this.mobileAuthService});

  final MobileAuthService? mobileAuthService;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _passwordController = TextEditingController();
  late final MobileAuthService _mobileAuthService =
      widget.mobileAuthService ?? resolveMobileAuthService();
  bool _biometricEnabled = false;
  bool _biometricInProgress = false;
  String? _biometricNotice;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBiometricAvailability());
  }

  Future<void> _loadBiometricAvailability() async {
    if (!platformCapabilities.supportsBiometricUnlock) {
      return;
    }
    final bool available = await _mobileAuthService.isBiometricAvailable();
    final bool enabled =
        available && await _mobileAuthService.isBiometricUnlockEnabled();
    if (!mounted) {
      return;
    }
    setState(() {
      _biometricEnabled = enabled;
    });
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

  String _currentWalletLabel() {
    final String? path = kWalletPath;
    if (path != null && path.isNotEmpty) {
      return p.basenameWithoutExtension(path);
    }
    return 'Main';
  }

  String _shortSelectedAddress() {
    final String? addr = kSelectedAddress;
    if (addr == null || addr.length < 14) {
      return '';
    }
    return '${addr.substring(0, 6)}…${addr.substring(addr.length - 4)}';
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
                                      _buildActiveWalletTile(tokens),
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
                                                  : () => _openAccessWallet(
                                                      context,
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

  Widget _buildActiveWalletTile(SyriusThemeTokens tokens) {
    final String walletLabel = _currentWalletLabel();
    final String shortAddr = _shortSelectedAddress();

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.key_rounded, size: 15, color: tokens.textMuted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              walletLabel,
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
                overflow: TextOverflow.ellipsis,
                style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ),
          ],
        ],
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

  void _openAccessWallet(BuildContext context) {
    NavigationUtils.push(context, const AccessWalletScreen());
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
