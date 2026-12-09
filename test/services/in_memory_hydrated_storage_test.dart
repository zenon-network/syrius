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
      },
    );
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
        'temp directories when temp box contains Syrius keys, while preserving '
        'unrelated files', () async {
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

      // Create a genuine legacy hydrated_bloc Hive box containing Syrius
      // bloc storage keys in the desktop temp directory.
      final HydratedStorage legacyStorage = await HydratedStorage.build(
        storageDirectory: HydratedStorageDirectory(fakeTemp.path),
      );
      await legacyStorage.write('MultipleBalanceBloc', <String, Object>{
        'znn': 10,
      });
      await legacyStorage.write('ActivePillarsCubit', <String, Object>{
        'count': 30,
      });
      await legacyStorage.close();

      final File tempHive = File(path.join(fakeTemp.path, 'hydrated_box.hive'));
      final File tempLock = File(path.join(fakeTemp.path, 'hydrated_box.lock'));
      expect(tempHive.existsSync(), isTrue);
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
      expect(tempLock.existsSync(), isFalse);
      expect(unrelatedTemp.existsSync(), isTrue);
    });

    test(
      'preserves another desktop app hydrated_box.hive in system temp when it '
      'contains no live Syrius bloc keys',
      () async {
        final ZnnPaths paths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
          ..createSync(recursive: true);

        // Another Flutter app stores its own hydrated_bloc state in temp,
        // including a value string that happens to mention a Syrius bloc name
        // (must not fool frame-key inspection), plus a previously deleted
        // Syrius key that is no longer live.
        final HydratedStorage foreignStorage = await HydratedStorage.build(
          storageDirectory: HydratedStorageDirectory(fakeTemp.path),
        );
        await foreignStorage.write('OtherAppCounterCubit', <String, Object>{
          'count': 42,
          'note': 'MultipleBalanceBloc ActivePillarsCubit',
        });
        await foreignStorage.write('MultipleBalanceBloc', <String, Object>{
          'old': true,
        });
        await foreignStorage.delete('MultipleBalanceBloc');
        await foreignStorage.close();

        final File tempHive = File(
          path.join(fakeTemp.path, 'hydrated_box.hive'),
        );
        final File tempLock = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');
        expect(tempHive.existsSync(), isTrue);
        expect(tempLock.existsSync(), isTrue);
        expect(doesLegacyHydratedBoxContainSyriusKeys(fakeTemp), isFalse);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.linux(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(tempHive.existsSync(), isTrue);
        expect(tempLock.existsSync(), isTrue);

        // Verify the other app's box was never corrupted or emptied.
        final HydratedStorage reopened = await HydratedStorage.build(
          storageDirectory: HydratedStorageDirectory(fakeTemp.path),
        );
        expect(reopened.read('OtherAppCounterCubit'), <String, Object>{
          'count': 42,
          'note': 'MultipleBalanceBloc ActivePillarsCubit',
        });
        await reopened.close();
      },
    );

    test(
      'ignores non-Hive files and stray lock files in shared desktop temp',
      () async {
        final ZnnPaths paths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
          ..createSync(recursive: true);

        final File bogusHive = File(
          path.join(fakeTemp.path, 'hydrated_box.hive'),
        )..writeAsStringSync('not a hive file: MultipleBalanceBloc');
        final File strayLock = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');

        expect(doesLegacyHydratedBoxContainSyriusKeys(fakeTemp), isFalse);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.windows(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(bogusHive.existsSync(), isTrue);
        expect(strayLock.existsSync(), isTrue);
      },
    );
  });
}
