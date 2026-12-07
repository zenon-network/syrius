import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/localized_syrius_exception.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../helpers/embedded_node_genesis_helper.dart';

typedef _TestPosixOpenNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Int32, ffi.VarArgs<()>);
typedef _TestPosixOpenDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _TestPosixFlockNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _TestPosixFlockDart = int Function(int, int);
typedef _TestPosixCloseNative = ffi.Int32 Function(ffi.Int32);
typedef _TestPosixCloseDart = int Function(int);

class _TestPosixFlockHolder {
  factory _TestPosixFlockHolder.acquire(String filePath) {
    final _TestPosixFlockHolder? holder = tryAcquire(filePath);
    if (holder == null) {
      throw StateError('Failed to acquire flock on $filePath');
    }
    return holder;
  }

  _TestPosixFlockHolder._(this._fd, this._flock, this._close);

  static _TestPosixFlockHolder? tryAcquire(String filePath) {
    final ffi.DynamicLibrary lib = ffi.DynamicLibrary.process();
    final _TestPosixOpenDart open = lib
        .lookupFunction<_TestPosixOpenNative, _TestPosixOpenDart>('open');
    final _TestPosixFlockDart flock = lib
        .lookupFunction<_TestPosixFlockNative, _TestPosixFlockDart>('flock');
    final _TestPosixCloseDart close = lib
        .lookupFunction<_TestPosixCloseNative, _TestPosixCloseDart>('close');

    final ffi.Pointer<pkg_ffi.Utf8> cPath = filePath.toNativeUtf8();
    try {
      const int oRdwr = 2;
      const int lockExNb = 2 | 4;
      final int fd = open(cPath, oRdwr);
      if (fd < 0) {
        return null;
      }
      final int rc = flock(fd, lockExNb);
      if (rc != 0) {
        close(fd);
        return null;
      }
      return _TestPosixFlockHolder._(fd, flock, close);
    } finally {
      pkg_ffi.calloc.free(cPath);
    }
  }

  int _fd;
  final _TestPosixFlockDart _flock;
  final _TestPosixCloseDart _close;

  void release() {
    if (_fd >= 0) {
      const int lockUn = 8;
      _flock(_fd, lockUn);
      _close(_fd);
      _fd = -1;
    }
  }
}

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
    test('accepts valid enode:// URLs with 128-hex-char ID and IPv4 or bracketed '
        'IPv6 literals (with optional discport)', () {
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://$kTestValidEnodeIdA@5.9.153.75:35995',
        ),
        isTrue,
      );
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://${kTestValidEnodeIdA.toUpperCase()}@192.0.2.10:35995?discport=35996',
        ),
        isTrue,
      );
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://$kTestValidEnodeIdB@[::1]:35995?discport=35996',
        ),
        isTrue,
      );
      expect(
        EmbeddedNodeStorage.isValidSeederUrl(
          'enode://$kTestValidEnodeIdB@[2001:db8::1]:35995',
        ),
        isTrue,
      );
    });

    test(
      'rejects short/wrong-length hex IDs, hostnames, bare IPv6, and invalid '
      'ports',
      () {
        final String shortHex127 = kTestValidEnodeIdA.substring(0, 127);
        const String longHex129 = '${kTestValidEnodeIdA}0';
        final List<String> invalid = <String>[
          '',
          'http://127.0.0.1:35995',
          'enode://@127.0.0.1:35995',
          'enode://abcdef1234@127.0.0.1:35995',
          'enode://$shortHex127@127.0.0.1:35995',
          'enode://$longHex129@127.0.0.1:35995',
          'enode://${kTestValidEnodeIdA.substring(0, 127)}g@127.0.0.1:35995',
          // Hostnames are rejected by go-zenon net.ParseIP
          'enode://$kTestValidEnodeIdA@seed.example.com:35995',
          'enode://$kTestValidEnodeIdA@localhost:35995',
          // Bare IPv6 without brackets & bracketed IPv4 are rejected
          'enode://$kTestValidEnodeIdA@::1:35995',
          'enode://$kTestValidEnodeIdA@[127.0.0.1]:35995',
          'enode://$kTestValidEnodeIdA@[not-ipv6]:35995',
          // Invalid IPv4 / ports / discport
          'enode://$kTestValidEnodeIdA@999.0.0.1:35995',
          'enode://$kTestValidEnodeIdA@127.0.0.1',
          'enode://$kTestValidEnodeIdA@127.0.0.1:0',
          'enode://$kTestValidEnodeIdA@127.0.0.1:70000',
          'enode://$kTestValidEnodeIdA@127.0.0.1:35995?discport=0',
          'enode://$kTestValidEnodeIdA@127.0.0.1:35995?discport=70000',
          'enode://$kTestValidEnodeIdA@:35995',
        ];
        for (final String url in invalid) {
          expect(
            EmbeddedNodeStorage.isValidSeederUrl(url),
            isFalse,
            reason: 'Expected invalid: $url',
          );
        }
      },
    );

    test(
      'parseAndValidateSeeders trims, deduplicates, and rejects bad URL',
      () {
        const String seederA = 'enode://$kTestValidEnodeIdA@127.0.0.1:35995';
        const String seederB = 'enode://$kTestValidEnodeIdB@[::1]:35995';
        final List<String> parsed = EmbeddedNodeStorage.parseAndValidateSeeders(
          <String>['  $seederA  ', '', seederA, seederB],
        );
        expect(parsed, <String>[seederA, seederB]);

        expect(
          () => EmbeddedNodeStorage.parseAndValidateSeeders(<String>[
            seederA,
            'enode://$kTestValidEnodeIdA@seed.example.com:35995',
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
    test('accepts complete go-zenon genesis files with PascalCase or camelCase '
        'keys and unquoted integer BalanceList amounts', () {
      final File pascalFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis_pascal.json'),
        chainId: 73404,
      );
      final File camelStringFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis_camel.json'),
        chainId: 73404,
        camelCaseKeys: true,
        stringBigInts: true,
      );

      expect(
        EmbeddedNodeStorage.validateGenesisFile(
          pascalFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        73404,
      );
      expect(
        EmbeddedNodeStorage.validateGenesisFile(
          camelStringFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        73404,
      );
    });

    test('rejects quoted decimal strings for BalanceList amounts (go-zenon '
        '*big.Int requires unquoted JSON integers)', () {
      final File quotedBalanceFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_balance.json'),
        chainId: 73404,
        stringBalanceListAmounts: true,
      );

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedBalanceFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
          ),
        ),
      );
    });

    test('rejects missing genesis file', () {
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          path.join(tempRoot.path, 'does_not_exist.json'),
          expectedChainId: 73404,
          rootDir: tempRoot,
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
      final File realGenesis = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'real.json'),
        chainId: 73404,
      );
      final Link symlink = Link(path.join(tempRoot.path, 'link_genesis.json'))
        ..createSync(realGenesis.path);
      final Directory dir = Directory(path.join(tempRoot.path, 'dir_genesis'))
        ..createSync();

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          symlink.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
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
          rootDir: tempRoot,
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
          rootDir: tempRoot,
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
            rootDir: tempRoot,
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
      final File wrongId = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'wrong_id.json'),
        chainId: 1,
      );

      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          missingKey.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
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
          rootDir: tempRoot,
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
          rootDir: tempRoot,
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

    test('rejects minimal genesis, missing required sections, and invalid '
        'SporkAddress', () {
      final Matcher invalidConfigMatcher = throwsA(
        isA<LocalizedSyriusException>().having(
          (LocalizedSyriusException e) => e.code,
          'code',
          SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
        ),
      );

      final File minimal = writeGenesisFile(
        path.join(tempRoot.path, 'minimal.json'),
        contents: <String, dynamic>{'ChainIdentifier': 73404},
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          minimal.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      for (final String section in const <String>[
        'SporkAddress',
        'GenesisBlocks',
        'TokenConfig',
        'PillarConfig',
        'PlasmaConfig',
        'SwapConfig',
      ]) {
        final Map<String, dynamic> missingSection =
            buildValidGoZenonGenesisJson(chainId: 73404)..remove(section);
        final File file = writeGenesisFile(
          path.join(tempRoot.path, 'missing_$section.json'),
          contents: missingSection,
        );
        expect(
          () => EmbeddedNodeStorage.validateGenesisFile(
            file.path,
            expectedChainId: 73404,
            rootDir: tempRoot,
          ),
          invalidConfigMatcher,
          reason: 'Expected rejection when $section is missing',
        );
      }

      final Map<String, dynamic> badSpork = buildValidGoZenonGenesisJson(
        chainId: 73404,
      )..['SporkAddress'] = 'not-a-zenon-address';
      final File badSporkFile = writeGenesisFile(
        path.join(tempRoot.path, 'bad_spork.json'),
        contents: badSpork,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          badSporkFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );
    });

    test('enforces CheckPlasmaInfo, CheckSwapAccount, CheckPillarBalance, and '
        'CheckTokenTotalSupply invariants', () {
      final Matcher invalidConfigMatcher = throwsA(
        isA<LocalizedSyriusException>().having(
          (LocalizedSyriusException e) => e.code,
          'code',
          SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
        ),
      );

      // 1. Plasma fusion sum mismatch
      final Map<String, dynamic> badPlasma = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      ((badPlasma['PlasmaConfig'] as Map<String, dynamic>)['Fusions']
              as List<dynamic>)
          .add(<String, dynamic>{
            'Address': kTestGenesisUserAddress,
            'Amount': 123,
          });
      final File badPlasmaFile = writeGenesisFile(
        path.join(tempRoot.path, 'bad_plasma.json'),
        contents: badPlasma,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          badPlasmaFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // 2. Pillar balance mismatch
      final Map<String, dynamic> badPillar = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      ((badPillar['PillarConfig'] as Map<String, dynamic>)['Pillars']
              as List<dynamic>)
          .add(<String, dynamic>{'Name': 'P2', 'Amount': 999});
      final File badPillarFile = writeGenesisFile(
        path.join(tempRoot.path, 'bad_pillar.json'),
        contents: badPillar,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          badPillarFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // 3. SwapContract non-zero balance
      final Map<String, dynamic> badSwap = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      final List<dynamic> swapBlocks =
          (badSwap['GenesisBlocks'] as Map<String, dynamic>)['Blocks']
              as List<dynamic>;
      for (final Object? rawBlock in swapBlocks) {
        final Map<String, dynamic> block = rawBlock! as Map<String, dynamic>;
        if (block['Address'] == swapAddress.toString()) {
          (block['BalanceList'] as Map<String, dynamic>)[znnTokenStandard] =
              100;
        }
      }
      final File badSwapFile = writeGenesisFile(
        path.join(tempRoot.path, 'bad_swap.json'),
        contents: badSwap,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          badSwapFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // 4. Token TotalSupply mismatch
      final Map<String, dynamic> badSupply = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((badSupply['TokenConfig'] as Map<String, dynamic>)['Tokens']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['TotalSupply'] =
          999999;
      final File badSupplyFile = writeGenesisFile(
        path.join(tempRoot.path, 'bad_supply.json'),
        contents: badSupply,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          badSupplyFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // 5. Undeclared token in GenesisBlocks
      final Map<String, dynamic> undeclaredToken = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      final List<dynamic> undeclaredBlocks =
          (undeclaredToken['GenesisBlocks'] as Map<String, dynamic>)['Blocks']
              as List<dynamic>;
      final Map<String, dynamic> userBlock =
          undeclaredBlocks.last as Map<String, dynamic>;
      (userBlock['BalanceList'] as Map<String, dynamic>)[emptyTokenStandard] =
          42;
      final File undeclaredTokenFile = writeGenesisFile(
        path.join(tempRoot.path, 'undeclared_token.json'),
        contents: undeclaredToken,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          undeclaredTokenFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );
    });

    test('rejects custom genesisFilePath inside wiped sync directories while '
        'accepting chain-root genesis.json and external paths', () async {
      final String chainDir = EmbeddedNodeStorage.dataPathForChainId(
        73404,
        rootDir: tempRoot,
      );
      final File chainRootGenesis = writeValidGoZenonGenesisFile(
        path.join(chainDir, 'genesis.json'),
        chainId: 73404,
      );
      final File insideNomGenesis = writeValidGoZenonGenesisFile(
        path.join(chainDir, 'nom', 'genesis.json'),
        chainId: 73404,
      );
      final File insideLogGenesis = writeValidGoZenonGenesisFile(
        path.join(chainDir, 'log', 'nested', 'genesis.json'),
        chainId: 73404,
      );
      final File insideChain1NomGenesis = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'nom', 'genesis.json'),
        chainId: 1,
      );

      // Chain-root <chainDataDir>/genesis.json is accepted.
      expect(
        EmbeddedNodeStorage.validateGenesisFile(
          chainRootGenesis.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        73404,
      );

      // Paths inside wiped sync dirs are rejected in validateGenesisFile and
      // saveChainConfig.
      for (final File badFile in <File>[insideNomGenesis, insideLogGenesis]) {
        expect(
          () => EmbeddedNodeStorage.validateGenesisFile(
            badFile.path,
            expectedChainId: 73404,
            rootDir: tempRoot,
          ),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
            ),
          ),
        );
        await expectLater(
          () => EmbeddedNodeStorage.saveChainConfig(
            73404,
            EmbeddedNodeChainConfig(genesisFilePath: badFile.path),
            prefs: prefs,
            rootDir: tempRoot,
          ),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
            ),
          ),
        );
      }

      // Chain 1 rootDir/nom/genesis.json is also rejected.
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          insideChain1NomGenesis.path,
          expectedChainId: 1,
          rootDir: tempRoot,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
          ),
        ),
      );
    });

    test(
      'rejects genesis paths inside ANOTHER managed chain sync directory '
      'while allowing sibling chain-root genesis.json and external paths',
      () async {
        final String chain73404Dir = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        final String chain3Dir = EmbeddedNodeStorage.dataPathForChainId(
          3,
          rootDir: tempRoot,
        );
        final File insideOtherChainNom = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'nom', 'genesis.json'),
          chainId: 3,
        );
        final File insideOtherChainConsensus = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'consensus', 'sub', 'genesis.json'),
          chainId: 3,
        );
        final File otherChainRootGenesis = writeValidGoZenonGenesisFile(
          path.join(chain73404Dir, 'genesis.json'),
          chainId: 3,
        );
        final Directory externalDir = await Directory.systemTemp.createTemp(
          'syrius_external_genesis_test_',
        );
        addTearDown(() async {
          if (externalDir.existsSync()) {
            await externalDir.delete(recursive: true);
          }
        });
        final File externalGenesis = writeValidGoZenonGenesisFile(
          path.join(externalDir.path, 'nom', 'genesis.json'),
          chainId: 3,
        );

        // Chain 3 rejects paths inside chains/chain-73404/(nom|consensus)
        // whether validated via rootDir or derived from chainDataPath.
        for (final File blocked in <File>[
          insideOtherChainNom,
          insideOtherChainConsensus,
        ]) {
          expect(
            () => EmbeddedNodeStorage.validateGenesisFile(
              blocked.path,
              expectedChainId: 3,
              rootDir: tempRoot,
            ),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
              ),
            ),
          );
          expect(
            () => EmbeddedNodeStorage.validateGenesisFile(
              blocked.path,
              expectedChainId: 3,
              chainDataPath: chain3Dir,
            ),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeGenesisInsideWipedDir,
              ),
            ),
          );
        }

        // Chain 3 still accepts chains/chain-73404/genesis.json and external
        // paths (even if an external path happens to contain a `nom/` segment).
        expect(
          EmbeddedNodeStorage.validateGenesisFile(
            otherChainRootGenesis.path,
            expectedChainId: 3,
            rootDir: tempRoot,
          ),
          3,
        );
        expect(
          EmbeddedNodeStorage.validateGenesisFile(
            externalGenesis.path,
            expectedChainId: 3,
            rootDir: tempRoot,
          ),
          3,
        );
      },
    );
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

      final File customGenesis = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'custom-73404-genesis.json'),
        chainId: 73404,
      );
      const String seeder = 'enode://$kTestValidEnodeIdA@192.0.2.10:35995';
      await EmbeddedNodeStorage.saveChainConfig(
        73404,
        EmbeddedNodeChainConfig(
          genesisFilePath: customGenesis.path,
          seeders: const <String>[seeder],
        ),
        prefs: prefs,
        rootDir: tempRoot,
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

    test(
      'deduplicates case-insensitive managed keys in pre-existing config.json '
      'across custom chain and Chain 1 while preserving unrelated Net keys',
      () async {
        const String oldSeeder =
            'enode://$kTestValidEnodeIdB@198.51.100.1:35995';
        const String newSeeder = 'enode://$kTestValidEnodeIdA@192.0.2.20:35995';
        final File configFile = File(path.join(tempRoot.path, 'config.json'))
          ..writeAsStringSync(
            json.encode(<String, dynamic>{
              'dataPath': '/stale/lowercase/data',
              'DATAPATH': '/stale/upper/data',
              'walletPath': '/stale/wallet',
              'genesisFile': '/stale/genesis.json',
              'Name': 'keep-me',
              'net': <String, dynamic>{
                'ListenPort': 35995,
                'seeders': <String>[oldSeeder],
                'SEEDERS': <String>[oldSeeder],
              },
              'NET': <String, dynamic>{'MaxPeers': 55},
            }),
          );

        final File customGenesis = writeValidGoZenonGenesisFile(
          path.join(tempRoot.path, 'chain-73404-genesis.json'),
          chainId: 73404,
        );
        await EmbeddedNodeStorage.saveChainConfig(
          73404,
          EmbeddedNodeChainConfig(
            genesisFilePath: customGenesis.path,
            seeders: const <String>[newSeeder],
          ),
          prefs: prefs,
          rootDir: tempRoot,
        );

        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final Map<String, dynamic> customWritten =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

        expect(customWritten.containsKey('dataPath'), isFalse);
        expect(customWritten.containsKey('DATAPATH'), isFalse);
        expect(customWritten.containsKey('walletPath'), isFalse);
        expect(customWritten.containsKey('genesisFile'), isFalse);
        expect(customWritten.containsKey('net'), isFalse);
        expect(customWritten.containsKey('NET'), isFalse);
        expect(
          customWritten['DataPath'],
          EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot),
        );
        expect(
          customWritten['WalletPath'],
          path.normalize(path.join(tempRoot.absolute.path, 'wallet')),
        );
        expect(
          customWritten['GenesisFile'],
          path.normalize(customGenesis.absolute.path),
        );
        expect(customWritten['Name'], 'keep-me');
        expect(customWritten['Net'], <String, dynamic>{
          'ListenPort': 35995,
          'MaxPeers': 55,
          'Seeders': <String>[newSeeder],
        });

        // Write lowercase net/seeders again and switch to Chain 1 -> all
        // case-insensitive Seeders aliases are removed while unrelated Net
        // keys stay intact.
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{
            'dataPath': '/stale/again',
            'genesisFile': '/stale/genesis.json',
            'net': <String, dynamic>{
              'ListenPort': 35995,
              'seeders': <String>[oldSeeder],
            },
          }),
        );
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final Map<String, dynamic> mainnetWritten =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(mainnetWritten.containsKey('dataPath'), isFalse);
        expect(mainnetWritten.containsKey('genesisFile'), isFalse);
        expect(mainnetWritten.containsKey('net'), isFalse);
        expect(mainnetWritten['GenesisFile'], '');
        expect(mainnetWritten['Net'], <String, dynamic>{'ListenPort': 35995});

        // If lowercase `net` only contained `seeders`, Chain 1 removes `Net`
        // completely rather than leaving an empty object.
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{
            'net': <String, dynamic>{
              'seeders': <String>[oldSeeder],
            },
          }),
        );
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final Map<String, dynamic> cleanedMainnet =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(cleanedMainnet.containsKey('net'), isFalse);
        expect(cleanedMainnet.containsKey('Net'), isFalse);
      },
    );

    test('sets empty Net.Seeders list on custom chain with no configured '
        'seeders so go-zenon does not dial mainnet seeders', () async {
      final String autoGenesisPath =
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          );
      writeValidGoZenonGenesisFile(
        autoGenesisPath,
        chainId: 73404,
        camelCaseKeys: true,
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
        final File outsideGenesis = writeValidGoZenonGenesisFile(
          path.join(tempRoot.path, 'outside.json'),
          chainId: 73404,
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
      final File genesisFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis.json'),
        chainId: 1,
      );
      final File userExtra = File(path.join(tempRoot.path, 'notes.txt'))
        ..writeAsStringSync('keep-me');

      expect(
        EmbeddedNodeStorage.calculateChainDataSizeBytes(1, rootDir: tempRoot),
        EmbeddedNodeStorage.wipeableDirectories.length * 64 +
            EmbeddedNodeStorage.wipeableFiles.length * 16,
      );

      await EmbeddedNodeStorage.wipeChainData(1, rootDir: tempRoot);

      // All Chain 1 allowlisted sync artifacts are removed while `.lock` is
      // preserved in place (held exclusively during the wipe and released
      // afterward, matching go-zenon).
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
      final File chainGenesis = writeValidGoZenonGenesisFile(
        path.join(chain73404Dir, 'genesis.json'),
        chainId: 73404,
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
      'detects real OS-level BSD flock on .lock and nom/LOCK and deletes ZERO '
      'files until the external lock is released',
      () async {
        final String chainDir = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        populateSyncArtifacts(chainDir);
        final File nomLock = File(path.join(chainDir, 'nom', 'LOCK'))
          ..writeAsStringSync('');
        final File rootDotLock = File(path.join(chainDir, '.lock'))
          ..writeAsStringSync('');

        void expectAllArtifactsIntact() {
          for (final String dirName
              in EmbeddedNodeStorage.wipeableDirectories) {
            expect(
              File(path.join(chainDir, dirName, 'data.bin')).existsSync(),
              isTrue,
              reason: '$dirName/data.bin must remain untouched when locked',
            );
          }
          for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
            expect(
              File(path.join(chainDir, fileName)).existsSync(),
              isTrue,
              reason: '$fileName must remain untouched when locked',
            );
          }
          expect(nomLock.existsSync(), isTrue);
          expect(rootDotLock.existsSync(), isTrue);
        }

        if (Platform.isMacOS || Platform.isLinux) {
          // 1. Hold real OS flock(LOCK_EX | LOCK_NB) on <chainDir>/.lock
          final _TestPosixFlockHolder rootLockHolder =
              _TestPosixFlockHolder.acquire(rootDotLock.path);
          addTearDown(rootLockHolder.release);

          await expectLater(
            () => EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeDataInUse,
              ),
            ),
          );
          expectAllArtifactsIntact();
          rootLockHolder.release();

          // 2. Hold real OS flock(LOCK_EX | LOCK_NB) on <chainDir>/nom/LOCK
          final _TestPosixFlockHolder nomLockHolder =
              _TestPosixFlockHolder.acquire(nomLock.path);
          addTearDown(nomLockHolder.release);

          await expectLater(
            () => EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeDataInUse,
              ),
            ),
          );
          expectAllArtifactsIntact();
          nomLockHolder.release();

          // 3. Once locks are released, wipe holds `.lock` exclusively across
          //    deletions, removes every allowlisted artifact, and releases
          //    `.lock` cleanly afterward.
          bool dotLockHeldDuringWipe = false;
          await EmbeddedNodeStorage.wipeChainData(
            73404,
            rootDir: tempRoot,
            onBeforeDelete: (String dirPath) {
              final String lockPath = path.join(dirPath, '.lock');
              final _TestPosixFlockHolder? competing =
                  _TestPosixFlockHolder.tryAcquire(lockPath);
              if (competing != null) {
                competing.release();
                dotLockHeldDuringWipe = false;
              } else {
                dotLockHeldDuringWipe = true;
              }
            },
          );
          expect(dotLockHeldDuringWipe, isTrue);
          for (final String dirName
              in EmbeddedNodeStorage.wipeableDirectories) {
            expect(
              Directory(path.join(chainDir, dirName)).existsSync(),
              isFalse,
            );
          }
          for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
            expect(File(path.join(chainDir, fileName)).existsSync(), isFalse);
          }
          expect(rootDotLock.existsSync(), isTrue);

          // `.lock` must be unlocked after wipe completes so a subsequent
          // go-zenon launch can acquire it immediately.
          _TestPosixFlockHolder.acquire(rootDotLock.path).release();
        } else {
          // Cross-platform fallback probe verification on non-POSIX hosts.
          await expectLater(
            () => EmbeddedNodeStorage.wipeChainData(
              73404,
              rootDir: tempRoot,
              lockProbe: (String lockPath) => lockPath == nomLock.path,
            ),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeDataInUse,
              ),
            ),
          );
          expectAllArtifactsIntact();
        }
      },
    );

    test(
      'aborts wipe without deleting any sibling artifacts when any allowlisted '
      'entry (top-level or nested) is a symlink and never touches targets',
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

        // 1. Top-level symlinked `nom` -> throws embeddedNodeSymlinkBlocked
        //    and leaves sibling `consensus/data.bin` and `LOCK` untouched.
        final String chainDirA = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        Directory(chainDirA).createSync(recursive: true);
        Link(path.join(chainDirA, 'nom')).createSync(externalDir.path);
        final File siblingConsensus =
            File(path.join(chainDirA, 'consensus', 'data.bin'))
              ..parent.createSync(recursive: true)
              ..writeAsStringSync('keep-sibling');
        final File siblingLock = File(path.join(chainDirA, 'LOCK'))
          ..writeAsStringSync('keep-lock');

        await expectLater(
          () => EmbeddedNodeStorage.wipeChainData(73404, rootDir: tempRoot),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeSymlinkBlocked,
            ),
          ),
        );
        expect(siblingConsensus.existsSync(), isTrue);
        expect(siblingLock.existsSync(), isTrue);
        expect(externalSecret.existsSync(), isTrue);
        expect(externalSecret.readAsStringSync(), 'do-not-delete');

        // 2. Top-level symlinked file (`LOCK`) -> throws and deletes nothing.
        final String chainDirB = EmbeddedNodeStorage.dataPathForChainId(
          73405,
          rootDir: tempRoot,
        );
        Directory(chainDirB).createSync(recursive: true);
        Link(path.join(chainDirB, 'LOCK')).createSync(externalLockTarget.path);
        final File nomDbB = File(path.join(chainDirB, 'nom', 'regular.db'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('keep-me');

        await expectLater(
          () => EmbeddedNodeStorage.wipeChainData(73405, rootDir: tempRoot),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeSymlinkBlocked,
            ),
          ),
        );
        expect(nomDbB.existsSync(), isTrue);
        expect(externalLockTarget.existsSync(), isTrue);
        expect(externalLockTarget.readAsStringSync(), 'do-not-delete');

        // 3. Nested symlink inside real `nom/` -> throws in pre-flight and
        //    deletes zero files (even `nom/regular.db` remains intact).
        final String chainDirC = EmbeddedNodeStorage.dataPathForChainId(
          73406,
          rootDir: tempRoot,
        );
        final Directory nomDirC = Directory(path.join(chainDirC, 'nom'))
          ..createSync(recursive: true);
        final File normalDbC = File(path.join(nomDirC.path, 'regular.db'))
          ..writeAsStringSync('do-not-partial-wipe');
        Link(path.join(nomDirC.path, 'escape')).createSync(externalDir.path);

        await expectLater(
          () => EmbeddedNodeStorage.wipeChainData(73406, rootDir: tempRoot),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeSymlinkBlocked,
            ),
          ),
        );
        expect(normalDbC.existsSync(), isTrue);
        expect(externalSecret.existsSync(), isTrue);
        expect(externalSecret.readAsStringSync(), 'do-not-delete');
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
