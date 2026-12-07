import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/services/in_memory_hydrated_storage.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('InMemoryHydratedStorage', () {
    test('isolates reads and writes per wallet scope and wipes all scopes on '
        'clear', () async {
      String activeWallet = 'wallet_a';
      final InMemoryHydratedStorage storage = InMemoryHydratedStorage(
        scopeResolver: () => activeWallet,
      );

      await storage.write('MultipleBalanceBloc', <String, Object>{'znn': 10});
      expect(storage.read('MultipleBalanceBloc'), <String, Object>{'znn': 10});

      // Switching wallets must not expose Wallet A's cached state.
      activeWallet = 'wallet_b';
      expect(storage.read('MultipleBalanceBloc'), isNull);

      await storage.write('MultipleBalanceBloc', <String, Object>{'znn': 99});
      expect(storage.read('MultipleBalanceBloc'), <String, Object>{'znn': 99});

      await storage.clear();
      expect(storage.read('MultipleBalanceBloc'), isNull);
      activeWallet = 'wallet_a';
      expect(storage.read('MultipleBalanceBloc'), isNull);
    });

    test(
      'clearHydratedBlocStorage clears active HydratedBloc.storage',
      () async {
      final InMemoryHydratedStorage storage = InMemoryHydratedStorage(
        scopeResolver: () => 'wallet_a',
      );
      HydratedBloc.storage = storage;

      await storage.write('k', 'v');
      expect(storage.read('k'), 'v');

      await clearHydratedBlocStorage();
      expect(storage.read('k'), isNull);
    });
  });

  group('purgeLegacyPlaintextHydratedStorage', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_legacy_hydrated_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('removes legacy plaintext hydrated_box files from cache and desktop '
        'temp directories while preserving unrelated files', () async {
      final ZnnPaths paths = ZnnPaths(
        main: Directory(path.join(tempRoot.path, 'znn')),
        wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
        cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
      );
      final Directory cacheHydratedDir = Directory(
        path.join(paths.cache.path, 'hydrated_bloc'),
      )..createSync(recursive: true);
      final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
        ..createSync(recursive: true);

      final File cacheHive = File(
        path.join(cacheHydratedDir.path, 'hydrated_box.hive'),
      )..writeAsStringSync('secret balances');
      final File cacheLock = File(
        path.join(cacheHydratedDir.path, 'hydrated_box.lock'),
      )..writeAsStringSync('');
      final File tempHive = File(path.join(fakeTemp.path, 'hydrated_box.hive'))
        ..writeAsStringSync('secret desktop balances');
      final File unrelatedTemp = File(path.join(fakeTemp.path, 'keep_me.txt'))
        ..writeAsStringSync('do not touch');

      await purgeLegacyPlaintextHydratedStorage(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        paths: paths,
        customDirectoryName: '',
        getTempDirectory: () async => fakeTemp,
      );

      expect(cacheHive.existsSync(), isFalse);
      expect(cacheLock.existsSync(), isFalse);
      expect(cacheHydratedDir.existsSync(), isFalse);
      expect(tempHive.existsSync(), isFalse);
      expect(unrelatedTemp.existsSync(), isTrue);
    });
  });
}
