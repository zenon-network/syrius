import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

final Logger _logger = Logger('WalletBackupReauth');

/// Decrypts the wallet file at [walletPath] using [password] to verify fresh
/// credentials before revealing or exporting sensitive seed material.
typedef WalletBackupDecryptor =
    Future<WalletFile> Function(String walletPath, String password);

/// Enforces fresh user authentication (OS biometrics when [allowBiometrics] is
/// `true` and enabled, or wallet password verification against the encrypted
/// keystore) before loading the software wallet's mnemonic phrase.
///
/// When [allowBiometrics] is `false` (for example repeat recovery-phrase
/// reveals or Seed Vault exports after the wallet has already been marked
/// backed up), biometric prompts and biometric retry buttons are skipped so the
/// wallet password is always required.
///
/// Preserves the `locked_wallet_blocks_sensitive_ops` invariant: returns `null`
/// immediately if no unlocked software wallet is active (`walletFile == null`,
/// `walletFile.isHardwareWallet`, or `walletFile.isClosed`).
Future<String?> authenticateAndLoadBackupMnemonic({
  required BuildContext context,
  WalletFile? walletFile,
  String? Function()? walletPathProvider,
  MobileAuthService? mobileAuthService,
  WalletBackupDecryptor? decryptWalletFile,
  bool allowBiometrics = true,
}) async {
  final WalletFile? activeWallet = walletFile ?? kWalletFile;
  if (activeWallet == null ||
      activeWallet.isHardwareWallet ||
      activeWallet.isClosed) {
    return null;
  }

  final MobileAuthService authService =
      mobileAuthService ?? resolveMobileAuthService();
  final WalletBackupDecryptor decryptor =
      decryptWalletFile ?? WalletUtils.decryptWalletFile;
  final String? Function() pathProvider =
      walletPathProvider ?? _defaultWalletPathProvider;

  Future<String> verifyAndReadMnemonic(String password) async {
    if (activeWallet.isClosed || activeWallet.isHardwareWallet) {
      throw WalletException('Wallet is locked or unsupported for backup');
    }
    final String? resolvedPath = pathProvider();
    if (resolvedPath == null || resolvedPath.trim().isEmpty) {
      throw StateError('Wallet path is not initialized');
    }
    final WalletFile decrypted = await decryptor(resolvedPath, password);
    try {
      if (decrypted.isHardwareWallet) {
        throw WalletException('Hardware wallets do not support seed backup');
      }
      return await decrypted.access<String>(
        (Wallet wallet) async => (wallet as KeyStore).mnemonic!,
      );
    } finally {
      try {
        await decrypted.close();
      } on Object catch (error, stackTrace) {
        _logger.log(
          Level.WARNING,
          'Failed to close temporary decrypted wallet file',
          error,
          stackTrace,
        );
      }
    }
  }

  bool biometricEnabled = false;
  if (allowBiometrics) {
    try {
      biometricEnabled = await authService.isBiometricUnlockEnabled();
    } on Object {
      biometricEnabled = false;
    }
    if (!context.mounted) {
      return null;
    }
  }

  String? initialNotice;
  bool allowBiometricRetry = allowBiometrics && biometricEnabled;

  if (biometricEnabled) {
    final BiometricAuthResult bioResult = await authService
        .authenticateAndRetrievePassword(
          localizedReason: context.l10n.authenticateToBackUpWallet,
        );
    if (!context.mounted) {
      return null;
    }
    switch (bioResult) {
      case BiometricAuthSuccess(:final String password):
        try {
          final String mnemonic = await verifyAndReadMnemonic(password);
          unawaited(HapticFeedback.selectionClick());
          return mnemonic;
        } on IncorrectPasswordException {
          await authService.clearStoredCredential();
          unawaited(HapticFeedback.heavyImpact());
          allowBiometricRetry = false;
          if (context.mounted) {
            initialNotice =
                context.l10n.biometricCredentialsInvalidatedEnterPassword;
          }
        } on Object catch (error, stackTrace) {
          _logger.log(
            Level.WARNING,
            'Failed to verify wallet backup after biometric auth',
            error,
            stackTrace,
          );
          unawaited(HapticFeedback.heavyImpact());
          if (context.mounted) {
            initialNotice = context.l10n.biometricAuthenticationFailed;
          }
        }
      case BiometricAuthInvalidated():
        allowBiometricRetry = false;
        initialNotice =
            context.l10n.biometricCredentialsInvalidatedEnterPassword;
      case BiometricAuthFailure():
        initialNotice = context.l10n.biometricAuthenticationFailed;
      case BiometricAuthCancelled():
        break;
    }
  }

  if (!context.mounted) {
    return null;
  }

  return await showMaterialDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) {
      return _WalletBackupPasswordDialog(
        verifyAndReadMnemonic: verifyAndReadMnemonic,
        authService: authService,
        allowBiometricRetry: allowBiometricRetry,
        initialNotice: initialNotice,
      );
    },
  );
}

/// Runs the fresh backup re-authentication gate and returns `true` only when
/// the user successfully authenticates against the active unlocked software
/// wallet.
Future<bool> authenticateWalletBackup({
  required BuildContext context,
  WalletFile? walletFile,
  String? Function()? walletPathProvider,
  MobileAuthService? mobileAuthService,
  WalletBackupDecryptor? decryptWalletFile,
  bool allowBiometrics = true,
}) async {
  final String? mnemonic = await authenticateAndLoadBackupMnemonic(
    context: context,
    walletFile: walletFile,
    walletPathProvider: walletPathProvider,
    mobileAuthService: mobileAuthService,
    decryptWalletFile: decryptWalletFile,
    allowBiometrics: allowBiometrics,
  );
  return mnemonic != null && mnemonic.isNotEmpty;
}

String? _defaultWalletPathProvider() => kWalletPath;

class _WalletBackupPasswordDialog extends StatefulWidget {
  const _WalletBackupPasswordDialog({
    required this._verifyAndReadMnemonic,
    required this._authService,
    required this._allowBiometricRetry,
    this._initialNotice,
  });

  final Future<String> Function(String password) _verifyAndReadMnemonic;
  final MobileAuthService _authService;
  final bool _allowBiometricRetry;
  final String? _initialNotice;

  @override
  State<_WalletBackupPasswordDialog> createState() =>
      _WalletBackupPasswordDialogState();
}

class _WalletBackupPasswordDialogState
    extends State<_WalletBackupPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();
  bool _isVerifying = false;
  late bool _canRetryBiometrics = widget._allowBiometricRetry;
  late String? _noticeMessage = widget._initialNotice;
  String? _errorText;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitPassword() async {
    final String password = _passwordController.text;
    if (_isVerifying || password.isEmpty) {
      return;
    }
    setState(() {
      _isVerifying = true;
      _errorText = null;
    });
    try {
      final String mnemonic = await widget._verifyAndReadMnemonic(password);
      if (mounted) {
        _passwordController.clear();
      }
      unawaited(HapticFeedback.selectionClick());
      if (mounted) {
        Navigator.of(context).pop(mnemonic);
      }
    } on IncorrectPasswordException {
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) {
        setState(() {
          _isVerifying = false;
          _errorText = context.l10n.incorrectPassword;
        });
      }
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'Failed to verify wallet password for backup',
        error,
        stackTrace,
      );
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) {
        setState(() {
          _isVerifying = false;
          _errorText = context.l10n.errorAccessingWalletForBackup;
        });
      }
    }
  }

  Future<void> _retryBiometrics() async {
    if (_isVerifying || !_canRetryBiometrics) {
      return;
    }
    setState(() {
      _isVerifying = true;
      _errorText = null;
    });
    try {
      final BiometricAuthResult result = await widget._authService
          .authenticateAndRetrievePassword(
            localizedReason: context.l10n.authenticateToBackUpWallet,
          );
      if (!mounted) {
        return;
      }
      switch (result) {
        case BiometricAuthSuccess(:final String password):
          try {
            final String mnemonic = await widget._verifyAndReadMnemonic(
              password,
            );
            if (mounted) {
              _passwordController.clear();
            }
            unawaited(HapticFeedback.selectionClick());
            if (mounted) {
              Navigator.of(context).pop(mnemonic);
            }
          } on IncorrectPasswordException {
            await widget._authService.clearStoredCredential();
            unawaited(HapticFeedback.heavyImpact());
            if (mounted) {
              setState(() {
                _isVerifying = false;
                _canRetryBiometrics = false;
                _noticeMessage =
                    context.l10n.biometricCredentialsInvalidatedEnterPassword;
              });
            }
          }
        case BiometricAuthInvalidated():
          setState(() {
            _isVerifying = false;
            _canRetryBiometrics = false;
            _noticeMessage =
                context.l10n.biometricCredentialsInvalidatedEnterPassword;
          });
        case BiometricAuthFailure():
          unawaited(HapticFeedback.heavyImpact());
          setState(() {
            _isVerifying = false;
            _noticeMessage = context.l10n.biometricAuthenticationFailed;
          });
        case BiometricAuthCancelled():
          setState(() => _isVerifying = false);
      }
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'Failed during biometric retry for wallet backup',
        error,
        stackTrace,
      );
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) {
        setState(() {
          _isVerifying = false;
          _errorText = context.l10n.errorAccessingWalletForBackup;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool canSubmit = !_isVerifying && _passwordController.text.isNotEmpty;

    return AlertDialog(
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.border),
      ),
      title: Text(
        context.l10n.confirmYourIdentity,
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
                context.l10n.enterWalletPasswordToContinueBackup,
                style: TextStyle(
                  fontSize: 12.5,
                  color: tokens.textSecondary,
                  height: 1.4,
                ),
              ),
              if (_noticeMessage != null) ...<Widget>[
                const SizedBox(height: 10),
                _buildNoticeBox(tokens, _noticeMessage!),
              ],
              const SizedBox(height: 12),
              PasswordInputField(
                key: const Key('wallet_backup_reauth_password_field'),
                controller: _passwordController,
                hintText: context.l10n.password,
                errorText: _errorText,
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() => _errorText = null);
                  } else {
                    setState(() {});
                  }
                },
                onSubmitted: (_) => unawaited(_submitPassword()),
              ),
              if (_canRetryBiometrics) ...<Widget>[
                const SizedBox(height: 12),
                SyriusPillButton(
                  key: const Key('wallet_backup_reauth_biometrics_button'),
                  label: context.l10n.unlockWithBiometrics,
                  icon: Icons.fingerprint_rounded,
                  onPressed: _isVerifying
                      ? null
                      : () => unawaited(_retryBiometrics()),
                ),
              ],
              const SizedBox(height: 16),
              SyriusGradientButton(
                key: const Key('wallet_backup_reauth_confirm_button'),
                label: context.l10n.confirm,
                expanded: true,
                isLoading: _isVerifying,
                onPressed: canSubmit
                    ? () => unawaited(_submitPassword())
                    : null,
              ),
              const SizedBox(height: 8),
              Center(
                child: SyriusGhostButton(
                  key: const Key('wallet_backup_reauth_cancel_button'),
                  label: context.l10n.cancel,
                  onPressed: _isVerifying
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoticeBox(SyriusThemeTokens tokens, String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.warningBorder),
      ),
      child: Text(
        message,
        style: TextStyle(fontSize: 12, color: tokens.warning, height: 1.35),
      ),
    );
  }
}
