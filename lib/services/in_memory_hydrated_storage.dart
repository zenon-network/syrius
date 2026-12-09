import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hex/hex.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Wallet-scoped, memory-only [Storage] for [HydratedBloc].
///
/// Keeps UI/tab state responsive in RAM while the wallet is unlocked without
/// writing addresses, balances, transactions, or account blocks to disk in
/// plaintext. Entries are automatically isolated per active wallet scope and
/// wiped on lock, wallet switch, cache clear, reset, and auto-erase.
class InMemoryHydratedStorage implements Storage {
  /// Creates an [InMemoryHydratedStorage].
  ///
  /// When [scopeResolver] is omitted, keys are scoped by a SHA3-256 digest of
  /// the normalized active wallet path ([kWalletPath]).
  InMemoryHydratedStorage({String Function()? scopeResolver})
    : _scopeResolver = scopeResolver ?? _defaultScope;

  final String Function() _scopeResolver;
  final Map<String, dynamic> _entries = <String, dynamic>{};
  bool _closed = false;

  static String _defaultScope() {
    final String? walletPath = kWalletPath?.trim();
    if (walletPath == null || walletPath.isEmpty) {
      return 'no_wallet';
    }
    final String normalized = path.normalize(walletPath);
    return HEX.encode(Crypto.digest(utf8.encode(normalized)));
  }

  String _scopedKey(String key) => '${_scopeResolver()}::$key';

  @override
  dynamic read(String key) {
    if (_closed) {
      return null;
    }
    return _entries[_scopedKey(key)];
  }

  @override
  Future<void> write(String key, dynamic value) async {
    if (_closed) {
      return;
    }
    _entries[_scopedKey(key)] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (_closed) {
      return;
    }
    _entries.remove(_scopedKey(key));
  }

  @override
  Future<void> clear() async {
    _entries.clear();
  }

  @override
  Future<void> close() async {
    _entries.clear();
    _closed = true;
  }
}

/// Safely clears [HydratedBloc.storage] when initialized.
///
/// Safe to invoke from unit tests or teardown paths where
/// `HydratedBloc.storage` has not been configured.
Future<void> clearHydratedBlocStorage() async {
  try {
    await HydratedBloc.storage.clear();
  } on Object {
    // Ignore when HydratedBloc.storage is uninitialized in isolated unit tests
    // or already closed during shutdown.
  }
}

const List<String> _kLegacyHydratedBoxFileNames = <String>[
  'hydrated_box.hive',
  'hydrated_box.lock',
  'hydrated_box.hivec',
];

const List<String> _kLegacyHydratedBoxDataFileNames = <String>[
  'hydrated_box.hive',
  'hydrated_box.hivec',
];

/// Syrius-specific `HydratedBloc` / `HydratedCubit` storage keys written by
/// earlier desktop releases.
///
/// Used to verify that a `hydrated_box.hive` file in the shared system temp
/// directory belongs to Syrius before deleting it, so other Flutter apps using
/// `hydrated_bloc`'s default `getTemporaryDirectory()` setup are left intact.
const Set<String> _kSyriusHydratedStorageKeys = <String>{
  'AccountChainStatsBloc',
  'ActivePillarsCubit',
  'ActiveSentinelsCubit',
  'AllTokensBloc',
  'CreatePillarQsrInfoBloc',
  'CreateSentinelQsrInfoBloc',
  'DelegationStatsBloc',
  'DualCoinStatsCubit',
  'FusedPlasmaBloc',
  'LatestTransactionsBloc',
  'MultipleBalanceBloc',
  'NodeSyncStatusCubit',
  'PendingTransactionsBloc',
  'PillarRewardsHistoryBloc',
  'PillarsBloc',
  'PillarsByOwnerBloc',
  'PlasmaStatsBloc',
  'RealtimeStatisticsCubit',
  'ReceiveTransactionCubit',
  'SendTransactionBloc',
  'SentinelRewardsHistoryBloc',
  'SentinelsBloc',
  'SentinelsByOwnerBloc',
  'StakesBloc',
  'StakingCubit',
  'StakingRewardsHistoryBloc',
  'TotalHourlyTransactionsCubit',
  'UncollectedPillarRewardsBloc',
  'UncollectedSentinelRewardsBloc',
  'UncollectedStakingRewardsBloc',
};

const List<String> _kSyriusHydratedStorageKeyPrefixes = <String>[
  'MobileFusedPlasmaBloc_',
  'MobileStakesBloc_',
  'MobileUncollectedPillarRewardsBloc_',
  'MobileUncollectedStakingRewardsBloc_',
];

const int _kHiveKeyTypeUint = 0;
const int _kHiveKeyTypeUtf8String = 1;
const int _kMaxHiveInspectFrames = 65536;

bool _isSyriusHydratedStorageKey(String key) {
  if (_kSyriusHydratedStorageKeys.contains(key)) {
    return true;
  }
  for (final String prefix in _kSyriusHydratedStorageKeyPrefixes) {
    if (key.startsWith(prefix)) {
      return true;
    }
  }
  return false;
}

/// Reads the live string keys of a Hive `.hive`/`.hivec` box file purely
/// read-only (without acquiring Hive's `.lock` file or modifying the box).
///
/// Returns `null` when [file] is not a regular file, cannot be read, or does
/// not begin with valid Hive binary frames.
@visibleForTesting
Set<String>? readLegacyHiveBoxStringKeys(File file) {
  try {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final RandomAccessFile raf = file.openSync();
    try {
      final int fileLength = raf.lengthSync();
      if (fileLength < 8) {
        return null;
      }
      final Set<String> liveKeys = <String>{};
      int offset = 0;
      int framesRead = 0;
      while (offset + 8 <= fileLength && framesRead < _kMaxHiveInspectFrames) {
        raf.setPositionSync(offset);
        final Uint8List header = raf.readSync(5);
        if (header.length < 5) {
          break;
        }
        final int frameLength = ByteData.sublistView(
          header,
          0,
          4,
        ).getUint32(0, Endian.little);
        if (frameLength < 8 || offset + frameLength > fileLength) {
          if (framesRead == 0) {
            return null;
          }
          break;
        }
        final int keyType = header[4];
        if (keyType == _kHiveKeyTypeUint) {
          // 4-byte length + 1-byte keyType + 4-byte uint32 key + 4-byte CRC.
          if (frameLength < 13) {
            if (framesRead == 0) {
              return null;
            }
            break;
          }
        } else if (keyType == _kHiveKeyTypeUtf8String) {
          // 4-byte length + 1-byte keyType + 1-byte keyLen + key + 4-byte CRC.
          if (frameLength < 10) {
            if (framesRead == 0) {
              return null;
            }
            break;
          }
          final int keyLen = raf.readByteSync();
          if (keyLen < 0 || 10 + keyLen > frameLength) {
            if (framesRead == 0) {
              return null;
            }
            break;
          }
          final Uint8List keyBytes = raf.readSync(keyLen);
          if (keyBytes.length != keyLen) {
            if (framesRead == 0) {
              return null;
            }
            break;
          }
          final String key;
          try {
            key = utf8.decode(keyBytes);
          } on FormatException {
            if (framesRead == 0) {
              return null;
            }
            break;
          }
          final bool isDeleted = 10 + keyLen == frameLength;
          if (isDeleted) {
            liveKeys.remove(key);
          } else {
            liveKeys.add(key);
          }
        } else {
          if (framesRead == 0) {
            return null;
          }
          break;
        }
        offset += frameLength;
        framesRead += 1;
      }
      if (offset < fileLength && framesRead >= _kMaxHiveInspectFrames) {
        // Do not authorize deletion from an incomplete scan: a later tombstone
        // beyond the frame cap could delete a key seen earlier in the log.
        return null;
      }
      return framesRead > 0 ? liveKeys : null;
    } finally {
      raf.closeSync();
    }
  } on Object {
    return null;
  }
}

/// Returns `true` when [directory] contains a legacy `hydrated_box.hive` or
/// `hydrated_box.hivec` file with at least one live Syrius bloc storage key.
@visibleForTesting
bool doesLegacyHydratedBoxContainSyriusKeys(Directory directory) {
  if (!directory.existsSync()) {
    return false;
  }
  for (final String fileName in _kLegacyHydratedBoxDataFileNames) {
    final File boxFile = File(path.join(directory.path, fileName));
    final Set<String>? keys = readLegacyHiveBoxStringKeys(boxFile);
    if (keys != null && keys.any(_isSyriusHydratedStorageKey)) {
      return true;
    }
  }
  return false;
}

/// Best-effort cleanup of legacy plaintext `hydrated_bloc` Hive files left on
/// disk by earlier releases (`<cache>/hydrated_bloc` and, only after verifying
/// Syrius bloc storage keys, the shared desktop temp directory).
Future<void> purgeLegacyPlaintextHydratedStorage({
  required PlatformCapabilities capabilities,
  required ZnnPaths paths,
  required String customDirectoryName,
  Future<Directory> Function()? getTempDirectory,
}) async {
  final Directory cacheHydratedDir = Directory(
    path.join(paths.cache.path, 'hydrated_bloc'),
  );
  _deleteLegacyHydratedFilesInDirectory(
    cacheHydratedDir,
    deleteEmptyDirectory: true,
  );

  if (!capabilities.isMobile && customDirectoryName.isEmpty) {
    try {
      final Directory tempDir =
          await (getTempDirectory ?? getTemporaryDirectory)();
      if (doesLegacyHydratedBoxContainSyriusKeys(tempDir)) {
        _deleteLegacyHydratedFilesInDirectory(
          tempDir,
          deleteEmptyDirectory: false,
        );
      }
    } on Object {
      // Best-effort cleanup when temp directory lookup fails.
    }
  }
}

void _deleteLegacyHydratedFilesInDirectory(
  Directory directory, {
  required bool deleteEmptyDirectory,
}) {
  if (!directory.existsSync()) {
    return;
  }
  for (final String fileName in _kLegacyHydratedBoxFileNames) {
    final File file = File(path.join(directory.path, fileName));
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        file.deleteSync();
      }
    } on Object {
      // Best-effort cleanup.
    }
  }
  if (deleteEmptyDirectory) {
    try {
      if (directory.listSync().isEmpty) {
        directory.deleteSync();
      }
    } on Object {
      // Best-effort cleanup.
    }
  }
}
