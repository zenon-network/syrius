import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:hex/hex.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/effective_auto_erase_limit.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'settings_security_event.dart';
part 'settings_security_state.dart';

/// Manages wallet security settings, message signing/verification, and
/// file signing/verification in the Settings Security card.
class SettingsSecurityBloc
    extends Bloc<SettingsSecurityEvent, SettingsSecurityState> {
  /// Creates a [SettingsSecurityBloc].
  SettingsSecurityBloc({
    int? initialAutoLockMinutes,
    double? initialAutoEraseAttempts,
    this._prefsService,
    Future<Signature> Function(List<int> message)? signBytes,
    Future<bool> Function(
      List<int> signature,
      List<int> message,
      List<int> publicKey,
    )?
    verifySignature,
    Future<Uint8List> Function(String filePath)? readFileBytes,
    this._addNotification,
    this._reportError,
  }) : _signBytes = signBytes ?? walletSign,
       _verifySignature = verifySignature ?? Crypto.verify,
       _readFileBytes = readFileBytes ?? _defaultReadFileBytes,
       _committedAutoLockMinutes =
           initialAutoLockMinutes ??
           kAutoLockWalletMinutes ??
           kAutoLockWalletDefaultIntervalMinutes,
       _committedAutoEraseAttempts =
           initialAutoEraseAttempts ?? effectiveAutoEraseLimit().toDouble(),
       super(
         SettingsSecurityState(
           autoLockMinutes:
               initialAutoLockMinutes ??
               kAutoLockWalletMinutes ??
               kAutoLockWalletDefaultIntervalMinutes,
           autoEraseAttempts:
               initialAutoEraseAttempts ?? effectiveAutoEraseLimit().toDouble(),
         ),
       ) {
    on<SettingsSecurityAutoLockChanged>(_onAutoLockChanged);
    on<SettingsSecurityAutoLockConfirmed>(
      _onAutoLockConfirmed,
      transformer: sequential(),
    );
    on<SettingsSecurityAutoEraseChanged>(_onAutoEraseChanged);
    on<SettingsSecurityAutoEraseConfirmed>(
      _onAutoEraseConfirmed,
      transformer: sequential(),
    );
    on<SettingsSecuritySignMessageRequested>(_onSignMessageRequested);
    on<SettingsSecurityVerifyMessageRequested>(_onVerifyMessageRequested);
    on<SettingsSecuritySignFileRequested>(_onSignFileRequested);
    on<SettingsSecurityVerifyFileRequested>(_onVerifyFileRequested);
  }

  int _committedAutoLockMinutes;
  double _committedAutoEraseAttempts;

  final SharedPrefsService? _prefsService;
  final Future<Signature> Function(List<int> message) _signBytes;
  final Future<bool> Function(
    List<int> signature,
    List<int> message,
    List<int> publicKey,
  )
  _verifySignature;
  final Future<Uint8List> Function(String filePath) _readFileBytes;
  final Future<void> Function(WalletNotification notification)?
  _addNotification;
  final Future<void> Function(Object error, String title)? _reportError;

  SharedPrefsService get _prefs => _prefsService ?? sharedPrefsService!;

  static Future<Uint8List> _defaultReadFileBytes(String filePath) =>
      File(filePath).readAsBytes();

  void _onAutoLockChanged(
    SettingsSecurityAutoLockChanged event,
    Emitter<SettingsSecurityState> emit,
  ) {
    emit(state.copyWith(autoLockMinutes: event.minutes));
  }

  FutureOr<void> _onAutoLockConfirmed(
    SettingsSecurityAutoLockConfirmed event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    final int minutesToSave = state.autoLockMinutes;
    final bool enabledToSave = minutesToSave > 0;
    dynamic storedMinutes;
    dynamic storedEnabled;
    try {
      storedMinutes = _prefs.get(kAutoLockWalletMinutesKey);
      storedEnabled = _prefs.get(kAutoLockEnabledKey);
    } on Object catch (_) {}
    final int previousLegacyMinutes = storedMinutes is int && storedMinutes > 0
        ? storedMinutes
        : ((kAutoLockWalletMinutes != null && kAutoLockWalletMinutes! > 0)
              ? kAutoLockWalletMinutes!
              : (_committedAutoLockMinutes > 0
                    ? _committedAutoLockMinutes
                    : kAutoLockWalletDefaultIntervalMinutes));
    final bool hasStoredEnabled = storedEnabled is bool;
    final bool previousEnabled = hasStoredEnabled
        ? storedEnabled
        : (kAutoLockWalletMinutes == null || kAutoLockWalletMinutes! > 0);
    // Never persist 0 to the legacy numeric interval key so older releases
    // (which pass kAutoLockWalletMinutes directly to Timer.periodic) cannot
    // spin-lock on Duration.zero after a downgrade.
    final int legacyMinutes = enabledToSave
        ? minutesToSave
        : previousLegacyMinutes;
    final bool needsMinutesWrite =
        enabledToSave ||
        storedMinutes is! int ||
        storedMinutes != legacyMinutes;
    final bool needsEnabledWrite =
        !hasStoredEnabled || previousEnabled != enabledToSave;

    emit(state.copyWith(isConfirmingAutoLock: true));
    bool minutesWritten = false;
    try {
      if (needsMinutesWrite) {
        await _prefs.put(kAutoLockWalletMinutesKey, legacyMinutes);
        minutesWritten = true;
      }
      if (needsEnabledWrite) {
        await _prefs.put(kAutoLockEnabledKey, enabledToSave);
      }
      final int effectiveMinutes = enabledToSave ? minutesToSave : 0;
      kAutoLockWalletMinutes = effectiveMinutes;
      _committedAutoLockMinutes = effectiveMinutes;
      emit(
        state.copyWith(
          isConfirmingAutoLock: false,
          autoLockConfirmedNonce: state.autoLockConfirmedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (minutesWritten && legacyMinutes != previousLegacyMinutes) {
        try {
          await _prefs.put(kAutoLockWalletMinutesKey, previousLegacyMinutes);
        } on Object catch (rollbackError, rollbackStackTrace) {
          addError(rollbackError, rollbackStackTrace);
          final bool persistedEnabled = hasStoredEnabled
              ? storedEnabled
              : (legacyMinutes > 0);
          final int fallbackEffective = persistedEnabled ? legacyMinutes : 0;
          kAutoLockWalletMinutes = fallbackEffective;
          _committedAutoLockMinutes = fallbackEffective;
        }
      }
      emit(
        state.copyWith(
          autoLockMinutes: _committedAutoLockMinutes,
          isConfirmingAutoLock: false,
        ),
      );
      await _sendError(error, event.errorTitle);
    }
  }

  void _onAutoEraseChanged(
    SettingsSecurityAutoEraseChanged event,
    Emitter<SettingsSecurityState> emit,
  ) {
    emit(state.copyWith(autoEraseAttempts: event.attempts));
  }

  FutureOr<void> _onAutoEraseConfirmed(
    SettingsSecurityAutoEraseConfirmed event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    final double attemptsToSave = event.attempts ?? state.autoEraseAttempts;
    final bool enabledToSave = attemptsToSave > 0;
    dynamic storedThreshold;
    dynamic storedEnabled;
    try {
      storedThreshold = _prefs.get(kAutoEraseNumAttemptsKey);
      storedEnabled = _prefs.get(kAutoEraseEnabledKey);
    } on Object catch (_) {}
    final double previousLegacyThreshold =
        storedThreshold is num && storedThreshold > 0
        ? storedThreshold.toDouble()
        : ((kAutoEraseWalletLimit != null && kAutoEraseWalletLimit! > 0)
              ? kAutoEraseWalletLimit!
              : (_committedAutoEraseAttempts > 0
                    ? _committedAutoEraseAttempts
                    : kAutoEraseNumAttemptsDefault));
    final bool hasStoredEnabled = storedEnabled is bool;
    // Never persist 0 to the legacy numeric threshold key so older releases
    // cannot interpret "Off" as an immediate-erase threshold on downgrade.
    final double legacyThreshold = enabledToSave
        ? attemptsToSave
        : previousLegacyThreshold;
    final bool needsThresholdWrite =
        enabledToSave ||
        storedThreshold is! num ||
        storedThreshold.toDouble() != legacyThreshold;
    final bool needsEnabledWrite =
        hasStoredEnabled && storedEnabled != enabledToSave;

    emit(state.copyWith(isConfirmingAutoErase: true));
    bool firstChoiceWritten = false;
    bool thresholdWritten = false;
    try {
      if (!hasStoredEnabled) {
        // Save the first choice before the limit: a stored limit without a
        // choice counts as "on", so a save that stops halfway must not leave
        // one behind.
        await _prefs.put(kAutoEraseEnabledKey, enabledToSave);
        firstChoiceWritten = true;
      }
      if (needsThresholdWrite) {
        await _prefs.put(kAutoEraseNumAttemptsKey, legacyThreshold);
        thresholdWritten = true;
      }
      if (needsEnabledWrite) {
        await _prefs.put(kAutoEraseEnabledKey, enabledToSave);
      }
      kAutoEraseWalletLimit = legacyThreshold;
      kAutoEraseWalletEnabled = enabledToSave;
      _committedAutoEraseAttempts = enabledToSave ? attemptsToSave : 0.0;
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (firstChoiceWritten) {
        try {
          await _prefs.put(kAutoEraseEnabledKey, null);
        } on Object catch (rollbackError, rollbackStackTrace) {
          addError(rollbackError, rollbackStackTrace);
          kAutoEraseWalletEnabled = enabledToSave;
          _committedAutoEraseAttempts = enabledToSave
              ? previousLegacyThreshold
              : 0.0;
        }
      }
      if (thresholdWritten && legacyThreshold != previousLegacyThreshold) {
        try {
          await _prefs.put(kAutoEraseNumAttemptsKey, previousLegacyThreshold);
        } on Object catch (rollbackError, rollbackStackTrace) {
          addError(rollbackError, rollbackStackTrace);
          kAutoEraseWalletLimit = legacyThreshold;
          // A first choice writes the limit last, so getting here means a
          // choice was already stored.
          _committedAutoEraseAttempts = storedEnabled == true
              ? legacyThreshold
              : 0.0;
        }
      }
      emit(
        state.copyWith(
          autoEraseAttempts: _committedAutoEraseAttempts,
          isConfirmingAutoErase: false,
        ),
      );
      await _sendError(error, event.errorTitle);
      return;
    }
    emit(state.copyWith(isConfirmingAutoErase: false));
    try {
      await _sendNotification(
        WalletNotification(
          title: event.notificationTitle,
          details: event.notificationDetails,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          type: NotificationType.autoEraseNumAttemptsChanged,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _sendError(error, event.errorTitle);
    }
  }

  /// Domain-separation prefix for file digest signatures so a signed file
  /// payload can never collide with a 32-byte transaction hash or a message
  /// signature payload.
  static const String signedFilePrefix = '\x19Zenon Signed File:\n';

  /// Canonical domain-separated UTF-8 payload matching WalletConnect
  /// (`NoMService.encodeSignedMessagePayload`):
  /// `utf8("\x19Zenon Signed Message:\n<byteLength>\n") + utf8(message)`.
  static Uint8List encodeSignedMessagePayload(String message) {
    final List<int> messageBytes = utf8.encode(message);
    final List<int> prefixBytes = utf8.encode(
      '${NoMService.signedMessagePrefix}${messageBytes.length}\n',
    );
    return Uint8List.fromList(<int>[...prefixBytes, ...messageBytes]);
  }

  /// Domain-separated payload signed for a file's SHA3-256 [digestBytes]:
  /// `utf8("\x19Zenon Signed File:\n<hexLen>\n") + utf8(hex(digestBytes))`.
  static Uint8List encodeSignedFilePayload(List<int> digestBytes) {
    final String digestHex = HEX.encode(digestBytes);
    final List<int> bodyBytes = utf8.encode(digestHex);
    final List<int> prefixBytes = utf8.encode(
      '$signedFilePrefix${bodyBytes.length}\n',
    );
    return Uint8List.fromList(<int>[...prefixBytes, ...bodyBytes]);
  }

  FutureOr<void> _onSignMessageRequested(
    SettingsSecuritySignMessageRequested event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    emit(state.copyWith(isSigningMessage: true));
    try {
      final Uint8List payload = encodeSignedMessagePayload(event.message);
      final Signature signature = await _signBytes(payload);
      emit(
        state.copyWith(
          isSigningMessage: false,
          signedMessageSignature: signature.signature,
          signedMessagePublicKey: signature.publicKey,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(isSigningMessage: false));
      await _sendError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onVerifyMessageRequested(
    SettingsSecurityVerifyMessageRequested event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    emit(state.copyWith(isVerifyingMessage: true));
    try {
      final List<int> signatureBytes = FormatUtils.decodeHexString(
        event.signature,
      );
      final List<int> publicKeyBytes = FormatUtils.decodeHexString(
        event.publicKey,
      );
      final Uint8List canonicalPayload = encodeSignedMessagePayload(
        event.message,
      );
      bool verified = await _verifySignature(
        signatureBytes,
        canonicalPayload,
        publicKeyBytes,
      );
      if (!verified) {
        // Fallback for legacy unprefixed UTF-8 signatures.
        final Uint8List rawUtf8 = Uint8List.fromList(
          utf8.encode(event.message),
        );
        verified = await _verifySignature(
          signatureBytes,
          rawUtf8,
          publicKeyBytes,
        );
        if (!verified) {
          // Fallback for legacy pre-reskin UTF-16 codeUnits signatures on
          // non-ASCII messages.
          final Uint8List legacyUtf16 = Uint8List.fromList(
            event.message.codeUnits,
          );
          if (!listEquals(legacyUtf16, rawUtf8)) {
            verified = await _verifySignature(
              signatureBytes,
              legacyUtf16,
              publicKeyBytes,
            );
          }
        }
      }
      if (!verified) {
        throw SyriusException(event.invalidMessage);
      }
      await _sendNotification(
        WalletNotification(
          title: event.successTitle,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: event.successDetails,
          type: NotificationType.paymentSent,
        ),
      );
      emit(
        state.copyWith(
          isVerifyingMessage: false,
          messageVerifiedNonce: state.messageVerifiedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(isVerifyingMessage: false));
      await _sendError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onSignFileRequested(
    SettingsSecuritySignFileRequested event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    emit(state.copyWith(isSigningFile: true));
    try {
      final Uint8List fileBytes = await _readFileBytes(event.filePath);
      final Uint8List payload = encodeSignedFilePayload(
        Crypto.digest(fileBytes),
      );
      final Signature fileSignature = await _signBytes(payload);
      emit(
        state.copyWith(
          isSigningFile: false,
          signedFileHash: fileSignature.signature,
          signedFilePublicKey: fileSignature.publicKey,
          fileSignedNonce: state.fileSignedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(isSigningFile: false));
      await _sendError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onVerifyFileRequested(
    SettingsSecurityVerifyFileRequested event,
    Emitter<SettingsSecurityState> emit,
  ) async {
    emit(state.copyWith(isVerifyingFile: true));
    try {
      final Uint8List fileBytes = await _readFileBytes(event.filePath);
      final Uint8List payload = encodeSignedFilePayload(
        Crypto.digest(fileBytes),
      );
      final bool verified = await _verifySignature(
        FormatUtils.decodeHexString(event.signedHash),
        payload,
        FormatUtils.decodeHexString(event.publicKey),
      );
      if (!verified) {
        throw SyriusException(event.invalidMessage);
      }
      await _sendNotification(
        WalletNotification(
          title: event.successTitle,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: event.successDetails,
          type: NotificationType.paymentSent,
        ),
      );
      emit(
        state.copyWith(
          isVerifyingFile: false,
          fileVerifiedNonce: state.fileVerifiedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(isVerifyingFile: false));
      await _sendError(error, event.errorTitle);
    }
  }

  Future<void> _sendNotification(WalletNotification notification) async {
    if (_addNotification != null) {
      await _addNotification(notification);
      return;
    }
    await sl.get<NotificationsBloc>().addNotification(notification);
  }

  Future<void> _sendError(Object error, String title) async {
    if (_reportError != null) {
      await _reportError(error, title);
      return;
    }
    await NotificationUtils.sendNotificationError(error, title);
  }
}
