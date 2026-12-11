part of '../embedded_node_storage.dart';

final RegExp _seederUrlRegex = RegExp(
  r'^enode://([0-9a-fA-F]{128})@(\[[0-9a-fA-F:.]+\]|[0-9.]+):([0-9]{1,5})(?:\?discport=([0-9]{1,5}))?$',
);

bool _isValidSeederUrl(String raw) {
  final String trimmed = raw.trim();
  final RegExpMatch? match = _seederUrlRegex.firstMatch(trimmed);
  if (match == null) {
    return false;
  }
  final String host = match.group(2)!;
  final int? port = int.tryParse(match.group(3)!);
  if (port == null || port < 1 || port > 65535) {
    return false;
  }
  final String? discPortRaw = match.group(4);
  if (discPortRaw != null) {
    final int? discPort = int.tryParse(discPortRaw);
    if (discPort == null || discPort < 1 || discPort > 65535) {
      return false;
    }
  }
  if (host.startsWith('[') && host.endsWith(']')) {
    final String ipv6 = host.substring(1, host.length - 1);
    final InternetAddress? parsed = InternetAddress.tryParse(ipv6);
    return parsed != null && parsed.type == InternetAddressType.IPv6;
  }
  final InternetAddress? parsedIp = InternetAddress.tryParse(host);
  return parsedIp != null && parsedIp.type == InternetAddressType.IPv4;
}

List<String> _parseAndValidateSeeders(Iterable<String> rawSeeders) {
  final List<String> validated = <String>[];
  final Set<String> seen = <String>{};
  for (final String raw in rawSeeders) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    if (!_isValidSeederUrl(trimmed)) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeInvalidSeeder,
        arguments: <String, Object>{'seeder': trimmed},
      );
    }
    if (seen.add(trimmed)) {
      validated.add(trimmed);
    }
  }
  return List<String>.unmodifiable(validated);
}

/// Resolves [rawPath] before validation by rejecting symlinks/directories at
/// the target file itself and canonicalizing intermediate parent symlinks so
/// POSIX `link/../genesis.json` paths always validate and write the exact
/// same target file.
String _resolveGenesisFilePathForValidation(String rawPath) {
  final String trimmedPath = rawPath.trim();
  if (trimmedPath.isEmpty) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisNotFound,
      arguments: <String, Object>{'path': trimmedPath},
    );
  }

  final FileSystemEntityType entityType = FileSystemEntity.typeSync(
    trimmedPath,
    followLinks: false,
  );
  if (entityType == FileSystemEntityType.notFound) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisNotFound,
      arguments: <String, Object>{'path': trimmedPath},
    );
  }
  if (entityType != FileSystemEntityType.file) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisNotRegularFile,
      arguments: <String, Object>{'path': trimmedPath},
    );
  }

  final File file = File(trimmedPath);
  final String resolvedParent = file.parent.resolveSymbolicLinksSync();
  return path.normalize(path.join(resolvedParent, path.basename(trimmedPath)));
}

int _validateGenesisFile(
  String genesisFilePath, {
  required int expectedChainId,
  Directory? rootDir,
  String? chainDataPath,
}) {
  _requireValidChainId(expectedChainId);
  final String resolvedPath = _resolveGenesisFilePathForValidation(
    genesisFilePath,
  );

  _rejectGenesisInsideWipedSyncDirs(
    resolvedPath,
    expectedChainId: expectedChainId,
    rootDir: rootDir,
    chainDataPath: chainDataPath,
  );

  final File file = File(resolvedPath);
  final int byteLength = file.lengthSync();
  if (byteLength > EmbeddedNodeStorage.maxGenesisFileBytes) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisTooLarge,
      arguments: <String, Object>{
        'path': resolvedPath,
        'maxMb': EmbeddedNodeStorage.maxGenesisFileMegabytes,
      },
    );
  }

  final Object? decoded;
  try {
    decoded = json.decode(file.readAsStringSync());
  } on Object {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisInvalidJson,
      arguments: <String, Object>{'path': resolvedPath},
    );
  }

  if (decoded is! Map<String, dynamic>) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisInvalidJson,
      arguments: <String, Object>{'path': resolvedPath},
    );
  }

  int? parsedChainId;
  bool foundChainIdKey = false;
  for (final MapEntry<String, dynamic> entry in decoded.entries) {
    if (_goEqualFoldAscii(entry.key, 'chainIdentifier')) {
      foundChainIdKey = true;
      final Object? value = entry.value;
      if (value is! int || value <= 0) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeGenesisMissingChainId,
          arguments: <String, Object>{'path': resolvedPath},
        );
      }
      if (parsedChainId != null && parsedChainId != value) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeGenesisMissingChainId,
          arguments: <String, Object>{'path': resolvedPath},
        );
      }
      parsedChainId = value;
    }
  }

  if (!foundChainIdKey || parsedChainId == null) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisMissingChainId,
      arguments: <String, Object>{'path': resolvedPath},
    );
  }

  if (parsedChainId != expectedChainId) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisChainIdMismatch,
      arguments: <String, Object>{
        'actualChainId': parsedChainId,
        'expectedChainId': expectedChainId,
        'path': resolvedPath,
      },
    );
  }

  _validateGenesisConfig(decoded, filePath: resolvedPath);

  return parsedChainId;
}

void _rejectGenesisInsideWipedSyncDirs(
  String genesisPath, {
  required int expectedChainId,
  Directory? rootDir,
  String? chainDataPath,
}) {
  final String canonicalGenesis = _canonicalizePath(genesisPath);
  final Set<String> candidateBases = <String>{};
  final Set<String> candidateRoots = <String>{};

  if (chainDataPath != null && chainDataPath.trim().isNotEmpty) {
    final String normalizedChainData = path.normalize(
      File(chainDataPath.trim()).absolute.path,
    );
    candidateBases.add(normalizedChainData);
    if (rootDir == null) {
      if (expectedChainId != kChainIdDefaultValue &&
          path.equals(
            path.basename(normalizedChainData),
            'chain-$expectedChainId',
          ) &&
          path.equals(
            path.basename(path.dirname(normalizedChainData)),
            'chains',
          )) {
        candidateRoots.add(path.dirname(path.dirname(normalizedChainData)));
      } else if (expectedChainId == kChainIdDefaultValue) {
        candidateRoots.add(normalizedChainData);
      }
    }
  } else {
    candidateBases.add(
      EmbeddedNodeStorage.dataPathForChainId(expectedChainId, rootDir: rootDir),
    );
  }

  if (rootDir != null) {
    candidateRoots.add(_canonicalizePath(rootDir.absolute.path));
  } else if (candidateRoots.isEmpty) {
    candidateRoots.add(_canonicalizePath(znnDefaultPaths.main.absolute.path));
  }
  candidateBases.addAll(candidateRoots);

  for (final String baseDir in candidateBases) {
    for (final String wipeDir in EmbeddedNodeStorage.wipeableDirectories) {
      final String canonicalWipeDir = _canonicalizePath(
        path.join(baseDir, wipeDir),
      );
      if (path.isWithin(canonicalWipeDir, canonicalGenesis) ||
          path.equals(canonicalWipeDir, canonicalGenesis)) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
          arguments: <String, Object>{'path': genesisPath},
        );
      }
    }
  }

  for (final String rootPath in candidateRoots) {
    final String canonicalChainsDir = _canonicalizePath(
      path.join(rootPath, 'chains'),
    );
    if (!path.isWithin(canonicalChainsDir, canonicalGenesis)) {
      continue;
    }
    final List<String> relativeParts = path.split(
      path.relative(canonicalGenesis, from: canonicalChainsDir),
    );
    if (relativeParts.length < 2 ||
        !_managedChainDirRegex.hasMatch(relativeParts.first)) {
      continue;
    }
    final String firstSubdir = path.join(
      canonicalChainsDir,
      relativeParts[0],
      relativeParts[1],
    );
    for (final String wipeDir in EmbeddedNodeStorage.wipeableDirectories) {
      final String candidateWipeDir = path.join(
        canonicalChainsDir,
        relativeParts[0],
        wipeDir,
      );
      if (path.equals(firstSubdir, candidateWipeDir)) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
          arguments: <String, Object>{'path': genesisPath},
        );
      }
    }
  }
}

Never _throwInvalidGenesisConfig(String filePath, String reason) {
  throw LocalizedSyriusException(
    SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
    arguments: <String, Object>{'reason': reason, 'path': filePath},
  );
}

({bool found, Object? value}) _lookupJsonField(
  Map<String, dynamic> map,
  String key,
) {
  if (map.containsKey(key)) {
    return (found: true, value: map[key]);
  }
  bool found = false;
  Object? matchedValue;
  for (final MapEntry<String, dynamic> entry in map.entries) {
    if (_goEqualFoldAscii(entry.key, key)) {
      found = true;
      matchedValue = entry.value;
    }
  }
  return (found: found, value: matchedValue);
}

Map<String, dynamic> _requireJsonObjectField(
  Map<String, dynamic> parent,
  String key, {
  required String filePath,
  required String fieldLabel,
}) {
  final ({bool found, Object? value}) field = _lookupJsonField(parent, key);
  if (!field.found || field.value is! Map<String, dynamic>) {
    _throwInvalidGenesisConfig(filePath, '$fieldLabel must be a JSON object');
  }
  return field.value! as Map<String, dynamic>;
}

List<dynamic> _requireJsonListField(
  Map<String, dynamic> parent,
  String key, {
  required String filePath,
  required String fieldLabel,
}) {
  final ({bool found, Object? value}) field = _lookupJsonField(parent, key);
  if (!field.found || field.value is! List<dynamic>) {
    _throwInvalidGenesisConfig(filePath, '$fieldLabel must be a JSON array');
  }
  return field.value! as List<dynamic>;
}

Address _parseGenesisAddress(
  Object? raw, {
  required String filePath,
  required String fieldLabel,
}) {
  if (raw is! String || raw.trim().isEmpty) {
    _throwInvalidGenesisConfig(
      filePath,
      '$fieldLabel must be a valid Zenon address',
    );
  }
  try {
    final Address parsed = Address.parse(raw.trim());
    if (parsed.hrp != Address.prefix ||
        parsed.core == null ||
        parsed.core!.length != Address.coreSize) {
      _throwInvalidGenesisConfig(
        filePath,
        '$fieldLabel is not a valid Zenon address',
      );
    }
    return parsed;
  } on LocalizedSyriusException {
    rethrow;
  } on Object {
    _throwInvalidGenesisConfig(
      filePath,
      '$fieldLabel is not a valid Zenon address',
    );
  }
}

TokenStandard _parseGenesisTokenStandard(
  Object? raw, {
  required String filePath,
  required String fieldLabel,
}) {
  if (raw is! String || raw.trim().isEmpty) {
    _throwInvalidGenesisConfig(
      filePath,
      '$fieldLabel must be a valid token standard',
    );
  }
  try {
    return TokenStandard.parse(raw.trim());
  } on Object {
    _throwInvalidGenesisConfig(
      filePath,
      '$fieldLabel is not a valid token standard',
    );
  }
}

BigInt _parseUnquotedNonNegativeBigInt(
  Object? raw, {
  required String filePath,
  required String fieldLabel,
}) {
  if (raw is int) {
    if (raw < 0) {
      _throwInvalidGenesisConfig(filePath, '$fieldLabel must be non-negative');
    }
    return BigInt.from(raw);
  }
  _throwInvalidGenesisConfig(
    filePath,
    '$fieldLabel must be an unquoted non-negative integer',
  );
}

/// Validates the full native `go-zenon` `CheckGenesis` schema and balance
/// invariants so launching `libznn` cannot terminate the Flutter process via
/// `os.Exit(1)`.
void _validateGenesisConfig(
  Map<String, dynamic> decoded, {
  required String filePath,
}) {
  // 1. Required top-level sections and SporkAddress.
  final ({bool found, Object? value}) sporkField = _lookupJsonField(
    decoded,
    'SporkAddress',
  );
  if (!sporkField.found || sporkField.value == null) {
    _throwInvalidGenesisConfig(filePath, 'missing required SporkAddress');
  }
  _parseGenesisAddress(
    sporkField.value,
    filePath: filePath,
    fieldLabel: 'SporkAddress',
  );

  final Map<String, dynamic> genesisBlocksObj = _requireJsonObjectField(
    decoded,
    'GenesisBlocks',
    filePath: filePath,
    fieldLabel: 'GenesisBlocks',
  );
  final List<dynamic> blocksList = _requireJsonListField(
    genesisBlocksObj,
    'Blocks',
    filePath: filePath,
    fieldLabel: 'GenesisBlocks.Blocks',
  );

  final Map<String, dynamic> tokenConfigObj = _requireJsonObjectField(
    decoded,
    'TokenConfig',
    filePath: filePath,
    fieldLabel: 'TokenConfig',
  );
  final List<dynamic> tokensList = _requireJsonListField(
    tokenConfigObj,
    'Tokens',
    filePath: filePath,
    fieldLabel: 'TokenConfig.Tokens',
  );

  final Map<String, dynamic> pillarConfigObj = _requireJsonObjectField(
    decoded,
    'PillarConfig',
    filePath: filePath,
    fieldLabel: 'PillarConfig',
  );
  final List<dynamic> pillarsList = _requireJsonListField(
    pillarConfigObj,
    'Pillars',
    filePath: filePath,
    fieldLabel: 'PillarConfig.Pillars',
  );

  final Map<String, dynamic> plasmaConfigObj = _requireJsonObjectField(
    decoded,
    'PlasmaConfig',
    filePath: filePath,
    fieldLabel: 'PlasmaConfig',
  );
  final List<dynamic> fusionsList = _requireJsonListField(
    plasmaConfigObj,
    'Fusions',
    filePath: filePath,
    fieldLabel: 'PlasmaConfig.Fusions',
  );

  final Map<String, dynamic> swapConfigObj = _requireJsonObjectField(
    decoded,
    'SwapConfig',
    filePath: filePath,
    fieldLabel: 'SwapConfig',
  );
  final List<dynamic> swapEntriesList = _requireJsonListField(
    swapConfigObj,
    'Entries',
    filePath: filePath,
    fieldLabel: 'SwapConfig.Entries',
  );

  // 2. Parse & validate GenesisBlocks.Blocks.
  final Map<Address, Map<TokenStandard, BigInt>> blockBalancesByAddress =
      <Address, Map<TokenStandard, BigInt>>{};
  final Map<TokenStandard, BigInt> totalBalancesByToken =
      <TokenStandard, BigInt>{};

  for (int i = 0; i < blocksList.length; i++) {
    final Object? rawBlock = blocksList[i];
    if (rawBlock is! Map<String, dynamic>) {
      _throwInvalidGenesisConfig(
        filePath,
        'GenesisBlocks.Blocks[$i] must be a JSON object',
      );
    }
    final ({bool found, Object? value}) addrField = _lookupJsonField(
      rawBlock,
      'Address',
    );
    if (!addrField.found || addrField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'GenesisBlocks.Blocks[$i].Address is required',
      );
    }
    final Address blockAddress = _parseGenesisAddress(
      addrField.value,
      filePath: filePath,
      fieldLabel: 'GenesisBlocks.Blocks[$i].Address',
    );
    if (blockBalancesByAddress.containsKey(blockAddress)) {
      _throwInvalidGenesisConfig(
        filePath,
        'Duplicate address $blockAddress in GenesisBlocks.Blocks',
      );
    }

    final Map<TokenStandard, BigInt> balances = <TokenStandard, BigInt>{};
    final ({bool found, Object? value}) balanceListField = _lookupJsonField(
      rawBlock,
      'BalanceList',
    );
    if (balanceListField.found && balanceListField.value != null) {
      if (balanceListField.value is! Map<String, dynamic>) {
        _throwInvalidGenesisConfig(
          filePath,
          'GenesisBlocks.Blocks[$i].BalanceList must be a JSON object',
        );
      }
      final Map<String, dynamic> balanceMap =
          balanceListField.value! as Map<String, dynamic>;
      for (final MapEntry<String, dynamic> entry in balanceMap.entries) {
        final TokenStandard zts = _parseGenesisTokenStandard(
          entry.key,
          filePath: filePath,
          fieldLabel: 'GenesisBlocks.Blocks[$i].BalanceList key',
        );
        final BigInt amount = _parseUnquotedNonNegativeBigInt(
          entry.value,
          filePath: filePath,
          fieldLabel: 'GenesisBlocks.Blocks[$i].BalanceList[$zts]',
        );
        if (balances.containsKey(zts)) {
          _throwInvalidGenesisConfig(
            filePath,
            'Duplicate token $zts in GenesisBlocks.Blocks[$i].BalanceList',
          );
        }
        balances[zts] = amount;
        totalBalancesByToken[zts] =
            (totalBalancesByToken[zts] ?? BigInt.zero) + amount;
      }
    }
    blockBalancesByAddress[blockAddress] = balances;
  }

  // 3. Parse & validate TokenConfig.Tokens.
  final Map<TokenStandard, BigInt> declaredTokenSupplies =
      <TokenStandard, BigInt>{};
  for (int i = 0; i < tokensList.length; i++) {
    final Object? rawToken = tokensList[i];
    if (rawToken is! Map<String, dynamic>) {
      _throwInvalidGenesisConfig(
        filePath,
        'TokenConfig.Tokens[$i] must be a JSON object',
      );
    }
    final ({bool found, Object? value}) ztsField = _lookupJsonField(
      rawToken,
      'TokenStandard',
    );
    if (!ztsField.found || ztsField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'TokenConfig.Tokens[$i].TokenStandard is required',
      );
    }
    final TokenStandard zts = _parseGenesisTokenStandard(
      ztsField.value,
      filePath: filePath,
      fieldLabel: 'TokenConfig.Tokens[$i].TokenStandard',
    );
    if (declaredTokenSupplies.containsKey(zts)) {
      _throwInvalidGenesisConfig(
        filePath,
        'Duplicate token standard $zts in TokenConfig.Tokens',
      );
    }
    final ({bool found, Object? value}) supplyField = _lookupJsonField(
      rawToken,
      'TotalSupply',
    );
    if (!supplyField.found || supplyField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'TokenConfig.Tokens[$i].TotalSupply is required',
      );
    }
    final BigInt totalSupply = _parseUnquotedNonNegativeBigInt(
      supplyField.value,
      filePath: filePath,
      fieldLabel: 'TokenConfig.Tokens[$i].TotalSupply',
    );
    final ({bool found, Object? value}) maxSupplyField = _lookupJsonField(
      rawToken,
      'MaxSupply',
    );
    if (maxSupplyField.found && maxSupplyField.value != null) {
      _parseUnquotedNonNegativeBigInt(
        maxSupplyField.value,
        filePath: filePath,
        fieldLabel: 'TokenConfig.Tokens[$i].MaxSupply',
      );
    }
    declaredTokenSupplies[zts] = totalSupply;
  }

  // 4. Parse & validate PillarConfig.Pillars.
  BigInt totalPillarZnn = BigInt.zero;
  for (int i = 0; i < pillarsList.length; i++) {
    final Object? rawPillar = pillarsList[i];
    if (rawPillar is! Map<String, dynamic>) {
      _throwInvalidGenesisConfig(
        filePath,
        'PillarConfig.Pillars[$i] must be a JSON object',
      );
    }
    final ({bool found, Object? value}) amountField = _lookupJsonField(
      rawPillar,
      'Amount',
    );
    if (!amountField.found || amountField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'PillarConfig.Pillars[$i].Amount is required',
      );
    }
    totalPillarZnn += _parseUnquotedNonNegativeBigInt(
      amountField.value,
      filePath: filePath,
      fieldLabel: 'PillarConfig.Pillars[$i].Amount',
    );
  }

  // 5. Parse & validate PlasmaConfig.Fusions.
  BigInt totalFusionQsr = BigInt.zero;
  for (int i = 0; i < fusionsList.length; i++) {
    final Object? rawFusion = fusionsList[i];
    if (rawFusion is! Map<String, dynamic>) {
      _throwInvalidGenesisConfig(
        filePath,
        'PlasmaConfig.Fusions[$i] must be a JSON object',
      );
    }
    final ({bool found, Object? value}) amountField = _lookupJsonField(
      rawFusion,
      'Amount',
    );
    if (!amountField.found || amountField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'PlasmaConfig.Fusions[$i].Amount is required',
      );
    }
    totalFusionQsr += _parseUnquotedNonNegativeBigInt(
      amountField.value,
      filePath: filePath,
      fieldLabel: 'PlasmaConfig.Fusions[$i].Amount',
    );
  }

  // 6. Parse & validate SwapConfig.Entries.
  for (int i = 0; i < swapEntriesList.length; i++) {
    final Object? rawEntry = swapEntriesList[i];
    if (rawEntry is! Map<String, dynamic>) {
      _throwInvalidGenesisConfig(
        filePath,
        'SwapConfig.Entries[$i] must be a JSON object',
      );
    }
    final ({bool found, Object? value}) qsrField = _lookupJsonField(
      rawEntry,
      'Qsr',
    );
    if (!qsrField.found || qsrField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'SwapConfig.Entries[$i].Qsr is required',
      );
    }
    _parseUnquotedNonNegativeBigInt(
      qsrField.value,
      filePath: filePath,
      fieldLabel: 'SwapConfig.Entries[$i].Qsr',
    );
    final ({bool found, Object? value}) znnField = _lookupJsonField(
      rawEntry,
      'Znn',
    );
    if (!znnField.found || znnField.value == null) {
      _throwInvalidGenesisConfig(
        filePath,
        'SwapConfig.Entries[$i].Znn is required',
      );
    }
    _parseUnquotedNonNegativeBigInt(
      znnField.value,
      filePath: filePath,
      fieldLabel: 'SwapConfig.Entries[$i].Znn',
    );
  }

  // 7. CheckPlasmaInfo: PlasmaContract QSR balance == sum(Fusions.Amount)
  //    with no extra tokens.
  final Map<TokenStandard, BigInt> plasmaBalances =
      blockBalancesByAddress[plasmaAddress] ?? const <TokenStandard, BigInt>{};
  for (final TokenStandard zts in plasmaBalances.keys) {
    if (zts != qsrZts) {
      _throwInvalidGenesisConfig(
        filePath,
        'PlasmaContract must only hold QSR balance',
      );
    }
  }
  final BigInt plasmaQsrBalance = plasmaBalances[qsrZts] ?? BigInt.zero;
  if (plasmaQsrBalance != totalFusionQsr) {
    _throwInvalidGenesisConfig(
      filePath,
      'PlasmaContract QSR balance ($plasmaQsrBalance) does not match '
      'PlasmaConfig.Fusions sum ($totalFusionQsr)',
    );
  }

  // 8. CheckSwapAccount: SwapContract has ZNN == 0, QSR == 0, no extra
  //    tokens.
  final Map<TokenStandard, BigInt> swapBalances =
      blockBalancesByAddress[swapAddress] ?? const <TokenStandard, BigInt>{};
  for (final MapEntry<TokenStandard, BigInt> entry in swapBalances.entries) {
    if (entry.key != znnZts && entry.key != qsrZts) {
      _throwInvalidGenesisConfig(
        filePath,
        'SwapContract must not hold extra tokens',
      );
    }
    if (entry.value != BigInt.zero) {
      _throwInvalidGenesisConfig(
        filePath,
        'SwapContract genesis balances must be 0',
      );
    }
  }

  // 9. CheckPillarBalance: PillarContract ZNN balance == sum(Pillars.Amount)
  //    with no extra tokens.
  final Map<TokenStandard, BigInt> pillarBalances =
      blockBalancesByAddress[pillarAddress] ?? const <TokenStandard, BigInt>{};
  for (final TokenStandard zts in pillarBalances.keys) {
    if (zts != znnZts) {
      _throwInvalidGenesisConfig(
        filePath,
        'PillarContract must only hold ZNN balance',
      );
    }
  }
  final BigInt pillarZnnBalance = pillarBalances[znnZts] ?? BigInt.zero;
  if (pillarZnnBalance != totalPillarZnn) {
    _throwInvalidGenesisConfig(
      filePath,
      'PillarContract ZNN balance ($pillarZnnBalance) does not match '
      'PillarConfig.Pillars sum ($totalPillarZnn)',
    );
  }

  // 10. CheckTokenTotalSupply: every declared token appears in summed
  //     GenesisBlocks balances with TotalSupply == summedBalance, and no
  //     undeclared token appears in GenesisBlocks.
  final Map<TokenStandard, BigInt> remainingBalances =
      Map<TokenStandard, BigInt>.of(totalBalancesByToken);
  for (final MapEntry<TokenStandard, BigInt> entry
      in declaredTokenSupplies.entries) {
    final BigInt? summedBalance = remainingBalances.remove(entry.key);
    if (summedBalance == null || summedBalance != entry.value) {
      _throwInvalidGenesisConfig(
        filePath,
        'TokenConfig TotalSupply for ${entry.key} (${entry.value}) does not '
        'match GenesisBlocks balance (${summedBalance ?? 'missing'})',
      );
    }
  }
  if (remainingBalances.isNotEmpty) {
    _throwInvalidGenesisConfig(
      filePath,
      'GenesisBlocks contains undeclared token standard '
      '${remainingBalances.keys.first}',
    );
  }
}
