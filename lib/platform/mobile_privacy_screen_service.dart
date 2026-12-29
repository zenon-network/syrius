import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

const MethodChannel _privacyPlatformChannel = MethodChannel(
  'network.zenon.syrius.mobile/platform',
);

/// Controls native mobile screenshot & app-switcher privacy protection
/// (`FLAG_SECURE` on Android, blur overlay and secure capture container on iOS)
/// and coordinates holding the Flutter privacy curtain while async resume
/// auto-lock evaluation runs.
class MobilePrivacyScreenService {
  /// Creates a [MobilePrivacyScreenService].
  MobilePrivacyScreenService({
    this._capabilities,
    this._prefsService,
    this._applyNativeFlag,
    this._applySecureCaptureProtection,
    this._copySensitiveToClipboardHandler,
    this._screenshotDetectedStream,
    this._channel,
  }) {
    _screenshotController = StreamController<void>.broadcast(
      onListen: _onScreenshotStreamListen,
      onCancel: _onScreenshotStreamCancel,
    );
  }

  static final StreamController<void> _defaultPlatformScreenshotController =
      StreamController<void>.broadcast();

  static Future<void> _handleDefaultPlatformMethodCall(MethodCall call) async {
    if (call.method == 'onScreenshotDetected') {
      _defaultPlatformScreenshotController.add(null);
    }
  }

  final PlatformCapabilities? _capabilities;
  final SharedPrefsService? _prefsService;
  final Future<void> Function({required bool enabled})? _applyNativeFlag;
  final Future<void> Function({required bool enabled})?
  _applySecureCaptureProtection;
  final Future<void> Function({required String text, required int ttlSeconds})?
  _copySensitiveToClipboardHandler;
  final Stream<void>? _screenshotDetectedStream;
  final MethodChannel? _channel;

  late final StreamController<void> _screenshotController;
  Stream<void>? _cachedCustomScreenshotStream;
  StreamSubscription<void>? _platformScreenshotSub;

  final ValueNotifier<bool> _resumeEvaluationPending = ValueNotifier<bool>(
    false,
  );
  int _resumeHoldCount = 0;
  final Set<Object> _secureCaptureOwners = <Object>{};

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  SharedPrefsService? get _prefs => _prefsService ?? sharedPrefsService;

  MethodChannel get _effectiveChannel => _channel ?? _privacyPlatformChannel;

  /// Notifies listeners (such as the root `MyApp` privacy curtain) whenever
  /// async mobile resume auto-lock evaluation begins or completes.
  ValueListenable<bool> get resumeEvaluationPending => _resumeEvaluationPending;

  /// Whether async resume auto-lock evaluation is currently pending.
  bool get isResumeEvaluationPending => _resumeEvaluationPending.value;

  /// Broadcast stream emitting whenever the host OS reports a screenshot while
  /// secure capture protection is active (iOS `userDidTakeScreenshot`).
  Stream<void> get onScreenshotDetected {
    final Stream<void>? custom = _screenshotDetectedStream;
    if (custom != null) {
      if (custom.isBroadcast) {
        return custom;
      }
      return _cachedCustomScreenshotStream ??= custom.asBroadcastStream();
    }
    return _screenshotController.stream;
  }

  /// Emits a synthetic screenshot-detected event for unit and widget tests.
  @visibleForTesting
  void notifyScreenshotDetected() {
    if (!_screenshotController.isClosed) {
      _screenshotController.add(null);
    }
  }

  /// Holds the privacy curtain across `AppLifecycleState.resumed` until a
  /// matching [completeResumeEvaluation] call releases every active hold.
  void markResumeEvaluationPending() {
    if (!_caps.isMobile) {
      return;
    }
    _resumeHoldCount += 1;
    if (!_resumeEvaluationPending.value) {
      _resumeEvaluationPending.value = true;
    }
  }

  /// Releases one privacy curtain hold once resume auto-lock evaluation (and
  /// any resulting transition to the lock screen) has finished.
  ///
  /// When multiple holds overlap, the curtain stays visible until every hold
  /// has completed.
  void completeResumeEvaluation() {
    if (_resumeHoldCount > 0) {
      _resumeHoldCount -= 1;
    }
    if (_resumeHoldCount == 0 && _resumeEvaluationPending.value) {
      _resumeEvaluationPending.value = false;
    }
  }

  /// Whether privacy screen protection is enabled in user preferences.
  bool get isEnabled {
    final SharedPrefsService? prefs = _prefs;
    if (prefs == null) {
      return kMobilePrivacyScreenDefaultValue;
    }
    final dynamic stored = prefs.get(
      kMobilePrivacyScreenEnabledKey,
      defaultValue: kMobilePrivacyScreenDefaultValue,
    );
    return stored is bool ? stored : kMobilePrivacyScreenDefaultValue;
  }

  /// Applies the persisted privacy screen preference to the host OS.
  ///
  /// Returns `true` on desktop/non-mobile or when the native flag succeeded,
  /// and `false` if the native call failed on mobile.
  Future<bool> applyPersistedSetting() => _apply(isEnabled);

  /// Applies the native privacy screen flag first and persists the preference
  /// only when the native call succeeds.
  ///
  /// Returns `true` if applied (and persisted when prefs are available), or
  /// `false` if applying the native flag failed on mobile.
  Future<bool> setEnabled({required bool enabled}) async {
    final bool applied = await _apply(enabled);
    if (!applied) {
      return false;
    }
    final SharedPrefsService? prefs = _prefs;
    if (prefs != null) {
      await prefs.put(kMobilePrivacyScreenEnabledKey, enabled);
    }
    return true;
  }

  /// Acquires native secure capture protection on behalf of [owner].
  ///
  /// Tracks active owners so a late or stale disable from a disposed screen
  /// cannot clear protection held by a replacement screen.
  Future<bool> acquireSecureCaptureProtection(Object owner) async {
    _secureCaptureOwners.add(owner);
    final bool protected = await setSecureCaptureProtection(enabled: true);
    if (!protected) {
      _secureCaptureOwners.remove(owner);
      if (_secureCaptureOwners.isEmpty) {
        unawaited(setSecureCaptureProtection(enabled: false));
      }
      return false;
    }
    if (!_secureCaptureOwners.contains(owner)) {
      if (_secureCaptureOwners.isEmpty) {
        unawaited(setSecureCaptureProtection(enabled: false));
      }
      return false;
    }
    return true;
  }

  /// Releases [owner]'s hold on native secure capture protection, disabling
  /// the native flag only once no other owner remains active.
  Future<bool> releaseSecureCaptureProtection(Object owner) async {
    final bool removed = _secureCaptureOwners.remove(owner);
    if (!removed || _secureCaptureOwners.isNotEmpty) {
      return true;
    }
    return await setSecureCaptureProtection(enabled: false);
  }

  /// Enables or disables native capture protection while sensitive screens
  /// (such as recovery seed reveal) are visible.
  ///
  /// On iOS this engages the `UITextField(isSecureTextEntry: true)` secure
  /// canvas blanking and screenshot observation; on Android this cooperates
  /// with `setPrivacyScreenEnabled` to maintain `FLAG_SECURE`.
  ///
  /// Returns `true` when applied (or on desktop/non-mobile) and `false` when
  /// the native channel call fails on mobile.
  Future<bool> setSecureCaptureProtection({required bool enabled}) async {
    if (!_caps.isMobile) {
      return true;
    }
    try {
      final Future<void> Function({required bool enabled})? handler =
          _applySecureCaptureProtection;
      if (handler != null) {
        await handler(enabled: enabled);
        return true;
      }
      await _effectiveChannel.invokeMethod<void>(
        'setSecureCaptureProtection',
        <String, Object>{'enabled': enabled},
      );
      return true;
    } on MissingPluginException catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Native secure capture protection channel unavailable',
        error,
        stackTrace,
      );
      return false;
    } on Object catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Failed to apply native secure capture protection',
        error,
        stackTrace,
      );
      return false;
    }
  }

  /// Copies sensitive [text] to the clipboard with OS privacy protections
  /// (`localOnly` + expiration TTL on iOS, `EXTRA_IS_SENSITIVE` on Android
  /// 13+).
  ///
  /// On mobile, returns `true` when copied via the protected native channel
  /// (or an injected handler), and `false` when the native channel fails. When
  /// the native channel fails on mobile, this does NOT fall back to
  /// unprotected [Clipboard.setData] unless [allowUnprotectedFallback] is
  /// explicitly `true` (in which case it writes via [Clipboard.setData] and
  /// still returns `false` to signal that OS clipboard protection was not
  /// applied).
  ///
  /// On non-mobile platforms, uses [Clipboard.setData] and returns `true`.
  Future<bool> copySensitiveToClipboard({
    required String text,
    int ttlSeconds = 120,
    bool allowUnprotectedFallback = false,
  }) async {
    final Future<void> Function({
      required String text,
      required int ttlSeconds,
    })?
    handler = _copySensitiveToClipboardHandler;
    if (handler != null) {
      try {
        await handler(text: text, ttlSeconds: ttlSeconds);
        return true;
      } on Object catch (error, stackTrace) {
        Logger('MobilePrivacyScreenService').log(
          Level.WARNING,
          'Failed to copy sensitive text via custom handler',
          error,
          stackTrace,
        );
        return false;
      }
    }
    if (_caps.isMobile) {
      try {
        await _effectiveChannel.invokeMethod<void>(
          'copySensitiveToClipboard',
          <String, Object>{'text': text, 'ttlSeconds': ttlSeconds},
        );
        return true;
      } on MissingPluginException catch (error, stackTrace) {
        Logger('MobilePrivacyScreenService').log(
          Level.WARNING,
          'Native sensitive clipboard channel unavailable',
          error,
          stackTrace,
        );
      } on Object catch (error, stackTrace) {
        Logger('MobilePrivacyScreenService').log(
          Level.WARNING,
          'Failed to copy sensitive text via native channel',
          error,
          stackTrace,
        );
      }
      if (!allowUnprotectedFallback) {
        return false;
      }
      await Clipboard.setData(ClipboardData(text: text));
      return false;
    }
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  }

  void _onScreenshotStreamListen() {
    if (!_caps.isMobile) {
      return;
    }
    final MethodChannel? customChannel = _channel;
    if (customChannel != null) {
      try {
        customChannel.setMethodCallHandler((MethodCall call) async {
          if (call.method == 'onScreenshotDetected' &&
              !_screenshotController.isClosed) {
            _screenshotController.add(null);
          }
        });
      } on Object {
        // Expected in pure Dart unit tests without an initialized binding.
      }
      return;
    }

    try {
      _privacyPlatformChannel.setMethodCallHandler(
        _handleDefaultPlatformMethodCall,
      );
    } on Object {
      // Expected in pure Dart unit tests without an initialized binding.
    }
    _platformScreenshotSub ??= _defaultPlatformScreenshotController.stream
        .listen((_) {
          if (!_screenshotController.isClosed) {
            _screenshotController.add(null);
          }
        });
  }

  void _onScreenshotStreamCancel() {
    unawaited(_platformScreenshotSub?.cancel());
    _platformScreenshotSub = null;
  }

  Future<bool> _apply(bool enabled) async {
    if (!_caps.isMobile) {
      return true;
    }
    try {
      if (_applyNativeFlag != null) {
        await _applyNativeFlag(enabled: enabled);
        return true;
      }
      await _effectiveChannel.invokeMethod<void>(
        'setPrivacyScreenEnabled',
        <String, Object>{'enabled': enabled},
      );
      return true;
    } on MissingPluginException catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Native privacy screen channel unavailable',
        error,
        stackTrace,
      );
      return false;
    } on Object catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Failed to apply native privacy screen flag',
        error,
        stackTrace,
      );
      return false;
    }
  }
}

/// Resolves [MobilePrivacyScreenService] from [sl] or returns a default
/// instance.
MobilePrivacyScreenService resolveMobilePrivacyScreenService({
  PlatformCapabilities? capabilities,
}) {
  if (sl.isRegistered<MobilePrivacyScreenService>()) {
    return sl<MobilePrivacyScreenService>();
  }
  return MobilePrivacyScreenService(capabilities: capabilities);
}
