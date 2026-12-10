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

part 'storage/embedded_node_storage_config.dart';
part 'storage/embedded_node_storage_genesis.dart';
part 'storage/embedded_node_storage_io.dart';
part 'storage/embedded_node_storage_migration.dart';
part 'storage/embedded_node_storage_models.dart';

final Logger _embeddedNodeStorageLogger = Logger('EmbeddedNodeStorage');

final RegExp _managedChainDirRegex = RegExp(
  r'^chain-[0-9]+$',
  caseSensitive: !(Platform.isWindows || Platform.isMacOS),
);

void _requireValidChainId(int chainId) {
  if (chainId <= 0) {
    throw ArgumentError.value(
      chainId,
      'chainId',
      'Chain ID must be greater than 0.',
    );
  }
}

int _foldAsciiCodeUnit(int codeUnit) {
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
bool _goEqualFoldAscii(String candidate, String asciiTarget) {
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

/// Manages per-Chain-ID embedded node data directories, `config.json`
/// preparation, pre-launch `genesis.json` validation, and allowlisted chain
/// data wiping.
class EmbeddedNodeStorage {
  EmbeddedNodeStorage._();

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

  /// Maximum permitted size in megabytes for a custom `genesis.json` file.
  static const int maxGenesisFileMegabytes = 10;

  /// Maximum permitted size in bytes (10 MiB) for a custom `genesis.json` file.
  static const int maxGenesisFileBytes = maxGenesisFileMegabytes * 1024 * 1024;

  /// Filename of the one-time pre-Syrius backup of `<rootDir>/config.json`.
  static const String configBackupFileName = 'config.json.syrius-backup';

  /// Filename of the internal state file tracking ONLY the keys Syrius wrote to
  /// `<rootDir>/config.json`.
  static const String configStateFileName = '.syrius-config-state.json';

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
        _embeddedNodeStorageLogger.log(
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
  static bool isValidSeederUrl(String raw) => _isValidSeederUrl(raw);

  /// Trims, deduplicates, and validates every non-empty seeder URL in
  /// [rawSeeders], throwing a [LocalizedSyriusException] on the first invalid
  /// entry.
  static List<String> parseAndValidateSeeders(Iterable<String> rawSeeders) =>
      _parseAndValidateSeeders(rawSeeders);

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
  }) => _validateGenesisFile(
    genesisFilePath,
    expectedChainId: expectedChainId,
    rootDir: rootDir,
    chainDataPath: chainDataPath,
  );

  /// Loads all saved per-Chain-ID embedded node configurations from [prefs].
  static Map<int, EmbeddedNodeChainConfig> loadChainConfigs({
    SharedPrefsService? prefs,
  }) => _loadChainConfigs(prefs: prefs);

  /// Returns the saved [EmbeddedNodeChainConfig] for [chainId], or an empty
  /// configuration when none is persisted.
  static EmbeddedNodeChainConfig getChainConfig(
    int chainId, {
    SharedPrefsService? prefs,
  }) => _getChainConfig(chainId, prefs: prefs);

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
  }) => _saveChainConfig(
    chainId,
    config,
    prefs: prefs,
    rootDir: rootDir,
    validateGenesis: validateGenesis,
  );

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
  }) => _resolveGenesisFilePath(
    chainId,
    config: config,
    prefs: prefs,
    rootDir: rootDir,
  );

  /// Inspects `<rootDir>/config.json` (and `.syrius-config-state.json` /
  /// `config.json.syrius-backup`) for standalone `znnd` configuration settings
  /// (`Producer`, custom `DataPath`, custom `WalletPath`) and whether the user
  /// has approved modifying this configuration fingerprint.
  static EmbeddedNodeExternalConfigInfo inspectExternalConfig({
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
  }) => _inspectExternalConfig(
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );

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
  }) => _approveExternalConfigModification(
    expectedFingerprint: expectedFingerprint,
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );

  /// Inspects storage paths, saved config, auto-detected genesis file,
  /// pre-launch validation state, and standalone `znnd` config detection for
  /// [chainId].
  static EmbeddedNodeChainStatus inspectChainStatus(
    int chainId, {
    SharedPrefsService? prefs,
    Directory? rootDir,
    Directory? walletDir,
  }) => _inspectChainStatus(
    chainId,
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
  );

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
  }) => _prepareConfigForChain(
    chainId,
    prefs: prefs,
    rootDir: rootDir,
    walletDir: walletDir,
    configOverride: configOverride,
    allowModifyExternalConfig: allowModifyExternalConfig,
    onBeforeWriteConfig: onBeforeWriteConfig,
    onAfterWriteConfig: onAfterWriteConfig,
  );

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
  }) => _wipeChainData(
    chainId,
    rootDir: rootDir,
    maxLockRetries: maxLockRetries,
    lockRetryDelay: lockRetryDelay,
    lockProbe: lockProbe,
    onBeforeDelete: onBeforeDelete,
  );

  /// Calculates total bytes used by the allowlisted sync artifacts for
  /// [chainId], skipping symlinks and all non-allowlisted files/directories.
  static int calculateChainDataSizeBytes(int chainId, {Directory? rootDir}) =>
      _calculateChainDataSizeBytes(chainId, rootDir: rootDir);
}
