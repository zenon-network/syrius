part of '../embedded_node_storage.dart';

const DeepCollectionEquality _deepEquality = DeepCollectionEquality();

EmbeddedNodeExternalConfigInfo _inspectExternalConfig({
  SharedPrefsService? prefs,
  Directory? rootDir,
  Directory? walletDir,
}) {
  final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
  final String rootPath = path.normalize(rootDirectory.absolute.path);
  final String defaultWalletPath = EmbeddedNodeStorage.walletPathForRoot(
    rootDir: rootDir,
    walletDir: walletDir,
  );
  final String configPath = EmbeddedNodeStorage.configPathForRoot(
    rootDir: rootDirectory,
  );
  final String backupPath = EmbeddedNodeStorage.configBackupPathForRoot(
    rootDir: rootDirectory,
  );
  final String statePath = EmbeddedNodeStorage.configStatePathForRoot(
    rootDir: rootDirectory,
  );

  final bool hasBackup =
      FileSystemEntity.typeSync(backupPath, followLinks: false) ==
      FileSystemEntityType.file;
  final _SyriusConfigState? rawSavedState = _tryReadConfigState(statePath);
  final FileSystemEntityType configType = FileSystemEntity.typeSync(
    configPath,
    followLinks: false,
  );
  final bool configExists = configType != FileSystemEntityType.notFound;
  if (configType != FileSystemEntityType.file) {
    return EmbeddedNodeExternalConfigInfo(
      configExists: configExists,
      hasBackup: hasBackup,
      isSyriusManaged: rawSavedState != null && rawSavedState.hasCommitted,
    );
  }

  final Map<String, dynamic>? configMap = _tryReadConfigMapForInspection(
    configPath,
  );
  if (configMap == null) {
    return EmbeddedNodeExternalConfigInfo(
      configExists: true,
      hasBackup: hasBackup,
      isSyriusManaged: rawSavedState != null && rawSavedState.hasCommitted,
    );
  }

  final ({_SyriusConfigState? state, bool isConflict}) resolvedState =
      rawSavedState != null
      ? _resolveConfigState(rawSavedState, configMap)
      : (state: null, isConflict: false);
  final _SyriusConfigState? savedState = resolvedState.state;

  final bool hasProducerSection = _hasMeaningfulProducerSection(configMap);
  final ({bool found, String? key, Object? value}) currentDataPath =
      _lookupCaseInsensitiveEntry(configMap, 'DataPath');
  final ({bool found, String? key, Object? value}) currentWalletPath =
      _lookupCaseInsensitiveEntry(configMap, 'WalletPath');

  Object? resolveInspectionFieldRaw(
    String canonicalKey,
    ({bool found, String? key, Object? value}) current, {
    required bool isDataPath,
  }) {
    if (!resolvedState.isConflict) {
      final _SyriusConfigFieldState? fieldState =
          savedState?.fields[canonicalKey];
      if (fieldState != null &&
          current.found &&
          _jsonValuesEqual(current.value, fieldState.writtenValue)) {
        return fieldState.hadOriginal ? fieldState.originalValue : null;
      }
      return current.found ? current.value : null;
    }

    final _SyriusConfigFieldState? committedField = rawSavedState!.hasCommitted
        ? rawSavedState.fields[canonicalKey]
        : null;
    if (committedField != null &&
        current.found &&
        _jsonValuesEqual(current.value, committedField.writtenValue)) {
      return committedField.hadOriginal ? committedField.originalValue : null;
    }
    final _SyriusConfigFieldState? pendingField =
        rawSavedState.pending?.fields[canonicalKey];
    if (pendingField != null &&
        current.found &&
        _jsonValuesEqual(current.value, pendingField.writtenValue)) {
      return pendingField.hadOriginal ? pendingField.originalValue : null;
    }
    if (isDataPath &&
        committedField != null &&
        committedField.hadOriginal &&
        current.found &&
        current.value is String &&
        _isManagedChainDataPath(current.value! as String, rootPath: rootPath)) {
      return committedField.originalValue;
    }
    return current.found ? current.value : null;
  }

  final Object? effectiveDataPathRaw = resolveInspectionFieldRaw(
    'DataPath',
    currentDataPath,
    isDataPath: true,
  );
  final String? customDataPath = _extractCustomDataPath(
    effectiveDataPathRaw,
    rootPath: rootPath,
  );

  final Object? effectiveWalletPathRaw = resolveInspectionFieldRaw(
    'WalletPath',
    currentWalletPath,
    isDataPath: false,
  );
  final String? customWalletPath = _extractCustomWalletPath(
    effectiveWalletPathRaw,
    defaultWalletPath: defaultWalletPath,
  );

  final bool hasLegacyManagedDataPath =
      currentDataPath.found &&
      currentDataPath.value is String &&
      _isManagedChainDataPath(
        currentDataPath.value! as String,
        rootPath: rootPath,
      );
  final bool isSyriusManaged =
      savedState != null ||
      resolvedState.isConflict ||
      hasLegacyManagedDataPath;

  final EmbeddedNodeExternalConfigInfo baseInfo =
      EmbeddedNodeExternalConfigInfo(
        configExists: true,
        hasBackup: hasBackup,
        hasProducerSection: hasProducerSection,
        customDataPath: customDataPath,
        customWalletPath: customWalletPath,
        isSyriusManaged: isSyriusManaged,
      );

  final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
  final Object? approvedRaw = resolvedPrefs?.get(
    kEmbeddedNodeExternalConfigApprovedKey,
  );
  final bool modificationApproved =
      baseInfo.hasStandaloneConfig &&
      approvedRaw is String &&
      approvedRaw == baseInfo.fingerprint;

  return EmbeddedNodeExternalConfigInfo(
    configExists: true,
    hasBackup: hasBackup,
    hasProducerSection: hasProducerSection,
    customDataPath: customDataPath,
    customWalletPath: customWalletPath,
    isSyriusManaged: isSyriusManaged,
    modificationApproved: modificationApproved,
  );
}

Future<EmbeddedNodeExternalConfigInfo> _approveExternalConfigModification({
  String? expectedFingerprint,
  SharedPrefsService? prefs,
  Directory? rootDir,
  Directory? walletDir,
}) async {
  final EmbeddedNodeExternalConfigInfo current = _inspectExternalConfig(
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );
  if (expectedFingerprint != null &&
      current.fingerprint != expectedFingerprint) {
    return current;
  }
  final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
  if (current.hasStandaloneConfig && resolvedPrefs != null) {
    await resolvedPrefs.put(
      kEmbeddedNodeExternalConfigApprovedKey,
      current.fingerprint,
    );
  }
  return _inspectExternalConfig(
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );
}

Map<String, dynamic> _readExistingConfigMap(String configPath) {
  final FileSystemEntityType entityType = FileSystemEntity.typeSync(
    configPath,
    followLinks: false,
  );
  if (entityType == FileSystemEntityType.notFound) {
    return <String, dynamic>{};
  }
  if (entityType != FileSystemEntityType.file) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeConfigInvalidJson,
      arguments: <String, Object>{'path': configPath},
    );
  }
  final String raw = File(configPath).readAsStringSync().trim();
  if (raw.isEmpty) {
    return <String, dynamic>{};
  }
  final Object? decoded;
  try {
    decoded = json.decode(raw);
  } on Object {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeConfigInvalidJson,
      arguments: <String, Object>{'path': configPath},
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeConfigInvalidJson,
      arguments: <String, Object>{'path': configPath},
    );
  }
  return Map<String, dynamic>.of(decoded);
}

_SyriusConfigState? _tryReadConfigState(String statePath) {
  if (FileSystemEntity.typeSync(statePath, followLinks: false) !=
      FileSystemEntityType.file) {
    return null;
  }
  try {
    final String raw = File(statePath).readAsStringSync().trim();
    if (raw.isEmpty) {
      return null;
    }
    final Object? decoded = json.decode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return _SyriusConfigState.fromJson(decoded);
  } on Object {
    return null;
  }
}

_SyriusConfigState? _readConfigStateStrict(String statePath) {
  final FileSystemEntityType type = FileSystemEntity.typeSync(
    statePath,
    followLinks: false,
  );
  if (type == FileSystemEntityType.notFound) {
    return null;
  }
  if (type == FileSystemEntityType.link) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeSymlinkBlocked,
      arguments: <String, Object>{'path': statePath},
    );
  }
  return _tryReadConfigState(statePath);
}

Map<String, dynamic>? _tryReadConfigMapForInspection(String configPath) {
  try {
    return _readExistingConfigMap(configPath);
  } on Object {
    return null;
  }
}

bool _hasMeaningfulProducerSection(Map<String, dynamic> configMap) {
  final ({bool found, String? lastKey, Map<String, dynamic>? merged})
  producerInfo = _inspectCaseInsensitiveMap(
    configMap,
    'Producer',
    clearOnNull: true,
  );
  final Map<String, dynamic>? producer = producerInfo.merged;
  if (!producerInfo.found || producer == null || producer.isEmpty) {
    return false;
  }
  for (final Object? value in producer.values) {
    if (value == null) {
      continue;
    }
    if (value is String) {
      if (value.trim().isNotEmpty) {
        return true;
      }
      continue;
    }
    if (value is Iterable<dynamic>) {
      if (value.isNotEmpty) {
        return true;
      }
      continue;
    }
    if (value is Map<dynamic, dynamic>) {
      if (value.isNotEmpty) {
        return true;
      }
      continue;
    }
    return true;
  }
  return false;
}

bool _pathsEquivalent(String rawPath, String targetPath) {
  final String trimmed = rawPath.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  if (path.equals(path.normalize(trimmed), path.normalize(targetPath))) {
    return true;
  }
  if (path.isAbsolute(trimmed)) {
    return path.equals(
      _canonicalizePath(trimmed),
      _canonicalizePath(targetPath),
    );
  }
  return false;
}

bool _isManagedChainDataPath(String rawPath, {required String rootPath}) {
  final String trimmed = rawPath.trim();
  if (trimmed.isEmpty || !path.isAbsolute(trimmed)) {
    return false;
  }

  bool matchesManagedLayout(String candidate, String candidateRoot) {
    final String base = path.basename(candidate);
    if (!_managedChainDirRegex.hasMatch(base)) {
      return false;
    }
    final String parentDir = path.dirname(candidate);
    if (!path.equals(path.basename(parentDir), 'chains')) {
      return false;
    }
    final String grandParent = path.dirname(parentDir);
    return path.equals(grandParent, candidateRoot);
  }

  if (matchesManagedLayout(path.normalize(trimmed), path.normalize(rootPath))) {
    return true;
  }
  return matchesManagedLayout(
    _canonicalizePath(trimmed),
    _canonicalizePath(rootPath),
  );
}

String? _extractCustomDataPath(Object? raw, {required String rootPath}) {
  if (raw is! String) {
    return null;
  }
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (_pathsEquivalent(trimmed, rootPath)) {
    return null;
  }
  if (_isManagedChainDataPath(trimmed, rootPath: rootPath)) {
    return null;
  }
  return trimmed;
}

String? _extractCustomWalletPath(
  Object? raw, {
  required String defaultWalletPath,
}) {
  if (raw is! String) {
    return null;
  }
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (_pathsEquivalent(trimmed, defaultWalletPath)) {
    return null;
  }
  return trimmed;
}

bool _jsonValuesEqual(Object? a, Object? b) => _deepEquality.equals(a, b);

Object? _deepCopyJsonValue(Object? value) {
  if (value is List<dynamic>) {
    return <dynamic>[
      for (final Object? item in value) _deepCopyJsonValue(item),
    ];
  }
  if (value is Map<dynamic, dynamic>) {
    return <String, dynamic>{
      for (final MapEntry<dynamic, dynamic> entry in value.entries)
        entry.key.toString(): _deepCopyJsonValue(entry.value),
    };
  }
  return value;
}

Map<String, dynamic> _deepCopyStringMap(Map<String, dynamic> source) =>
    <String, dynamic>{
      for (final MapEntry<String, dynamic> entry in source.entries)
        entry.key: _deepCopyJsonValue(entry.value),
    };

bool _isNonNullScalar(Object? value) =>
    value is num || value is String || value is bool;

({bool found, String? key, Object? value}) _lookupCaseInsensitiveEntry(
  Map<String, dynamic> map,
  String canonicalKey,
) {
  bool found = false;
  String? matchedKey;
  Object? matchedValue;
  for (final MapEntry<String, dynamic> entry in map.entries) {
    if (_goEqualFoldAscii(entry.key, canonicalKey)) {
      if (entry.value == null &&
          found &&
          _isNonNullScalar(matchedValue) &&
          !_goEqualFoldAscii(canonicalKey, 'Seeders')) {
        continue;
      }
      found = true;
      matchedKey = entry.key;
      matchedValue = entry.value;
    }
  }
  return (found: found, key: matchedKey, value: matchedValue);
}

bool _configMatchesTrackedField(
  Map<String, dynamic> configMap,
  String fieldKey,
  _SyriusConfigFieldState fieldState,
) {
  if (fieldKey == 'Net.Seeders') {
    final ({bool found, String? lastKey, Map<String, dynamic>? merged})
    netInfo = _inspectCaseInsensitiveMap(configMap, 'Net');
    if (!netInfo.found || netInfo.merged == null) {
      return false;
    }
    final ({bool found, String? key, Object? value}) currentSeeders =
        _lookupCaseInsensitiveEntry(netInfo.merged!, 'Seeders');
    return currentSeeders.found &&
        _jsonValuesEqual(currentSeeders.value, fieldState.writtenValue);
  }
  final ({bool found, String? key, Object? value}) current =
      _lookupCaseInsensitiveEntry(configMap, fieldKey);
  return current.found &&
      _jsonValuesEqual(current.value, fieldState.writtenValue);
}

bool _configMatchesRestoredOriginal(
  Map<String, dynamic> configMap,
  String fieldKey,
  _SyriusConfigFieldState fieldState,
) {
  if (fieldKey == 'Net.Seeders') {
    final ({bool found, String? lastKey, Map<String, dynamic>? merged})
    netInfo = _inspectCaseInsensitiveMap(configMap, 'Net');
    final ({bool found, String? key, Object? value}) currentSeeders =
        netInfo.merged != null
        ? _lookupCaseInsensitiveEntry(netInfo.merged!, 'Seeders')
        : (found: false, key: null, value: null);
    return fieldState.hadOriginal
        ? currentSeeders.found &&
              _jsonValuesEqual(currentSeeders.value, fieldState.originalValue)
        : !currentSeeders.found;
  }
  final ({bool found, String? key, Object? value}) current =
      _lookupCaseInsensitiveEntry(configMap, fieldKey);
  return fieldState.hadOriginal
      ? current.found &&
            _jsonValuesEqual(current.value, fieldState.originalValue)
      : !current.found;
}

/// Resolves a potentially interrupted 2-phase commit
/// `.syrius-config-state.json` against the actual on-disk [configMap].
///
/// When [rawState] has a `pending` snapshot, verifies exact identity of ALL
/// managed keys in `pending` vs `committed` against [configMap]. If neither
/// snapshot matches [configMap] cleanly (for example, an operator manually
/// edited managed keys while a staged write was interrupted), reports
/// `isConflict: true` without guessing or promoting `pending`.
({_SyriusConfigState? state, bool isConflict}) _resolveConfigState(
  _SyriusConfigState rawState,
  Map<String, dynamic> configMap,
) {
  final _SyriusConfigState? pending = rawState.pending;
  if (pending == null) {
    return (state: rawState.hasCommitted ? rawState : null, isConflict: false);
  }

  bool matchesPending = pending.fields.isNotEmpty;
  if (matchesPending) {
    for (final MapEntry<String, _SyriusConfigFieldState> entry
        in pending.fields.entries) {
      if (!_configMatchesTrackedField(configMap, entry.key, entry.value)) {
        matchesPending = false;
        break;
      }
    }
  }
  if (matchesPending && rawState.hasCommitted) {
    for (final MapEntry<String, _SyriusConfigFieldState> entry
        in rawState.fields.entries) {
      if (!pending.fields.containsKey(entry.key) &&
          !_configMatchesRestoredOriginal(configMap, entry.key, entry.value)) {
        matchesPending = false;
        break;
      }
    }
  }

  if (!rawState.hasCommitted) {
    if (matchesPending) {
      return (state: pending.withoutPending(), isConflict: false);
    }
    bool matchesPrePendingOriginal = pending.fields.isNotEmpty;
    if (matchesPrePendingOriginal) {
      for (final MapEntry<String, _SyriusConfigFieldState> entry
          in pending.fields.entries) {
        if (!_configMatchesRestoredOriginal(
          configMap,
          entry.key,
          entry.value,
        )) {
          matchesPrePendingOriginal = false;
          break;
        }
      }
    }
    if (matchesPrePendingOriginal) {
      return (state: null, isConflict: false);
    }
    return (state: null, isConflict: true);
  }

  bool matchesCommitted = rawState.fields.isNotEmpty;
  if (matchesCommitted) {
    for (final MapEntry<String, _SyriusConfigFieldState> entry
        in rawState.fields.entries) {
      if (!_configMatchesTrackedField(configMap, entry.key, entry.value)) {
        matchesCommitted = false;
        break;
      }
    }
  }
  if (matchesCommitted) {
    for (final MapEntry<String, _SyriusConfigFieldState> entry
        in pending.fields.entries) {
      if (!rawState.fields.containsKey(entry.key) &&
          !_configMatchesRestoredOriginal(configMap, entry.key, entry.value)) {
        matchesCommitted = false;
        break;
      }
    }
  }

  if (matchesPending && !matchesCommitted) {
    return (state: pending.withoutPending(), isConflict: false);
  }
  if (matchesCommitted && !matchesPending) {
    return (state: rawState.withoutPending(), isConflict: false);
  }
  if (matchesPending && matchesCommitted) {
    return (state: pending.withoutPending(), isConflict: false);
  }
  return (state: null, isConflict: true);
}

/// Merges [source] entries into [target] using Go `encoding/json`
/// last-assignment-wins precedence across case-folded aliases:
/// - Non-null values replace any earlier `_goEqualFoldAscii` alias and move
///   to the end.
/// - JSON `null` is a no-op for non-pointer scalar fields (`num`, `String`,
///   `bool`), preserving any earlier non-null scalar value while still
///   clearing slice/map fields (such as `Net.Seeders []string`).
void _mergeCaseInsensitiveEntries(
  Map<String, dynamic> target,
  Map<String, dynamic> source,
) {
  for (final MapEntry<String, dynamic> entry in source.entries) {
    if (entry.value == null && !_goEqualFoldAscii(entry.key, 'Seeders')) {
      final ({bool found, String? key, Object? value}) existing =
          _lookupCaseInsensitiveEntry(target, entry.key);
      if (existing.found && _isNonNullScalar(existing.value)) {
        continue;
      }
    }
    _removeCaseInsensitiveKeys(target, entry.key);
    target[entry.key] = entry.value;
  }
}

({bool found, String? lastKey, Map<String, dynamic>? merged})
_inspectCaseInsensitiveMap(
  Map<String, dynamic> map,
  String canonicalKey, {
  bool clearOnNull = false,
}) {
  bool found = false;
  String? lastKey;
  Map<String, dynamic>? merged;
  for (final MapEntry<String, dynamic> entry in map.entries) {
    if (_goEqualFoldAscii(entry.key, canonicalKey)) {
      found = true;
      lastKey = entry.key;
      if (clearOnNull && entry.value == null) {
        merged = null;
        continue;
      }
      final Map<String, dynamic>? extracted = _extractStringMap(entry.value);
      if (extracted != null) {
        merged ??= <String, dynamic>{};
        _mergeCaseInsensitiveEntries(merged, extracted);
      }
    }
  }
  return (found: found, lastKey: lastKey, merged: merged);
}

bool _restoreTrackedTopLevelField(
  Map<String, dynamic> configMap, {
  required String canonicalKey,
  required _SyriusConfigFieldState fieldState,
}) {
  final ({bool found, String? key, Object? value}) current =
      _lookupCaseInsensitiveEntry(configMap, canonicalKey);
  if (!current.found ||
      !_jsonValuesEqual(current.value, fieldState.writtenValue)) {
    return false;
  }
  _removeCaseInsensitiveKeys(configMap, canonicalKey);
  if (fieldState.hadOriginal) {
    configMap[fieldState.originalKey ?? canonicalKey] = _deepCopyJsonValue(
      fieldState.originalValue,
    );
  }
  return true;
}

bool _restoreTrackedNetSeeders(
  Map<String, dynamic> configMap, {
  required _SyriusConfigFieldState fieldState,
  required bool netExistedOriginally,
  required String? netOriginalKey,
}) {
  final ({bool found, String? lastKey, Map<String, dynamic>? merged})
  currentNetInfo = _inspectCaseInsensitiveMap(configMap, 'Net');
  if (!currentNetInfo.found || currentNetInfo.merged == null) {
    return false;
  }
  final ({bool found, String? key, Object? value}) currentSeeders =
      _lookupCaseInsensitiveEntry(currentNetInfo.merged!, 'Seeders');
  if (!currentSeeders.found ||
      !_jsonValuesEqual(currentSeeders.value, fieldState.writtenValue)) {
    return false;
  }
  final Map<String, dynamic> extractedNet =
      _extractAndRemoveCaseInsensitiveMap(configMap, 'Net') ??
      <String, dynamic>{};
  _removeCaseInsensitiveKeys(extractedNet, 'Seeders');
  final String netKey = netOriginalKey ?? 'Net';
  if (fieldState.hadOriginal) {
    extractedNet[fieldState.originalKey ?? 'Seeders'] = _deepCopyJsonValue(
      fieldState.originalValue,
    );
    configMap[netKey] = extractedNet;
  } else if (extractedNet.isNotEmpty || netExistedOriginally) {
    configMap[netKey] = extractedNet;
  }
  return true;
}

void _removeCaseInsensitiveKeys(Map<String, dynamic> map, String canonicalKey) {
  map.removeWhere(
    (String key, dynamic _) => _goEqualFoldAscii(key, canonicalKey),
  );
}

Map<String, dynamic>? _extractAndRemoveCaseInsensitiveMap(
  Map<String, dynamic> map,
  String canonicalKey,
) {
  final List<String> matchingKeys = <String>[
    for (final String key in map.keys)
      if (_goEqualFoldAscii(key, canonicalKey)) key,
  ];
  if (matchingKeys.isEmpty) {
    return null;
  }
  Map<String, dynamic>? merged;
  for (final String key in matchingKeys) {
    final Map<String, dynamic>? extracted = _extractStringMap(map.remove(key));
    if (extracted != null) {
      merged ??= <String, dynamic>{};
      _mergeCaseInsensitiveEntries(merged, extracted);
    }
  }
  return merged;
}

Map<String, dynamic>? _extractStringMap(Object? raw) {
  if (raw is! Map<dynamic, dynamic>) {
    return null;
  }
  return <String, dynamic>{
    for (final MapEntry<dynamic, dynamic> entry in raw.entries)
      entry.key.toString(): entry.value,
  };
}
