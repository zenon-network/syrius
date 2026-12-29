import 'package:flutter/services.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';

/// Non-blocking mobile root/jailbreak integrity check per mobile spec §3.4.
///
/// Queries the existing native mobile platform channel (`isDeviceCompromised`)
/// so the shell can display a dismissible security warning banner on rooted or
/// jailbroken devices without ever locking users out of their wallet.
class MobileDeviceIntegrityService {
  /// Creates a [MobileDeviceIntegrityService].
  MobileDeviceIntegrityService({
    PlatformCapabilities? capabilities,
    this._checkCompromised,
  }) : _capabilities = capabilities ?? platformCapabilities;

  static const MethodChannel _channel = MethodChannel(
    'network.zenon.syrius.mobile/platform',
  );

  final PlatformCapabilities _capabilities;
  final Future<bool> Function()? _checkCompromised;
  bool? _cachedResult;

  /// Returns `true` if the mobile device appears rooted or jailbroken.
  ///
  /// Always returns `false` on desktop platforms and fails open (`false`) if
  /// the native platform channel is unavailable so user access is never
  /// blocked.
  Future<bool> isDeviceCompromised({bool forceRefresh = false}) async {
    if (!_capabilities.isMobile) {
      return false;
    }
    if (!forceRefresh && _cachedResult != null) {
      return _cachedResult!;
    }
    final Future<bool> Function()? override = _checkCompromised;
    if (override != null) {
      try {
        final bool detected = await override();
        _cachedResult = detected;
        return detected;
      } on Object {
        return false;
      }
    }
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'isDeviceCompromised',
      );
      final bool detected = result ?? false;
      _cachedResult = detected;
      return detected;
    } on Object {
      // Fail open on MissingPluginException / test harnesses without native
      // mobile channels.
      return false;
    }
  }
}
