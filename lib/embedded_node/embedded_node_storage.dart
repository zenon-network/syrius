import 'dart:convert';
import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/localized_syrius_exception.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Exception thrown when a non-mainnet Chain ID has no configured or
/// auto-detected `genesis.json` file before launching the embedded node.
class EmbeddedNodeGenesisRequiredException extends LocalizedSyriusException {
  /// Creates an [EmbeddedNodeGenesisRequiredException] for [chainId] with
  /// the expected auto-detection path [defaultGenesisPath].
  EmbeddedNodeGenesisRequiredException({
    required this.chainId,
    required this.defaultGenesisPath,
  }) : super(
         SyriusErrorCode.embeddedNodeGenesisRequired,
         arguments: <String, Object>{
           'chainId': chainId,
           'path': defaultGenesisPath,
         },
       );

  /// Active non-mainnet chain identifier requiring a genesis file.
  final int chainId;

  /// Default path where `<chainDataDir>/genesis.json` would be auto-detected.
  final String defaultGenesisPath;
}

/// Persisted per-Chain-ID embedded node configuration (custom `genesis.json`
/// path and optional P2P seeder `enode://` URLs).
final class EmbeddedNodeChainConfig extends Equatable {
  /// Creates an [EmbeddedNodeChainConfig].
  const EmbeddedNodeChainConfig({
    this.genesisFilePath,
    this.seeders = const <String>[],
  });

  /// Deserializes an [EmbeddedNodeChainConfig] from a JSON map.
  factory EmbeddedNodeChainConfig.fromJson(Map<String, dynamic> json) {
    final Object? rawGenesis = json['genesisFilePath'];
    final String? genesisPath =
        rawGenesis is String && rawGenesis.trim().isNotEmpty
        ? rawGenesis.trim()
        : null;
    final List<String> parsedSeeders = <String>[];
    final Object? rawSeeders = json['seeders'];
    if (rawSeeders is List<dynamic>) {
      for (final Object? entry in rawSeeders) {
        if (entry is String && entry.trim().isNotEmpty) {
          parsedSeeders.add(entry.trim());
        }
      }
    }
    return EmbeddedNodeChainConfig(
      genesisFilePath: genesisPath,
      seeders: List<String>.unmodifiable(parsedSeeders),
    );
  }

  /// Optional explicit path to a `genesis.json` file for this chain.
  final String? genesisFilePath;

  /// Optional list of P2P seeder `enode://` URLs for this chain.
  final List<String> seeders;

  /// Whether neither a genesis file override nor custom seeders are configured.
  bool get isEmpty =>
      (genesisFilePath == null || genesisFilePath!.trim().isEmpty) &&
      seeders.isEmpty;

  /// Serializes this configuration to a JSON map.
  Map<String, dynamic> toJson() => <String, dynamic>{
    if (genesisFilePath != null && genesisFilePath!.trim().isNotEmpty)
      'genesisFilePath': genesisFilePath!.trim(),
    if (seeders.isNotEmpty) 'seeders': seeders,
  };

  /// Returns a copy with updated fields.
  EmbeddedNodeChainConfig copyWith({
    String? genesisFilePath,
    bool clearGenesisFilePath = false,
    List<String>? seeders,
  }) {
    return EmbeddedNodeChainConfig(
      genesisFilePath: clearGenesisFilePath
          ? null
          : (genesisFilePath ?? this.genesisFilePath),
      seeders: seeders ?? this.seeders,
    );
  }

  @override
  List<Object?> get props => <Object?>[genesisFilePath, seeders];
}

/// Snapshot of an embedded node chain's resolved data directory, saved config,
/// resolved genesis path, and pre-launch validation state.
final class EmbeddedNodeChainStatus extends Equatable {
  /// Creates an [EmbeddedNodeChainStatus].
  const EmbeddedNodeChainStatus({
    required this.chainId,
    required this.dataPath,
    this.config = const EmbeddedNodeChainConfig(),
    this.effectiveGenesisFilePath,
    this.isGenesisAutoDetected = false,
    this.configError,
  });

  /// Target chain identifier.
  final int chainId;

  /// Resolved embedded node data directory for [chainId].
  final String dataPath;

  /// Saved per-chain configuration for [chainId].
  final EmbeddedNodeChainConfig config;

  /// Effective `genesis.json` path (configured override or auto-detected
  /// `<chainDataDir>/genesis.json`), if present.
  final String? effectiveGenesisFilePath;

  /// Whether [effectiveGenesisFilePath] was auto-detected from
  /// `<chainDataDir>/genesis.json` rather than explicitly configured.
  final bool isGenesisAutoDetected;

  /// Pre-launch validation error preventing the embedded node from starting on
  /// [chainId], or `null` when ready to launch.
  final LocalizedSyriusException? configError;

  /// Whether the embedded node has a valid configuration to launch [chainId].
  bool get isReadyToLaunch => configError == null;

  @override
  List<Object?> get props => <Object?>[
    chainId,
    dataPath,
    config,
    effectiveGenesisFilePath,
    isGenesisAutoDetected,
    configError,
  ];
}

/// Manages per-Chain-ID embedded node data directories, `config.json`
/// preparation, pre-launch `genesis.json` validation, and allowlisted chain
/// data wiping.
class EmbeddedNodeStorage {
  EmbeddedNodeStorage._();

  static final Logger _logger = Logger('EmbeddedNodeStorage');

  /// Exact `go-zenon` chain sync subdirectories eligible for deletion during
  /// a wipe-and-resync operation.
  static const List<String> wipeableDirectories = <String>[
    'nom',
    'consensus',
    'network',
    'log',
  ];

  /// Exact `go-zenon` chain sync files eligible for deletion during a
  /// wipe-and-resync operation.
  static const List<String> wipeableFiles = <String>[
    'network-private-key',
    'LOCK',
  ];

  /// Maximum permitted size in megabytes for a custom `genesis.json` file.
  static const int maxGenesisFileMegabytes = 10;

  /// Maximum permitted size in bytes (10 MiB) for a custom `genesis.json` file.
  static const int maxGenesisFileBytes = maxGenesisFileMegabytes * 1024 * 1024;

  static final RegExp _seederUrlRegex = RegExp(
    r'^enode://([0-9a-fA-F]+)@(\[[0-9a-fA-F:]+\]|[a-zA-Z0-9.-]+):([0-9]{1,5})(?:\?discport=([0-9]{1,5}))?$',
  );

  static void _requireValidChainId(int chainId) {
    if (chainId <= 0) {
      throw ArgumentError.value(
        chainId,
        'chainId',
        'Chain ID must be greater than 0.',
      );
    }
  }

  /// Resolves the embedded node data directory for [chainId].
  ///
  /// Chain `1` ([kChainIdDefaultValue]) maps directly to [rootDir] (defaulting
  /// to `znnDefaultPaths.main`) for zero-migration backwards compatibility.
  /// Non-mainnet chains (`chainId != 1`) are isolated under
  /// `<rootDir>/chains/chain-<chainId>`.
  static String dataPathForChainId(int chainId, {Directory? rootDir}) {
    _requireValidChainId(chainId);
    final String rootPath = path.normalize(
      (rootDir ?? znnDefaultPaths.main).absolute.path,
    );
    if (chainId == kChainIdDefaultValue) {
      return rootPath;
    }
    return path.normalize(path.join(rootPath, 'chains', 'chain-$chainId'));
  }

  /// Returns the auto-detected `<chainDataDir>/genesis.json` path for
  /// [chainId].
  static String defaultGenesisPathForChainId(
    int chainId, {
    Directory? rootDir,
  }) =>
      path.join(dataPathForChainId(chainId, rootDir: rootDir), 'genesis.json');

  /// Returns the shared wallet directory path pinned in `config.json`.
  static String walletPathForRoot({Directory? rootDir, Directory? walletDir}) {
    if (walletDir != null) {
      return path.normalize(walletDir.absolute.path);
    }
    if (rootDir != null) {
      return path.normalize(path.join(rootDir.absolute.path, 'wallet'));
    }
    return path.normalize(znnDefaultPaths.wallet.absolute.path);
  }

  /// Returns `true` when [raw] is a syntactically valid `go-zenon` P2P seeder
  /// URL of the form `enode://<hex>@<host>:<port>` (with optional
  /// `?discport=<port>`).
  static bool isValidSeederUrl(String raw) {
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
      if (discPort == null || discPort < 0 || discPort > 65535) {
        return false;
      }
    }
    if (host.startsWith('[') && host.endsWith(']')) {
      final String ipv6 = host.substring(1, host.length - 1);
      final InternetAddress? parsed = InternetAddress.tryParse(ipv6);
      return parsed != null && parsed.type == InternetAddressType.IPv6;
    }
    if (host.startsWith('.') ||
        host.endsWith('.') ||
        host.contains('..') ||
        host.startsWith('-') ||
        host.endsWith('-')) {
      return false;
    }
    final InternetAddress? maybeIp = InternetAddress.tryParse(host);
    if (maybeIp != null) {
      return maybeIp.type == InternetAddressType.IPv4;
    }
    final List<String> labels = host.split('.');
    for (final String label in labels) {
      if (label.isEmpty ||
          label.startsWith('-') ||
          label.endsWith('-') ||
          label.length > 63) {
        return false;
      }
    }
    return true;
  }

  /// Trims, deduplicates, and validates every non-empty seeder URL in
  /// [rawSeeders], throwing a [LocalizedSyriusException] on the first invalid
  /// entry.
  static List<String> parseAndValidateSeeders(Iterable<String> rawSeeders) {
    final List<String> validated = <String>[];
    final Set<String> seen = <String>{};
    for (final String raw in rawSeeders) {
      final String trimmed = raw.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (!isValidSeederUrl(trimmed)) {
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

  /// Validates that [genesisFilePath] exists, is a regular file (never a
  /// symlink or directory), is at most [maxGenesisFileBytes], parses as a JSON
  /// object, and declares an integer `chainIdentifier` (matched
  /// case-insensitively) equal to [expectedChainId].
  ///
  /// Returns the validated chain identifier on success, or throws a
  /// [LocalizedSyriusException] describing the failure.
  static int validateGenesisFile(
    String genesisFilePath, {
    required int expectedChainId,
  }) {
    _requireValidChainId(expectedChainId);
    final String trimmedPath = genesisFilePath.trim();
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
    final int byteLength = file.lengthSync();
    if (byteLength > maxGenesisFileBytes) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisTooLarge,
        arguments: <String, Object>{
          'path': trimmedPath,
          'maxMb': maxGenesisFileMegabytes,
        },
      );
    }

    final Object? decoded;
    try {
      decoded = json.decode(file.readAsStringSync());
    } on Object {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisInvalidJson,
        arguments: <String, Object>{'path': trimmedPath},
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisInvalidJson,
        arguments: <String, Object>{'path': trimmedPath},
      );
    }

    int? parsedChainId;
    bool foundChainIdKey = false;
    for (final MapEntry<String, dynamic> entry in decoded.entries) {
      if (entry.key.toLowerCase() == 'chainidentifier') {
        foundChainIdKey = true;
        final Object? value = entry.value;
        if (value is! int || value <= 0) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeGenesisMissingChainId,
            arguments: <String, Object>{'path': trimmedPath},
          );
        }
        if (parsedChainId != null && parsedChainId != value) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeGenesisMissingChainId,
            arguments: <String, Object>{'path': trimmedPath},
          );
        }
        parsedChainId = value;
      }
    }

    if (!foundChainIdKey || parsedChainId == null) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisMissingChainId,
        arguments: <String, Object>{'path': trimmedPath},
      );
    }

    if (parsedChainId != expectedChainId) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisChainIdMismatch,
        arguments: <String, Object>{
          'actualChainId': parsedChainId,
          'expectedChainId': expectedChainId,
          'path': trimmedPath,
        },
      );
    }

    return parsedChainId;
  }

  /// Loads all saved per-Chain-ID embedded node configurations from [prefs].
  static Map<int, EmbeddedNodeChainConfig> loadChainConfigs({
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
        _logger.log(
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

  /// Returns the saved [EmbeddedNodeChainConfig] for [chainId], or an empty
  /// configuration when none is persisted.
  static EmbeddedNodeChainConfig getChainConfig(
    int chainId, {
    SharedPrefsService? prefs,
  }) {
    _requireValidChainId(chainId);
    return loadChainConfigs(prefs: prefs)[chainId] ??
        const EmbeddedNodeChainConfig();
  }

  /// Validates and persists [config] for [chainId] into [prefs].
  ///
  /// When [validateGenesis] is `true` and a non-empty `genesisFilePath` is
  /// supplied, the genesis file is validated against [chainId] before saving.
  /// All non-empty seeder URLs are always validated before saving.
  static Future<EmbeddedNodeChainConfig> saveChainConfig(
    int chainId,
    EmbeddedNodeChainConfig config, {
    SharedPrefsService? prefs,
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
      validateGenesisFile(trimmedGenesis, expectedChainId: chainId);
    }
    final List<String> validatedSeeders = parseAndValidateSeeders(
      config.seeders,
    );
    final EmbeddedNodeChainConfig normalized = EmbeddedNodeChainConfig(
      genesisFilePath: trimmedGenesis,
      seeders: validatedSeeders,
    );

    final Map<int, EmbeddedNodeChainConfig> updated =
        Map<int, EmbeddedNodeChainConfig>.of(
          loadChainConfigs(prefs: resolvedPrefs),
        );
    if (normalized.isEmpty) {
      updated.remove(chainId);
    } else {
      updated[chainId] = normalized;
    }
    final Map<String, dynamic> encodedMap = <String, dynamic>{
      for (final MapEntry<int, EmbeddedNodeChainConfig> entry
          in updated.entries)
        entry.key.toString(): entry.value.toJson(),
    };
    await resolvedPrefs.put(
      kEmbeddedNodeChainConfigsKey,
      json.encode(encodedMap),
    );
    return normalized;
  }

  /// Resolves the effective `genesis.json` path for [chainId].
  ///
  /// Uses the explicitly saved `genesisFilePath` first; for non-mainnet chains
  /// (`chainId != 1`) without an explicit path, auto-detects a regular file at
  /// `<chainDataDir>/genesis.json` if present.
  static ({String? path, bool isAutoDetected}) resolveGenesisFilePath(
    int chainId, {
    EmbeddedNodeChainConfig? config,
    SharedPrefsService? prefs,
    Directory? rootDir,
  }) {
    _requireValidChainId(chainId);
    final EmbeddedNodeChainConfig effectiveConfig =
        config ?? getChainConfig(chainId, prefs: prefs);
    final String? configuredPath = effectiveConfig.genesisFilePath?.trim();
    if (configuredPath != null && configuredPath.isNotEmpty) {
      return (path: configuredPath, isAutoDetected: false);
    }
    if (chainId != kChainIdDefaultValue) {
      final String candidate = defaultGenesisPathForChainId(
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

  /// Inspects storage paths, saved config, auto-detected genesis file, and
  /// pre-launch validation state for [chainId].
  static EmbeddedNodeChainStatus inspectChainStatus(
    int chainId, {
    SharedPrefsService? prefs,
    Directory? rootDir,
  }) {
    _requireValidChainId(chainId);
    final String dataPath = dataPathForChainId(chainId, rootDir: rootDir);
    final EmbeddedNodeChainConfig config = getChainConfig(
      chainId,
      prefs: prefs,
    );
    final ({String? path, bool isAutoDetected}) resolvedGenesis =
        resolveGenesisFilePath(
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
            defaultGenesisPath: defaultGenesisPathForChainId(
              chainId,
              rootDir: rootDir,
            ),
          );
        }
        validateGenesisFile(resolvedGenesis.path!, expectedChainId: chainId);
      } else if (resolvedGenesis.path != null) {
        validateGenesisFile(
          resolvedGenesis.path!,
          expectedChainId: kChainIdDefaultValue,
        );
      }
      parseAndValidateSeeders(config.seeders);
    } on LocalizedSyriusException catch (error) {
      configError = error;
    }

    return EmbeddedNodeChainStatus(
      chainId: chainId,
      dataPath: dataPath,
      config: config,
      effectiveGenesisFilePath: resolvedGenesis.path,
      isGenesisAutoDetected: resolvedGenesis.isAutoDetected,
      configError: configError,
    );
  }

  /// Prepares `<defaultDataDir>/config.json` atomically for [chainId] before
  /// launching `libznn`.
  ///
  /// - Preserves unrelated user keys (`Producer`, `RPC`, `LogLevel`, `Name`,
  ///   other `Net` settings).
  /// - Sets `DataPath` to [dataPathForChainId] and pins `WalletPath` to the
  ///   shared wallet directory.
  /// - For Chain `1`, resets `GenesisFile` to `""` (unless an explicit Chain 1
  ///   override is configured) and removes any non-mainnet `Net.Seeders`
  ///   override so `go-zenon` uses its built-in Alphanet genesis and seeders.
  /// - For non-mainnet chains (`chainId != 1`), validates the resolved
  ///   `genesis.json` against [chainId] before writing, sets `GenesisFile` to
  ///   its normalized absolute path, and sets `Net.Seeders` to the validated
  ///   custom seeders list (`[]` when none are configured so mainnet seeders
  ///   are not dialed).
  static Future<File> prepareConfigForChain(
    int chainId, {
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
    EmbeddedNodeChainConfig? configOverride,
  }) async {
    _requireValidChainId(chainId);
    final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
    final String chainDataPath = dataPathForChainId(
      chainId,
      rootDir: rootDirectory,
    );
    final String walletPath = walletPathForRoot(
      rootDir: rootDir,
      walletDir: walletDir,
    );
    final EmbeddedNodeChainConfig chainConfig =
        configOverride ?? getChainConfig(chainId, prefs: prefs);
    final List<String> validatedSeeders = parseAndValidateSeeders(
      chainConfig.seeders,
    );

    final String effectiveGenesisFile;
    if (chainId != kChainIdDefaultValue) {
      final ({String? path, bool isAutoDetected}) resolvedGenesis =
          resolveGenesisFilePath(
            chainId,
            config: chainConfig,
            prefs: prefs,
            rootDir: rootDirectory,
          );
      if (resolvedGenesis.path == null) {
        throw EmbeddedNodeGenesisRequiredException(
          chainId: chainId,
          defaultGenesisPath: defaultGenesisPathForChainId(
            chainId,
            rootDir: rootDirectory,
          ),
        );
      }
      validateGenesisFile(resolvedGenesis.path!, expectedChainId: chainId);
      effectiveGenesisFile = path.normalize(
        File(resolvedGenesis.path!).absolute.path,
      );
    } else if (chainConfig.genesisFilePath != null &&
        chainConfig.genesisFilePath!.trim().isNotEmpty) {
      final String overridePath = chainConfig.genesisFilePath!.trim();
      validateGenesisFile(overridePath, expectedChainId: kChainIdDefaultValue);
      effectiveGenesisFile = path.normalize(File(overridePath).absolute.path);
    } else {
      effectiveGenesisFile = '';
    }

    if (chainId != kChainIdDefaultValue) {
      _requireRegularDirectoryOrMissing(
        path.join(rootDirectory.absolute.path, 'chains'),
      );
    }
    _requireRegularDirectoryOrMissing(chainDataPath);

    await rootDirectory.create(recursive: true);
    await Directory(chainDataPath).create(recursive: true);

    final String configPath = path.join(
      rootDirectory.absolute.path,
      'config.json',
    );
    final Map<String, dynamic> configMap = _readExistingConfigMap(configPath);

    configMap['DataPath'] = chainDataPath;
    configMap['WalletPath'] = walletPath;
    configMap['GenesisFile'] = effectiveGenesisFile;

    final Map<String, dynamic>? existingNet = _extractStringMap(
      configMap['Net'],
    );
    if (chainId == kChainIdDefaultValue) {
      if (validatedSeeders.isNotEmpty) {
        final Map<String, dynamic> updatedNet =
            existingNet ?? <String, dynamic>{};
        updatedNet['Seeders'] = List<String>.of(validatedSeeders);
        configMap['Net'] = updatedNet;
      } else if (existingNet != null) {
        existingNet.remove('Seeders');
        if (existingNet.isEmpty) {
          configMap.remove('Net');
        } else {
          configMap['Net'] = existingNet;
        }
      }
    } else {
      final Map<String, dynamic> updatedNet =
          existingNet ?? <String, dynamic>{};
      updatedNet['Seeders'] = List<String>.of(validatedSeeders);
      configMap['Net'] = updatedNet;
    }

    final String tempPath = path.join(
      rootDirectory.absolute.path,
      '.config.json.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    final File tempFile = File(tempPath);
    final String encoded =
        '${const JsonEncoder.withIndent('  ').convert(configMap)}\n';
    try {
      await tempFile.writeAsString(encoded, flush: true);
      return await tempFile.rename(configPath);
    } on Object {
      try {
        if (tempFile.existsSync()) {
          await tempFile.delete();
        }
      } on Object catch (_) {}
      rethrow;
    }
  }

  /// Deletes ONLY the strict allowlist of `go-zenon` chain sync artifacts
  /// inside [dataPathForChainId] for [chainId]:
  /// - Directories: `nom`, `consensus`, `network`, `log`
  /// - Files: `network-private-key`, `LOCK`
  ///
  /// Never follows symlinks and never touches `wallet`, `cache`, `config.json`,
  /// `genesis.json`, `chains`, or any other user/application file.
  static Future<void> wipeChainData(
    int chainId, {
    Directory? rootDir,
    int maxLockRetries = 10,
    Duration lockRetryDelay = const Duration(milliseconds: 100),
  }) async {
    _requireValidChainId(chainId);
    final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
    if (chainId != kChainIdDefaultValue) {
      _requireRegularDirectoryOrMissing(
        path.join(rootDirectory.absolute.path, 'chains'),
      );
    }
    final String chainDirPath = dataPathForChainId(
      chainId,
      rootDir: rootDirectory,
    );
    final FileSystemEntityType chainDirType = FileSystemEntity.typeSync(
      chainDirPath,
      followLinks: false,
    );
    if (chainDirType == FileSystemEntityType.notFound) {
      return;
    }
    if (chainDirType != FileSystemEntityType.directory) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': chainDirPath},
      );
    }

    for (final String dirName in wipeableDirectories) {
      final String entryPath = path.join(chainDirPath, dirName);
      final FileSystemEntityType entryType = FileSystemEntity.typeSync(
        entryPath,
        followLinks: false,
      );
      if (entryType == FileSystemEntityType.notFound) {
        continue;
      }
      if (entryType != FileSystemEntityType.directory) {
        _logger.warning(
          'wipeChainData: skipping non-directory entry $entryPath ($entryType)',
        );
        continue;
      }
      await _retryOnLockError(
        () => _deleteDirectorySafely(Directory(entryPath)),
        maxRetries: maxLockRetries,
        delay: lockRetryDelay,
      );
    }

    for (final String fileName in wipeableFiles) {
      final String entryPath = path.join(chainDirPath, fileName);
      final FileSystemEntityType entryType = FileSystemEntity.typeSync(
        entryPath,
        followLinks: false,
      );
      if (entryType == FileSystemEntityType.notFound) {
        continue;
      }
      if (entryType != FileSystemEntityType.file) {
        _logger.warning(
          'wipeChainData: skipping non-regular file entry $entryPath '
          '($entryType)',
        );
        continue;
      }
      await _retryOnLockError(
        () => File(entryPath).delete(),
        maxRetries: maxLockRetries,
        delay: lockRetryDelay,
      );
    }
  }

  /// Calculates total bytes used by the allowlisted sync artifacts for
  /// [chainId], skipping symlinks and all non-allowlisted files/directories.
  static int calculateChainDataSizeBytes(int chainId, {Directory? rootDir}) {
    _requireValidChainId(chainId);
    final String chainDirPath = dataPathForChainId(chainId, rootDir: rootDir);
    if (FileSystemEntity.typeSync(chainDirPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      return 0;
    }
    int totalBytes = 0;
    for (final String dirName in wipeableDirectories) {
      final String entryPath = path.join(chainDirPath, dirName);
      if (FileSystemEntity.typeSync(entryPath, followLinks: false) ==
          FileSystemEntityType.directory) {
        totalBytes += _calculateDirectorySizeSafely(Directory(entryPath));
      }
    }
    for (final String fileName in wipeableFiles) {
      final String entryPath = path.join(chainDirPath, fileName);
      if (FileSystemEntity.typeSync(entryPath, followLinks: false) ==
          FileSystemEntityType.file) {
        totalBytes += File(entryPath).lengthSync();
      }
    }
    return totalBytes;
  }

  static void _requireRegularDirectoryOrMissing(String dirPath) {
    final FileSystemEntityType entityType = FileSystemEntity.typeSync(
      dirPath,
      followLinks: false,
    );
    if (entityType != FileSystemEntityType.notFound &&
        entityType != FileSystemEntityType.directory) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': dirPath},
      );
    }
  }

  static Map<String, dynamic> _readExistingConfigMap(String configPath) {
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

  static Map<String, dynamic>? _extractStringMap(Object? raw) {
    if (raw is! Map<dynamic, dynamic>) {
      return null;
    }
    return <String, dynamic>{
      for (final MapEntry<dynamic, dynamic> entry in raw.entries)
        entry.key.toString(): entry.value,
    };
  }

  static Future<void> _deleteDirectorySafely(Directory directory) async {
    final List<FileSystemEntity> children = directory.listSync(
      followLinks: false,
    );
    bool skippedSymlink = false;
    for (final FileSystemEntity child in children) {
      final FileSystemEntityType childType = FileSystemEntity.typeSync(
        child.path,
        followLinks: false,
      );
      if (childType == FileSystemEntityType.link) {
        skippedSymlink = true;
        _logger.warning(
          'wipeChainData: refusing to follow symlink inside allowlisted dir: '
          '${child.path}',
        );
        continue;
      }
      if (childType == FileSystemEntityType.directory) {
        await _deleteDirectorySafely(Directory(child.path));
      } else if (childType == FileSystemEntityType.file) {
        await File(child.path).delete();
      }
    }
    if (!skippedSymlink &&
        directory.existsSync() &&
        directory.listSync(followLinks: false).isEmpty) {
      await directory.delete();
    }
  }

  static int _calculateDirectorySizeSafely(Directory directory) {
    int total = 0;
    for (final FileSystemEntity child in directory.listSync(
      followLinks: false,
    )) {
      final FileSystemEntityType childType = FileSystemEntity.typeSync(
        child.path,
        followLinks: false,
      );
      if (childType == FileSystemEntityType.link) {
        continue;
      }
      if (childType == FileSystemEntityType.file) {
        total += File(child.path).lengthSync();
      } else if (childType == FileSystemEntityType.directory) {
        total += _calculateDirectorySizeSafely(Directory(child.path));
      }
    }
    return total;
  }

  static Future<void> _retryOnLockError(
    Future<void> Function() action, {
    required int maxRetries,
    required Duration delay,
  }) async {
    int attempt = 0;
    while (true) {
      try {
        await action();
        return;
      } on FileSystemException {
        if (attempt >= maxRetries) {
          rethrow;
        }
        attempt += 1;
        await Future<void>.delayed(delay);
      }
    }
  }
}
