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
        'keys and unquoted integer BigInt amounts', () {
      final File pascalFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis_pascal.json'),
        chainId: 73404,
      );
      final File camelFile = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'genesis_camel.json'),
        chainId: 73404,
        camelCaseKeys: true,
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
          camelFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        73404,
      );
    });

    test('rejects quoted decimal strings for BalanceList and non-BalanceList '
        '*big.Int amounts (go-zenon requires unquoted JSON integers)', () {
      final Matcher invalidConfigMatcher = throwsA(
        isA<LocalizedSyriusException>().having(
          (LocalizedSyriusException e) => e.code,
          'code',
          SyriusErrorCode.embeddedNodeGenesisInvalidConfig,
        ),
      );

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
        invalidConfigMatcher,
      );

      // Quote PillarConfig.Pillars[0].Amount only
      final Map<String, dynamic> quotedPillar = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((quotedPillar['PillarConfig'] as Map<String, dynamic>)['Pillars']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['Amount'] =
          '1500000000000';
      final File quotedPillarFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_pillar.json'),
        contents: quotedPillar,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedPillarFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // Quote TokenConfig.Tokens[0].TotalSupply only
      final Map<String, dynamic> quotedSupply = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((quotedSupply['TokenConfig'] as Map<String, dynamic>)['Tokens']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['TotalSupply'] =
          '10000000000000';
      final File quotedSupplyFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_supply.json'),
        contents: quotedSupply,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedSupplyFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // Quote optional TokenConfig.Tokens[0].MaxSupply
      final Map<String, dynamic> quotedMaxSupply = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((quotedMaxSupply['TokenConfig'] as Map<String, dynamic>)['Tokens']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['MaxSupply'] =
          '90000000000000';
      final File quotedMaxSupplyFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_max_supply.json'),
        contents: quotedMaxSupply,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedMaxSupplyFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      // Quote PlasmaConfig.Fusions[0].Amount and SwapConfig.Entries[0].Znn/Qsr
      final Map<String, dynamic> quotedFusion = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((quotedFusion['PlasmaConfig'] as Map<String, dynamic>)['Fusions']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['Amount'] =
          '5000000000000';
      final File quotedFusionFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_fusion.json'),
        contents: quotedFusion,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedFusionFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
      );

      final Map<String, dynamic> quotedSwap = buildValidGoZenonGenesisJson(
        chainId: 73404,
      );
      (((quotedSwap['SwapConfig'] as Map<String, dynamic>)['Entries']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>)['Znn'] =
          '200000000';
      final File quotedSwapFile = writeGenesisFile(
        path.join(tempRoot.path, 'genesis_quoted_swap.json'),
        contents: quotedSwap,
      );
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          quotedSwapFile.path,
          expectedChainId: 73404,
          rootDir: tempRoot,
        ),
        invalidConfigMatcher,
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

      // Prepare for Chain 73404 (requires approval because Producer is present)
      await expectLater(
        () => EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeExternalConfigProtected,
          ),
        ),
      );
      expect(
        File(
          EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
        ).existsSync(),
        isFalse,
      );

      final File configFile = await EmbeddedNodeStorage.prepareConfigForChain(
        73404,
        prefs: prefs,
        rootDir: tempRoot,
        allowModifyExternalConfig: true,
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
        path.normalize(customGenesis.resolveSymbolicLinksSync()),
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

      // Switch back to Chain 1 -> restores pre-Syrius config (removes
      // Syrius-added DataPath/WalletPath/GenesisFile/Net.Seeders while keeping
      // Producer, RPC, Name, LogLevel, and Net.ListenPort/MaxPeers).
      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
        allowModifyExternalConfig: true,
      );
      final Map<String, dynamic> mainnetConfig =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

      expect(mainnetConfig.containsKey('DataPath'), isFalse);
      expect(mainnetConfig.containsKey('WalletPath'), isFalse);
      expect(mainnetConfig.containsKey('GenesisFile'), isFalse);
      expect(mainnetConfig['Name'], 'my-pillar-node');
      expect(mainnetConfig['Producer'], <String, dynamic>{
        'Index': 0,
        'KeyFilePath': 'pillar-key',
      });
      expect(mainnetConfig['Net'], <String, dynamic>{
        'ListenPort': 35995,
        'MaxPeers': 60,
      });
      expect(
        File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        ).existsSync(),
        isFalse,
      );
    });

    test(
      'deduplicates case-insensitive managed keys in pre-existing config.json '
      'across custom chain and Chain 1 while preserving unrelated Net keys, '
      'key order, and Go Unicode case folding',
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
              'Net': <String, dynamic>{
                'ListenPort': 35995,
                '\u017feeders': <String>[oldSeeder],
                'seeders': <String>[oldSeeder],
              },
              'net': <String, dynamic>{
                'ListenPort': 45995,
                'MaxPeers': 55,
                'SEEDERS': <String>[oldSeeder],
              },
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
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> customWritten =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;

        expect(customWritten.containsKey('dataPath'), isFalse);
        expect(customWritten.containsKey('DATAPATH'), isFalse);
        expect(customWritten.containsKey('walletPath'), isFalse);
        expect(customWritten.containsKey('genesisFile'), isFalse);
        expect(customWritten.containsKey('net'), isFalse);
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
          path.normalize(customGenesis.resolveSymbolicLinksSync()),
        );
        expect(customWritten['Name'], 'keep-me');
        // Original key order preserved ("Net" then "net" -> ListenPort: 45995)
        // and Unicode `\u017feeders` ('ſeeders') cleaned up!
        expect(customWritten['Net'], <String, dynamic>{
          'ListenPort': 45995,
          'MaxPeers': 55,
          'Seeders': <String>[newSeeder],
        });

        // Switch back to Chain 1 -> restores original pre-Syrius keys.
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> restoredMainnet =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(restoredMainnet['DATAPATH'], '/stale/upper/data');
        expect(restoredMainnet['walletPath'], '/stale/wallet');
        expect(restoredMainnet['genesisFile'], '/stale/genesis.json');
        expect(restoredMainnet['net'], <String, dynamic>{
          'ListenPort': 45995,
          'MaxPeers': 55,
          'SEEDERS': <String>[oldSeeder],
        });

        // Legacy fallback when `.syrius-config-state.json` is absent but
        // DataPath points to `<rootDir>/chains/chain-73404` -> removes
        // DataPath, GenesisFile, and Unicode/ASCII Seeders while preserving
        // custom WalletPath and unrelated Net keys.
        final String managedChainDir = EmbeddedNodeStorage.dataPathForChainId(
          73404,
          rootDir: tempRoot,
        );
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{
            'DataPath': managedChainDir,
            'WalletPath': '/custom/wallet',
            'GenesisFile': '/stale/genesis.json',
            'net': <String, dynamic>{
              'ListenPort': 35995,
              '\u017feeders': <String>[oldSeeder],
            },
          }),
        );
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> cleanedLegacy =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(cleanedLegacy.containsKey('DataPath'), isFalse);
        expect(cleanedLegacy.containsKey('GenesisFile'), isFalse);
        expect(cleanedLegacy['WalletPath'], '/custom/wallet');
        expect(cleanedLegacy['Net'], <String, dynamic>{'ListenPort': 35995});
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
        path.normalize(File(autoGenesisPath).resolveSymbolicLinksSync()),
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
        ..writeAsStringSync(
          json.encode(<String, dynamic>{'DataPath': chain1Dir}),
        );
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
        ..writeAsStringSync(
          json.encode(<String, dynamic>{'DataPath': chain1Dir}),
        );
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

    test('aborts wipe in preflight without deleting sibling artifacts when an '
        'allowlisted directory is a regular file or an allowlisted file is a '
        'directory', () async {
      // 1. Regular file named `nom` alongside real `consensus/` and `LOCK`.
      final String chainDirA = EmbeddedNodeStorage.dataPathForChainId(
        73407,
        rootDir: tempRoot,
      );
      Directory(chainDirA).createSync(recursive: true);
      final File wrongTypeNom = File(path.join(chainDirA, 'nom'))
        ..writeAsStringSync('not-a-dir');
      final File siblingConsensus =
          File(path.join(chainDirA, 'consensus', 'db.bin'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('keep-me');
      final File siblingLock = File(path.join(chainDirA, 'LOCK'))
        ..writeAsStringSync('keep-lock');

      await expectLater(
        () => EmbeddedNodeStorage.wipeChainData(73407, rootDir: tempRoot),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
          ),
        ),
      );
      expect(wrongTypeNom.existsSync(), isTrue);
      expect(siblingConsensus.existsSync(), isTrue);
      expect(siblingLock.existsSync(), isTrue);

      // 2. Directory named `LOCK` alongside real `nom/` and `network/`.
      final String chainDirB = EmbeddedNodeStorage.dataPathForChainId(
        73408,
        rootDir: tempRoot,
      );
      Directory(path.join(chainDirB, 'LOCK')).createSync(recursive: true);
      final File siblingNom = File(path.join(chainDirB, 'nom', 'db.bin'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('keep-nom');

      await expectLater(
        () => EmbeddedNodeStorage.wipeChainData(73408, rootDir: tempRoot),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
          ),
        ),
      );
      expect(siblingNom.existsSync(), isTrue);

      // 3. Directory named `.lock` alongside real `nom/`.
      final String chainDirC = EmbeddedNodeStorage.dataPathForChainId(
        73409,
        rootDir: tempRoot,
      );
      Directory(path.join(chainDirC, '.lock')).createSync(recursive: true);
      final File siblingNomC = File(path.join(chainDirC, 'nom', 'db.bin'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('keep-nom-c');

      await expectLater(
        () => EmbeddedNodeStorage.wipeChainData(73409, rootDir: tempRoot),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeDataPathInvalidType,
          ),
        ),
      );
      expect(siblingNomC.existsSync(), isTrue);
    });
  });

  group(
    'Shared config.json protection, backup, state restore & POSIX modes',
    () {
    test(
      'Chain 1 with no overrides leaves absent config.json uncreated and '
      'leaves existing standalone config.json completely untouched',
      () async {
        // 1. Absent config.json -> stays absent, stale state file removed.
        final File staleState = File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        )..writeAsStringSync('{"version":1}');
        final File resultAbsent =
            await EmbeddedNodeStorage.prepareConfigForChain(
              1,
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(resultAbsent.existsSync(), isFalse);
        expect(staleState.existsSync(), isFalse);

        // 2. Existing standalone config.json with Producer + custom DataPath
        //    + custom WalletPath + Net.Seeders -> completely untouched
        //    (bytes, mtime, permissions, no backup created).
        const String originalRaw =
            '{\n'
            '  "DataPath": "/ssd/znnd-data",\n'
            '  "WalletPath": "/ssd/znnd-wallet",\n'
            '  "Producer": '
            '{"Index": 0, "KeyFilePath": "pillar", "Password": "secret"},\n'
            '  "Net": '
            '{"Seeders": ["enode://$kTestValidEnodeIdA@192.0.2.1:35995"]}\n'
            '}\n';
        final File configFile = File(
          EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot),
        )..writeAsStringSync(originalRaw);
        if (Platform.isMacOS || Platform.isLinux) {
          Process.runSync('chmod', <String>['600', configFile.path]);
        }
        final DateTime pastMtime = DateTime.now().subtract(
          const Duration(minutes: 5),
        );
        configFile.setLastModifiedSync(pastMtime);
        final DateTime recordedMtime = configFile.lastModifiedSync();

        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );

        expect(configFile.readAsStringSync(), originalRaw);
        expect(configFile.lastModifiedSync(), recordedMtime);
        expect(
          File(
            EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
          ).existsSync(),
          isFalse,
        );
        if (Platform.isMacOS || Platform.isLinux) {
          expect(configFile.statSync().mode & 0x1FF, 0x180);
        }
      },
    );

    test(
      'tracks ONLY Syrius-written keys across multi-chain switches, never '
      'copies Producer/passwords into state file, preserves manual operator '
      'edits on restore, and deletes Syrius-created empty config on Chain 1',
      () async {
        // Part A: Syrius creates config.json from scratch -> Chain 73404 ->
        // Chain 1 deletes config.json and state file cleanly.
        final File genesis73404 = writeValidGoZenonGenesisFile(
          path.join(tempRoot.path, 'g73404.json'),
          chainId: 73404,
        );
        final File genesis42 = writeValidGoZenonGenesisFile(
          path.join(tempRoot.path, 'g42.json'),
          chainId: 42,
        );
        await EmbeddedNodeStorage.saveChainConfig(
          73404,
          EmbeddedNodeChainConfig(genesisFilePath: genesis73404.path),
          prefs: prefs,
          rootDir: tempRoot,
        );
        await EmbeddedNodeStorage.saveChainConfig(
          42,
          EmbeddedNodeChainConfig(genesisFilePath: genesis42.path),
          prefs: prefs,
          rootDir: tempRoot,
        );

        final File configFile = await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final File stateFile = File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        );
        expect(configFile.existsSync(), isTrue);
        expect(stateFile.existsSync(), isTrue);
        expect(
          File(
            EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
          ).existsSync(),
          isFalse,
        );

        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );
        expect(configFile.existsSync(), isFalse);
        expect(stateFile.existsSync(), isFalse);

        // Part B: Pre-existing standalone config with Producer + Password +
        // custom DataPath -> Chain 42 -> Chain 73404 -> operator manually
        // edits WalletPath -> return to Chain 1 restores DataPath/GenesisFile/
        // Net.Seeders while keeping manual WalletPath edit, never leaking
        // Producer/Password into .syrius-config-state.json!
        const String originalJson =
            '{\n'
            '  "DataPath": "/custom/znnd/data",\n'
            '  "Producer": '
            '{"KeyFilePath": "pillar", "Password": "super-secret-password"},\n'
            '  "RPC": {"EnableWS": true}\n'
            '}\n';
        configFile.writeAsStringSync(originalJson);

        // Approve via fingerprint-based API.
        final EmbeddedNodeExternalConfigInfo beforeApproval =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(beforeApproval.hasStandaloneConfig, isTrue);
        expect(beforeApproval.hasProducerSection, isTrue);
        expect(beforeApproval.customDataPath, '/custom/znnd/data');
        expect(beforeApproval.requiresConfirmationBeforeRewrite, isTrue);

        await EmbeddedNodeStorage.approveExternalConfigModification(
          prefs: prefs,
          rootDir: tempRoot,
        );
        final EmbeddedNodeExternalConfigInfo afterApproval =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(afterApproval.modificationApproved, isTrue);
        expect(afterApproval.requiresConfirmationBeforeRewrite, isFalse);

        // Switch to Chain 42, then Chain 73404 (backup stays immutable).
        await EmbeddedNodeStorage.prepareConfigForChain(
          42,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final File backupFile = File(
          EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
        );
        expect(backupFile.existsSync(), isTrue);
        expect(backupFile.readAsStringSync(), originalJson);
        expect(
          stateFile.readAsStringSync(),
          isNot(contains('super-secret-password')),
        );
        expect(stateFile.readAsStringSync(), isNot(contains('Producer')));

        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        );
        // Backup must remain immutable pre-Syrius bytes.
        expect(backupFile.readAsStringSync(), originalJson);
        // inspectExternalConfig still sees original pre-Syrius customDataPath.
        final EmbeddedNodeExternalConfigInfo duringManaged =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(duringManaged.isSyriusManaged, isTrue);
        expect(duringManaged.customDataPath, '/custom/znnd/data');
        expect(duringManaged.modificationApproved, isTrue);

        // Operator manually edits WalletPath while on Chain 73404.
        final Map<String, dynamic> edited =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        edited['WalletPath'] = '/operator/manual/wallet';
        configFile.writeAsStringSync(json.encode(edited));

        // Return to Chain 1 -> restores DataPath to '/custom/znnd/data',
        // removes GenesisFile & Net, preserves manual WalletPath edit!
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> restored =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(restored['DataPath'], '/custom/znnd/data');
        expect(restored['WalletPath'], '/operator/manual/wallet');
        expect(restored.containsKey('GenesisFile'), isFalse);
        expect(restored.containsKey('Net'), isFalse);
        expect(restored['Producer'], <String, dynamic>{
          'KeyFilePath': 'pillar',
          'Password': 'super-secret-password',
        });
        expect(stateFile.existsSync(), isFalse);

        // Fingerprint changed because operator added custom WalletPath ->
        // confirmation is re-triggered!
        final EmbeddedNodeExternalConfigInfo afterManualEdit =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(afterManualEdit.customWalletPath, '/operator/manual/wallet');
        expect(afterManualEdit.requiresConfirmationBeforeRewrite, isTrue);
      },
    );

    test('Chain 1 explicit overrides touch only overridden keys without '
        'clobbering standalone DataPath or WalletPath', () async {
      final File configFile =
          File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
            ..writeAsStringSync(
              json.encode(<String, dynamic>{
                'DataPath': '/ssd/my-chain1',
                'WalletPath': '/ssd/my-wallet',
                'Producer': <String, dynamic>{'Index': 0},
              }),
            );
      const String customSeeder =
          'enode://$kTestValidEnodeIdA@192.0.2.55:35995';
      await EmbeddedNodeStorage.saveChainConfig(
        1,
        const EmbeddedNodeChainConfig(seeders: <String>[customSeeder]),
        prefs: prefs,
        rootDir: tempRoot,
      );

      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
        allowModifyExternalConfig: true,
      );
      final Map<String, dynamic> written =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
      expect(written['DataPath'], '/ssd/my-chain1');
      expect(written['WalletPath'], '/ssd/my-wallet');
      expect(written.containsKey('GenesisFile'), isFalse);
      expect(written['Net'], <String, dynamic>{
        'Seeders': <String>[customSeeder],
      });

      // Clear Chain 1 override -> Net.Seeders removed, DataPath/WalletPath intact.
      await EmbeddedNodeStorage.saveChainConfig(
        1,
        const EmbeddedNodeChainConfig(),
        prefs: prefs,
        rootDir: tempRoot,
      );
      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
        allowModifyExternalConfig: true,
      );
      final Map<String, dynamic> restored =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
      expect(restored['DataPath'], '/ssd/my-chain1');
      expect(restored['WalletPath'], '/ssd/my-wallet');
      expect(restored.containsKey('Net'), isFalse);
    });

    test('blocks symlink at config.json.syrius-backup and rolls back '
        '.syrius-config-state.json if writing config.json fails', () async {
      final File genesis = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'g73404.json'),
        chainId: 73404,
      );
      await EmbeddedNodeStorage.saveChainConfig(
        73404,
        EmbeddedNodeChainConfig(genesisFilePath: genesis.path),
        prefs: prefs,
        rootDir: tempRoot,
      );
      final File configFile = File(
        EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot),
      )..writeAsStringSync('{"Name":"orig"}');
      final File outsideTarget = File(path.join(tempRoot.path, 'outside.txt'))
        ..writeAsStringSync('do-not-overwrite');
      final Link backupLink = Link(
        EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
      )..createSync(outsideTarget.path);

      await expectLater(
        () => EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
        ),
        throwsA(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeSymlinkBlocked,
          ),
        ),
      );
      expect(outsideTarget.readAsStringSync(), 'do-not-overwrite');
      backupLink.deleteSync();

      // Crash safety: if step 3 fails, newly created state file is deleted
      // and config.json stays intact (while one-time backup was written).
      await expectLater(
        () => EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          onBeforeWriteConfig: () =>
              throw const FileSystemException('disk full'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(configFile.readAsStringSync(), '{"Name":"orig"}');
      expect(
        File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        ).existsSync(),
        isFalse,
      );
      expect(
        File(
          EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
        ).existsSync(),
        isTrue,
      );
    });

    test('preserves POSIX file modes (0600, 0640) on config.json and enforces '
        '0600 on new config.json, backup, and state files', () async {
      final File genesis = writeValidGoZenonGenesisFile(
        path.join(tempRoot.path, 'g73404.json'),
        chainId: 73404,
      );
      await EmbeddedNodeStorage.saveChainConfig(
        73404,
        EmbeddedNodeChainConfig(genesisFilePath: genesis.path),
        prefs: prefs,
        rootDir: tempRoot,
      );

      // 1. Newly created config.json and state file are 0600.
      final File createdConfig =
          await EmbeddedNodeStorage.prepareConfigForChain(
            73404,
            prefs: prefs,
            rootDir: tempRoot,
          );
      final File stateFile = File(
        EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
      );
      expect(createdConfig.statSync().mode & 0x1FF, 0x180);
      expect(stateFile.statSync().mode & 0x1FF, 0x180);

      // 2. Pre-existing 0600 config.json stays 0600 and backup is 0600.
      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
      );
      createdConfig.writeAsStringSync('{"Name":"mode-600"}');
      Process.runSync('chmod', <String>['600', createdConfig.path]);
      await EmbeddedNodeStorage.prepareConfigForChain(
        73404,
        prefs: prefs,
        rootDir: tempRoot,
      );
      final File backupFile = File(
        EmbeddedNodeStorage.configBackupPathForRoot(rootDir: tempRoot),
      );
      expect(createdConfig.statSync().mode & 0x1FF, 0x180);
      expect(backupFile.statSync().mode & 0x1FF, 0x180);
      expect(stateFile.statSync().mode & 0x1FF, 0x180);

      // 3. Pre-existing 0640 config.json stays 0640.
      Process.runSync('chmod', <String>['640', createdConfig.path]);
      await EmbeddedNodeStorage.prepareConfigForChain(
        1,
        prefs: prefs,
        rootDir: tempRoot,
      );
      expect(createdConfig.statSync().mode & 0x1FF, 0x1A0);
    }, skip: !(Platform.isMacOS || Platform.isLinux));

    test('resolves symlinked parent + .. BEFORE genesis validation and writes '
        'the exact resolved path to GenesisFile while still rejecting symlink '
        'at the genesis file itself', () async {
      final Directory realBase = Directory(path.join(tempRoot.path, 'real'))
        ..createSync(recursive: true);
      final Directory realSub = Directory(path.join(realBase.path, 'sub'))
        ..createSync(recursive: true);
      final File realGenesis = writeValidGoZenonGenesisFile(
        path.join(realBase.path, 'genesis.json'),
        chainId: 73404,
      );
      final Directory workDir = Directory(path.join(tempRoot.path, 'work'))
        ..createSync(recursive: true);
      // Deliberately put a decoy invalid file at /work/genesis.json so
      // lexical path.normalize('/work/link/../genesis.json') would point to
      // the WRONG file!
      File(
        path.join(workDir.path, 'genesis.json'),
      ).writeAsStringSync('{invalid');
      Link(path.join(workDir.path, 'link')).createSync(realSub.path);

      final String trickyPath = path.join(
        workDir.path,
        'link',
        '..',
        'genesis.json',
      );
      await EmbeddedNodeStorage.saveChainConfig(
        73404,
        EmbeddedNodeChainConfig(genesisFilePath: trickyPath),
        prefs: prefs,
        rootDir: tempRoot,
      );
      final File configFile = await EmbeddedNodeStorage.prepareConfigForChain(
        73404,
        prefs: prefs,
        rootDir: tempRoot,
      );
      final Map<String, dynamic> written =
          json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
      expect(
        written['GenesisFile'],
        path.normalize(realGenesis.resolveSymbolicLinksSync()),
      );

      // Symlink directly at the genesis file itself MUST still be rejected.
      final Link directLink = Link(
        path.join(workDir.path, 'direct_link_genesis.json'),
      )..createSync(realGenesis.path);
      expect(
        () => EmbeddedNodeStorage.validateGenesisFile(
          directLink.path,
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
    }, skip: !(Platform.isMacOS || Platform.isLinux));

    test(
      'increments and persists monotonic per-chain wipe generations',
      () async {
        expect(
          EmbeddedNodeStorage.getChainWipeGeneration(73404, prefs: prefs),
          0,
        );
        expect(
          await EmbeddedNodeStorage.incrementChainWipeGeneration(
            73404,
            prefs: prefs,
          ),
          1,
        );
        expect(
          await EmbeddedNodeStorage.incrementChainWipeGeneration(
            1,
            prefs: prefs,
          ),
          1,
        );
        expect(
          await EmbeddedNodeStorage.incrementChainWipeGeneration(
            73404,
            prefs: prefs,
          ),
          2,
        );
        expect(
          EmbeddedNodeStorage.getChainWipeGenerations(prefs: prefs),
          const <int, int>{1: 1, 73404: 2},
        );
        expect(
          EmbeddedNodeStorage.getChainWipeGeneration(73404, prefs: prefs),
          2,
        );
        expect(EmbeddedNodeStorage.getChainWipeGeneration(1, prefs: prefs), 1);
      },
    );

    test(
      'wipeChainData(1) rejects wiping <defaultDataDir> when standalone '
      'config.json specifies a custom DataPath without deleting any files',
      () async {
        final Directory customDataDir = Directory(
          path.join(tempRoot.path, 'nvme_znn'),
        )..createSync(recursive: true);
        final File defaultNomFile =
            File(path.join(tempRoot.path, 'nom', 'CURRENT'))
              ..createSync(recursive: true)
              ..writeAsStringSync('default-data');
        final File customNomFile =
            File(path.join(customDataDir.path, 'nom', 'CURRENT'))
              ..createSync(recursive: true)
              ..writeAsStringSync('custom-data');

        File(
          EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot),
        ).writeAsStringSync(
          json.encode(<String, dynamic>{'DataPath': customDataDir.path}),
        );

        await expectLater(
          EmbeddedNodeStorage.wipeChainData(1, rootDir: tempRoot),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
            ),
          ),
        );
        expect(defaultNomFile.existsSync(), isTrue);
        expect(customNomFile.existsSync(), isTrue);

        // Even while config.json temporarily points at a managed Chain 73404
        // dir (with customDataDir recorded as the Chain 1 original in
        // .syrius-config-state.json), wipeChainData(1) MUST still refuse!
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        expect(genesis73404.existsSync(), isTrue);
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        await expectLater(
          EmbeddedNodeStorage.wipeChainData(1, rootDir: tempRoot),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
            ),
          ),
        );
        expect(defaultNomFile.existsSync(), isTrue);
        expect(customNomFile.existsSync(), isTrue);
      },
    );

    test(
      'does not record legacy Syrius chains/chain-<id> overrides as standalone '
      'originals when .syrius-config-state.json is absent',
      () async {
        final String legacyChain73404Dir =
            EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot);
        final File genesis73404 = writeValidGoZenonGenesisFile(
          path.join(legacyChain73404Dir, 'genesis.json'),
          chainId: 73404,
        );
        final File genesis42 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            42,
            rootDir: tempRoot,
          ),
          chainId: 42,
        );
        expect(genesis42.existsSync(), isTrue);

        final String customWalletPath = path.join(
          tempRoot.path,
          'standalone-wallet',
        );
        final String legacySeeder =
            'enode://${'ab' * 64}@198.51.100.10:35995';
        final File configFile =
            File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
              ..writeAsStringSync(
                json.encode(<String, dynamic>{
                  'DataPath': legacyChain73404Dir,
                  'GenesisFile': genesis73404.path,
                  'WalletPath': customWalletPath,
                  'LogLevel': 'debug',
                  'Net': <String, dynamic>{
                    'Seeders': <String>[legacySeeder],
                  },
                }),
              );
        // No .syrius-config-state.json on disk.
        expect(
          File(
            EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
          ).existsSync(),
          isFalse,
        );

        // Switch from legacy Chain 73404 -> Chain 42 -> back to Chain 1.
        await EmbeddedNodeStorage.prepareConfigForChain(
          42,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );

        final Map<String, dynamic> restored =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(restored.containsKey('DataPath'), isFalse);
        expect(restored.containsKey('GenesisFile'), isFalse);
        expect(restored.containsKey('Net'), isFalse);
        expect(restored['LogLevel'], 'debug');
        expect(restored['WalletPath'], customWalletPath);
      },
    );

    test(
      'preserves Go last-assignment-wins precedence for nested case-folded '
      'aliases across Net/net and Producer/producer in both inspection and '
      'config write/restore helpers',
      () async {
        final String seederA = 'enode://${'11' * 64}@198.51.100.1:35995';
        final String seederB = 'enode://${'22' * 64}@198.51.100.2:35995';
        final String seederC = 'enode://${'33' * 64}@198.51.100.3:35995';
        final String customSeeder = 'enode://${'44' * 64}@198.51.100.4:35995';
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        expect(genesis73404.existsSync(), isTrue);

        final File configFile =
            File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
              // Raw JSON with duplicate case-folded keys inside Net & net, and
              // Producer overridden by empty lowercase producer.address.
              ..writeAsStringSync('''
{
  "Producer": {"Address": "z1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqsggv2f"},
  "producer": {"address": ""},
  "Net": {
    "ListenPort": 35995,
    "listenPort": 45995,
    "MaxPeers": 12,
    "maxPeers": 33,
    "Seeders": ["$seederA"],
    "seeders": ["$seederB"]
  },
  "net": {
    "ListenPort": 55995,
    "MaxPeers": 55,
    "Seeders": ["$seederC"]
  }
}
''');

        // Read-only inspection merges Producer/producer with last-wins ->
        // address was overridden to "", so hasProducerSection is false.
        final EmbeddedNodeExternalConfigInfo info =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(info.hasProducerSection, isFalse);

        // Write path switches to Chain 73404 -> merges Net/net with last-wins
        // for ListenPort (55995) and MaxPeers (55), and captures original
        // Seeders as [seederC] via read-only inspection!
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          configOverride: EmbeddedNodeChainConfig(
            genesisFilePath: genesis73404.path,
            seeders: <String>[customSeeder],
          ),
        );
        final Map<String, dynamic> onChain73404 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> net73404 =
            onChain73404['Net'] as Map<String, dynamic>;
        expect(net73404['ListenPort'], 55995);
        expect(net73404.containsKey('listenPort'), isFalse);
        expect(net73404['MaxPeers'], 55);
        expect(net73404.containsKey('maxPeers'), isFalse);
        expect(net73404['Seeders'], <String>[customSeeder]);

        // Returning to Chain 1 restores the exact last-wins original Seeders
        // ([seederC]) and preserves ListenPort=55995, MaxPeers=55.
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final Map<String, dynamic> restored =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> restoredNet =
            (restored['net'] ?? restored['Net']) as Map<String, dynamic>;
        expect(restoredNet['ListenPort'], 55995);
        expect(restoredNet['MaxPeers'], 55);
        expect(restoredNet['Seeders'], <String>[seederC]);
      },
    );

    test(
      'recovers cleanly from crashes between staging .syrius-config-state.json '
      'and renaming config.json (both before and after config.json rename)',
      () async {
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        final File genesis42 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            42,
            rootDir: tempRoot,
          ),
          chainId: 42,
        );
        expect(genesis73404.existsSync(), isTrue);
        expect(genesis42.existsSync(), isTrue);

        final File configFile = File(
          EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot),
        );
        final File stateFile = File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        );
        final String originalDataPath = path.join(tempRoot.path, 'orig-data');
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{
            'DataPath': originalDataPath,
            'LogLevel': 'info',
          }),
        );

        // Commit Chain 73404 cleanly.
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final String chain73404ConfigJson = configFile.readAsStringSync();

        // Simulate Crash Point 1: SIGKILL right after staging 2-phase
        // .syrius-config-state.json (committed=73404, pending=42) and BEFORE
        // renaming config.json (config.json still holds Chain 73404!).
        late String stagedStateSnapshot;
        await expectLater(
          EmbeddedNodeStorage.prepareConfigForChain(
            42,
            prefs: prefs,
            rootDir: tempRoot,
            allowModifyExternalConfig: true,
            onBeforeWriteConfig: () {
              stagedStateSnapshot = stateFile.readAsStringSync();
              throw StateError('simulated crash before config rename');
            },
          ),
          throwsStateError,
        );
        // Restore the exact SIGKILL disk image (staged state + Chain 73404
        // config).
        stateFile.writeAsStringSync(stagedStateSnapshot);
        configFile.writeAsStringSync(chain73404ConfigJson);

        // inspectExternalConfig still sees the true original customDataPath!
        expect(
          EmbeddedNodeStorage.inspectExternalConfig(
            prefs: prefs,
            rootDir: tempRoot,
          ).customDataPath,
          originalDataPath,
        );

        // Returning to Chain 1 recovers committed=73404 and restores originals!
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> restoredAfterCrash1 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(restoredAfterCrash1['DataPath'], originalDataPath);
        expect(restoredAfterCrash1['LogLevel'], 'info');
        expect(restoredAfterCrash1.containsKey('GenesisFile'), isFalse);
        expect(stateFile.existsSync(), isFalse);

        // Now simulate Crash Point 2: commit Chain 73404, start switching to
        // Chain 42, and crash right AFTER config.json rename (config.json now
        // holds Chain 42) and BEFORE finalizing .syrius-config-state.json!
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        await expectLater(
          EmbeddedNodeStorage.prepareConfigForChain(
            42,
            prefs: prefs,
            rootDir: tempRoot,
            allowModifyExternalConfig: true,
            onAfterWriteConfig: () {
              throw StateError('simulated crash after config rename');
            },
          ),
          throwsStateError,
        );
        // Verify disk truly has staged pending state AND Chain 42 config.json.
        final Map<String, dynamic> rawStaged =
            json.decode(stateFile.readAsStringSync()) as Map<String, dynamic>;
        expect(rawStaged.containsKey('pending'), isTrue);
        final Map<String, dynamic> diskConfig42 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(
          diskConfig42['DataPath'],
          EmbeddedNodeStorage.dataPathForChainId(42, rootDir: tempRoot),
        );

        // Returning to Chain 1 promotes pending=42 and restores originals!
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> restoredAfterCrash2 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(restoredAfterCrash2['DataPath'], originalDataPath);
        expect(restoredAfterCrash2['LogLevel'], 'info');
        expect(restoredAfterCrash2.containsKey('GenesisFile'), isFalse);
        expect(stateFile.existsSync(), isFalse);
      },
    );

    test(
      'approveExternalConfigModification refuses to persist when '
      'expectedFingerprint does not match mutated on-disk config.json',
      () async {
        final File configFile =
            File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
              ..writeAsStringSync(
                json.encode(<String, dynamic>{'DataPath': '/data/A'}),
              );
        final EmbeddedNodeExternalConfigInfo initialInfo =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(initialInfo.customDataPath, '/data/A');

        // Mutate config.json on disk while confirmation dialog is open.
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{'DataPath': '/data/B'}),
        );

        final EmbeddedNodeExternalConfigInfo result =
            await EmbeddedNodeStorage.approveExternalConfigModification(
              expectedFingerprint: initialInfo.fingerprint,
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(result.customDataPath, '/data/B');
        expect(result.modificationApproved, isFalse);
        expect(prefs.get(kEmbeddedNodeExternalConfigApprovedKey), isNull);

        // Approving with the updated fingerprint succeeds.
        final EmbeddedNodeExternalConfigInfo approved =
            await EmbeddedNodeStorage.approveExternalConfigModification(
              expectedFingerprint: result.fingerprint,
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(approved.customDataPath, '/data/B');
        expect(approved.modificationApproved, isTrue);
      },
    );

    test(
      'ExternalConfigInfo.fingerprint length-prefixes paths so pipe-containing '
      'and null vs empty paths never collide',
      () {
        const EmbeddedNodeExternalConfigInfo pipeInData =
            EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/data/A|/wallet/B',
              customWalletPath: '/wallet/C',
            );
        const EmbeddedNodeExternalConfigInfo pipeInWallet =
            EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '/data/A',
              customWalletPath: '/wallet/B|/wallet/C',
            );
        expect(pipeInData.fingerprint, isNot(pipeInWallet.fingerprint));
        expect(
          pipeInData.fingerprint,
          '0|17:/data/A|/wallet/B|9:/wallet/C',
        );
        expect(
          pipeInWallet.fingerprint,
          '0|7:/data/A|19:/wallet/B|/wallet/C',
        );

        const EmbeddedNodeExternalConfigInfo bothNull =
            EmbeddedNodeExternalConfigInfo(configExists: true);
        const EmbeddedNodeExternalConfigInfo bothEmpty =
            EmbeddedNodeExternalConfigInfo(
              configExists: true,
              customDataPath: '',
              customWalletPath: '',
            );
        expect(bothNull.fingerprint, isNot(bothEmpty.fingerprint));
        expect(bothNull.fingerprint, '0|-1:|-1:');
        expect(bothEmpty.fingerprint, '0|0:|0:');
      },
    );

    test(
      'refuses ambiguous staged .syrius-config-state.json recovery when '
      'config.json matches neither committed nor pending identity',
      () async {
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        final File genesis42 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            42,
            rootDir: tempRoot,
          ),
          chainId: 42,
        );
        final String seederA = 'enode://${'a' * 128}@1.2.3.4:35995';
        final String seederB = 'enode://${'b' * 128}@5.6.7.8:35995';

        final File configFile = File(
          EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot),
        );
        final File stateFile = File(
          EmbeddedNodeStorage.configStatePathForRoot(rootDir: tempRoot),
        );
        final String originalDataPath = path.join(tempRoot.path, 'orig-data');
        configFile.writeAsStringSync(
          json.encode(<String, dynamic>{
            'DataPath': originalDataPath,
            'LogLevel': 'info',
          }),
        );

        // 1. Commit Chain 73404 with seeders A.
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          configOverride: EmbeddedNodeChainConfig(
            genesisFilePath: genesis73404.path,
            seeders: <String>[seederA],
          ),
          allowModifyExternalConfig: true,
        );

        // 2. Stage Chain 42 with seeders B and stop BEFORE config.json rename.
        late String stagedStateSnapshot;
        await expectLater(
          EmbeddedNodeStorage.prepareConfigForChain(
            42,
            prefs: prefs,
            rootDir: tempRoot,
            configOverride: EmbeddedNodeChainConfig(
              genesisFilePath: genesis42.path,
              seeders: <String>[seederB],
            ),
            allowModifyExternalConfig: true,
            onBeforeWriteConfig: () {
              stagedStateSnapshot = stateFile.readAsStringSync();
              throw StateError('simulated crash before config rename');
            },
          ),
          throwsStateError,
        );

        // 3. Disk has staged state (committed=73404/seedersA,
        // pending=42/seedersB) AND operator manually edited DataPath +
        // GenesisFile to Chain 42 values while leaving Net.Seeders = [seederA]!
        stateFile.writeAsStringSync(stagedStateSnapshot);
        final Map<String, dynamic> mixedDiskConfig =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        mixedDiskConfig['DataPath'] = EmbeddedNodeStorage.dataPathForChainId(
          42,
          rootDir: tempRoot,
        );
        mixedDiskConfig['GenesisFile'] = genesis42.resolveSymbolicLinksSync();
        final String mixedConfigJson =
            '${const JsonEncoder.withIndent('  ').convert(mixedDiskConfig)}\n';
        configFile.writeAsStringSync(mixedConfigJson);

        // 4. Read-only inspectExternalConfig must NOT crash or touch stateFile.
        final EmbeddedNodeExternalConfigInfo inspected =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(inspected.configExists, isTrue);
        expect(inspected.isSyriusManaged, isTrue);
        expect(inspected.customDataPath, originalDataPath);
        expect(stateFile.existsSync(), isTrue);
        expect(stateFile.readAsStringSync(), stagedStateSnapshot);

        // 5. prepareConfigForChain MUST report conflict (never silently select
        // pending or delete .syrius-config-state.json!).
        await expectLater(
          () => EmbeddedNodeStorage.prepareConfigForChain(
            1,
            prefs: prefs,
            rootDir: tempRoot,
            allowModifyExternalConfig: true,
          ),
          throwsA(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeConfigStateConflict,
            ),
          ),
        );
        expect(stateFile.existsSync(), isTrue);
        expect(stateFile.readAsStringSync(), stagedStateSnapshot);
        expect(configFile.readAsStringSync(), mixedConfigJson);
      },
    );

    test(
      'case-insensitive section merge follows Go encoding/json null semantics '
      '(ignores null for scalars, clears slices like Seeders)',
      () async {
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        final String seederA = 'enode://${'a' * 128}@1.2.3.4:35995';
        final String customSeeder = 'enode://${'d' * 128}@10.0.0.1:35995';
        // Case 1: {"Net":{"ListenPort":45995},"net":{"listenPort":null}}
        // preserves ListenPort: 45995, while
        // {"Net":{"Seeders":[seederA]},"net":{"seeders":null}} clears Seeders,
        // and {"Producer":{"Address":"z1..."},"producer":{"address":null}}
        // preserves Producer.Address (non-pointer scalar).
        final File configFile =
            File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
              ..writeAsStringSync('''
{
  "Producer": {
    "Address": "z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7"
  },
  "producer": {
    "address": null
  },
  "Net": {
    "ListenPort": 45995,
    "Seeders": ["$seederA"]
  },
  "net": {
    "listenPort": null,
    "seeders": null
  }
}
''');

        final EmbeddedNodeExternalConfigInfo inspected =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(inspected.hasProducerSection, isTrue);

        // Switching to Chain 73404 merges Net/net preserving ListenPort=45995
        // and recording original Seeders as null (cleared by "seeders": null).
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          configOverride: EmbeddedNodeChainConfig(
            genesisFilePath: genesis73404.path,
            seeders: <String>[customSeeder],
          ),
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> onChain73404 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> net73404 =
            onChain73404['Net'] as Map<String, dynamic>;
        expect(net73404['ListenPort'], 45995);
        expect(net73404.containsKey('listenPort'), isFalse);
        expect(net73404['Seeders'], <String>[customSeeder]);

        // Returning to Chain 1 preserves ListenPort=45995 and restores the
        // cleared Seeders (null) rather than resurrecting [seederA].
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
          allowModifyExternalConfig: true,
        );
        final Map<String, dynamic> restored =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> restoredNet =
            (restored['net'] ?? restored['Net']) as Map<String, dynamic>;
        expect(restoredNet['ListenPort'], 45995);
        expect(restoredNet.containsKey('Seeders'), isFalse);
        expect(restoredNet.containsKey('seeders'), isTrue);
        expect(restoredNet['seeders'], isNull);
      },
    );

    test(
      'Producer null clears earlier Producer pointer section while Net null '
      'preserves earlier Net non-pointer struct fields (Go encoding/json)',
      () async {
        final File genesis73404 = writeValidGoZenonGenesisFile(
          EmbeddedNodeStorage.defaultGenesisPathForChainId(
            73404,
            rootDir: tempRoot,
          ),
          chainId: 73404,
        );
        final String customSeeder = 'enode://${'d' * 128}@10.0.0.1:35995';
        final File configFile =
            File(EmbeddedNodeStorage.configPathForRoot(rootDir: tempRoot))
              // Case 1: {"Producer":{"Address":"z1q..."},"producer":null}
              // clears *ProducerConfig to nil in Go -> no standalone Producer
              // section.
              ..writeAsStringSync('''
{
  "Producer": {
    "Address": "z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7"
  },
  "producer": null
}
''');
        final EmbeddedNodeExternalConfigInfo clearedProducer =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(clearedProducer.hasProducerSection, isFalse);
        expect(clearedProducer.hasStandaloneConfig, isFalse);
        expect(clearedProducer.requiresConfirmationBeforeRewrite, isFalse);

        // Case 2: Subsequent PRODUCER object after null allocates a fresh
        // *ProducerConfig in source order.
        configFile.writeAsStringSync('''
{
  "Producer": {
    "Address": "z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7"
  },
  "producer": null,
  "PRODUCER": {
    "KeyFilePath": "p.json"
  }
}
''');
        final EmbeddedNodeExternalConfigInfo recreatedProducer =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(recreatedProducer.hasProducerSection, isTrue);
        expect(recreatedProducer.hasStandaloneConfig, isTrue);

        // Case 2b: Empty subsequent PRODUCER after null does NOT resurrect
        // earlier Address from before "producer": null.
        configFile.writeAsStringSync('''
{
  "Producer": {
    "Address": "z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7"
  },
  "producer": null,
  "PRODUCER": {
    "KeyFilePath": ""
  }
}
''');
        final EmbeddedNodeExternalConfigInfo emptiedAfterNull =
            EmbeddedNodeStorage.inspectExternalConfig(
              prefs: prefs,
              rootDir: tempRoot,
            );
        expect(emptiedAfterNull.hasProducerSection, isFalse);
        expect(emptiedAfterNull.hasStandaloneConfig, isFalse);

        // Case 3: {"Net":{"ListenPort":45995},"net":null} preserves
        // ListenPort: 45995 because Net is a non-pointer NetConfig struct.
        configFile.writeAsStringSync('''
{
  "Net": {
    "ListenPort": 45995
  },
  "net": null
}
''');
        await EmbeddedNodeStorage.prepareConfigForChain(
          73404,
          prefs: prefs,
          rootDir: tempRoot,
          configOverride: EmbeddedNodeChainConfig(
            genesisFilePath: genesis73404.path,
            seeders: <String>[customSeeder],
          ),
        );
        final Map<String, dynamic> onChain73404 =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> net73404 =
            onChain73404['Net'] as Map<String, dynamic>;
        expect(net73404['ListenPort'], 45995);
        expect(net73404['Seeders'], <String>[customSeeder]);

        // Returning to Chain 1 continues preserving ListenPort: 45995.
        await EmbeddedNodeStorage.prepareConfigForChain(
          1,
          prefs: prefs,
          rootDir: tempRoot,
        );
        final Map<String, dynamic> restored =
            json.decode(configFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> restoredNet =
            (restored['net'] ?? restored['Net']) as Map<String, dynamic>;
        expect(restoredNet['ListenPort'], 45995);
        expect(restoredNet.containsKey('Seeders'), isFalse);
      },
    );
  });
}
