import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'settings_backup_state.dart';

/// Callback verifying fresh user authentication (biometrics or wallet password)
/// before revealing or exporting sensitive seed material.
typedef BackupReauthenticationCallback = Future<bool> Function();

/// Loads wallet seed metadata for the Settings Backup card with fresh
/// re-authentication gating while preserving `LAWS.bend`'s
/// `locked_wallet_blocks_sensitive_ops` and hardware-wallet invariants.
class SettingsBackupCubit extends Cubit<SettingsBackupState> {
  /// Creates a [SettingsBackupCubit].
  factory SettingsBackupCubit({
    WalletFile? walletFile,
    BackupReauthenticationCallback? reauthenticate,
    bool? requireReauthentication,
    PlatformCapabilities? capabilities,
    String? Function()? walletPathProvider,
    Future<WalletFile> Function(String walletPath, String password)?
    decryptWalletFile,
  }) {
    final WalletFile? resolved = walletFile ?? kWalletFile;
    final bool canBackup = resolved != null && !resolved.isHardwareWallet;
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    return SettingsBackupCubit._(
      walletFile: resolved,
      canBackup: canBackup,
      reauthenticate: reauthenticate,
      requireReauthentication: requireReauthentication ?? caps.isMobile,
      walletPathProvider: walletPathProvider ?? _defaultWalletPathProvider,
      decryptWalletFile: decryptWalletFile ?? WalletUtils.decryptWalletFile,
    );
  }

  SettingsBackupCubit._({
    required this._walletFile,
    required bool canBackup,
    required this._reauthenticate,
    required this._requireReauthentication,
    required this._walletPathProvider,
    required this._decryptWalletFile,
  }) : super(SettingsBackupIdle(canBackup: canBackup));

  final WalletFile? _walletFile;
  final BackupReauthenticationCallback? _reauthenticate;
  final bool _requireReauthentication;
  final String? Function() _walletPathProvider;
  final Future<WalletFile> Function(String walletPath, String password)
  _decryptWalletFile;

  static String? _defaultWalletPathProvider() => kWalletPath;

  /// Accesses the keystore mnemonic so the export flow can be started.
  ///
  /// Enforces fresh re-authentication whenever [reauthenticate] (call-level or
  /// constructor-level) is provided, [password] is supplied for fresh keystore
  /// decryption, or [_requireReauthentication] is true (default on mobile).
  Future<void> requestBackupSeed({
    BackupReauthenticationCallback? reauthenticate,
    String? password,
  }) async {
    final WalletFile? walletFile = _walletFile;
    if (walletFile == null || walletFile.isHardwareWallet) {
      return;
    }

    final BackupReauthenticationCallback? effectiveReauth =
        reauthenticate ?? _reauthenticate;

    if (effectiveReauth != null) {
      final bool authorized;
      try {
        authorized = await effectiveReauth();
      } on Object catch (error, stackTrace) {
        if (isClosed) {
          return;
        }
        addError(error, stackTrace);
        emit(SettingsBackupFailure(error: error, canBackup: state.canBackup));
        emit(SettingsBackupIdle(canBackup: state.canBackup));
        return;
      }
      if (isClosed || !authorized) {
        return;
      }
      emit(SettingsBackupLoading(canBackup: state.canBackup));
    } else if (password != null) {
      emit(SettingsBackupLoading(canBackup: state.canBackup));
      try {
        await _verifyFreshPassword(password);
      } on Object catch (error, stackTrace) {
        if (isClosed) {
          return;
        }
        addError(error, stackTrace);
        emit(SettingsBackupFailure(error: error, canBackup: state.canBackup));
        emit(SettingsBackupIdle(canBackup: state.canBackup));
        return;
      }
    } else if (_requireReauthentication) {
      final StateError error = StateError(
        'Fresh re-authentication is required before accessing the wallet seed.',
      );
      addError(error, StackTrace.current);
      emit(SettingsBackupFailure(error: error, canBackup: state.canBackup));
      emit(SettingsBackupIdle(canBackup: state.canBackup));
      return;
    } else {
      emit(SettingsBackupLoading(canBackup: state.canBackup));
    }

    if (isClosed) {
      return;
    }

    try {
      final String mnemonic = await walletFile.access<String>(
        (Wallet wallet) async => (wallet as KeyStore).mnemonic!,
      );
      if (isClosed) {
        return;
      }
      emit(
        SettingsBackupSeedLoaded(seed: mnemonic, canBackup: state.canBackup),
      );
      emit(SettingsBackupIdle(canBackup: state.canBackup));
    } on Object catch (error, stackTrace) {
      if (isClosed) {
        return;
      }
      addError(error, stackTrace);
      emit(SettingsBackupFailure(error: error, canBackup: state.canBackup));
      emit(SettingsBackupIdle(canBackup: state.canBackup));
    }
  }

  Future<void> _verifyFreshPassword(String password) async {
    if (password.isEmpty) {
      throw IncorrectPasswordException();
    }
    final String? resolvedPath = _walletPathProvider();
    if (resolvedPath == null || resolvedPath.trim().isEmpty) {
      throw StateError('Wallet path is not initialized');
    }
    final WalletFile decrypted = await _decryptWalletFile(
      resolvedPath,
      password,
    );
    try {
      if (decrypted.isHardwareWallet) {
        throw WalletException('Hardware wallets do not support seed backup');
      }
    } finally {
      try {
        await decrypted.close();
      } on Object catch (error, stackTrace) {
        Logger('SettingsBackupCubit').log(
          Level.WARNING,
          'Failed to close temporary decrypted wallet file',
          error,
          stackTrace,
        );
      }
    }
  }
}
