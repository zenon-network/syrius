// Async dart:io checks are used intentionally so post-first-frame legacy
// hydrated_bloc cleanup never blocks the UI isolate during cold startup.
// ignore_for_file: avoid_slow_async_io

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

class _HiveBoxInspection {
  const _HiveBoxInspection({
    required this.liveStringKeys,
    required this.liveUintKeys,
  });

  final Set<String> liveStringKeys;
  final Set<int> liveUintKeys;
}

// 4-byte length + 1-byte keyType + 1-byte keyLen + max 255-byte UTF-8 key.
const int _kMaxHiveFrameHeaderPrefixBytes = 4 + 1 + 1 + 255;

class _HiveBoxFrameParser {
  final Set<String> _liveStringKeys = <String>{};
  final Set<int> _liveUintKeys = <int>{};
  int offset = 0;
  int framesRead = 0;

  bool consumeFramePrefix(Uint8List prefix, int fileLength) {
    if (prefix.length < 5) {
      return false;
    }
    final int frameLength = ByteData.sublistView(
      prefix,
      0,
      4,
    ).getUint32(0, Endian.little);
    if (frameLength < 8 || offset + frameLength > fileLength) {
      return false;
    }
    final int keyType = prefix[4];
    if (keyType == _kHiveKeyTypeUint) {
      // 4-byte length + 1-byte keyType + 4-byte uint32 key + 4-byte CRC.
      if (frameLength < 13 || prefix.length < 9) {
        return false;
      }
      final int uintKey = ByteData.sublistView(
        prefix,
        5,
        9,
      ).getUint32(0, Endian.little);
      if (frameLength == 13) {
        _liveUintKeys.remove(uintKey);
      } else {
        _liveUintKeys.add(uintKey);
      }
    } else if (keyType == _kHiveKeyTypeUtf8String) {
      // 4-byte length + 1-byte keyType + 1-byte keyLen + key + 4-byte CRC.
      if (frameLength < 10 || prefix.length < 6) {
        return false;
      }
      final int keyLen = prefix[5];
      if (10 + keyLen > frameLength || prefix.length < 6 + keyLen) {
        return false;
      }
      final String key;
      try {
        key = utf8.decode(Uint8List.sublistView(prefix, 6, 6 + keyLen));
      } on FormatException {
        return false;
      }
      if (10 + keyLen == frameLength) {
        _liveStringKeys.remove(key);
      } else {
        _liveStringKeys.add(key);
      }
    } else {
      return false;
    }
    offset += frameLength;
    framesRead += 1;
    return true;
  }

  _HiveBoxInspection? finish(int fileLength) {
    if (framesRead == 0 || offset != fileLength) {
      // Do not authorize deletion from an incomplete, capped, or truncated
      // scan: unread bytes could contain foreign writes or tombstones.
      return null;
    }
    return _HiveBoxInspection(
      liveStringKeys: _liveStringKeys,
      liveUintKeys: _liveUintKeys,
    );
  }
}

bool _isInspectionSyriusExclusive(_HiveBoxInspection? inspection) {
  if (inspection == null ||
      inspection.liveUintKeys.isNotEmpty ||
      inspection.liveStringKeys.isEmpty) {
    return false;
  }
  return inspection.liveStringKeys.every(_isSyriusHydratedStorageKey);
}

_HiveBoxInspection? _inspectLegacyHiveBoxFile(File file) {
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
      final _HiveBoxFrameParser parser = _HiveBoxFrameParser();
      while (parser.offset + 8 <= fileLength &&
          parser.framesRead < _kMaxHiveInspectFrames) {
        final int remaining = fileLength - parser.offset;
        final int prefixCount = remaining < _kMaxHiveFrameHeaderPrefixBytes
            ? remaining
            : _kMaxHiveFrameHeaderPrefixBytes;
        raf.setPositionSync(parser.offset);
        final Uint8List prefix = raf.readSync(prefixCount);
        if (!parser.consumeFramePrefix(prefix, fileLength)) {
          return null;
        }
      }
      return parser.finish(fileLength);
    } finally {
      raf.closeSync();
    }
  } on Object {
    return null;
  }
}

/// Reads the live string keys of a Hive `.hive`/`.hivec` box file purely
/// read-only (without acquiring Hive's `.lock` file or modifying the box).
///
/// Returns `null` when [file] is not a regular file, cannot be read cleanly
/// to EOF, exceeds the frame inspection cap, or contains invalid Hive frames.
@visibleForTesting
Set<String>? readLegacyHiveBoxStringKeys(File file) =>
    _inspectLegacyHiveBoxFile(file)?.liveStringKeys;

/// Returns `true` only when [file] is a valid Hive `.hive`/`.hivec` box whose
/// entire live key set consists exclusively of known Syrius `HydratedBloc` /
/// `HydratedCubit` storage keys (at least one live Syrius string key and zero
/// live non-Syrius string or integer keys).
@visibleForTesting
bool isLegacyHiveBoxSyriusExclusive(File file) =>
    _isInspectionSyriusExclusive(_inspectLegacyHiveBoxFile(file));

Future<_HiveBoxInspection?> _inspectLegacyHiveBoxFileAsync(File file) async {
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final RandomAccessFile raf = await file.open();
    try {
      final int fileLength = await raf.length();
      if (fileLength < 8) {
        return null;
      }
      const int chunkSize = 64 * 1024;
      Uint8List buffer = Uint8List(0);
      int bufferFileStart = 0;

      Future<Uint8List?> readAt(int pos, int count) async {
        if (count == 0) {
          return Uint8List(0);
        }
        if (pos + count > fileLength) {
          return null;
        }
        if (pos >= bufferFileStart &&
            pos + count <= bufferFileStart + buffer.length) {
          final int rel = pos - bufferFileStart;
          return Uint8List.sublistView(buffer, rel, rel + count);
        }
        await raf.setPosition(pos);
        final int toRead = count > chunkSize ? count : chunkSize;
        final Uint8List readBytes = await raf.read(toRead);
        bufferFileStart = pos;
        buffer = readBytes;
        if (readBytes.length < count) {
          return null;
        }
        return Uint8List.sublistView(buffer, 0, count);
      }

      final _HiveBoxFrameParser parser = _HiveBoxFrameParser();
      while (parser.offset + 8 <= fileLength &&
          parser.framesRead < _kMaxHiveInspectFrames) {
        final int remaining = fileLength - parser.offset;
        final int prefixCount = remaining < _kMaxHiveFrameHeaderPrefixBytes
            ? remaining
            : _kMaxHiveFrameHeaderPrefixBytes;
        final Uint8List? prefix = await readAt(parser.offset, prefixCount);
        if (prefix == null || !parser.consumeFramePrefix(prefix, fileLength)) {
          return null;
        }
      }
      return parser.finish(fileLength);
    } finally {
      await raf.close();
    }
  } on Object {
    return null;
  }
}

Future<bool> _isLegacyHiveBoxSyriusExclusiveAsync(File file) async =>
    _isInspectionSyriusExclusive(await _inspectLegacyHiveBoxFileAsync(file));

/// Best-effort async cleanup of legacy plaintext `hydrated_bloc` Hive files
/// left on disk by earlier releases (`<cache>/hydrated_bloc` and, only per file
/// whose live keys are exclusively Syrius bloc storage keys, the shared desktop
/// temp directory).
Future<void> purgeLegacyPlaintextHydratedStorage({
  required PlatformCapabilities capabilities,
  required ZnnPaths paths,
  required String customDirectoryName,
  Future<Directory> Function()? getTempDirectory,
}) async {
  final Directory cacheHydratedDir = Directory(
    path.join(paths.cache.path, 'hydrated_bloc'),
  );
  await _deleteLegacyHydratedFilesInDirectoryAsync(
    cacheHydratedDir,
    deleteEmptyDirectory: true,
  );

  if (!capabilities.isMobile && customDirectoryName.isEmpty) {
    try {
      final Directory tempDir =
          await (getTempDirectory ?? getTemporaryDirectory)();
      await _purgeSyriusOwnedLegacyHydratedFilesInSharedTempAsync(tempDir);
    } on Object {
      // Best-effort cleanup when temp directory lookup fails.
    }
  }
}

Future<void> _purgeSyriusOwnedLegacyHydratedFilesInSharedTempAsync(
  Directory directory,
) async {
  if (!await directory.exists()) {
    return;
  }
  bool deletedAnyDataFile = false;
  bool unverifiedDataFileRemains = false;
  for (final String fileName in _kLegacyHydratedBoxDataFileNames) {
    final File file = File(path.join(directory.path, fileName));
    final FileSystemEntityType entityType = await FileSystemEntity.type(
      file.path,
      followLinks: false,
    );
    if (entityType == FileSystemEntityType.notFound) {
      continue;
    }
    if (entityType != FileSystemEntityType.file ||
        !await _isLegacyHiveBoxSyriusExclusiveAsync(file)) {
      unverifiedDataFileRemains = true;
      continue;
    }
    try {
      await file.delete();
      deletedAnyDataFile = true;
    } on Object {
      unverifiedDataFileRemains = true;
    }
  }
  if (deletedAnyDataFile && !unverifiedDataFileRemains) {
    final File lockFile = File(path.join(directory.path, 'hydrated_box.lock'));
    try {
      if (await FileSystemEntity.type(lockFile.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await lockFile.delete();
      }
    } on Object {
      // Best-effort cleanup.
    }
  }
}

Future<void> _deleteLegacyHydratedFilesInDirectoryAsync(
  Directory directory, {
  required bool deleteEmptyDirectory,
}) async {
  if (!await directory.exists()) {
    return;
  }
  for (final String fileName in _kLegacyHydratedBoxFileNames) {
    final File file = File(path.join(directory.path, fileName));
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    } on Object {
      // Best-effort cleanup.
    }
  }
  if (deleteEmptyDirectory) {
    try {
      if (await directory.list().isEmpty) {
        await directory.delete();
      }
    } on Object {
      // Best-effort cleanup.
    }
  }
}
