import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/localized_syrius_exception.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

void main() {
  late Directory tempRoot;
  late _InMemorySharedPrefsService prefs;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'syrius_embedded_node_storage_test_',
    );
    prefs = _InMemorySharedPrefsService();
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      await tempRoot.delete(recursive: true);
    }
  });

  File writeGenesisFile(
    String filePath, {
    required Map<String, dynamic> contents,
  }) {
    final File file = File(filePath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(json.encode(contents));
    return file;
  }

  group('EmbeddedNodeStorage.dataPathForChainId', () {
    test(
      'maps Chain 1 directly to rootDir for zero-migration compatibility',
      () {
        expect(
          EmbeddedNodeStorage.dataPathForChainId(1, rootDir: tempRoot),
          path.normalize(tempRoot.absolute.path),
        );
      },
    );

    test('isolates non-mainnet chains under chains/chain-<id>', () {
      expect(
        EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot),
        path.normalize(
          path.join(tempRoot.absolute.path, 'chains', 'chain-73404'),
        ),
      );
      expect(
        EmbeddedNodeStorage.dataPathForChainId(3, rootDir: tempRoot),
        path.normalize(path.join(tempRoot.absolute.path, 'chains', 'chain-3')),
      );
    });

    test('rejects invalid chain IDs <= 0', () {
      expect(
        () => EmbeddedNodeStorage.dataPathForChainId(0, rootDir: tempRoot),
        throwsArgumentError,
      );
      expect(
        () => EmbeddedNodeStorage.dataPathForChainId(-1, rootDir: tempRoot),
        throwsArgumentError,
      );
    });
  });

  group('EmbeddedNodeStorage seeder validation', () {
    test('accepts valid enode:// URLs (IPv4, hostname, IPv6, discport)', () {
      const String realHex =
          '2155ec9ee05593174451fa0109224f590b039811748274ea754eff2d541c6831'
          'cec4c4ab33184e0482e249c245707f88c2588722ca329556f19bfbaf8560be72';
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://$realHex@5.9.153.75:35995',
        ),
        isTrue,
      );
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://abcdef1234@seed.testnet.zenon.info:35995',
        ),
        isTrue,
      );
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://abcdef1234@[::1]:35995?discport=35996',
        ),
        isTrue,
      );
    });

    test('rejects malformed seeder URLs', () {
      const List<String> invalid = <String>[
        '',
        'http://127.0.0.1:35995',
        'enode://@127.0.0.1:35995',
        'enode://not-hex!@127.0.0.1:35995',
        'enode://abcdef@127.0.0.1',
        'enode://abcdef@127.0.0.1:0',
        'enode://abcdef@127.0.0.1:70000',
        'enode://abcdef@:35995',
        'enode://abcdef@bad..host:35995',
        'enode://abcdef@[not-ipv6]:35995',
      ];
      for (final String url in invalid) {
        expect(
          EmbeddedNodeStorage.isValidSeederUrl(url),
          isFalse,
          reason: 'Expected invalid: $url',
        );
      }
    });

    test(
      'parseAndValidateSeeders trims, deduplicates, and rejects bad URL',
      () {
        final List<String> parsed =
            EmbeddedNodeStorage.parseAndValidateSeeders(<String>[
              '  enode://abcd@127.0.0.1:35995  ',
              '',
              'enode://abcd@127.0.0.1:35995',
              'enode://1234@node.example.com:35995',
            ]);
        expect(parsed, <String>[
          'enode://abcd@127.0.0.1:35995',
          'enode://1234@node.example.com:35995',
        ]);

        expect(
          () => EmbeddedNodeStorage.parseAndValidateSeeders(<String>[
            'enode://abcd@127.0.0.1:35995',
            'ws://not-an-enode:35998',
          ]),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeInvalidSeeder,
            ),
          ),
        );
      },
    );
  });

  group('EmbeddedNodeStorage.validateGenesisFile', () {
    test('accepts both ChainIdentifier and chainIdentifier keys', () {
      final File pascalFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_pascal.json'),
        contents: <String, dynamic>{'ChainIdentifier': 73404},
      );
      final File camelFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_camel.json'),
        contents: <String, dynamic>{'chainIdentifier': 73404},
      );

      expect(
        EmbeddedNodeStorage.validateGenesisFile(
          pascalFile.path,
          expectedChainId: 73404,
        ),
        73404,
      );
      expect(
        EmbeddedNodeStorage.validateGenesisFile(
          camelFile.path,
          expectedChainId: 73404,
        ),
        73404,
      );
    });

    test('rejects missing genesis file', () {
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          path.join(tempRoot.path, 'does_not_exist.json'),
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisNotFound,
          ),
        ),
      );
    });

    test('rejects symlink and directory paths', () {
      final File realGenesis = writeGenesisFile(
        path.join(tempRoot.path, 'real.json'),
        contents: <String, dynamic>{'ChainIdentifier': 73404},
      );
      final Link symlink = Link(path.join(tempRoot.path, 'link_genesis.json'))
        ..createSync(realGenesis.path);
      final Directory dir = Directory(path.join(tempRoot.path, 'dir_genesis'))
        ..createSync();

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          symlink.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisNotRegularFile,
          ),
        ),
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          dir.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisNotRegularFile,
          ),
        ),
      );
    });

    test('rejects files larger than 10 MB', () {
      final File oversized = File(path.join(tempRoot.path, 'oversized.json'));
      final RandomAccessFile raf = oversized.openSync(mode: FileMode.write);
      try {
        raf
          ..setPositionSync(EmbeddedNodeStorage.maxGenesisFileBytes)
          ..writeByteSync(0x20);
      } finally {
        raf.closeSync();
      }

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          oversized.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisTooLarge,
          ),
        ),
      );
    });

    test('rejects malformed JSON and non-object JSON', () {
      final File malformed = File(path.join(tempRoot.path, 'bad.json'))
        ..writeAsStringSync('{not valid json');
      final File jsonArray = File(path.join(tempRoot.path, 'array.json'))
        ..writeAsStringSync('[1, 2, 3]');

      for (final File file in <File>[malformed, jsonArray]) {
        expect(
          () => EmbeddedNodeStorage.validateGenesisFile(
            file.path,
            expectedChainId: 73404,
          ),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeGenesisInvalidJson,
            ),
          ),
        );
      }
    });

    test('rejects missing, non-integer, or mismatched chainIdentifier', () {
      final File missingKey = writeGenesisFile(
        path.join(tempRoot.path, 'missing_key.json'),
        contents: <String, dynamic>{'GenesisTimestamp': 123456},
      );
      final File stringKey = writeGenesisFile(
        path.join(tempRoot.path, 'string_key.json'),
        contents: <String, dynamic>{'ChainIdentifier': '73404'},
      );
      final File wrongId = writeGenesisFile(
        path.join(tempRoot.path, 'wrong_id.json'),
        contents: <String, dynamic>{'ChainIdentifier': 1},
      );

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          missingKey.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisMissingChainId,
          ),
        ),
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          stringKey.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisMissingChainId,
          ),
        ),
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          wrongId.path,
          expectedChainId: 73404,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisChainIdMismatch,
          ),
        ),
      );
    });
  });

  group('EmbeddedNodeStorage.prepareConfigForChain & persistence', () {
    test('merges existing config.json while preserving unrelated keys and '
        'switches cleanly between custom chain and Chain 1', () async {
      final File existingConfig = File(path.join(tempRoot.path, 'config.json'))
        ..writeAsStringSync(
          json.encode(<String, dynamic>{
            'Name': 'my-pillar-node',
            'LogLevel': 'debug',
            'Producer': <String, dynamic>{
              'Index': 0,
              'KeyFilePath': 'pillar-key',
            },
            'RPC': <String, dynamic>{'EnableHTTP': true, 'EnableWS': true},
            'Net': <String, dynamic>{'ListenPort': 35995, 'MaxPeers': 60},
          }),
        );
      expect(existingConfig.existsSync(), isTrue);

      final File customGenesis = writeGenesisFile(
        path.join(tempRoot.path, 'custom-73404-genesis.json'),
        contents: <String, dynamic>{'ChainIdentifier': 73404},
      );
      const String seeder = 'enode://abcdef123456@192.0.2.10:35995';
      await EmbeddedNodeStorage.saveChainConfig(
        73404,
        EmbeddedNodeChainConfig(
          genesisFilePath: customGenesis.path,
          seeders: const <String>[seeder],
        ),
        prefs: prefs,
      );

      // Prepare for Chain 73404
      final File configFile = await EmbeddedNodeStorage.prepareConfigForChain(
        73404,
        prefs: prefs,
        rootDir: tempRoot,
      );
      final Map<String, dynamic> testnetConfig =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

      expect(
        testnetConfig['DataPath'],
        path.normalize(
          path.join(tempRoot.absolute.path, 'chains', 'chain-73404'),
        ),
      );
      expect(
        testnetConfig['WalletPath'],
        path.normalize(path.join(tempRoot.absolute.path, 'wallet')),
      );
      expect(
        testnetConfig['GenesisFile'],
        path.normalize(customGenesis.absolute.path),
      );
      expect(testnetConfig['Name'], 'my-pillar-node');
      expect(testnetConfig['LogLevel'], 'debug');
      expect(testnetConfig['Producer'], <String, dynamic>{
        'Index': 0,
        'KeyFilePath': 'pillar-key',
      });
      expect(testnetConfig['RPC'], <String, dynamic>{
        'EnableHTTP': true,
        'EnableWS': true,
      });
      expect(testnetConfig['Net'], <String, dynamic>{
        'ListenPort': 35995,
        'MaxPeers': 60,
        'Seeders': <String>[seeder],
      });
      expect(
        Directory(
          EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot),
        ).existsSync(),
        isTrue,
      );

      // Switch back to Chain 1 -> resets DataPath, clears GenesisFile and
      // removes non-mainnet Net.Seeders while keeping Net.ListenPort/MaxPeers.
      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
      );
      final Map<String, dynamic> mainnetConfig =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

      expect(mainnetConfig['DataPath'], path.normalize(tempRoot.absolute.path));
      expect(
        mainnetConfig['WalletPath'],
        path.normalize(path.join(tempRoot.absolute.path, 'wallet')),
      );
      expect(mainnetConfig['GenesisFile'], '');
      expect(mainnetConfig['Name'], 'my-pillar-node');
      expect(mainnetConfig['Producer'], <String, dynamic>{
        'Index': 0,
        'KeyFilePath': 'pillar-key',
      });
      expect(mainnetConfig['Net'], <String, dynamic>{
        'ListenPort': 35995,
        'MaxPeers': 60,
      });
    });

    test('sets empty Net.Seeders list on custom chain with no configured '
        'seeders so go-zenon does not dial mainnet seeders', () async {
      final String autoGenesisPath =
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          );
      writeGenesisFile(
        autoGenesisPath,
        contents: <String, dynamic>{'chainIdentifier': 73404},
      );

      // Verify auto-detection picks up <chainDataDir>/genesis.json.
      final EmbeddedNodeChainStatus status =
          EmbeddedNodeStorage.inspectChainStatus(
            73404,
            prefs: prefs,
            rootDir: tempRoot,
          );
      expect(status.isReadyToLaunch, isTrue);
      expect(status.isGenesisAutoDetected, isTrue);
      expect(status.effectiveGenesisFilePath, autoGenesisPath);

      final File configFile = await EmbeddedNodeStorage.prepareConfigForChain(
        73404,
        prefs: prefs,
        rootDir: tempRoot,
      );
      final Map<String, dynamic> written =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

      expect(
        written['GenesisFile'],
        path.normalize(File(autoGenesisPath).absolute.path),
      );
      expect(
        (written['Net'] as Map<String, dynamic>)['Seeders'],
        const <String>[],
      );
    });

    test('refuses to prepare config for non-mainnet chain when genesis is '
        'missing or invalid without touching existing config.json', () async {
      final File existingConfig = File(path.join(tempRoot.path, 'config.json'))
        ..writeAsStringSync('{"Name":"untouched"}');

      await expectLater(
        () => EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        ),
        throwsA(isA<EmbeddedNodeGenesisRequiredException>()),
      );
      expect(existingConfig.readAsStringSync(), '{"Name":"untouched"}');
    });

    test(
      'ignores symlinked <chainDataDir>/genesis.json during auto-detection',
      () {
        final File outsideGenesis = writeGenesisFile(
          path.join(tempRoot.path, 'outside.json'),
          contents: <String, dynamic>{'ChainIdentifier': 73404},
        );
        final String chainDir = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        Directory(chainDir).createSync(recursive: true);
        Link(
          path.join(chainDir, 'genesis.json'),
        ).createSync(outsideGenesis.path);

        final ({bool isAutoDetected, String? path}) resolved =
            EmbeddedNodeStorage.resolveGenesisFilePath(
              73404,
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(resolved.path, isNull);
        expect(resolved.isAutoDetected, isFalse);
      },
    );

    test('recovers gracefully from corrupt persisted chain configs JSON', () {
      prefs.store[kEmbeddedNodeChainConfigsKey] = '{not valid json';
      expect(EmbeddedNodeStorage.loadChainConfigs(prefs: prefs), isEmpty);
      expect(
        EmbeddedNodeStorage.getChainConfig(73404, prefs: prefs),
        const EmbeddedNodeChainConfig(),
      );
    });
  });

  group('EmbeddedNodeStorage.wipeChainData & calculateChainDataSizeBytes', () {
    void populateSyncArtifacts(String dirPath) {
      for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
        final File artifact = File(path.join(dirPath, dirName, 'data.bin'));
        artifact.parent.createSync(recursive: true);
        artifact.writeAsBytesSync(List<int>.filled(64, 1));
      }
      for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
        final File file = File(path.join(dirPath, fileName));
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(List<int>.filled(16, 2));
      }
    }

    test('wiping Chain 1 deletes ONLY allowlisted sync artifacts while '
        'preserving wallet/, cache/, config.json, genesis.json, and '
        'chains/chain-73404/', () async {
      final String chain1Dir = EmbeddedNodeStorage.dataPathForChainId(
        1,
        rootDir: tempRoot,
      );
      final String chain73404Dir = EmbeddedNodeStorage.dataPathForChainId(
        73404,
        rootDir: tempRoot,
      );
      populateSyncArtifacts(chain1Dir);
      populateSyncArtifacts(chain73404Dir);

      final File walletFile =
          File(path.join(tempRoot.path, 'wallet', 'my-wallet'))
            ..createSync(recursive: true)
            ..writeAsStringSync('encrypted-keystore');
      final File cacheFile =
          File(path.join(tempRoot.path, 'cache', 'htlc_swaps.sqlite'))
            ..createSync(recursive: true)
            ..writeAsStringSync('swaps-db');
      final File configFile = File(path.join(tempRoot.path, 'config.json'))
        ..writeAsStringSync('{"DataPath":"..."}');
      final File genesisFile = File(path.join(tempRoot.path, 'genesis.json'))
        ..writeAsStringSync('{"ChainIdentifier":1}');
      final File userExtra = File(path.join(tempRoot.path, 'notes.txt'))
        ..writeAsStringSync('keep-me');

      expect(
        EmbeddedNodeStorage.calculateChainDataSizeBytes(1, rootDir: tempRoot),
        4 * 64 + 2 * 16,
      );

      await EmbeddedNodeStorage.wipeChainData(1, rootDir: tempRoot);

      // All Chain 1 allowlisted sync artifacts are removed.
      for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
        expect(Directory(path.join(chain1Dir, dirName)).existsSync(), isFalse);
      }
      for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
        expect(File(path.join(chain1Dir, fileName)).existsSync(), isFalse);
      }
      expect(
        EmbeddedNodeStorage.calculateChainDataSizeBytes(1, rootDir: tempRoot),
        0,
      );

      // All non-allowlisted files and sibling chain directories are untouched.
      expect(walletFile.existsSync(), isTrue);
      expect(walletFile.readAsStringSync(), 'encrypted-keystore');
      expect(cacheFile.existsSync(), isTrue);
      expect(configFile.existsSync(), isTrue);
      expect(genesisFile.existsSync(), isTrue);
      expect(userExtra.existsSync(), isTrue);
      expect(
        File(path.join(chain73404Dir, 'nom', 'data.bin')).existsSync(),
        isTrue,
      );
    });

    test('wiping Chain 73404 deletes ONLY chains/chain-73404 sync artifacts '
        'while preserving Chain 1, wallet, cache, config.json, and '
        'chains/chain-73404/genesis.json', () async {
      final String chain1Dir = EmbeddedNodeStorage.dataPathForChainId(
        1,
        rootDir: tempRoot,
      );
      final String chain73404Dir = EmbeddedNodeStorage.dataPathForChainId(
        73404,
        rootDir: tempRoot,
      );
      populateSyncArtifacts(chain1Dir);
      populateSyncArtifacts(chain73404Dir);

      final File walletFile =
          File(path.join(tempRoot.path, 'wallet', 'my-wallet'))
            ..createSync(recursive: true)
            ..writeAsStringSync('encrypted-keystore');
      final File cacheFile =
          File(path.join(tempRoot.path, 'cache', 'shared_prefs.hive'))
            ..createSync(recursive: true)
            ..writeAsStringSync('prefs');
      final File configFile = File(path.join(tempRoot.path, 'config.json'))
        ..writeAsStringSync('{"DataPath":"..."}');
      final File chainGenesis = writeGenesisFile(
        path.join(chain73404Dir, 'genesis.json'),
        contents: <String, dynamic>{'ChainIdentifier': 73404},
      );

      await EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot);

      // Chain 73404 sync artifacts removed.
      for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
        expect(
          Directory(path.join(chain73404Dir, dirName)).existsSync(),
          isFalse,
        );
      }
      for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
        expect(File(path.join(chain73404Dir, fileName)).existsSync(), isFalse);
      }

      // Chain 73404 genesis.json preserved!
      expect(chainGenesis.existsSync(), isTrue);
      // Chain 1 DB, wallet, cache, config.json preserved!
      expect(
        File(path.join(chain1Dir, 'nom', 'data.bin')).existsSync(),
        isTrue,
      );
      expect(walletFile.existsSync(), isTrue);
      expect(cacheFile.existsSync(), isTrue);
      expect(configFile.existsSync(), isTrue);
    });

    test(
      'never follows top-level or nested symlinks inside allowlisted paths',
      () async {
        final Directory externalDir = await Directory.systemTemp.createTemp(
          'syrius_wipe_symlink_target_',
        );
        addTearDown(() async {
          if (externalDir.existsSync()) {
            await externalDir.delete(recursive: true);
          }
        });

        final File externalSecret = File(
          path.join(externalDir.path, 'secret.txt'),
        )..writeAsStringSync('do-not-delete');
        final File externalLockTarget = File(
          path.join(externalDir.path, 'external-lock'),
        )..writeAsStringSync('do-not-delete');

        final String chainDir = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        Directory(chainDir).createSync(recursive: true);

        // Top-level allowlisted dir as symlink -> externalDir
        Link(path.join(chainDir, 'consensus')).createSync(externalDir.path);
        // Top-level allowlisted file as symlink -> externalLockTarget
        Link(path.join(chainDir, 'LOCK')).createSync(externalLockTarget.path);
        // Real allowlisted dir containing a normal file AND a nested symlink
        final Directory nomDir = Directory(path.join(chainDir, 'nom'))
          ..createSync(recursive: true);
        final File normalDb = File(path.join(nomDir.path, 'regular.db'))
          ..writeAsStringSync('delete-me');
        Link(path.join(nomDir.path, 'escape')).createSync(externalDir.path);

        await EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot);

        // Regular file inside nom/ was deleted, but external symlink targets are
        // completely intact!
        expect(normalDb.existsSync(), isFalse);
        expect(externalSecret.existsSync(), isTrue);
        expect(externalSecret.readAsStringSync(), 'do-not-delete');
        expect(externalLockTarget.existsSync(), isTrue);
        expect(externalLockTarget.readAsStringSync(), 'do-not-delete');
      },
    );

    test('refuses to wipe if chains parent directory is a symlink', () async {
      final Directory externalDir = await Directory.systemTemp.createTemp(
        'syrius_chains_symlink_target_',
      );
      addTearDown(() async {
        if (externalDir.existsSync()) {
          await externalDir.delete(recursive: true);
        }
      });

      Link(path.join(tempRoot.path, 'chains')).createSync(externalDir.path);

      await expectLater(
        () => EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
          ),
        ),
      );
    });
  });
}
