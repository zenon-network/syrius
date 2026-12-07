import 'dart:convert';
import 'dart:io';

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

/// Best-effort cleanup of legacy plaintext `hydrated_bloc` Hive files left on
/// disk by earlier releases (`<cache>/hydrated_bloc` and the desktop temp
/// directory).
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
      _deleteLegacyHydratedFilesInDirectory(
        tempDir,
        deleteEmptyDirectory: false,
      );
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
      if (file.existsSync()) {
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
