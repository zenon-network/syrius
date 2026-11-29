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

/// Shared preferences key for opt-in automatic GitHub update checks.
const String kAutoCheckUpdatesKey = 'ui_auto_check_updates';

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

/// Shared preferences key for per-address seen zap block hashes
/// (`Map<String, List<String>>`).
const String kSeenZapHashesKey = 'ui_seen_zap_hashes';

/// Shared preferences key for per-address zap baseline account-chain block
/// heights (`Map<String, int>`), preventing historical zaps loaded on page 2+
/// from triggering live arrival celebrations.
const String kZapBaselineHeightKey = 'ui_zap_baseline_height';

/// Shared preferences key for per-address zap baseline confirmation timestamps
/// in epoch milliseconds (`Map<String, int>`), used as a fallback watermark
/// when block heights are unavailable.
const String kZapBaselineTimestampKey = 'ui_zap_baseline_timestamp';

/// Shared preferences key for last-sent epoch millisecond timestamps per
/// recipient address (`Map<String, int>`).
const String kRecipientLastUsedKey = 'ui_recipient_last_used';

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
/// balance privacy masking, navigation rail expansion, dollar values, explorer
/// choice, feature display modes, named address book contacts, seen zap
/// hashes, and recipient recency timestamps.
class AppUiPreferencesNotifier extends ChangeNotifier {
  /// Creates an [AppUiPreferencesNotifier] initialized from persisted prefs.
  AppUiPreferencesNotifier() {
    loadFromPrefs();
  }

  static const int _kMaxSeenZapsPerAddress = 250;
  static const int _kMaxRecentRecipients = 50;

  bool _hideBalances = false;
  bool _sidebarExpanded = false;
  bool _showFiatValues = false;
  bool _autoCheckUpdates = false;
  bool _webAppsEnabled = false;
  String _selectedExplorer = kExplorer;
  FeatureDisplayMode _pillarMode = FeatureDisplayMode.auto;
  FeatureDisplayMode _sentinelMode = FeatureDisplayMode.auto;
  FeatureDisplayMode _sporksMode = FeatureDisplayMode.off;
  Map<String, String> _contacts = <String, String>{};
  Map<String, Set<String>> _seenZapHashes = <String, Set<String>>{};
  Map<String, int> _zapBaselineHeight = <String, int>{};
  Map<String, int> _zapBaselineTimestampMs = <String, int>{};
  Map<String, int> _recipientLastUsedMs = <String, int>{};
  final Map<String, int> _persistVersions = <String, int>{};
  final Map<String, Object?> _persistedValues = <String, Object?>{};
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};

  /// Whether balances and amounts across the wallet should be masked.
  bool get hideBalances => _hideBalances;

  /// Whether the left navigation rail shows text labels alongside icons.
  bool get sidebarExpanded => _sidebarExpanded;

  /// Whether estimated fiat values are displayed when available (opt-in;
  /// defaults to `false` so fresh installs make zero CoinGecko requests until
  /// enabled).
  bool get showFiatValues => _showFiatValues;

  /// Whether automatic background GitHub release update checks are enabled
  /// (opt-in; defaults to `false` so fresh installs make zero unsolicited
  /// GitHub requests).
  bool get autoCheckUpdates => _autoCheckUpdates;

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

  /// Persisted last-used epoch millisecond timestamps keyed by recipient
  /// address.
  Map<String, int> get recipientLastUsedMs =>
      Map<String, int>.unmodifiable(_recipientLastUsedMs);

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
      _autoCheckUpdates =
          sharedPrefsService!.get(kAutoCheckUpdatesKey, defaultValue: false)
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
      final dynamic rawSeenZaps = sharedPrefsService!.get(kSeenZapHashesKey);
      if (rawSeenZaps is Map) {
        final Map<String, Set<String>> parsedSeen = <String, Set<String>>{};
        rawSeenZaps.forEach((dynamic key, dynamic value) {
          if (value is Iterable) {
            parsedSeen[key.toString()] = value
                .map((dynamic e) => e.toString())
                .where((String h) => h.isNotEmpty)
                .toSet();
          }
        });
        _seenZapHashes = parsedSeen;
      }
      final dynamic rawBaselineHeights = sharedPrefsService!.get(
        kZapBaselineHeightKey,
      );
      if (rawBaselineHeights is Map) {
        final Map<String, int> parsedHeights = <String, int>{};
        rawBaselineHeights.forEach((dynamic key, dynamic value) {
          final int? h = value is int ? value : int.tryParse(value.toString());
          if (h != null && h >= 0) {
            parsedHeights[key.toString()] = h;
          }
        });
        _zapBaselineHeight = parsedHeights;
      }
      final dynamic rawBaselineTs = sharedPrefsService!.get(
        kZapBaselineTimestampKey,
      );
      if (rawBaselineTs is Map) {
        final Map<String, int> parsedTs = <String, int>{};
        rawBaselineTs.forEach((dynamic key, dynamic value) {
          final int? ts = value is int ? value : int.tryParse(value.toString());
          if (ts != null && ts >= 0) {
            parsedTs[key.toString()] = ts;
          }
        });
        _zapBaselineTimestampMs = parsedTs;
      }
      final dynamic rawLastUsed = sharedPrefsService!.get(
        kRecipientLastUsedKey,
      );
      if (rawLastUsed is Map) {
        final Map<String, int> parsedLastUsed = <String, int>{};
        rawLastUsed.forEach((dynamic key, dynamic value) {
          final int? ts = value is int ? value : int.tryParse(value.toString());
          if (ts != null && ts > 0) {
            parsedLastUsed[key.toString()] = ts;
          }
        });
        _recipientLastUsedMs = parsedLastUsed;
      }
      _persistedValues
        ..[kHideBalancesKey] = _hideBalances
        ..[kSidebarExpandedKey] = _sidebarExpanded
        ..[kShowFiatValuesKey] = _showFiatValues
        ..[kAutoCheckUpdatesKey] = _autoCheckUpdates
        ..[kWebAppsBridgeKey] = _webAppsEnabled
        ..[kSelectedExplorerKey] = _selectedExplorer
        ..[kPillarModeKey] = _pillarMode
        ..[kSentinelModeKey] = _sentinelMode
        ..[kSporksModeKey] = _sporksMode;
      for (final String key in const <String>[
        kHideBalancesKey,
        kSidebarExpandedKey,
        kShowFiatValuesKey,
        kAutoCheckUpdatesKey,
        kWebAppsBridgeKey,
        kSelectedExplorerKey,
        kPillarModeKey,
        kSentinelModeKey,
        kSporksModeKey,
        kContactsMapKey,
        kSeenZapHashesKey,
        kZapBaselineHeightKey,
        kZapBaselineTimestampKey,
        kRecipientLastUsedKey,
      ]) {
        _persistVersions[key] = (_persistVersions[key] ?? 0) + 1;
      }
      notifyListeners();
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
    unawaited(
      _persistToggleAsync<bool>(
        key: kHideBalancesKey,
        value: value,
        persistedValue: value,
        initialPersistedValue: previous,
        currentValue: () => _hideBalances,
        rollback: (bool v) => _hideBalances = v,
      ),
    );
    notifyListeners();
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
    unawaited(
      _persistToggleAsync<bool>(
        key: kSidebarExpandedKey,
        value: value,
        persistedValue: value,
        initialPersistedValue: previous,
        currentValue: () => _sidebarExpanded,
        rollback: (bool v) => _sidebarExpanded = v,
      ),
    );
    notifyListeners();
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
    unawaited(
      _persistToggleAsync<bool>(
        key: kShowFiatValuesKey,
        value: value,
        persistedValue: value,
        initialPersistedValue: previous,
        currentValue: () => _showFiatValues,
        rollback: (bool v) => _showFiatValues = v,
      ),
    );
    notifyListeners();
  }

  /// Enables or disables opt-in automatic background update checks and
  /// persists the preference.
  // ignore: avoid_positional_boolean_parameters
  Future<void> setAutoCheckUpdates(bool value) async {
    if (_autoCheckUpdates == value) {
      return;
    }
    final bool previous = _autoCheckUpdates;
    _autoCheckUpdates = value;
    final Future<void> persisted = _persistToggleAsync<bool>(
      key: kAutoCheckUpdatesKey,
      value: value,
      persistedValue: value,
      initialPersistedValue: previous,
      currentValue: () => _autoCheckUpdates,
      rollback: (bool v) => _autoCheckUpdates = v,
    );
    notifyListeners();
    await persisted;
  }

  /// Sets whether local Web apps bridge is enabled.
  set webAppsEnabled(bool value) {
    if (_webAppsEnabled == value) {
      return;
    }
    final bool previous = _webAppsEnabled;
    _webAppsEnabled = value;
    unawaited(
      _persistToggleAsync<bool>(
        key: kWebAppsBridgeKey,
        value: value,
        persistedValue: value,
        initialPersistedValue: previous,
        currentValue: () => _webAppsEnabled,
        rollback: (bool v) => _webAppsEnabled = v,
      ),
    );
    notifyListeners();
  }

  /// Updates the active block explorer base URL.
  void setSelectedExplorer(String url) {
    if (_selectedExplorer == url) {
      return;
    }
    final String previous = _selectedExplorer;
    _selectedExplorer = url;
    unawaited(
      _persistToggleAsync<String>(
        key: kSelectedExplorerKey,
        value: url,
        persistedValue: url,
        initialPersistedValue: previous,
        currentValue: () => _selectedExplorer,
        rollback: (String v) => _selectedExplorer = v,
      ),
    );
    notifyListeners();
  }

  /// Updates the Pillar display mode.
  void setPillarMode(FeatureDisplayMode mode) {
    if (_pillarMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _pillarMode;
    _pillarMode = mode;
    unawaited(
      _persistToggleAsync<FeatureDisplayMode>(
        key: kPillarModeKey,
        value: mode,
        persistedValue: mode.name,
        initialPersistedValue: previous,
        currentValue: () => _pillarMode,
        rollback: (FeatureDisplayMode v) => _pillarMode = v,
      ),
    );
    notifyListeners();
  }

  /// Updates the Sentinel display mode.
  void setSentinelMode(FeatureDisplayMode mode) {
    if (_sentinelMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _sentinelMode;
    _sentinelMode = mode;
    unawaited(
      _persistToggleAsync<FeatureDisplayMode>(
        key: kSentinelModeKey,
        value: mode,
        persistedValue: mode.name,
        initialPersistedValue: previous,
        currentValue: () => _sentinelMode,
        rollback: (FeatureDisplayMode v) => _sentinelMode = v,
      ),
    );
    notifyListeners();
  }

  /// Updates the Sporks display mode.
  void setSporksMode(FeatureDisplayMode mode) {
    if (_sporksMode == mode) {
      return;
    }
    final FeatureDisplayMode previous = _sporksMode;
    _sporksMode = mode;
    unawaited(
      _persistToggleAsync<FeatureDisplayMode>(
        key: kSporksModeKey,
        value: mode,
        persistedValue: mode.name,
        initialPersistedValue: previous,
        currentValue: () => _sporksMode,
        rollback: (FeatureDisplayMode v) => _sporksMode = v,
      ),
    );
    notifyListeners();
  }

  /// Returns whether a zap block [hash] has already been celebrated for
  /// [address].
  bool hasSeenZapHash(String address, String hash) {
    final Set<String>? hashes = _seenZapHashes[address];
    return hashes != null && hashes.contains(hash);
  }

  /// Returns whether the baseline seen-zap set and watermark for [address]
  /// have been initialized (so historical zaps on freshly imported wallets or
  /// older paginated history are seeded silently instead of triggering
  /// celebration modals).
  bool hasInitializedSeenZapsFor(String address) {
    final String addr = address.trim();
    return _seenZapHashes.containsKey(addr) &&
        _zapBaselineHeight.containsKey(addr);
  }

  /// Returns the highest account-chain block height recorded when the zap
  /// baseline was established for [address], or `null` if uninitialized.
  int? zapBaselineHeightFor(String address) =>
      _zapBaselineHeight[address.trim()];

  /// Returns the highest block confirmation timestamp (epoch ms) recorded when
  /// the zap baseline was established for [address], or `null` if
  /// uninitialized.
  int? zapBaselineTimestampMsFor(String address) =>
      _zapBaselineTimestampMs[address.trim()];

  /// Returns whether a zap block at [blockHeight] and [timestampMs] falls at or
  /// below the initialized historical baseline watermark for [address].
  bool isAtOrBelowZapBaseline(
    String address, {
    required int blockHeight,
    int timestampMs = 0,
  }) {
    final String addr = address.trim();
    final int? baseHeight = _zapBaselineHeight[addr];
    if (baseHeight == null) {
      return false;
    }
    if (baseHeight > 0 && blockHeight > 0) {
      return blockHeight <= baseHeight;
    }
    final int baseTs = _zapBaselineTimestampMs[addr] ?? 0;
    if (baseTs > 0 && timestampMs > 0) {
      return timestampMs <= baseTs;
    }
    return false;
  }

  /// Returns an unmodifiable view of seen zap hashes for [address].
  Set<String> seenZapHashesFor(String address) {
    return Set<String>.unmodifiable(
      _seenZapHashes[address] ?? const <String>{},
    );
  }

  /// Silently establishes the initial seen-zap baseline and watermark for
  /// [address] (even when [hashes] is empty) so historical zaps — including
  /// older pages loaded later — are never celebrated.
  Future<bool> seedSeenZapHashes(
    String address,
    Iterable<String> hashes, {
    int baselineHeight = 0,
    int baselineTimestampMs = 0,
  }) {
    final List<String> snapshotHashes = List<String>.of(hashes);
    return _enqueueKey<bool>(
      kSeenZapHashesKey,
      () => _seedSeenZapHashesSerialized(
        address,
        snapshotHashes,
        baselineHeight: baselineHeight,
        baselineTimestampMs: baselineTimestampMs,
      ),
    );
  }

  Future<bool> _seedSeenZapHashesSerialized(
    String address,
    List<String> hashes, {
    required int baselineHeight,
    required int baselineTimestampMs,
  }) async {
    final String addr = address.trim();
    if (addr.isEmpty) {
      return false;
    }
    if (hasInitializedSeenZapsFor(addr)) {
      return await _markZapHashesSeenSerialized(addr, hashes);
    }
    final Set<String> existing = _seenZapHashes[addr] ?? const <String>{};
    final List<String> clean = <String>[
      ...existing,
      for (final String h in hashes.map((String s) => s.trim()))
        if (h.isNotEmpty && !existing.contains(h)) h,
    ];
    final List<String> trimmed = clean.length > _kMaxSeenZapsPerAddress
        ? clean.sublist(clean.length - _kMaxSeenZapsPerAddress)
        : clean;
    final Map<String, Set<String>> updatedHashes = <String, Set<String>>{
      for (final MapEntry<String, Set<String>> e in _seenZapHashes.entries)
        e.key: Set<String>.of(e.value),
      addr: trimmed.toSet(),
    };
    final Map<String, List<String>> serializedHashes = <String, List<String>>{
      for (final MapEntry<String, Set<String>> e in updatedHashes.entries)
        e.key: e.value.toList(),
    };
    final int safeHeight = baselineHeight > 0 ? baselineHeight : 0;
    final int safeTs = baselineTimestampMs > 0 ? baselineTimestampMs : 0;
    final Map<String, int> updatedHeights = Map<String, int>.from(
      _zapBaselineHeight,
    )..[addr] = safeHeight;
    final Map<String, int> updatedTs = Map<String, int>.from(
      _zapBaselineTimestampMs,
    )..[addr] = safeTs;

    if (!await _persistMap(
      key: kSeenZapHashesKey,
      value: serializedHashes,
      errorTitle: 'Failed to save seen zaps',
    )) {
      return false;
    }
    if (!await _persistMap(
      key: kZapBaselineHeightKey,
      value: updatedHeights,
      errorTitle: 'Failed to save seen zaps',
    )) {
      return false;
    }
    if (!await _persistMap(
      key: kZapBaselineTimestampKey,
      value: updatedTs,
      errorTitle: 'Failed to save seen zaps',
    )) {
      return false;
    }
    _seenZapHashes = updatedHashes;
    _zapBaselineHeight = updatedHeights;
    _zapBaselineTimestampMs = updatedTs;
    notifyListeners();
    return true;
  }

  /// Marks [hash] as seen for [address] so the celebration burst and modal
  /// never repeat on subsequent refreshes or restarts.
  Future<bool> markZapHashSeen(String address, String hash) =>
      markZapHashesSeen(address, <String>[hash]);

  /// Marks all [hashes] as seen for [address] in a single serialized persisted
  /// write.
  Future<bool> markZapHashesSeen(String address, Iterable<String> hashes) {
    final List<String> snapshotHashes = List<String>.of(hashes);
    return _enqueueKey<bool>(
      kSeenZapHashesKey,
      () => _markZapHashesSeenSerialized(address, snapshotHashes),
    );
  }

  Future<bool> _markZapHashesSeenSerialized(
    String address,
    List<String> hashes,
  ) async {
    final String addr = address.trim();
    if (addr.isEmpty) {
      return false;
    }
    final List<String> clean = hashes
        .map((String h) => h.trim())
        .where((String h) => h.isNotEmpty)
        .toList();
    if (clean.isEmpty) {
      return true;
    }
    final Set<String> current = _seenZapHashes[addr] ?? <String>{};
    if (clean.every(current.contains)) {
      return true;
    }
    final List<String> nextList = <String>[
      ...current,
      for (final String h in clean)
        if (!current.contains(h)) h,
    ];
    final List<String> trimmed = nextList.length > _kMaxSeenZapsPerAddress
        ? nextList.sublist(nextList.length - _kMaxSeenZapsPerAddress)
        : nextList;

    final Map<String, Set<String>> updated = <String, Set<String>>{
      for (final MapEntry<String, Set<String>> e in _seenZapHashes.entries)
        e.key: Set<String>.of(e.value),
      addr: trimmed.toSet(),
    };
    final Map<String, List<String>> serialized = <String, List<String>>{
      for (final MapEntry<String, Set<String>> e in updated.entries)
        e.key: e.value.toList(),
    };
    if (!await _persistMap(
      key: kSeenZapHashesKey,
      value: serialized,
      errorTitle: 'Failed to save seen zaps',
    )) {
      return false;
    }
    _seenZapHashes = updated;
    notifyListeners();
    return true;
  }

  /// Returns the epoch millisecond timestamp when funds were last sent to
  /// [address], or `null` if never recorded.
  int? lastUsedTimestampFor(String address) =>
      _recipientLastUsedMs[address.trim()];

  /// Returns up to [limit] most recently used recipient addresses ordered
  /// newest first.
  List<String> recentRecipientAddresses({int limit = 5}) {
    final List<MapEntry<String, int>> entries =
        _recipientLastUsedMs.entries.toList()..sort(
          (MapEntry<String, int> a, MapEntry<String, int> b) =>
              b.value.compareTo(a.value),
        );
    return entries.take(limit).map((MapEntry<String, int> e) => e.key).toList();
  }

  /// Records that funds were sent to [address] at [timestampMs] (defaults to
  /// now), keeping the recent-recipient index bounded and persisted.
  Future<bool> recordRecipientUsed(String address, {int? timestampMs}) {
    final int ts = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    return _enqueueKey<bool>(kRecipientLastUsedKey, () async {
      final String trimmed = address.trim();
      if (trimmed.isEmpty) {
        return false;
      }
      final Map<String, int> updated = Map<String, int>.from(
        _recipientLastUsedMs,
      )..[trimmed] = ts;
      if (updated.length > _kMaxRecentRecipients) {
        final List<MapEntry<String, int>> sorted = updated.entries.toList()
          ..sort(
            (MapEntry<String, int> a, MapEntry<String, int> b) =>
                b.value.compareTo(a.value),
          );
        updated
          ..clear()
          ..addEntries(sorted.take(_kMaxRecentRecipients));
      }
      if (!await _persistMap(
        key: kRecipientLastUsedKey,
        value: updated,
        errorTitle: 'Failed to save recent recipients',
      )) {
        return false;
      }
      _recipientLastUsedMs = updated;
      notifyListeners();
      return true;
    });
  }

  /// Adds or updates a named contact address and returns whether persistence
  /// succeeded.
  Future<bool> saveContact(String address, String name) {
    return _enqueueKey<bool>(kContactsMapKey, () async {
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
    });
  }

  /// Atomically replaces [originalAddress] with [newAddress] and [name].
  ///
  /// Returns `false` without mutating contacts if [newAddress] is invalid,
  /// already belongs to a different saved contact, or persistence fails.
  Future<bool> replaceContact({
    required String originalAddress,
    required String newAddress,
    required String name,
  }) {
    return _enqueueKey<bool>(kContactsMapKey, () async {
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
    });
  }

  /// Removes a saved contact address and returns whether persistence succeeded.
  Future<bool> removeContact(String address) {
    return _enqueueKey<bool>(kContactsMapKey, () async {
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
    });
  }

  /// Returns a contact label if [address] is in the user's contacts.
  String? contactLabelFor(String address) => _contacts[address];

  Future<bool> _persistContacts(Map<String, String> updated) => _persistMap(
    key: kContactsMapKey,
    value: updated,
    errorTitle: 'Failed to save contacts',
  );

  Future<R> _enqueueKey<R>(String key, Future<R> Function() task) {
    final Future<void> previous = _keyQueues[key] ?? Future<void>.value();
    final Completer<R> completer = Completer<R>();
    final Future<void> next = previous.whenComplete(() async {
      try {
        final R result = await task();
        completer.complete(result);
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    _keyQueues[key] = next.catchError((Object _) {});
    return completer.future;
  }

  Future<bool> _persistMap({
    required String key,
    required dynamic value,
    required String errorTitle,
  }) async {
    if (sharedPrefsService == null) {
      return true;
    }
    final int version = (_persistVersions[key] ?? 0) + 1;
    _persistVersions[key] = version;
    try {
      await sharedPrefsService!.put(key, value);
      return _persistVersions[key] == version;
    } on Object catch (error) {
      _reportPersistError(error, errorTitle);
      return false;
    }
  }

  Future<void> _persistToggleAsync<T>({
    required String key,
    required T value,
    required dynamic persistedValue,
    required T initialPersistedValue,
    required T Function() currentValue,
    required void Function(T) rollback,
  }) {
    _persistedValues.putIfAbsent(key, () => initialPersistedValue);
    if (sharedPrefsService == null) {
      _persistedValues[key] = value;
      return Future<void>.value();
    }
    final int version = (_persistVersions[key] ?? 0) + 1;
    _persistVersions[key] = version;
    return _enqueueKey<void>(key, () async {
      try {
        await sharedPrefsService!.put(key, persistedValue);
        _persistedValues[key] = value;
      } on Object catch (error) {
        if (_persistVersions[key] == version) {
          final T lastPersisted = _persistedValues[key] as T;
          if (currentValue() != lastPersisted) {
            rollback(lastPersisted);
            notifyListeners();
          }
        }
        _reportPersistError(error, 'Failed to save preference');
      }
    });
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
