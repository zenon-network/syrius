part of '../embedded_node_storage.dart';

Map<int, EmbeddedNodeChainConfig> _loadChainConfigs({
  SharedPrefsService? prefs,
}) {
  final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
  if (resolvedPrefs == null) {
    return const <int, EmbeddedNodeChainConfig>{};
  }
  final Object? raw = resolvedPrefs.get(kEmbeddedNodeChainConfigsKey);
  if (raw == null) {
    return const <int, EmbeddedNodeChainConfig>{};
  }
  Object? decoded = raw;
  if (raw is String) {
    if (raw.trim().isEmpty) {
      return const <int, EmbeddedNodeChainConfig>{};
    }
    try {
      decoded = json.decode(raw);
    } on Object catch (error, stackTrace) {
      _embeddedNodeStorageLogger.log(
        Level.WARNING,
        'loadChainConfigs: failed to decode persisted configs',
        error,
        stackTrace,
      );
      return const <int, EmbeddedNodeChainConfig>{};
    }
  }
  if (decoded is! Map<dynamic, dynamic>) {
    return const <int, EmbeddedNodeChainConfig>{};
  }
  final Map<int, EmbeddedNodeChainConfig> result =
      <int, EmbeddedNodeChainConfig>{};
  for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
    final int? chainId = int.tryParse(entry.key.toString());
    if (chainId == null || chainId <= 0) {
      continue;
    }
    final Object? value = entry.value;
    if (value is Map<dynamic, dynamic>) {
      final Map<String, dynamic> stringKeyed = <String, dynamic>{
        for (final MapEntry<dynamic, dynamic> item in value.entries)
          item.key.toString(): item.value,
      };
      final EmbeddedNodeChainConfig parsed = EmbeddedNodeChainConfig.fromJson(
        stringKeyed,
      );
      if (!parsed.isEmpty) {
        result[chainId] = parsed;
      }
    }
  }
  return Map<int, EmbeddedNodeChainConfig>.unmodifiable(result);
}

EmbeddedNodeChainConfig _getChainConfig(
  int chainId, {
  SharedPrefsService? prefs,
}) {
  _requireValidChainId(chainId);
  return _loadChainConfigs(prefs: prefs)[chainId] ??
      const EmbeddedNodeChainConfig();
}

Future<EmbeddedNodeChainConfig> _saveChainConfig(
  int chainId,
  EmbeddedNodeChainConfig config, {
  SharedPrefsService? prefs,
  Directory? rootDir,
  bool validateGenesis = true,
}) async {
  _requireValidChainId(chainId);
  final SharedPrefsService resolvedPrefs = prefs ?? sharedPrefsService!;
  final String? trimmedGenesis =
      config.genesisFilePath != null &&
          config.genesisFilePath!.trim().isNotEmpty
      ? config.genesisFilePath!.trim()
      : null;
  if (validateGenesis && trimmedGenesis != null) {
    _validateGenesisFile(
      trimmedGenesis,
      expectedChainId: chainId,
      rootDir: rootDir,
    );
  }
  final List<String> validatedSeeders = _parseAndValidateSeeders(
    config.seeders,
  );
  final EmbeddedNodeChainConfig normalized = EmbeddedNodeChainConfig(
    genesisFilePath: trimmedGenesis,
    seeders: validatedSeeders,
  );

  final Map<int, EmbeddedNodeChainConfig> updated =
      Map<int, EmbeddedNodeChainConfig>.of(
        _loadChainConfigs(prefs: resolvedPrefs),
      );
  if (normalized.isEmpty) {
    updated.remove(chainId);
  } else {
    updated[chainId] = normalized;
  }
  final Map<String, dynamic> encodedMap = <String, dynamic>{
    for (final MapEntry<int, EmbeddedNodeChainConfig> entry in updated.entries)
      entry.key.toString(): entry.value.toJson(),
  };
  await resolvedPrefs.put(
    kEmbeddedNodeChainConfigsKey,
    json.encode(encodedMap),
  );
  return normalized;
}

({String? path, bool isAutoDetected}) _resolveGenesisFilePath(
  int chainId, {
  EmbeddedNodeChainConfig? config,
  SharedPrefsService? prefs,
  Directory? rootDir,
}) {
  _requireValidChainId(chainId);
  final EmbeddedNodeChainConfig effectiveConfig =
      config ?? _getChainConfig(chainId, prefs: prefs);
  final String? configuredPath = effectiveConfig.genesisFilePath?.trim();
  if (configuredPath != null && configuredPath.isNotEmpty) {
    return (path: configuredPath, isAutoDetected: false);
  }
  if (chainId != kChainIdDefaultValue) {
    final String candidate = EmbeddedNodeStorage.defaultGenesisPathForChainId(
      chainId,
      rootDir: rootDir,
    );
    if (FileSystemEntity.typeSync(candidate, followLinks: false) ==
        FileSystemEntityType.file) {
      return (path: candidate, isAutoDetected: true);
    }
  }
  return (path: null, isAutoDetected: false);
}

EmbeddedNodeChainStatus _inspectChainStatus(
  int chainId, {
  SharedPrefsService? prefs,
  Directory? rootDir,
  Directory? walletDir,
}) {
  _requireValidChainId(chainId);
  final String dataPath = EmbeddedNodeStorage.dataPathForChainId(
    chainId,
    rootDir: rootDir,
  );
  final EmbeddedNodeChainConfig config = _getChainConfig(chainId, prefs: prefs);
  final ({String? path, bool isAutoDetected}) resolvedGenesis =
      _resolveGenesisFilePath(
        chainId,
        config: config,
        prefs: prefs,
        rootDir: rootDir,
      );

  LocalizedSyriusException? configError;
  try {
    if (chainId != kChainIdDefaultValue) {
      if (resolvedGenesis.path == null) {
        throw EmbeddedNodeGenesisRequiredException(
          chainId: chainId,
          defaultGenesisPath: EmbeddedNodeStorage.defaultGenesisPathForChainId(
            chainId,
            rootDir: rootDir,
          ),
        );
      }
      _validateGenesisFile(
        resolvedGenesis.path!,
        expectedChainId: chainId,
        rootDir: rootDir,
      );
    } else if (resolvedGenesis.path != null) {
      _validateGenesisFile(
        resolvedGenesis.path!,
        expectedChainId: kChainIdDefaultValue,
        rootDir: rootDir,
      );
    }
    _parseAndValidateSeeders(config.seeders);
  } on LocalizedSyriusException catch (error) {
    configError = error;
  }

  final EmbeddedNodeExternalConfigInfo externalConfig = _inspectExternalConfig(
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );

  return EmbeddedNodeChainStatus(
    chainId: chainId,
    dataPath: dataPath,
    config: config,
    effectiveGenesisFilePath: resolvedGenesis.path,
    isGenesisAutoDetected: resolvedGenesis.isAutoDetected,
    configError: configError,
    externalConfig: externalConfig,
  );
}

Future<File> _prepareConfigForChain(
  int chainId, {
  SharedPrefsService? prefs,
  Directory? rootDir,
  Directory? walletDir,
  EmbeddedNodeChainConfig? configOverride,
  bool? allowModifyExternalConfig,
  void Function()? onBeforeWriteConfig,
  void Function()? onAfterWriteConfig,
}) async {
  _requireValidChainId(chainId);
  final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
  final String rootPath = path.normalize(rootDirectory.absolute.path);
  final String chainDataPath = EmbeddedNodeStorage.dataPathForChainId(
    chainId,
    rootDir: rootDirectory,
  );
  final String walletPath = EmbeddedNodeStorage.walletPathForRoot(
    rootDir: rootDir,
    walletDir: walletDir,
  );
  final EmbeddedNodeChainConfig chainConfig =
      configOverride ?? _getChainConfig(chainId, prefs: prefs);
  final List<String> validatedSeeders = _parseAndValidateSeeders(
    chainConfig.seeders,
  );

  final String effectiveGenesisFile;
  if (chainId != kChainIdDefaultValue) {
    final ({String? path, bool isAutoDetected}) resolvedGenesis =
        _resolveGenesisFilePath(
          chainId,
          config: chainConfig,
          prefs: prefs,
          rootDir: rootDirectory,
        );
    if (resolvedGenesis.path == null) {
      throw EmbeddedNodeGenesisRequiredException(
        chainId: chainId,
        defaultGenesisPath: EmbeddedNodeStorage.defaultGenesisPathForChainId(
          chainId,
          rootDir: rootDirectory,
        ),
      );
    }
    final String resolvedGenesisPath = _resolveGenesisFilePathForValidation(
      resolvedGenesis.path!,
    );
    _validateGenesisFile(
      resolvedGenesisPath,
      expectedChainId: chainId,
      rootDir: rootDirectory,
    );
    effectiveGenesisFile = resolvedGenesisPath;
  } else if (chainConfig.genesisFilePath != null &&
      chainConfig.genesisFilePath!.trim().isNotEmpty) {
    final String resolvedOverridePath = _resolveGenesisFilePathForValidation(
      chainConfig.genesisFilePath!,
    );
    _validateGenesisFile(
      resolvedOverridePath,
      expectedChainId: kChainIdDefaultValue,
      rootDir: rootDirectory,
    );
    effectiveGenesisFile = resolvedOverridePath;
  } else {
    effectiveGenesisFile = '';
  }

  if (chainId != kChainIdDefaultValue) {
    _requireRegularDirectoryOrMissing(
      path.join(rootDirectory.absolute.path, 'chains'),
    );
  }
  _requireRegularDirectoryOrMissing(chainDataPath);

  final String configPath = EmbeddedNodeStorage.configPathForRoot(
    rootDir: rootDirectory,
  );
  final String backupPath = EmbeddedNodeStorage.configBackupPathForRoot(
    rootDir: rootDirectory,
  );
  final String statePath = EmbeddedNodeStorage.configStatePathForRoot(
    rootDir: rootDirectory,
  );

  _rejectSymlinkAtPath(configPath);
  _rejectSymlinkAtPath(backupPath);
  _rejectSymlinkAtPath(statePath);

  final bool isDefaultChainOne =
      chainId == kChainIdDefaultValue &&
      effectiveGenesisFile.isEmpty &&
      validatedSeeders.isEmpty;

  final FileSystemEntityType configType = FileSystemEntity.typeSync(
    configPath,
    followLinks: false,
  );
  final bool configExistedBefore = configType != FileSystemEntityType.notFound;

  if (isDefaultChainOne && !configExistedBefore) {
    await rootDirectory.create(recursive: true);
    _deleteFileIfExists(statePath);
    return File(configPath);
  }

  final Map<String, dynamic> configMap = _readExistingConfigMap(configPath);
  final _SyriusConfigState? rawSavedState = _readConfigStateStrict(statePath);
  final ({_SyriusConfigState? state, bool isConflict}) resolvedState =
      rawSavedState != null
      ? _resolveConfigState(rawSavedState, configMap)
      : (state: null, isConflict: false);
  if (resolvedState.isConflict) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeConfigStateConflict,
      arguments: <String, Object>{'path': configPath},
    );
  }
  final _SyriusConfigState? savedState = resolvedState.state;

  final ({bool found, String? key, Object? value}) currentDataPathEntry =
      _lookupCaseInsensitiveEntry(configMap, 'DataPath');
  final bool hasLegacyManagedDataPath =
      savedState == null &&
      currentDataPathEntry.found &&
      currentDataPathEntry.value is String &&
      _isManagedChainDataPath(
        currentDataPathEntry.value! as String,
        rootPath: rootPath,
      );

  // Case A: Default Chain 1 with no Syrius overrides and no Syrius-written
  // keys to restore -> leave config.json completely untouched!
  if (isDefaultChainOne && savedState == null && !hasLegacyManagedDataPath) {
    await rootDirectory.create(recursive: true);
    if (rawSavedState != null) {
      _deleteFileIfExists(statePath);
    }
    return File(configPath);
  }

  void requireExternalConfigApproved() {
    final EmbeddedNodeExternalConfigInfo externalConfig =
        _inspectExternalConfig(
          prefs: prefs,
          rootDir: rootDirectory,
          walletDir: walletDir,
        );
    final bool isAllowed =
        allowModifyExternalConfig ?? externalConfig.modificationApproved;
    if (externalConfig.hasStandaloneConfig && !isAllowed) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeExternalConfigProtected,
        arguments: <String, Object>{'path': configPath},
      );
    }
  }

  final int? existingConfigMode =
      configExistedBefore && (Platform.isMacOS || Platform.isLinux)
      ? File(configPath).statSync().mode & _PosixFileBindings.permissionMask
      : null;
  final List<int>? originalConfigBytes = configExistedBefore
      ? File(configPath).readAsBytesSync()
      : null;

  Future<void> ensureOneTimeBackup() async {
    _rejectSymlinkAtPath(backupPath);
    if (originalConfigBytes == null) {
      return;
    }
    if (FileSystemEntity.typeSync(backupPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return;
    }
    await _writeBytesAtomically(backupPath, originalConfigBytes);
  }

  // Case B: Returning to default Chain 1 with no Syrius overrides when
  // Syrius previously wrote tracked keys (or legacy managed DataPath).
  if (isDefaultChainOne) {
    await rootDirectory.create(recursive: true);

    if (savedState != null) {
      final Map<String, dynamic> restoredMap = _deepCopyStringMap(configMap);
      bool anyKeyChanged = false;

      for (final String canonicalKey in const <String>[
        'DataPath',
        'WalletPath',
        'GenesisFile',
      ]) {
        final _SyriusConfigFieldState? fieldState =
            savedState.fields[canonicalKey];
        if (fieldState == null) {
          continue;
        }
        if (_restoreTrackedTopLevelField(
          restoredMap,
          canonicalKey: canonicalKey,
          fieldState: fieldState,
        )) {
          anyKeyChanged = true;
        }
      }

      final _SyriusConfigFieldState? seedersState =
          savedState.fields['Net.Seeders'];
      if (seedersState != null &&
          _restoreTrackedNetSeeders(
            restoredMap,
            fieldState: seedersState,
            netExistedOriginally: savedState.netExistedOriginally,
            netOriginalKey: savedState.netOriginalKey,
          )) {
        anyKeyChanged = true;
      }

      if (savedState.createdConfigFile && restoredMap.isEmpty) {
        _deleteFileIfExists(configPath);
        _deleteFileIfExists(statePath);
        return File(configPath);
      }

      if (!anyKeyChanged) {
        _deleteFileIfExists(statePath);
        return File(configPath);
      }

      requireExternalConfigApproved();
      await ensureOneTimeBackup();
      final String encoded =
          '${const JsonEncoder.withIndent('  ').convert(restoredMap)}\n';
      onBeforeWriteConfig?.call();
      final File written = await _writeBytesAtomically(
        configPath,
        utf8.encode(encoded),
        preserveModeFromExisting: existingConfigMode,
      );
      _deleteFileIfExists(statePath);
      return written;
    }

    // Legacy fallback: `.syrius-config-state.json` absent, but `DataPath`
    // points into `<rootDir>/chains/chain-<digits>`.
    requireExternalConfigApproved();
    await ensureOneTimeBackup();

    final Map<String, dynamic> cleanedMap = _deepCopyStringMap(configMap);
    _removeCaseInsensitiveKeys(cleanedMap, 'DataPath');
    _removeCaseInsensitiveKeys(cleanedMap, 'GenesisFile');
    final Map<String, dynamic>? existingNet =
        _extractAndRemoveCaseInsensitiveMap(cleanedMap, 'Net');
    if (existingNet != null) {
      _removeCaseInsensitiveKeys(existingNet, 'Seeders');
      if (existingNet.isNotEmpty) {
        cleanedMap['Net'] = existingNet;
      }
    }

    final String encoded =
        '${const JsonEncoder.withIndent('  ').convert(cleanedMap)}\n';
    onBeforeWriteConfig?.call();
    return await _writeBytesAtomically(
      configPath,
      utf8.encode(encoded),
      preserveModeFromExisting: existingConfigMode,
    );
  }

  // Case C: Syrius needs to write `config.json` (non-mainnet chain OR Chain 1
  // with explicit genesis/seeders overrides).
  requireExternalConfigApproved();

  await rootDirectory.create(recursive: true);
  await Directory(chainDataPath).create(recursive: true);

  final Map<String, dynamic> updatedMap = _deepCopyStringMap(configMap);
  final Map<String, _SyriusConfigFieldState> nextFields =
      <String, _SyriusConfigFieldState>{};

  bool nextNetExistedOriginally = savedState?.netExistedOriginally ?? false;
  String? nextNetOriginalKey = savedState?.netOriginalKey;

  void writeAndTrackTopLevelField(String canonicalKey, Object newValue) {
    final ({bool found, String? key, Object? value}) current =
        _lookupCaseInsensitiveEntry(updatedMap, canonicalKey);
    final _SyriusConfigFieldState? previousState =
        savedState?.fields[canonicalKey];
    final bool stillMatchesPreviousWrite =
        previousState != null &&
        current.found &&
        _jsonValuesEqual(current.value, previousState.writtenValue);
    final bool treatCurrentAsLegacySyriusOverride =
        hasLegacyManagedDataPath &&
        (canonicalKey == 'DataPath' ||
            canonicalKey == 'GenesisFile' ||
            (canonicalKey == 'WalletPath' &&
                _extractCustomWalletPath(
                      current.value,
                      defaultWalletPath: walletPath,
                    ) ==
                    null));

    nextFields[canonicalKey] = stillMatchesPreviousWrite
        ? _SyriusConfigFieldState(
            hadOriginal: previousState.hadOriginal,
            originalKey: previousState.originalKey,
            originalValue: _deepCopyJsonValue(previousState.originalValue),
            writtenValue: _deepCopyJsonValue(newValue),
          )
        : treatCurrentAsLegacySyriusOverride
        ? _SyriusConfigFieldState(
            hadOriginal: false,
            writtenValue: _deepCopyJsonValue(newValue),
          )
        : _SyriusConfigFieldState(
            hadOriginal: current.found,
            originalKey: current.key,
            originalValue: _deepCopyJsonValue(current.value),
            writtenValue: _deepCopyJsonValue(newValue),
          );

    _removeCaseInsensitiveKeys(updatedMap, canonicalKey);
    updatedMap[canonicalKey] = _deepCopyJsonValue(newValue);
  }

  void writeAndTrackNetSeeders(List<String> newSeeders) {
    final ({bool found, String? lastKey, Map<String, dynamic>? merged})
    currentNetInfo = _inspectCaseInsensitiveMap(updatedMap, 'Net');
    final ({bool found, String? key, Object? value}) currentSeeders =
        currentNetInfo.merged != null
        ? _lookupCaseInsensitiveEntry(currentNetInfo.merged!, 'Seeders')
        : (found: false, key: null, value: null);

    final _SyriusConfigFieldState? previousState =
        savedState?.fields['Net.Seeders'];
    if (previousState == null) {
      if (hasLegacyManagedDataPath) {
        final bool hasOtherNetFields =
            currentNetInfo.merged != null &&
            currentNetInfo.merged!.keys.any(
              (String key) => !_goEqualFoldAscii(key, 'Seeders'),
            );
        nextNetExistedOriginally = hasOtherNetFields;
        nextNetOriginalKey = hasOtherNetFields ? currentNetInfo.lastKey : null;
      } else {
        nextNetExistedOriginally = currentNetInfo.found;
        nextNetOriginalKey = currentNetInfo.lastKey;
      }
    }

    final bool stillMatchesPreviousWrite =
        previousState != null &&
        currentSeeders.found &&
        _jsonValuesEqual(currentSeeders.value, previousState.writtenValue);

    final List<String> seedersCopy = List<String>.of(newSeeders);
    nextFields['Net.Seeders'] = stillMatchesPreviousWrite
        ? _SyriusConfigFieldState(
            hadOriginal: previousState.hadOriginal,
            originalKey: previousState.originalKey,
            originalValue: _deepCopyJsonValue(previousState.originalValue),
            writtenValue: List<String>.of(seedersCopy),
          )
        : hasLegacyManagedDataPath
        ? _SyriusConfigFieldState(
            hadOriginal: false,
            writtenValue: List<String>.of(seedersCopy),
          )
        : _SyriusConfigFieldState(
            hadOriginal: currentSeeders.found,
            originalKey: currentSeeders.key,
            originalValue: _deepCopyJsonValue(currentSeeders.value),
            writtenValue: List<String>.of(seedersCopy),
          );

    final Map<String, dynamic> updatedNet =
        _extractAndRemoveCaseInsensitiveMap(updatedMap, 'Net') ??
        <String, dynamic>{};
    _removeCaseInsensitiveKeys(updatedNet, 'Seeders');
    updatedNet['Seeders'] = seedersCopy;
    updatedMap['Net'] = updatedNet;
  }

  if (chainId != kChainIdDefaultValue) {
    writeAndTrackTopLevelField('DataPath', chainDataPath);
    writeAndTrackTopLevelField('WalletPath', walletPath);
    writeAndTrackTopLevelField('GenesisFile', effectiveGenesisFile);
    writeAndTrackNetSeeders(validatedSeeders);
  } else {
    // Chain 1 with explicit Syrius overrides: ONLY write overridden key(s)
    // and restore any previously Syrius-written keys no longer overridden.
    final _SyriusConfigFieldState? prevDataPath =
        savedState?.fields['DataPath'];
    if (prevDataPath != null) {
      _restoreTrackedTopLevelField(
        updatedMap,
        canonicalKey: 'DataPath',
        fieldState: prevDataPath,
      );
    } else if (hasLegacyManagedDataPath) {
      _removeCaseInsensitiveKeys(updatedMap, 'DataPath');
    }

    final _SyriusConfigFieldState? prevWalletPath =
        savedState?.fields['WalletPath'];
    if (prevWalletPath != null) {
      _restoreTrackedTopLevelField(
        updatedMap,
        canonicalKey: 'WalletPath',
        fieldState: prevWalletPath,
      );
    }

    if (effectiveGenesisFile.isNotEmpty) {
      writeAndTrackTopLevelField('GenesisFile', effectiveGenesisFile);
    } else {
      final _SyriusConfigFieldState? prevGenesis =
          savedState?.fields['GenesisFile'];
      if (prevGenesis != null) {
        _restoreTrackedTopLevelField(
          updatedMap,
          canonicalKey: 'GenesisFile',
          fieldState: prevGenesis,
        );
      } else if (hasLegacyManagedDataPath) {
        _removeCaseInsensitiveKeys(updatedMap, 'GenesisFile');
      }
    }

    if (validatedSeeders.isNotEmpty) {
      writeAndTrackNetSeeders(validatedSeeders);
    } else {
      final _SyriusConfigFieldState? prevSeeders =
          savedState?.fields['Net.Seeders'];
      if (prevSeeders != null) {
        _restoreTrackedNetSeeders(
          updatedMap,
          fieldState: prevSeeders,
          netExistedOriginally: savedState!.netExistedOriginally,
          netOriginalKey: savedState.netOriginalKey,
        );
      } else if (hasLegacyManagedDataPath) {
        final Map<String, dynamic>? existingNet =
            _extractAndRemoveCaseInsensitiveMap(updatedMap, 'Net');
        if (existingNet != null) {
          _removeCaseInsensitiveKeys(existingNet, 'Seeders');
          if (existingNet.isNotEmpty) {
            updatedMap['Net'] = existingNet;
          }
        }
      }
    }
  }

  final _SyriusConfigState nextState = _SyriusConfigState(
    createdConfigFile: savedState?.createdConfigFile ?? !configExistedBefore,
    netExistedOriginally: nextNetExistedOriginally,
    netOriginalKey: nextNetOriginalKey,
    fields: nextFields,
  );

  // Crash-safe 2-phase commit write order:
  // 1. One-time backup `config.json.syrius-backup` (mode 0600) if absent.
  // 2. Atomically stage `.syrius-config-state.json` (mode 0600) with BOTH the
  //    previously committed state (when present) and `pending` target values.
  // 3. Atomically write `config.json` preserving mode; roll back state file
  //    if step 3 throws.
  // 4. Atomically finalize `.syrius-config-state.json` promoting `pending` to
  //    committed. If a crash occurs between steps 2 & 3 or steps 3 & 4, the
  //    next read reconciles `committed` vs `pending` against `config.json`.
  await ensureOneTimeBackup();

  final List<int>? previousStateBytes =
      FileSystemEntity.typeSync(statePath, followLinks: false) ==
          FileSystemEntityType.file
      ? File(statePath).readAsBytesSync()
      : null;
  final _SyriusConfigState stagedState = savedState != null
      ? _SyriusConfigState(
          createdConfigFile: savedState.createdConfigFile,
          netExistedOriginally: savedState.netExistedOriginally,
          netOriginalKey: savedState.netOriginalKey,
          fields: savedState.fields,
          pending: nextState,
        )
      : _SyriusConfigState(
          createdConfigFile: !configExistedBefore,
          netExistedOriginally: false,
          hasCommitted: false,
          pending: nextState,
        );
  final String encodedStagedState =
      '${const JsonEncoder.withIndent('  ').convert(stagedState.toJson())}\n';
  await _writeBytesAtomically(statePath, utf8.encode(encodedStagedState));

  final String encodedConfig =
      '${const JsonEncoder.withIndent('  ').convert(updatedMap)}\n';
  final File writtenConfig;
  try {
    onBeforeWriteConfig?.call();
    writtenConfig = await _writeBytesAtomically(
      configPath,
      utf8.encode(encodedConfig),
      preserveModeFromExisting: existingConfigMode,
    );
  } on Object {
    try {
      if (previousStateBytes != null) {
        await _writeBytesAtomically(statePath, previousStateBytes);
      } else {
        _deleteFileIfExists(statePath);
      }
    } on Object catch (_) {}
    rethrow;
  }

  onAfterWriteConfig?.call();
  final String encodedFinalState =
      '${const JsonEncoder.withIndent('  ').convert(nextState.toJson())}\n';
  try {
    await _writeBytesAtomically(statePath, utf8.encode(encodedFinalState));
  } on Object catch (error, stackTrace) {
    _embeddedNodeStorageLogger.log(
      Level.WARNING,
      'prepareConfigForChain: failed to finalize '
      '${EmbeddedNodeStorage.configStateFileName} '
      '(recoverable from staged pending state on next read)',
      error,
      stackTrace,
    );
  }
  return writtenConfig;
}
