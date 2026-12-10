import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/services/in_memory_hydrated_storage.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('purgeLegacyPlaintextHydratedStorage', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_legacy_hydrated_');
    });

    tearDown(() async {
      await Hive.close();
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
      final Box<dynamic> legacyBox = await Hive.openBox<dynamic>(
        'hydrated_box',
        path: fakeTemp.path,
      );
      await legacyBox.put('MultipleBalanceBloc', <String, Object>{'znn': 10});
      await legacyBox.put('ActivePillarsCubit', <String, Object>{'count': 30});
      await legacyBox.close();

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
        final Box<dynamic> foreignBox = await Hive.openBox<dynamic>(
          'hydrated_box',
          path: fakeTemp.path,
        );
        await foreignBox.put('OtherAppCounterCubit', <String, Object>{
          'count': 42,
          'note': 'MultipleBalanceBloc ActivePillarsCubit',
        });
        await foreignBox.put('MultipleBalanceBloc', <String, Object>{
          'old': true,
        });
        await foreignBox.delete('MultipleBalanceBloc');
        await foreignBox.close();

        final File tempHive = File(
          path.join(fakeTemp.path, 'hydrated_box.hive'),
        );
        final File tempLock = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');
        expect(tempHive.existsSync(), isTrue);
        expect(tempLock.existsSync(), isTrue);
        expect(isLegacyHiveBoxSyriusExclusive(tempHive), isFalse);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.linux(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(tempHive.existsSync(), isTrue);
        expect(tempLock.existsSync(), isTrue);

        // Verify the other app's box was never corrupted or emptied.
        final Box<dynamic> reopened = await Hive.openBox<dynamic>(
          'hydrated_box',
          path: fakeTemp.path,
        );
        expect(reopened.get('OtherAppCounterCubit'), <String, Object>{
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

        expect(isLegacyHiveBoxSyriusExclusive(bogusHive), isFalse);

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

    test(
      'preserves foreign desktop temp box when frame scan hits the frame cap '
      'before EOF so a tombstone beyond the limit cannot be missed',
      () async {
        final ZnnPaths paths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
          ..createSync(recursive: true);

        // Helper to emit a valid Hive CE UTF-8 string-key frame:
        // [uint32 LE frameLength][uint8 keyType=1][uint8 keyLen][key bytes]
        // [value bytes (empty for tombstone)][4-byte CRC placeholder].
        void writeStringFrame(
          BytesBuilder out,
          String key, {
          required bool deleted,
        }) {
          final List<int> keyBytes = utf8.encode(key);
          final int valueLen = deleted ? 0 : 1;
          final int frameLength = 10 + keyBytes.length + valueLen;
          final ByteData lenBytes = ByteData(4)
            ..setUint32(0, frameLength, Endian.little);
          out
            ..add(lenBytes.buffer.asUint8List())
            ..addByte(1)
            ..addByte(keyBytes.length)
            ..add(keyBytes);
          if (!deleted) {
            out.addByte(0);
          }
          out.add(const <int>[0, 0, 0, 0]);
        }

        // Write 1 Syrius key, then 65,535 distinct foreign keys (reaching the
        // 65,536-frame cap), then delete the Syrius key on frame 65,537.
        final BytesBuilder rawBox = BytesBuilder(copy: false);
        writeStringFrame(rawBox, 'MultipleBalanceBloc', deleted: false);
        for (int i = 0; i < 65535; i += 1) {
          writeStringFrame(rawBox, 'f$i', deleted: false);
        }
        writeStringFrame(rawBox, 'MultipleBalanceBloc', deleted: true);

        final File boxFile = File(path.join(fakeTemp.path, 'hydrated_box.hive'))
          ..writeAsBytesSync(rawBox.takeBytes());
        final File lockFile = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');

        expect(readLegacyHiveBoxStringKeys(boxFile), isNull);
        expect(isLegacyHiveBoxSyriusExclusive(boxFile), isFalse);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(boxFile.existsSync(), isTrue);
        expect(lockFile.existsSync(), isTrue);
      },
    );

    test('preserves shared desktop temp box when it holds both Syrius keys and '
        'another app live string or integer keys', () async {
      final ZnnPaths paths = ZnnPaths(
        main: Directory(path.join(tempRoot.path, 'znn')),
        wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
        cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
      );
      final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
        ..createSync(recursive: true);

      // 1. Mixed string keys: Syrius + another Flutter app share the same
      // hydrated_box.hive in system temp.
      final Box<dynamic> mixedBox = await Hive.openBox<dynamic>(
        'hydrated_box',
        path: fakeTemp.path,
      );
      await mixedBox.put('MultipleBalanceBloc', <String, Object>{'znn': 10});
      await mixedBox.put('OtherAppCounterCubit', <String, Object>{'count': 7});
      await mixedBox.close();

      final File tempHive = File(path.join(fakeTemp.path, 'hydrated_box.hive'));
      final File tempLock = File(path.join(fakeTemp.path, 'hydrated_box.lock'))
        ..writeAsStringSync('');

      expect(isLegacyHiveBoxSyriusExclusive(tempHive), isFalse);

      await purgeLegacyPlaintextHydratedStorage(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        paths: paths,
        customDirectoryName: '',
        getTempDirectory: () async => fakeTemp,
      );

      expect(tempHive.existsSync(), isTrue);
      expect(tempLock.existsSync(), isTrue);

      // 2. Live uint32 key alongside a Syrius string key must also be
      // preserved.
      final Directory uintTemp = Directory(path.join(tempRoot.path, 'tmp_uint'))
        ..createSync(recursive: true);
      final BytesBuilder rawBox = BytesBuilder(copy: false);
      final List<int> syriusKey = utf8.encode('MultipleBalanceBloc');
      final ByteData strLen = ByteData(4)
        ..setUint32(0, 10 + syriusKey.length + 1, Endian.little);
      rawBox
        ..add(strLen.buffer.asUint8List())
        ..addByte(1)
        ..addByte(syriusKey.length)
        ..add(syriusKey)
        ..addByte(0)
        ..add(const <int>[0, 0, 0, 0]);
      // Live uint32 key (frameLength = 14 > 13).
      final ByteData uintLen = ByteData(4)..setUint32(0, 14, Endian.little);
      final ByteData uintKey = ByteData(4)..setUint32(0, 42, Endian.little);
      rawBox
        ..add(uintLen.buffer.asUint8List())
        ..addByte(0)
        ..add(uintKey.buffer.asUint8List())
        ..addByte(1)
        ..add(const <int>[0, 0, 0, 0]);
      final File uintHive = File(path.join(uintTemp.path, 'hydrated_box.hive'))
        ..writeAsBytesSync(rawBox.takeBytes());
      final File uintLock = File(path.join(uintTemp.path, 'hydrated_box.lock'))
        ..writeAsStringSync('');

      expect(isLegacyHiveBoxSyriusExclusive(uintHive), isFalse);

      await purgeLegacyPlaintextHydratedStorage(
        capabilities: const RuntimePlatformCapabilities.linux(),
        paths: paths,
        customDirectoryName: '',
        getTempDirectory: () async => uintTemp,
      );

      expect(uintHive.existsSync(), isTrue);
      expect(uintLock.existsSync(), isTrue);
    });

    test(
      'verifies each shared-temp file independently and preserves unverified '
      'hydrated_box.hivec and lock file even when hydrated_box.hive is '
      'Syrius-exclusive',
      () async {
        final ZnnPaths paths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
          ..createSync(recursive: true);

        final Box<dynamic> syriusBox = await Hive.openBox<dynamic>(
          'hydrated_box',
          path: fakeTemp.path,
        );
        await syriusBox.put('MultipleBalanceBloc', <String, Object>{'znn': 5});
        await syriusBox.close();

        final File tempHive = File(
          path.join(fakeTemp.path, 'hydrated_box.hive'),
        );
        final File foreignCompacted = File(
          path.join(fakeTemp.path, 'hydrated_box.hivec'),
        )..writeAsStringSync('foreign compacted data');
        final File tempLock = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');

        expect(isLegacyHiveBoxSyriusExclusive(tempHive), isTrue);
        expect(isLegacyHiveBoxSyriusExclusive(foreignCompacted), isFalse);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.windows(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(tempHive.existsSync(), isFalse);
        expect(foreignCompacted.existsSync(), isTrue);
        expect(tempLock.existsSync(), isTrue);
      },
    );

    test(
      'recognizes and purges legacy shared-temp boxes containing pre-redesign '
      'hydrated keys (BalanceCubit, HideWidgetCubit, SettingsGeneralCubit, '
      'TokensBloc)',
      () async {
        final ZnnPaths paths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(path.join(tempRoot.path, 'tmp'))
          ..createSync(recursive: true);

        final Box<dynamic> legacyBox = await Hive.openBox<dynamic>(
          'hydrated_box',
          path: fakeTemp.path,
        );
        await legacyBox.put('BalanceCubit', <String, Object>{'znn': 1});
        await legacyBox.put('HideWidgetCubit', <String, Object>{
          'isHidden': true,
        });
        await legacyBox.put('SettingsGeneralCubit', <String, Object>{
          'autoLock': 5,
        });
        await legacyBox.put('TokensBloc', <String, Object>{'count': 2});
        await legacyBox.close();

        final File tempHive = File(
          path.join(fakeTemp.path, 'hydrated_box.hive'),
        );
        final File tempLock = File(
          path.join(fakeTemp.path, 'hydrated_box.lock'),
        )..writeAsStringSync('');

        expect(isLegacyHiveBoxSyriusExclusive(tempHive), isTrue);

        await purgeLegacyPlaintextHydratedStorage(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          paths: paths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(tempHive.existsSync(), isFalse);
        expect(tempLock.existsSync(), isFalse);
      },
    );
  });
}
