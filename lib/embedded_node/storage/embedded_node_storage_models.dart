part of '../embedded_node_storage.dart';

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

/// Snapshot of standalone `znnd` configuration settings detected inside
/// `<defaultDataDir>/config.json` and whether the user has approved Syrius
/// modifying that shared configuration file.
final class EmbeddedNodeExternalConfigInfo extends Equatable {
  /// Creates an [EmbeddedNodeExternalConfigInfo].
  const EmbeddedNodeExternalConfigInfo({
    this.configExists = false,
    this.hasBackup = false,
    this.hasProducerSection = false,
    this.customDataPath,
    this.customWalletPath,
    this.isSyriusManaged = false,
    this.modificationApproved = false,
  });

  /// Whether `<defaultDataDir>/config.json` currently exists on disk.
  final bool configExists;

  /// Whether a one-time backup exists at `<defaultDataDir>/config.json.syrius-backup`.
  final bool hasBackup;

  /// Whether `config.json` contains a non-empty `Producer` section.
  final bool hasProducerSection;

  /// Non-default, non-Syrius-managed `DataPath` detected in `config.json` (or
  /// recorded as the pre-Syrius original in `.syrius-config-state.json`).
  final String? customDataPath;

  /// Non-default `WalletPath` detected in `config.json` (or recorded as the
  /// pre-Syrius original in `.syrius-config-state.json`).
  final String? customWalletPath;

  /// Whether `config.json` currently holds Syrius-managed overrides tracked via
  /// `.syrius-config-state.json` or a legacy `<rootDir>/chains/chain-<digits>`
  /// `DataPath`.
  final bool isSyriusManaged;

  /// Whether the user has explicitly approved modifying this standalone
  /// `config.json` fingerprint.
  final bool modificationApproved;

  /// Whether standalone `znnd` settings (`Producer`, custom `DataPath`, or
  /// custom `WalletPath`) were detected.
  bool get hasStandaloneConfig =>
      hasProducerSection ||
      (customDataPath != null && customDataPath!.isNotEmpty) ||
      (customWalletPath != null && customWalletPath!.isNotEmpty);

  /// Whether Syrius must obtain explicit user confirmation before rewriting
  /// `config.json`.
  bool get requiresConfirmationBeforeRewrite =>
      hasStandaloneConfig && !modificationApproved;

  /// Stable fingerprint of the detected standalone settings used to key
  /// user approval in preferences.
  String get fingerprint =>
      '${hasProducerSection ? '1' : '0'}|'
      '${customDataPath?.length ?? -1}:${customDataPath ?? ''}|'
      '${customWalletPath?.length ?? -1}:${customWalletPath ?? ''}';

  @override
  List<Object?> get props => <Object?>[
    configExists,
    hasBackup,
    hasProducerSection,
    customDataPath,
    customWalletPath,
    isSyriusManaged,
    modificationApproved,
  ];
}

final class _SyriusConfigFieldState {
  const _SyriusConfigFieldState({
    required this.hadOriginal,
    this.originalKey,
    this.originalValue,
    this.writtenValue,
  });

  factory _SyriusConfigFieldState.fromJson(Map<String, dynamic> json) {
    return _SyriusConfigFieldState(
      hadOriginal: json['hadOriginal'] == true,
      originalKey: json['originalKey'] is String
          ? json['originalKey'] as String
          : null,
      originalValue: json['originalValue'],
      writtenValue: json['writtenValue'],
    );
  }

  final bool hadOriginal;
  final String? originalKey;
  final Object? originalValue;
  final Object? writtenValue;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hadOriginal': hadOriginal,
    if (originalKey != null) 'originalKey': originalKey,
    if (hadOriginal) 'originalValue': originalValue,
    'writtenValue': writtenValue,
  };
}

final class _SyriusConfigState {
  const _SyriusConfigState({
    required this.createdConfigFile,
    required this.netExistedOriginally,
    this.netOriginalKey,
    this.fields = const <String, _SyriusConfigFieldState>{},
    this.hasCommitted = true,
    this.pending,
  });

  factory _SyriusConfigState.fromJson(Map<String, dynamic> json) {
    final Map<String, _SyriusConfigFieldState> parsedFields =
        <String, _SyriusConfigFieldState>{};
    final Object? rawFields = json['fields'];
    if (rawFields is Map<dynamic, dynamic>) {
      for (final MapEntry<dynamic, dynamic> entry in rawFields.entries) {
        final String key = entry.key.toString();
        if (!_allowedManagedFieldKeys.contains(key)) {
          continue;
        }
        final Object? val = entry.value;
        if (val is Map<dynamic, dynamic>) {
          parsedFields[key] =
              _SyriusConfigFieldState.fromJson(<String, dynamic>{
                for (final MapEntry<dynamic, dynamic> item in val.entries)
                  item.key.toString(): item.value,
              });
        }
      }
    }
    _SyriusConfigState? parsedPending;
    final Object? rawPending = json['pending'];
    if (rawPending is Map<dynamic, dynamic>) {
      parsedPending = _SyriusConfigState.fromJson(<String, dynamic>{
        for (final MapEntry<dynamic, dynamic> item in rawPending.entries)
          item.key.toString(): item.value,
      });
    }
    return _SyriusConfigState(
      createdConfigFile: json['createdConfigFile'] == true,
      netExistedOriginally: json['netExistedOriginally'] == true,
      netOriginalKey: json['netOriginalKey'] is String
          ? json['netOriginalKey'] as String
          : null,
      fields: Map<String, _SyriusConfigFieldState>.unmodifiable(parsedFields),
      hasCommitted:
          json['hasCommitted'] is! bool || json['hasCommitted'] as bool,
      pending: parsedPending,
    );
  }

  static const Set<String> _allowedManagedFieldKeys = <String>{
    'DataPath',
    'WalletPath',
    'GenesisFile',
    'Net.Seeders',
  };

  final bool createdConfigFile;
  final bool netExistedOriginally;
  final String? netOriginalKey;
  final Map<String, _SyriusConfigFieldState> fields;
  final bool hasCommitted;
  final _SyriusConfigState? pending;

  _SyriusConfigState withoutPending() => _SyriusConfigState(
    createdConfigFile: createdConfigFile,
    netExistedOriginally: netExistedOriginally,
    netOriginalKey: netOriginalKey,
    fields: fields,
    hasCommitted: hasCommitted,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 2,
    'hasCommitted': hasCommitted,
    'createdConfigFile': createdConfigFile,
    'netExistedOriginally': netExistedOriginally,
    if (netOriginalKey != null) 'netOriginalKey': netOriginalKey,
    'fields': <String, dynamic>{
      for (final MapEntry<String, _SyriusConfigFieldState> entry
          in fields.entries)
        if (_allowedManagedFieldKeys.contains(entry.key))
          entry.key: entry.value.toJson(),
    },
    if (pending != null) 'pending': pending!.withoutPending().toJson(),
  };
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
    this.externalConfig = const EmbeddedNodeExternalConfigInfo(),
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

  /// Standalone `znnd` configuration detection & approval snapshot for
  /// `<defaultDataDir>/config.json`.
  final EmbeddedNodeExternalConfigInfo externalConfig;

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
    externalConfig,
  ];
}
