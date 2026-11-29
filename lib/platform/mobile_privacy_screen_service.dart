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

  /// Holds the privacy curtain across `AppLifecycleState.resumed` until
  /// [completeResumeEvaluation] is called.
  void markResumeEvaluationPending() {
    if (_caps.isMobile && !_resumeEvaluationPending.value) {
      _resumeEvaluationPending.value = true;
    }
  }

  /// Releases the privacy curtain hold once resume auto-lock evaluation (and
  /// any resulting transition to the lock screen) has finished.
  void completeResumeEvaluation() {
    if (_resumeEvaluationPending.value) {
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
  Future<void> applyPersistedSetting() => _apply(isEnabled);

  /// Updates and applies the privacy screen preference.
  Future<void> setEnabled({required bool enabled}) async {
    final SharedPrefsService? prefs = _prefs;
    if (prefs != null) {
      await prefs.put(kMobilePrivacyScreenEnabledKey, enabled);
    }
    await _apply(enabled);
  }

  /// Enables or disables native capture protection while sensitive screens
  /// (such as recovery seed reveal) are visible.
  ///
  /// On iOS this engages the `UITextField(isSecureTextEntry: true)` secure
  /// canvas blanking and screenshot observation; on Android this cooperates
  /// with `setPrivacyScreenEnabled` to maintain `FLAG_SECURE`.
  Future<void> setSecureCaptureProtection({required bool enabled}) async {
    if (!_caps.isMobile) {
      return;
    }
    try {
      final Future<void> Function({required bool enabled})? handler =
          _applySecureCaptureProtection;
      if (handler != null) {
        await handler(enabled: enabled);
        return;
      }
      await _effectiveChannel.invokeMethod<void>(
        'setSecureCaptureProtection',
        <String, Object>{'enabled': enabled},
      );
    } on MissingPluginException {
      // Expected in unit/widget tests without a native mobile channel handler.
    } on Object catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Failed to apply native secure capture protection',
        error,
        stackTrace,
      );
    }
  }

  /// Copies sensitive [text] to the clipboard with OS privacy protections
  /// (`localOnly` + expiration TTL on iOS, `EXTRA_IS_SENSITIVE` on Android 13+)
  /// and falls back to [Clipboard.setData] on non-mobile platforms or when the
  /// native channel is unavailable.
  Future<void> copySensitiveToClipboard({
    required String text,
    int ttlSeconds = 120,
  }) async {
    final Future<void> Function({
      required String text,
      required int ttlSeconds,
    })?
    handler = _copySensitiveToClipboardHandler;
    if (handler != null) {
      await handler(text: text, ttlSeconds: ttlSeconds);
      return;
    }
    if (_caps.isMobile) {
      try {
        await _effectiveChannel.invokeMethod<void>(
          'copySensitiveToClipboard',
          <String, Object>{'text': text, 'ttlSeconds': ttlSeconds},
        );
        return;
      } on MissingPluginException {
        // Fall through to standard Flutter clipboard below.
      } on Object catch (error, stackTrace) {
        Logger('MobilePrivacyScreenService').log(
          Level.WARNING,
          'Failed to copy sensitive text via native channel; '
          'falling back to standard clipboard',
          error,
          stackTrace,
        );
      }
    }
    await Clipboard.setData(ClipboardData(text: text));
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

  Future<void> _apply(bool enabled) async {
    if (!_caps.isMobile) {
      return;
    }
    try {
      if (_applyNativeFlag != null) {
        await _applyNativeFlag(enabled: enabled);
        return;
      }
      await _effectiveChannel.invokeMethod<void>(
        'setPrivacyScreenEnabled',
        <String, Object>{'enabled': enabled},
      );
    } on MissingPluginException {
      // Expected in unit/widget tests without a native mobile channel handler.
    } on Object catch (error, stackTrace) {
      Logger('MobilePrivacyScreenService').log(
        Level.WARNING,
        'Failed to apply native privacy screen flag',
        error,
        stackTrace,
      );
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
