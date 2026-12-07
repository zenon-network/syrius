import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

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
typedef _PosixErrnoLocationNative = ffi.Pointer<ffi.Int32> Function();
typedef _PosixErrnoLocationDart = ffi.Pointer<ffi.Int32> Function();

final class _PosixFlockBindings {
  _PosixFlockBindings._()
    : _open = _lib.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open'),
      _flock = _lib.lookupFunction<_PosixFlockNative, _PosixFlockDart>('flock'),
      _close = _lib.lookupFunction<_PosixCloseNative, _PosixCloseDart>('close'),
      _errnoLocation = _lib
          .lookupFunction<_PosixErrnoLocationNative, _PosixErrnoLocationDart>(
            Platform.isMacOS ? '__error' : '__errno_location',
          );

  static final ffi.DynamicLibrary _lib = ffi.DynamicLibrary.process();
  static final _PosixFlockBindings instance = _PosixFlockBindings._();

  static const int oRdonly = 0;
  static const int oRdwr = 2;
  static const int lockEx = 2;
  static const int lockNb = 4;
  static const int lockUn = 8;
  static const int enoent = 2;
  static const int eintr = 4;

  final _PosixOpenDart _open;
  final _PosixFlockDart _flock;
  final _PosixCloseDart _close;
  final _PosixErrnoLocationDart _errnoLocation;

  int get errno => _errnoLocation().value;

  int open(ffi.Pointer<pkg_ffi.Utf8> cPath, int flags) => _open(cPath, flags);

  int flock(int fd, int operation) => _flock(fd, operation);

  int close(int fd) => _close(fd);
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
      final _PosixFlockBindings posix = _PosixFlockBindings.instance;
      try {
        posix.flock(fd, _PosixFlockBindings.lockUn);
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

  static final RegExp _decimalBigIntRegex = RegExp(r'^[0-9]+$');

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

    _rejectGenesisInsideWipedSyncDirs(
      trimmedPath,
      expectedChainId: expectedChainId,
      rootDir: rootDir,
      chainDataPath: chainDataPath,
    );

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

    _validateGenesisConfig(decoded, filePath: trimmedPath);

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
      candidateRoots.add(rootDir.absolute.path);
    } else if (candidateRoots.isEmpty) {
      candidateRoots.add(znnDefaultPaths.main.absolute.path);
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
    final String lower = key.toLowerCase();
    bool found = false;
    Object? matchedValue;
    for (final MapEntry<String, dynamic> entry in map.entries) {
      if (entry.key.toLowerCase() == lower) {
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

  static BigInt _parseNonNegativeBigInt(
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
    if (raw is String) {
      if (!_decimalBigIntRegex.hasMatch(raw)) {
        _throwInvalidGenesisConfig(
          filePath,
          '$fieldLabel must be a non-negative integer',
        );
      }
      final BigInt? parsed = BigInt.tryParse(raw);
      if (parsed == null || parsed < BigInt.zero) {
        _throwInvalidGenesisConfig(
          filePath,
          '$fieldLabel must be a non-negative integer',
        );
      }
      return parsed;
    }
    _throwInvalidGenesisConfig(
      filePath,
      '$fieldLabel must be a non-negative integer',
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
      final BigInt totalSupply = _parseNonNegativeBigInt(
        supplyField.value,
        filePath: filePath,
        fieldLabel: 'TokenConfig.Tokens[$i].TotalSupply',
      );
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
      totalPillarZnn += _parseNonNegativeBigInt(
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
      totalFusionQsr += _parseNonNegativeBigInt(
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
      _parseNonNegativeBigInt(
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
      _parseNonNegativeBigInt(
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
      validateGenesisFile(
        resolvedGenesis.path!,
        expectedChainId: chainId,
        rootDir: rootDirectory,
      );
      effectiveGenesisFile = path.normalize(
        File(resolvedGenesis.path!).absolute.path,
      );
    } else if (chainConfig.genesisFilePath != null &&
        chainConfig.genesisFilePath!.trim().isNotEmpty) {
      final String overridePath = chainConfig.genesisFilePath!.trim();
      validateGenesisFile(
        overridePath,
        expectedChainId: kChainIdDefaultValue,
        rootDir: rootDirectory,
      );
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

    _removeCaseInsensitiveKeys(configMap, 'DataPath');
    _removeCaseInsensitiveKeys(configMap, 'WalletPath');
    _removeCaseInsensitiveKeys(configMap, 'GenesisFile');
    configMap['DataPath'] = chainDataPath;
    configMap['WalletPath'] = walletPath;
    configMap['GenesisFile'] = effectiveGenesisFile;

    final Map<String, dynamic>? existingNet =
        _extractAndRemoveCaseInsensitiveMap(configMap, 'Net');
    if (existingNet != null) {
      _removeCaseInsensitiveKeys(existingNet, 'Seeders');
    }
    if (chainId == kChainIdDefaultValue) {
      if (validatedSeeders.isNotEmpty) {
        final Map<String, dynamic> updatedNet =
            existingNet ?? <String, dynamic>{};
        updatedNet['Seeders'] = List<String>.of(validatedSeeders);
        configMap['Net'] = updatedNet;
      } else if (existingNet != null && existingNet.isNotEmpty) {
        configMap['Net'] = existingNet;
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

    _rejectAllowlistedSymlinks(chainDirPath);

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
          _logger.warning(
            'wipeChainData: skipping non-directory entry $entryPath '
            '($entryType)',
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
        if (entryType == FileSystemEntityType.link) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeSymlinkBlocked,
            arguments: <String, Object>{'path': entryPath},
          );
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

  static void _removeCaseInsensitiveKeys(
    Map<String, dynamic> map,
    String canonicalKey,
  ) {
    final String targetLower = canonicalKey.toLowerCase();
    map.removeWhere(
      (String key, dynamic _) => key.toLowerCase() == targetLower,
    );
  }

  static Map<String, dynamic>? _extractAndRemoveCaseInsensitiveMap(
    Map<String, dynamic> map,
    String canonicalKey,
  ) {
    final String targetLower = canonicalKey.toLowerCase();
    final List<String> matchingKeys = <String>[
      for (final String key in map.keys)
        if (key.toLowerCase() == targetLower) key,
    ];
    if (matchingKeys.isEmpty) {
      return null;
    }
    Map<String, dynamic>? merged;
    for (final String key in matchingKeys) {
      if (key == canonicalKey) {
        continue;
      }
      final Map<String, dynamic>? extracted = _extractStringMap(
        map.remove(key),
      );
      if (extracted != null) {
        merged = <String, dynamic>{...?merged, ...extracted};
      }
    }
    if (map.containsKey(canonicalKey)) {
      final Map<String, dynamic>? extracted = _extractStringMap(
        map.remove(canonicalKey),
      );
      if (extracted != null) {
        merged = <String, dynamic>{...?merged, ...extracted};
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

  static void _rejectAllowlistedSymlinks(String chainDirPath) {
    for (final String dirName in wipeableDirectories) {
      final String entryPath = path.join(chainDirPath, dirName);
      final FileSystemEntityType entryType = FileSystemEntity.typeSync(
        entryPath,
        followLinks: false,
      );
      if (entryType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      if (entryType == FileSystemEntityType.directory) {
        _rejectNestedSymlinks(Directory(entryPath));
      }
    }

    for (final String fileName in <String>[...wipeableFiles, '.lock']) {
      final String entryPath = path.join(chainDirPath, fileName);
      if (FileSystemEntity.typeSync(entryPath, followLinks: false) ==
          FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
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
      final _PosixFlockBindings posix = _PosixFlockBindings.instance;
      final ffi.Pointer<pkg_ffi.Utf8> cPath = dotLockPath.toNativeUtf8();
      int fd = -1;
      try {
        fd = posix.open(cPath, _PosixFlockBindings.oRdwr);
        if (fd < 0) {
          fd = posix.open(cPath, _PosixFlockBindings.oRdonly);
          if (fd < 0) {
            return null;
          }
        }

        int rc;
        do {
          rc = posix.flock(
            fd,
            _PosixFlockBindings.lockEx | _PosixFlockBindings.lockNb,
          );
        } while (rc != 0 && posix.errno == _PosixFlockBindings.eintr);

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
          posix.flock(fd, _PosixFlockBindings.lockUn);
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
    final _PosixFlockBindings posix = _PosixFlockBindings.instance;
    final ffi.Pointer<pkg_ffi.Utf8> cPath = lockFilePath.toNativeUtf8();
    int fd = -1;
    try {
      fd = posix.open(cPath, _PosixFlockBindings.oRdwr);
      if (fd < 0) {
        if (posix.errno == _PosixFlockBindings.enoent) {
          return false;
        }
        fd = posix.open(cPath, _PosixFlockBindings.oRdonly);
        if (fd < 0) {
          if (posix.errno == _PosixFlockBindings.enoent) {
            return false;
          }
          return true;
        }
      }

      int rc;
      do {
        rc = posix.flock(
          fd,
          _PosixFlockBindings.lockEx | _PosixFlockBindings.lockNb,
        );
      } while (rc != 0 && posix.errno == _PosixFlockBindings.eintr);

      if (rc != 0) {
        return true;
      }

      posix.flock(fd, _PosixFlockBindings.lockUn);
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
