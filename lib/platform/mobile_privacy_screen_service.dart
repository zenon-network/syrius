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
/// (`FLAG_SECURE` on Android, blur overlay on iOS).
class MobilePrivacyScreenService {
  /// Creates a [MobilePrivacyScreenService].
  MobilePrivacyScreenService({
    this._capabilities,
    this._prefsService,
    this._applyNativeFlag,
  });

  final PlatformCapabilities? _capabilities;
  final SharedPrefsService? _prefsService;
  final Future<void> Function({required bool enabled})? _applyNativeFlag;

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  SharedPrefsService? get _prefs => _prefsService ?? sharedPrefsService;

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

  Future<void> _apply(bool enabled) async {
    if (!_caps.isMobile) {
      return;
    }
    try {
      if (_applyNativeFlag != null) {
        await _applyNativeFlag(enabled: enabled);
        return;
      }
      await _privacyPlatformChannel.invokeMethod<void>(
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
