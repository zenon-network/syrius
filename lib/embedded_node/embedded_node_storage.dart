import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/localized_syrius_exception.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

typedef _PosixOpenNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Int32, ffi.VarArgs<()>);
typedef _PosixOpenDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _PosixFlockNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _PosixFlockDart = int Function(int, int);
typedef _PosixCloseNative = ffi.Int32 Function(ffi.Int32);
typedef _PosixCloseDart = int Function(int);
typedef _PosixChmodMacNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Uint16);
typedef _PosixChmodLinuxNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Uint32);
typedef _PosixChmodDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _PosixErrnoLocationNative = ffi.Pointer<ffi.Int32> Function();
typedef _PosixErrnoLocationDart = ffi.Pointer<ffi.Int32> Function();

final class _PosixFileBindings {
  _PosixFileBindings._()
    : _open = _lib.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open'),
      _flock = _lib.lookupFunction<_PosixFlockNative, _PosixFlockDart>('flock'),
      _close = _lib.lookupFunction<_PosixCloseNative, _PosixCloseDart>('close'),
      _chmod = Platform.isMacOS
          ? _lib.lookupFunction<_PosixChmodMacNative, _PosixChmodDart>('chmod')
          : _lib.lookupFunction<_PosixChmodLinuxNative, _PosixChmodDart>(
              'chmod',
            ),
      _errnoLocation = _lib
          .lookupFunction<_PosixErrnoLocationNative, _PosixErrnoLocationDart>(
            Platform.isMacOS ? '__error' : '__errno_location',
          );

  static final ffi.DynamicLibrary _lib = ffi.DynamicLibrary.process();
  static final _PosixFileBindings instance = _PosixFileBindings._();

  static const int oRdonly = 0;
  static const int oRdwr = 2;
  static const int lockEx = 2;
  static const int lockNb = 4;
  static const int lockUn = 8;
  static const int enoent = 2;
  static const int eintr = 4;
  static const int mode0600 = 0x180;
  static const int permissionMask = 0x1FF;

  final _PosixOpenDart _open;
  final _PosixFlockDart _flock;
  final _PosixCloseDart _close;
  final _PosixChmodDart _chmod;
  final _PosixErrnoLocationDart _errnoLocation;

  int get errno => _errnoLocation().value;

  int open(ffi.Pointer<pkg_ffi.Utf8> cPath, int flags) => _open(cPath, flags);

  int flock(int fd, int operation) => _flock(fd, operation);

  int close(int fd) => _close(fd);

  int chmod(ffi.Pointer<pkg_ffi.Utf8> cPath, int mode) => _chmod(cPath, mode);
}

final class _ExclusiveFileLock {
  _ExclusiveFileLock._([this._posixFd = -1, this._raf]);

  int _posixFd;
  RandomAccessFile? _raf;

  void release() {
    final RandomAccessFile? raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        raf.unlockSync();
      } on Object catch (_) {}
      try {
        raf.closeSync();
      } on Object catch (_) {}
    }

    final int fd = _posixFd;
    _posixFd = -1;
    if (fd >= 0) {
      final _PosixFileBindings posix = _PosixFileBindings.instance;
      try {
        posix.flock(fd, _PosixFileBindings.lockUn);
      } on Object catch (_) {}
      try {
        posix.close(fd);
      } on Object catch (_) {}
    }
  }
}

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
  ///
  /// `<chainDataDir>/.lock` is intentionally excluded because it is held
  /// exclusively across the entire wipe (matching `go-zenon`, which leaves
  /// `.lock` in place on shutdown) so another process cannot acquire a fresh
  /// `.lock` inode mid-wipe.
  static const List<String> wipeableFiles = <String>[
    'network-private-key',
    'LOCK',
  ];

  static final RegExp _managedChainDirRegex = RegExp(
    r'^chain-[0-9]+$',
    caseSensitive: !(Platform.isWindows || Platform.isMacOS),
  );

  /// Maximum permitted size in megabytes for a custom `genesis.json` file.
  static const int maxGenesisFileMegabytes = 10;

  /// Maximum permitted size in bytes (10 MiB) for a custom `genesis.json` file.
  static const int maxGenesisFileBytes = maxGenesisFileMegabytes * 1024 * 1024;

  static final RegExp _seederUrlRegex = RegExp(
    r'^enode://([0-9a-fA-F]{128})@(\[[0-9a-fA-F:.]+\]|[0-9.]+):([0-9]{1,5})(?:\?discport=([0-9]{1,5}))?$',
  );

  /// Filename of the one-time pre-Syrius backup of `<rootDir>/config.json`.
  static const String configBackupFileName = 'config.json.syrius-backup';

  /// Filename of the internal state file tracking ONLY the keys Syrius wrote to
  /// `<rootDir>/config.json`.
  static const String configStateFileName = '.syrius-config-state.json';

  static int _atomicWriteCounter = 0;

  static const DeepCollectionEquality _deepEquality = DeepCollectionEquality();

  static void _requireValidChainId(int chainId) {
    if (chainId <= 0) {
      throw ArgumentError.value(
        chainId,
        'chainId',
        'Chain ID must be greater than 0.',
      );
    }
  }

  static int _foldAsciiCodeUnit(int codeUnit) {
    if (codeUnit >= 0x41 && codeUnit <= 0x5A) {
      return codeUnit + 0x20;
    }
    if (codeUnit == 0x017F) {
      return 0x73; // U+017F LATIN SMALL LETTER LONG S ('ſ') -> 's'
    }
    if (codeUnit == 0x212A) {
      return 0x6B; // U+212A KELVIN SIGN ('K') -> 'k'
    }
    return codeUnit;
  }

  /// Matches Go's `strings.EqualFold` against an ASCII [asciiTarget] key,
  /// folding ASCII `A-Z` -> `a-z`, `U+017F` (`ſ`) -> `s`, and `U+212A` (`K`) ->
  /// `k` to match Go's `encoding/json` struct field matching.
  static bool _goEqualFoldAscii(String candidate, String asciiTarget) {
    if (candidate.length != asciiTarget.length) {
      return false;
    }
    for (int i = 0; i < candidate.length; i++) {
      if (_foldAsciiCodeUnit(candidate.codeUnitAt(i)) !=
          _foldAsciiCodeUnit(asciiTarget.codeUnitAt(i))) {
        return false;
      }
    }
    return true;
  }

  /// Returns `<rootDir>/config.json`.
  static String configPathForRoot({Directory? rootDir}) => path.normalize(
    path.join((rootDir ?? znnDefaultPaths.main).absolute.path, 'config.json'),
  );

  /// Returns `<rootDir>/config.json.syrius-backup`.
  static String configBackupPathForRoot({Directory? rootDir}) => path.normalize(
    path.join(
      (rootDir ?? znnDefaultPaths.main).absolute.path,
      configBackupFileName,
    ),
  );

  /// Returns `<rootDir>/.syrius-config-state.json`.
  static String configStatePathForRoot({Directory? rootDir}) => path.normalize(
    path.join(
      (rootDir ?? znnDefaultPaths.main).absolute.path,
      configStateFileName,
    ),
  );

  /// Loads the persisted map of Chain IDs to monotonic embedded-node wipe
  /// generation counters (`{"<chainId>": <int generation>}`).
  static Map<int, int> getChainWipeGenerations({SharedPrefsService? prefs}) {
    final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
    if (resolvedPrefs == null) {
      return const <int, int>{};
    }
    final Object? raw = resolvedPrefs.get(kEmbeddedNodeChainWipeGenerationsKey);
    if (raw == null) {
      return const <int, int>{};
    }
    Object? decoded = raw;
    if (raw is String) {
      if (raw.trim().isEmpty) {
        return const <int, int>{};
      }
      try {
        decoded = json.decode(raw);
      } on Object catch (error, stackTrace) {
        _logger.log(
          Level.WARNING,
          'getChainWipeGenerations: failed to decode persisted map',
          error,
          stackTrace,
        );
        return const <int, int>{};
      }
    }
    if (decoded is! Map<dynamic, dynamic>) {
      return const <int, int>{};
    }
    final Map<int, int> generations = <int, int>{};
    for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
      final int? id = entry.key is int
          ? entry.key as int
          : int.tryParse(entry.key.toString());
      final int? gen = entry.value is int
          ? entry.value as int
          : int.tryParse(entry.value?.toString() ?? '');
      if (id != null && id > 0 && gen != null && gen > 0) {
        generations[id] = gen;
      }
    }
    return Map<int, int>.unmodifiable(generations);
  }

  /// Returns the monotonic wipe generation for [chainId], or `0` if absent.
  static int getChainWipeGeneration(int chainId, {SharedPrefsService? prefs}) {
    if (chainId <= 0) {
      return 0;
    }
    return getChainWipeGenerations(prefs: prefs)[chainId] ?? 0;
  }

  /// Increments and persists the monotonic wipe generation for [chainId]
  /// before deleting chain sync data, returning the new generation counter.
  ///
  /// Throws a [StateError] if [SharedPrefsService] is unavailable, or rethrows
  /// any persistence failure so callers abort before touching sync databases.
  static Future<int> incrementChainWipeGeneration(
    int chainId, {
    SharedPrefsService? prefs,
  }) async {
    _requireValidChainId(chainId);
    final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
    if (resolvedPrefs == null) {
      throw StateError(
        'SharedPrefsService is unavailable to persist wipe generation for '
        'Chain $chainId',
      );
    }
    final Map<int, int> updated = Map<int, int>.of(
      getChainWipeGenerations(prefs: resolvedPrefs),
    );
    final int nextGeneration = (updated[chainId] ?? 0) + 1;
    updated[chainId] = nextGeneration;
    final List<int> sortedKeys = updated.keys.toList()..sort();
    final Map<String, int> encoded = <String, int>{
      for (final int key in sortedKeys) key.toString(): updated[key]!,
    };
    await resolvedPrefs.put(
      kEmbeddedNodeChainWipeGenerationsKey,
      json.encode(encoded),
    );
    return nextGeneration;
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
  /// URL of the form `enode://<128-char hex>@<ip>:<port>` (with optional
  /// `?discport=<port>`), matching `go-zenon`'s `p2p/discover/node.go`
  /// (`HexID` 64-byte node ID and `net.ParseIP` IPv4 or bracketed IPv6 literal
  /// host).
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

  /// Resolves [rawPath] before validation by rejecting symlinks/directories at
  /// the target file itself and canonicalizing intermediate parent symlinks so
  /// POSIX `link/../genesis.json` paths always validate and write the exact
  /// same target file.
  static String _resolveGenesisFilePathForValidation(String rawPath) {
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
    return path.normalize(
      path.join(resolvedParent, path.basename(trimmedPath)),
    );
  }

  /// Validates that [genesisFilePath] exists, is a regular file (never a
  /// symlink or directory), does not resolve inside any allowlisted wiped sync
  /// directory (`nom`, `consensus`, `network`, `log`), is at most
  /// [maxGenesisFileBytes], parses as a JSON object, declares an integer
  /// `chainIdentifier` equal to [expectedChainId], and satisfies all native
  /// `go-zenon` `CheckGenesis` schema and balance invariants.
  ///
  /// Returns the validated chain identifier on success, or throws a
  /// [LocalizedSyriusException] describing the failure.
  static int validateGenesisFile(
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
    if (byteLength > maxGenesisFileBytes) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeGenesisTooLarge,
        arguments: <String, Object>{
          'path': resolvedPath,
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

  static void _rejectGenesisInsideWipedSyncDirs(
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
      candidateBases.add(dataPathForChainId(expectedChainId, rootDir: rootDir));
    }

    if (rootDir != null) {
      candidateRoots.add(_canonicalizePath(rootDir.absolute.path));
    } else if (candidateRoots.isEmpty) {
      candidateRoots.add(_canonicalizePath(znnDefaultPaths.main.absolute.path));
    }
    candidateBases.addAll(candidateRoots);

    for (final String baseDir in candidateBases) {
      for (final String wipeDir in wipeableDirectories) {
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
      for (final String wipeDir in wipeableDirectories) {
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

  static String _canonicalizePath(String rawPath) {
    final String normalized = path.normalize(File(rawPath).absolute.path);
    try {
      return path.normalize(File(normalized).resolveSymbolicLinksSync());
    } on FileSystemException {
      final List<String> trailing = <String>[];
      String current = normalized;
      while (true) {
        final FileSystemEntityType type = FileSystemEntity.typeSync(current);
        if (type != FileSystemEntityType.notFound) {
          try {
            final String resolvedBase = File(
              current,
            ).resolveSymbolicLinksSync();
            return path.normalize(
              path.joinAll(<String>[resolvedBase, ...trailing.reversed]),
            );
          } on FileSystemException {
            return normalized;
          }
        }
        final String parent = path.dirname(current);
        if (parent == current) {
          return normalized;
        }
        trailing.add(path.basename(current));
        current = parent;
      }
    }
  }

  static Never _throwInvalidGenesisConfig(String filePath, String reason) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
      arguments: <String, Object>{'reason': reason, 'path': filePath},
    );
  }

  static ({bool found, Object? value}) _lookupJsonField(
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

  static Map<String, dynamic> _requireJsonObjectField(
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

  static List<dynamic> _requireJsonListField(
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

  static Address _parseGenesisAddress(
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

  static TokenStandard _parseGenesisTokenStandard(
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

  static BigInt _parseUnquotedNonNegativeBigInt(
    Object? raw, {
    required String filePath,
    required String fieldLabel,
  }) {
    if (raw is int) {
      if (raw < 0) {
        _throwInvalidGenesisConfig(
          filePath,
          '$fieldLabel must be non-negative',
        );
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
  static void _validateGenesisConfig(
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
        blockBalancesByAddress[plasmaAddress] ??
        const <TokenStandard, BigInt>{};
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
        blockBalancesByAddress[pillarAddress] ??
        const <TokenStandard, BigInt>{};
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
      validateGenesisFile(
        trimmedGenesis,
        expectedChainId: chainId,
        rootDir: rootDir,
      );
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

  /// Inspects `<rootDir>/config.json` (and `.syrius-config-state.json` /
  /// `config.json.syrius-backup`) for standalone `znnd` configuration settings
  /// (`Producer`, custom `DataPath`, custom `WalletPath`) and whether the user
  /// has approved modifying this configuration fingerprint.
  static EmbeddedNodeExternalConfigInfo inspectExternalConfig({
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
  }) {
    final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
    final String rootPath = path.normalize(rootDirectory.absolute.path);
    final String defaultWalletPath = walletPathForRoot(
      rootDir: rootDir,
      walletDir: walletDir,
    );
    final String configPath = configPathForRoot(rootDir: rootDirectory);
    final String backupPath = configBackupPathForRoot(rootDir: rootDirectory);
    final String statePath = configStatePathForRoot(rootDir: rootDirectory);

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

      final _SyriusConfigFieldState? committedField =
          rawSavedState!.hasCommitted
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
          _isManagedChainDataPath(
            current.value! as String,
            rootPath: rootPath,
          )) {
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

  /// Persists explicit user approval to modify the currently detected
  /// standalone `znnd` `config.json` fingerprint.
  ///
  /// When [expectedFingerprint] is provided, approval is persisted ONLY if the
  /// freshly inspected on-disk fingerprint still equals [expectedFingerprint];
  /// otherwise no preference is written and the refreshed inspection snapshot
  /// is returned.
  static Future<EmbeddedNodeExternalConfigInfo>
  approveExternalConfigModification({
    String? expectedFingerprint,
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
  }) async {
    final EmbeddedNodeExternalConfigInfo current = inspectExternalConfig(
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
    return inspectExternalConfig(
      prefs: prefs,
      rootDir: rootDir,
      walletDir: walletDir,
    );
  }

  /// Inspects storage paths, saved config, auto-detected genesis file,
  /// pre-launch validation state, and standalone `znnd` config detection for
  /// [chainId].
  static EmbeddedNodeChainStatus inspectChainStatus(
    int chainId, {
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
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
        validateGenesisFile(
          resolvedGenesis.path!,
          expectedChainId: chainId,
          rootDir: rootDir,
        );
      } else if (resolvedGenesis.path != null) {
        validateGenesisFile(
          resolvedGenesis.path!,
          expectedChainId: kChainIdDefaultValue,
          rootDir: rootDir,
        );
      }
      parseAndValidateSeeders(config.seeders);
    } on LocalizedSyriusException catch (error) {
      configError = error;
    }

    final EmbeddedNodeExternalConfigInfo externalConfig = inspectExternalConfig(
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

  /// Prepares `<defaultDataDir>/config.json` atomically for [chainId] before
  /// launching `libznn`, protecting shared standalone `znnd` configurations.
  ///
  /// - On default Chain `1` with no Syrius overrides, leaves `config.json`
  ///   completely untouched when Syrius has no tracked keys to restore (and
  ///   does not create `config.json` if absent).
  /// - Tracks ONLY the keys Syrius itself writes (`DataPath`, `WalletPath`,
  ///   `GenesisFile`, `Net.Seeders`) in `<rootDir>/.syrius-config-state.json`
  ///   (POSIX mode `0600`) and restores ONLY tracked keys still matching what
  ///   Syrius wrote when returning to default Chain `1`.
  /// - Before the very first rewrite of an existing `config.json`, creates a
  ///   one-time immutable backup at `<rootDir>/config.json.syrius-backup`
  ///   (POSIX mode `0600`) and preserves `config.json`'s existing file mode via
  ///   POSIX `chmod` (or creates new files with mode `0600`).
  /// - Refuses to rewrite a standalone `znnd` `config.json` (`Producer`,
  ///   custom `DataPath`, or custom `WalletPath`) unless explicitly approved
  ///   via [allowModifyExternalConfig] or persisted approval for its
  ///   fingerprint.
  static Future<File> prepareConfigForChain(
    int chainId, {
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
    EmbeddedNodeChainConfig? configOverride,
    bool? allowModifyExternalConfig,
    @visibleForTesting void Function()? onBeforeWriteConfig,
    @visibleForTesting void Function()? onAfterWriteConfig,
  }) async {
    _requireValidChainId(chainId);
    final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
    final String rootPath = path.normalize(rootDirectory.absolute.path);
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
      final String resolvedGenesisPath = _resolveGenesisFilePathForValidation(
        resolvedGenesis.path!,
      );
      validateGenesisFile(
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
      validateGenesisFile(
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

    final String configPath = configPathForRoot(rootDir: rootDirectory);
    final String backupPath = configBackupPathForRoot(rootDir: rootDirectory);
    final String statePath = configStatePathForRoot(rootDir: rootDirectory);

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
    final bool configExistedBefore =
        configType != FileSystemEntityType.notFound;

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
          inspectExternalConfig(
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
          nextNetOriginalKey = hasOtherNetFields
              ? currentNetInfo.lastKey
              : null;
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
      _logger.log(
        Level.WARNING,
        'prepareConfigForChain: failed to finalize $configStateFileName '
        '(recoverable from staged pending state on next read)',
        error,
        stackTrace,
      );
    }
    return writtenConfig;
  }

  /// Deletes ONLY the strict allowlist of `go-zenon` chain sync artifacts
  /// inside [dataPathForChainId] for [chainId]:
  /// - Directories: `nom`, `consensus`, `network`, `log`
  /// - Files: `network-private-key`, `LOCK`
  ///
  /// Before deleting any file or directory:
  /// 1. Pre-flight checks all allowlisted sync entries (and `.lock`) so any
  ///    symbolic link aborts immediately with
  ///    [SyriusErrorCode.embeddedNodeSymlinkBlocked] without deleting anything.
  /// 2. Acquires and holds an exclusive non-blocking OS lock on
  ///    `<chainDataDir>/.lock` for the entire duration of the wipe (leaving
  ///    `.lock` in place, matching `go-zenon`), preventing another node process
  ///    from starting mid-wipe.
  /// 3. Probes all secondary `go-zenon` / `goleveldb` lock files (`LOCK`,
  ///    `nom/LOCK`, `consensus/LOCK`, `network/LOCK`, direct `log/` locks) and
  ///    aborts with [SyriusErrorCode.embeddedNodeDataInUse] without modifying
  ///    disk state if any lock is held.
  ///
  /// Never follows symlinks and never touches `wallet`, `cache`, `config.json`,
  /// `genesis.json`, `chains`, or any other user/application file.
  static Future<void> wipeChainData(
    int chainId, {
    Directory? rootDir,
    int maxLockRetries = 10,
    Duration lockRetryDelay = const Duration(milliseconds: 100),
    @visibleForTesting bool Function(String lockFilePath)? lockProbe,
    @visibleForTesting
    FutureOr<void> Function(String chainDirPath)? onBeforeDelete,
  }) async {
    _requireValidChainId(chainId);
    final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
    if (chainId == kChainIdDefaultValue) {
      final EmbeddedNodeExternalConfigInfo externalConfig =
          inspectExternalConfig(rootDir: rootDirectory);
      final String? customDataPath = externalConfig.customDataPath;
      if (customDataPath != null && customDataPath.isNotEmpty) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
          arguments: <String, Object>{'path': customDataPath},
        );
      }
    }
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

    _validateAllowlistedEntriesBeforeWipe(chainDirPath);

    final String dotLockPath = path.join(chainDirPath, '.lock');
    if (lockProbe != null &&
        FileSystemEntity.typeSync(dotLockPath, followLinks: false) ==
            FileSystemEntityType.file &&
        lockProbe(dotLockPath)) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataInUse,
        arguments: <String, Object>{'path': chainDirPath},
      );
    }

    final _ExclusiveFileLock? dirLock = _tryAcquireDirectoryLock(dotLockPath);
    if (dirLock == null) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataInUse,
        arguments: <String, Object>{'path': chainDirPath},
      );
    }

    try {
      final bool Function(String) probe = lockProbe ?? _isFileExternallyLocked;
      for (final String lockPath in _collectSecondaryLockFiles(chainDirPath)) {
        if (probe(lockPath)) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeDataInUse,
            arguments: <String, Object>{'path': chainDirPath},
          );
        }
      }

      if (onBeforeDelete != null) {
        await onBeforeDelete(chainDirPath);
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
        if (entryType == FileSystemEntityType.link) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeSymlinkBlocked,
            arguments: <String, Object>{'path': entryPath},
          );
        }
        if (entryType != FileSystemEntityType.directory) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
            arguments: <String, Object>{'path': entryPath},
          );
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
        if (entryType == FileSystemEntityType.link) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeSymlinkBlocked,
            arguments: <String, Object>{'path': entryPath},
          );
        }
        if (entryType != FileSystemEntityType.file) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
            arguments: <String, Object>{'path': entryPath},
          );
        }
        await _retryOnLockError(
          () => File(entryPath).delete(),
          maxRetries: maxLockRetries,
          delay: lockRetryDelay,
        );
      }
    } finally {
      dirLock.release();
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

  static void _rejectSymlinkAtPath(String targetPath) {
    if (FileSystemEntity.typeSync(targetPath, followLinks: false) ==
        FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': targetPath},
      );
    }
  }

  static void _deleteFileIfExists(String targetPath) {
    final FileSystemEntityType type = FileSystemEntity.typeSync(
      targetPath,
      followLinks: false,
    );
    if (type == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': targetPath},
      );
    }
    if (type == FileSystemEntityType.file) {
      File(targetPath).deleteSync();
    }
  }

  static void _chmodPosixOrThrow(String filePath, int mode) {
    final _PosixFileBindings posix = _PosixFileBindings.instance;
    final ffi.Pointer<pkg_ffi.Utf8> cPath = filePath.toNativeUtf8();
    try {
      int rc;
      do {
        rc = posix.chmod(cPath, mode);
      } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);
      if (rc != 0) {
        final int err = posix.errno;
        throw FileSystemException(
          'Failed to set file permissions 0${mode.toRadixString(8)}',
          filePath,
          OSError('chmod failed', err),
        );
      }
    } finally {
      pkg_ffi.calloc.free(cPath);
    }
  }

  /// Atomically writes [bytes] to [targetPath] using an exclusive temporary
  /// file in the same directory.
  ///
  /// On POSIX (macOS/Linux), the newly created empty temp file is immediately
  /// `chmod`-ed to `0600` BEFORE writing any bytes (zero secret leak window),
  /// and if [preserveModeFromExisting] is provided (and non-zero), updated to
  /// `preserveModeFromExisting & 0x1FF` immediately prior to atomic rename.
  static Future<File> _writeBytesAtomically(
    String targetPath,
    List<int> bytes, {
    int? preserveModeFromExisting,
  }) async {
    final String dirPath = path.dirname(targetPath);
    final String baseName = path.basename(targetPath);
    final int seq = ++_atomicWriteCounter;
    final String tempPath = path.join(
      dirPath,
      '.$baseName.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq.tmp',
    );
    final File tempFile = File(tempPath);
    try {
      tempFile.createSync(exclusive: true);
      if (Platform.isMacOS || Platform.isLinux) {
        _chmodPosixOrThrow(tempPath, _PosixFileBindings.mode0600);
      }
      await tempFile.writeAsBytes(bytes, flush: true);
      if (Platform.isMacOS || Platform.isLinux) {
        int finalMode = _PosixFileBindings.mode0600;
        if (preserveModeFromExisting != null) {
          final int masked =
              preserveModeFromExisting & _PosixFileBindings.permissionMask;
          if (masked != 0) {
            finalMode = masked;
          }
        }
        if (finalMode != _PosixFileBindings.mode0600) {
          _chmodPosixOrThrow(tempPath, finalMode);
        }
      }
      return await tempFile.rename(targetPath);
    } on Object {
      try {
        if (FileSystemEntity.typeSync(tempPath, followLinks: false) ==
            FileSystemEntityType.file) {
          await tempFile.delete();
        }
      } on Object catch (_) {}
      rethrow;
    }
  }

  static _SyriusConfigState? _tryReadConfigState(String statePath) {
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

  static _SyriusConfigState? _readConfigStateStrict(String statePath) {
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

  static Map<String, dynamic>? _tryReadConfigMapForInspection(
    String configPath,
  ) {
    try {
      return _readExistingConfigMap(configPath);
    } on Object {
      return null;
    }
  }

  static bool _hasMeaningfulProducerSection(Map<String, dynamic> configMap) {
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

  static bool _pathsEquivalent(String rawPath, String targetPath) {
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

  static bool _isManagedChainDataPath(
    String rawPath, {
    required String rootPath,
  }) {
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

    if (matchesManagedLayout(
      path.normalize(trimmed),
      path.normalize(rootPath),
    )) {
      return true;
    }
    return matchesManagedLayout(
      _canonicalizePath(trimmed),
      _canonicalizePath(rootPath),
    );
  }

  static String? _extractCustomDataPath(
    Object? raw, {
    required String rootPath,
  }) {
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

  static String? _extractCustomWalletPath(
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

  static bool _jsonValuesEqual(Object? a, Object? b) =>
      _deepEquality.equals(a, b);

  static Object? _deepCopyJsonValue(Object? value) {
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

  static Map<String, dynamic> _deepCopyStringMap(Map<String, dynamic> source) =>
      <String, dynamic>{
        for (final MapEntry<String, dynamic> entry in source.entries)
          entry.key: _deepCopyJsonValue(entry.value),
      };

  static bool _isNonNullScalar(Object? value) =>
      value is num || value is String || value is bool;

  static ({bool found, String? key, Object? value}) _lookupCaseInsensitiveEntry(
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

  static bool _configMatchesTrackedField(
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

  static bool _configMatchesRestoredOriginal(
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
  static ({_SyriusConfigState? state, bool isConflict}) _resolveConfigState(
    _SyriusConfigState rawState,
    Map<String, dynamic> configMap,
  ) {
    final _SyriusConfigState? pending = rawState.pending;
    if (pending == null) {
      return (
        state: rawState.hasCommitted ? rawState : null,
        isConflict: false,
      );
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
            !_configMatchesRestoredOriginal(
              configMap,
              entry.key,
              entry.value,
            )) {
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
            !_configMatchesRestoredOriginal(
              configMap,
              entry.key,
              entry.value,
            )) {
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
  static void _mergeCaseInsensitiveEntries(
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

  static ({bool found, String? lastKey, Map<String, dynamic>? merged})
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

  static bool _restoreTrackedTopLevelField(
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

  static bool _restoreTrackedNetSeeders(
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

  static void _removeCaseInsensitiveKeys(
    Map<String, dynamic> map,
    String canonicalKey,
  ) {
    map.removeWhere(
      (String key, dynamic _) => _goEqualFoldAscii(key, canonicalKey),
    );
  }

  static Map<String, dynamic>? _extractAndRemoveCaseInsensitiveMap(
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
      final Map<String, dynamic>? extracted = _extractStringMap(
        map.remove(key),
      );
      if (extracted != null) {
        merged ??= <String, dynamic>{};
        _mergeCaseInsensitiveEntries(merged, extracted);
      }
    }
    return merged;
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

  static void _validateAllowlistedEntriesBeforeWipe(String chainDirPath) {
    final String dotLockPath = path.join(chainDirPath, '.lock');
    final FileSystemEntityType dotLockType = FileSystemEntity.typeSync(
      dotLockPath,
      followLinks: false,
    );
    if (dotLockType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': dotLockPath},
      );
    }
    if (dotLockType != FileSystemEntityType.notFound &&
        dotLockType != FileSystemEntityType.file) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': dotLockPath},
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
      if (entryType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      if (entryType != FileSystemEntityType.directory) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataPathInvalidType,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      _rejectNestedSymlinks(Directory(entryPath));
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
      if (entryType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      if (entryType != FileSystemEntityType.file) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataPathInvalidType,
          arguments: <String, Object>{'path': entryPath},
        );
      }
    }
  }

  static void _rejectNestedSymlinks(Directory directory) {
    for (final FileSystemEntity child in directory.listSync(
      followLinks: false,
    )) {
      final FileSystemEntityType childType = FileSystemEntity.typeSync(
        child.path,
        followLinks: false,
      );
      if (childType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': child.path},
        );
      }
      if (childType == FileSystemEntityType.directory) {
        _rejectNestedSymlinks(Directory(child.path));
      }
    }
  }

  static Future<void> _deleteDirectorySafely(Directory directory) async {
    final List<FileSystemEntity> children = directory.listSync(
      followLinks: false,
    );
    for (final FileSystemEntity child in children) {
      final FileSystemEntityType childType = FileSystemEntity.typeSync(
        child.path,
        followLinks: false,
      );
      if (childType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': child.path},
        );
      }
      if (childType == FileSystemEntityType.directory) {
        await _deleteDirectorySafely(Directory(child.path));
      } else if (childType == FileSystemEntityType.file) {
        await File(child.path).delete();
      } else if (childType != FileSystemEntityType.notFound) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataPathInvalidType,
          arguments: <String, Object>{'path': child.path},
        );
      }
    }
    if (directory.existsSync() &&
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

  static _ExclusiveFileLock? _tryAcquireDirectoryLock(String dotLockPath) {
    final FileSystemEntityType initialType = FileSystemEntity.typeSync(
      dotLockPath,
      followLinks: false,
    );
    if (initialType == FileSystemEntityType.notFound) {
      try {
        File(dotLockPath).createSync(exclusive: true);
      } on FileSystemException {
        // Another process may have created `.lock` concurrently; re-verify
        // its entity type below before opening.
      }
    }

    final FileSystemEntityType currentType = FileSystemEntity.typeSync(
      dotLockPath,
      followLinks: false,
    );
    if (currentType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': dotLockPath},
      );
    }
    if (currentType != FileSystemEntityType.file) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': dotLockPath},
      );
    }

    if (Platform.isMacOS || Platform.isLinux) {
      final _PosixFileBindings posix = _PosixFileBindings.instance;
      final ffi.Pointer<pkg_ffi.Utf8> cPath = dotLockPath.toNativeUtf8();
      int fd = -1;
      try {
        fd = posix.open(cPath, _PosixFileBindings.oRdwr);
        if (fd < 0) {
          fd = posix.open(cPath, _PosixFileBindings.oRdonly);
          if (fd < 0) {
            return null;
          }
        }

        int rc;
        do {
          rc = posix.flock(
            fd,
            _PosixFileBindings.lockEx | _PosixFileBindings.lockNb,
          );
        } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);

        if (rc != 0) {
          posix.close(fd);
          fd = -1;
          return null;
        }
      } finally {
        pkg_ffi.calloc.free(cPath);
      }

      // On macOS (XNU), BSD flock(2) and fcntl(2) share a single vnode lock
      // table, so holding flock(fd, LOCK_EX) already blocks both flock and
      // fcntl callers (and calling raf.lockSync() on a second fd in this
      // process would self-conflict with EAGAIN). On Linux they are separate
      // tables, so acquire fcntl too.
      if (Platform.isMacOS) {
        return _ExclusiveFileLock._(fd);
      }

      RandomAccessFile? raf;
      try {
        raf = File(dotLockPath).openSync(mode: FileMode.append)..lockSync();
        return _ExclusiveFileLock._(fd, raf);
      } on FileSystemException catch (error) {
        _logger.warning(
          'wipeChainData: failed to acquire fcntl lock on $dotLockPath: $error',
        );
        try {
          raf?.closeSync();
        } on Object catch (_) {}
        try {
          posix.flock(fd, _PosixFileBindings.lockUn);
        } on Object catch (_) {}
        try {
          posix.close(fd);
        } on Object catch (_) {}
        return null;
      }
    }

    if (Platform.isWindows) {
      RandomAccessFile? raf;
      try {
        raf = File(dotLockPath).openSync(mode: FileMode.append)..lockSync();
        return _ExclusiveFileLock._(-1, raf);
      } on FileSystemException catch (error) {
        _logger.warning(
          'wipeChainData: failed to acquire exclusive lock on $dotLockPath: '
          '$error',
        );
        try {
          raf?.closeSync();
        } on Object catch (_) {}
        return null;
      }
    }

    return _ExclusiveFileLock._();
  }

  static List<String> _collectSecondaryLockFiles(String chainDirPath) {
    final List<String> lockFiles = <String>[];

    void addIfRegularFile(String candidatePath) {
      if (FileSystemEntity.typeSync(candidatePath, followLinks: false) ==
          FileSystemEntityType.file) {
        lockFiles.add(candidatePath);
      }
    }

    addIfRegularFile(path.join(chainDirPath, 'LOCK'));

    for (final String dbDir in const <String>['nom', 'consensus', 'network']) {
      final String subDirPath = path.join(chainDirPath, dbDir);
      if (FileSystemEntity.typeSync(subDirPath, followLinks: false) ==
          FileSystemEntityType.directory) {
        addIfRegularFile(path.join(subDirPath, 'LOCK'));
        addIfRegularFile(path.join(subDirPath, '.lock'));
      }
    }

    final String logDirPath = path.join(chainDirPath, 'log');
    if (FileSystemEntity.typeSync(logDirPath, followLinks: false) ==
        FileSystemEntityType.directory) {
      for (final FileSystemEntity child in Directory(
        logDirPath,
      ).listSync(followLinks: false)) {
        if (FileSystemEntity.typeSync(child.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final String baseName = path.basename(child.path);
        if (baseName == '.lock' ||
            baseName == 'LOCK' ||
            baseName.endsWith('.lock')) {
          lockFiles.add(child.path);
        }
      }
    }

    return lockFiles;
  }

  /// Probes whether [lockFilePath] is currently locked by another process
  /// (such as a standalone `znnd` instance).
  ///
  /// On macOS/Linux, probes BOTH BSD `flock(2)` (`LOCK_EX | LOCK_NB` — used by
  /// `go-zenon`'s `fileutil.Flock` and `goleveldb`) and POSIX `fcntl` record
  /// locks (`RandomAccessFile.lockSync(FileLock.exclusive)`). On Windows,
  /// probes `LockFileEx` via `RandomAccessFile.lockSync(FileLock.exclusive)`.
  static bool _isFileExternallyLocked(String lockFilePath) {
    if (FileSystemEntity.typeSync(lockFilePath, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }

    if (Platform.isMacOS || Platform.isLinux) {
      if (_isPosixFlockHeld(lockFilePath)) {
        return true;
      }
      return _isDartFileLockHeld(lockFilePath);
    }

    if (Platform.isWindows) {
      return _isDartFileLockHeld(lockFilePath);
    }

    return false;
  }

  static bool _isPosixFlockHeld(String lockFilePath) {
    final _PosixFileBindings posix = _PosixFileBindings.instance;
    final ffi.Pointer<pkg_ffi.Utf8> cPath = lockFilePath.toNativeUtf8();
    int fd = -1;
    try {
      fd = posix.open(cPath, _PosixFileBindings.oRdwr);
      if (fd < 0) {
        if (posix.errno == _PosixFileBindings.enoent) {
          return false;
        }
        fd = posix.open(cPath, _PosixFileBindings.oRdonly);
        if (fd < 0) {
          if (posix.errno == _PosixFileBindings.enoent) {
            return false;
          }
          return true;
        }
      }

      int rc;
      do {
        rc = posix.flock(
          fd,
          _PosixFileBindings.lockEx | _PosixFileBindings.lockNb,
        );
      } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);

      if (rc != 0) {
        return true;
      }

      posix.flock(fd, _PosixFileBindings.lockUn);
      return false;
    } finally {
      if (fd >= 0) {
        posix.close(fd);
      }
      pkg_ffi.calloc.free(cPath);
    }
  }

  static bool _isDartFileLockHeld(String lockFilePath) {
    RandomAccessFile? raf;
    try {
      raf = File(lockFilePath).openSync(mode: FileMode.append)
        ..lockSync()
        ..unlockSync();
      return false;
    } on FileSystemException catch (error) {
      if (FileSystemEntity.typeSync(lockFilePath, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return false;
      }
      _logger.warning(
        'wipeChainData: external lock detected on $lockFilePath: $error',
      );
      return true;
    } finally {
      try {
        raf?.closeSync();
      } on Object catch (_) {}
    }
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
