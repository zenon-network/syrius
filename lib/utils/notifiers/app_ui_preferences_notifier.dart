import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';

/// Shared preferences key for hiding balances globally (discreet mode).
const String kHideBalancesKey = 'ui_hide_balances';

/// Shared preferences key for expanded/labeled navigation rail mode.
const String kSidebarExpandedKey = 'ui_sidebar_expanded';

/// Shared preferences key for showing estimated fiat values.
const String kShowFiatValuesKey = 'ui_show_fiat_values';

/// Shared preferences key for the selected block explorer base URL.
const String kSelectedExplorerKey = 'ui_selected_explorer';

/// Shared preferences key for enabling local Web apps bridge setting.
const String kWebAppsBridgeKey = 'ui_web_apps_bridge';

/// Shared preferences key for Pillar display mode (`auto`, `on`, `off`).
const String kPillarModeKey = 'ui_pillar_mode';

/// Shared preferences key for Sentinel display mode (`auto`, `on`, `off`).
const String kSentinelModeKey = 'ui_sentinel_mode';

/// Shared preferences key for Sporks display mode (`auto`, `on`, `off`).
const String kSporksModeKey = 'ui_sporks_mode';

/// Shared preferences key for saved named contacts (`Map<String, String>`).
const String kContactsMapKey = 'ui_contacts_map';

/// Display mode preference for optional wallet power features.
enum FeatureDisplayMode {
  /// Automatically show when the selected address owns one.
  auto,

  /// Always show.
  on,

  /// Always hide.
  off,
}

/// Manages UI-wide presentation preferences introduced in the Syrius reskin:
/// balance privacy masking, navigation rail expansion, explorer choice,
/// feature display modes, and named address book contacts.
class AppUiPreferencesNotifier extends ChangeNotifier {
  /// Creates an [AppUiPreferencesNotifier] initialized from persisted prefs.
  AppUiPreferencesNotifier() {
    loadFromPrefs();
  }

  bool _hideBalances = false;
  bool _sidebarExpanded = false;
  bool _showFiatValues = false;
  bool _webAppsEnabled = false;
  String _selectedExplorer = kExplorer;
  FeatureDisplayMode _pillarMode = FeatureDisplayMode.auto;
  FeatureDisplayMode _sentinelMode = FeatureDisplayMode.auto;
  FeatureDisplayMode _sporksMode = FeatureDisplayMode.off;
  Map<String, String> _contacts = <String, String>{};
  final Map<String, int> _persistVersions = <String, int>{};

  /// Whether balances and amounts across the wallet should be masked.
  bool get hideBalances => _hideBalances;

  /// Whether the left navigation rail shows text labels alongside icons.
  bool get sidebarExpanded => _sidebarExpanded;

  /// Whether estimated fiat values are displayed when available.
  bool get showFiatValues => _showFiatValues;

  /// Whether local Web apps connection requests are enabled.
  bool get webAppsEnabled => _webAppsEnabled;

  /// Base URL of the selected Zenon block explorer.
  String get selectedExplorer => _selectedExplorer;

  /// Pillar UI visibility mode.
  FeatureDisplayMode get pillarMode => _pillarMode;

  /// Sentinel UI visibility mode.
  FeatureDisplayMode get sentinelMode => _sentinelMode;

  /// Sporks UI visibility mode.
  FeatureDisplayMode get sporksMode => _sporksMode;

  /// Saved contact address -> label map.
  Map<String, String> get contacts =>
      Map<String, String>.unmodifiable(_contacts);

  /// Reloads preferences from [sharedPrefsService] when available.
  void loadFromPrefs() {
    final dynamic prefs = sharedPrefsService;
    if (prefs == null) {
      return;
    }
    try {
      _hideBalances =
          sharedPrefsService!.get(kHideBalancesKey, defaultValue: false)
              as bool? ??
          false;
      _sidebarExpanded =
          sharedPrefsService!.get(kSidebarExpandedKey, defaultValue: false)
              as bool? ??
          false;
      _showFiatValues =
          sharedPrefsService!.get(kShowFiatValuesKey, defaultValue: false)
              as bool? ??
          false;
      _webAppsEnabled =
          sharedPrefsService!.get(kWebAppsBridgeKey, defaultValue: false)
              as bool? ??
          false;
      _selectedExplorer =
          sharedPrefsService!.get(kSelectedExplorerKey, defaultValue: kExplorer)
              as String? ??
          kExplorer;
      _pillarMode = _parseMode(
        sharedPrefsService!.get(kPillarModeKey) as String?,
        fallback: FeatureDisplayMode.auto,
      );
      _sentinelMode = _parseMode(
        sharedPrefsService!.get(kSentinelModeKey) as String?,
        fallback: FeatureDisplayMode.auto,
      );
      _sporksMode = _parseMode(
        sharedPrefsService!.get(kSporksModeKey) as String?,
        fallback: FeatureDisplayMode.off,
      );
      final dynamic rawContacts = sharedPrefsService!.get(kContactsMapKey);
      if (rawContacts is Map) {
        _contacts = rawContacts.map(
          (dynamic k, dynamic v) =>
              MapEntry<String, String>(k.toString(), v.toString()),
        );
      }
    } on Object catch (_) {
      // Fall back safely to defaults in tests or before Hive init.
    }
  }

  /// Sets balance masking.
  set hideBalances(bool value) {
    if (_hideBalances == value) {
      return;
    }
    final bool previous = _hideBalances;
    _hideBalances = value;
    notifyListeners();
    _persistToggle<bool>(
      key: kHideBalancesKey,
      persistedValue: value,
      previousValue: previous,
      rollback: (bool v) => _hideBalances = v,
    );
  }

  /// Toggles global balance masking.
  void toggleHideBalances() {
    hideBalances = !_hideBalances;
  }

  /// Sets whether the left navigation rail is expanded.
  set sidebarExpanded(bool value) {
    if (_sidebarExpanded == value) {
      return;
    }
    final bool previous = _sidebarExpanded;
    _sidebarExpanded = value;
    notifyListeners();
    _persistToggle<bool>(
      key: kSidebarExpandedKey,
      persistedValue: value,
      previousValue: previous,
      rollback: (bool v) => _sidebarExpanded = v,
    );
  }

  /// Toggles navigation rail expansion.
  void toggleSidebarExpanded() {
    sidebarExpanded = !_sidebarExpanded;
  }

  /// Sets whether fiat values are enabled.
  set showFiatValues(bool value) {
    if (_showFiatValues == value) {
      return;
    }
    final bool previous = _showFiatValues;
    _showFiatValues = value;
    notifyListeners();
    _persistToggle<bool>(
      key: kShowFiatValuesKey,
      persistedValue: value,
      previousValue: previous,
      rollback: (bool v) => _showFiatValues = v,
    );
  }

  /// Sets whether local Web apps bridge is enabled.
  set webAppsEnabled(bool value) {
    if (_webAppsEnabled == value) {
      return;
    }
    final bool previous = _webAppsEnabled;
    _webAppsEnabled = value;
    notifyListeners();
    _persistToggle<bool>(
      key: kWebAppsBridgeKey,
      persistedValue: value,
      previousValue: previous,
      rollback: (bool v) => _webAppsEnabled = v,
    );
  }

  /// Updates the active block explorer base URL.
  void setSelectedExplorer(String url) {
    if (_selectedExplorer == url) {
      return;
    }
    final String previous = _selectedExplorer;
    _selectedExplorer = url;
    notifyListeners();
    _persistToggle<String>(
      key: kSelectedExplorerKey,
      persistedValue: url,
      previousValue: previous,
      rollback: (String v) => _selectedExplorer = v,
    );
  }

  /// Updates the Pillar display mode.
  void setPillarMode(FeatureDisplayMode mode) {
    if (_pillarMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _pillarMode;
    _pillarMode = mode;
    notifyListeners();
    _persistToggle<FeatureDisplayMode>(
      key: kPillarModeKey,
      persistedValue: mode.name,
      previousValue: previous,
      rollback: (FeatureDisplayMode v) => _pillarMode = v,
    );
  }

  /// Updates the Sentinel display mode.
  void setSentinelMode(FeatureDisplayMode mode) {
    if (_sentinelMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _sentinelMode;
    _sentinelMode = mode;
    notifyListeners();
    _persistToggle<FeatureDisplayMode>(
      key: kSentinelModeKey,
      persistedValue: mode.name,
      previousValue: previous,
      rollback: (FeatureDisplayMode v) => _sentinelMode = v,
    );
  }

  /// Updates the Sporks display mode.
  void setSporksMode(FeatureDisplayMode mode) {
    if (_sporksMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _sporksMode;
    _sporksMode = mode;
    notifyListeners();
    _persistToggle<FeatureDisplayMode>(
      key: kSporksModeKey,
      persistedValue: mode.name,
      previousValue: previous,
      rollback: (FeatureDisplayMode v) => _sporksMode = v,
    );
  }

  /// Adds or updates a named contact address and returns whether persistence
  /// succeeded.
  Future<bool> saveContact(String address, String name) async {
    final String trimmedAddress = address.trim();
    final String trimmedName = name.trim();
    if (trimmedAddress.isEmpty || trimmedName.isEmpty) {
      return false;
    }
    final Map<String, String> updated = Map<String, String>.from(_contacts)
      ..[trimmedAddress] = trimmedName;
    if (!await _persistContacts(updated)) {
      return false;
    }
    _contacts = updated;
    notifyListeners();
    return true;
  }

  /// Atomically replaces [originalAddress] with [newAddress] and [name].
  ///
  /// Returns `false` without mutating contacts if [newAddress] is invalid,
  /// already belongs to a different saved contact, or persistence fails.
  Future<bool> replaceContact({
    required String originalAddress,
    required String newAddress,
    required String name,
  }) async {
    final String trimmedOriginal = originalAddress.trim();
    final String trimmedNew = newAddress.trim();
    final String trimmedName = name.trim();
    if (trimmedNew.isEmpty || trimmedName.isEmpty) {
      return false;
    }
    if (trimmedNew != trimmedOriginal && _contacts.containsKey(trimmedNew)) {
      return false;
    }
    final Map<String, String> updated = Map<String, String>.from(_contacts);
    if (trimmedOriginal.isNotEmpty && trimmedOriginal != trimmedNew) {
      updated.remove(trimmedOriginal);
    }
    updated[trimmedNew] = trimmedName;
    if (!await _persistContacts(updated)) {
      return false;
    }
    _contacts = updated;
    notifyListeners();
    return true;
  }

  /// Removes a saved contact address and returns whether persistence succeeded.
  Future<bool> removeContact(String address) async {
    if (!_contacts.containsKey(address)) {
      return false;
    }
    final Map<String, String> updated = Map<String, String>.from(_contacts)
      ..remove(address);
    if (!await _persistContacts(updated)) {
      return false;
    }
    _contacts = updated;
    notifyListeners();
    return true;
  }

  /// Returns a contact label if [address] is in the user's contacts.
  String? contactLabelFor(String address) => _contacts[address];

  Future<bool> _persistContacts(Map<String, String> updated) async {
    if (sharedPrefsService == null) {
      return true;
    }
    final int version = (_persistVersions[kContactsMapKey] ?? 0) + 1;
    _persistVersions[kContactsMapKey] = version;
    try {
      await sharedPrefsService!.put(kContactsMapKey, updated);
      return true;
    } on Object catch (error) {
      _reportPersistError(error, 'Failed to save contacts');
      return false;
    }
  }

  void _persistToggle<T>({
    required String key,
    required dynamic persistedValue,
    required T previousValue,
    required void Function(T) rollback,
  }) {
    if (sharedPrefsService == null) {
      return;
    }
    final int version = (_persistVersions[key] ?? 0) + 1;
    _persistVersions[key] = version;
    unawaited(
      Future<void>.sync(() => sharedPrefsService!.put(key, persistedValue))
          .catchError((Object error) {
            if (_persistVersions[key] == version) {
              rollback(previousValue);
              notifyListeners();
            }
            _reportPersistError(error, 'Failed to save preference');
          }),
    );
  }

  void _reportPersistError(Object error, String title) {
    if (sl.isRegistered<NotificationsBloc>()) {
      unawaited(NotificationUtils.sendNotificationError(error, title));
    }
  }

  static FeatureDisplayMode _parseMode(
    String? raw, {
    required FeatureDisplayMode fallback,
  }) {
    for (final FeatureDisplayMode mode in FeatureDisplayMode.values) {
      if (mode.name == raw) {
        return mode;
      }
    }
    return fallback;
  }
}
