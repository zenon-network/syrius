import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/utils/coalescing_rpc_client.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zap_message_codec.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Computes summary statistics (`n`, `min`, `median`, `p95`, `max`, `mean`)
/// for a list of numeric benchmark [samples].
Map<String, dynamic> statsSummary(List<num> samples) {
  if (samples.isEmpty) {
    return <String, dynamic>{
      'n': 0,
      'min': 0.0,
      'median': 0.0,
      'p95': 0.0,
      'max': 0.0,
      'mean': 0.0,
    };
  }
  final List<double> sorted =
      samples.map((num value) => value.toDouble()).toList()..sort();
  final int n = sorted.length;
  final double sum = sorted.fold<double>(0, (double acc, double v) => acc + v);
  return <String, dynamic>{
    'n': n,
    'min': _round3(sorted.first),
    'median': _round3(_percentile(sorted, 0.50)),
    'p95': _round3(_percentile(sorted, 0.95)),
    'max': _round3(sorted.last),
    'mean': _round3(sum / n),
  };
}

double _percentile(List<double> sorted, double fraction) {
  if (sorted.length == 1) {
    return sorted.first;
  }
  final double index = fraction * (sorted.length - 1);
  final int lower = index.floor();
  final int upper = index.ceil();
  if (lower == upper) {
    return sorted[lower];
  }
  final double weight = index - lower;
  return sorted[lower] * (1.0 - weight) + sorted[upper] * weight;
}

double _round3(double value) => double.parse(value.toStringAsFixed(3));

/// Prints a single parseable benchmark JSON payload line prefixed with
/// `[BENCH_JSON] `.
void emitBenchJson(Map<String, dynamic> payload) {
  // Benchmark suites intentionally emit a single machine-readable line to
  // stdout for `tool/benchmark/run_all.py`.
  // ignore: avoid_print
  print('[BENCH_JSON] ${jsonEncode(payload)}');
}

/// Record of a single RPC invocation handled by [BenchmarkFakeWsClient].
class RpcCallRecord {
  /// Creates an [RpcCallRecord].
  const RpcCallRecord({
    required this.method,
    required this.paramsJson,
    required this.startUs,
    required this.endUs,
    required this.durationUs,
  });

  /// JSON-RPC method name (e.g. `ledger.getAccountInfoByAddress`).
  final String method;

  /// Canonical JSON encoding of the RPC parameters.
  final String paramsJson;

  /// Start timestamp in microseconds since benchmark epoch.
  final int startUs;

  /// Completion timestamp in microseconds since benchmark epoch.
  final int endUs;

  /// Elapsed RPC duration in microseconds.
  final int durationUs;

  /// Composite deduplication key combining [method] and [paramsJson].
  String get dedupKey => '$method|$paramsJson';
}

/// Deterministic seeded dataset for RPC, UI micro, and frame-timing benchmarks.
class BenchmarkFixtures {
  /// Creates a deterministic [BenchmarkFixtures] dataset from [seed].
  factory BenchmarkFixtures({int seed = 20260401}) {
    final Random rng = Random(seed);
    final List<Address> walletAddresses = List<Address>.generate(
      20,
      (int i) => _deterministicAddress(rng, tag: 0x10 + i),
      growable: false,
    );
    final Map<String, String> walletAddressLabels = <String, String>{
      for (int i = 0; i < walletAddresses.length; i += 1)
        walletAddresses[i].toString(): 'Address ${i + 1}',
    };
    final List<Address> counterpartyAddresses = List<Address>.generate(
      30,
      (int i) => _deterministicAddress(rng, tag: 0x40 + i),
      growable: false,
    );
    final Map<String, String> contacts = <String, String>{
      for (int i = 0; i < counterpartyAddresses.length; i += 1)
        counterpartyAddresses[i].toString():
            'Contact ${(i + 1).toString().padLeft(2, '0')}',
    };

    final List<Token> tokens = _buildTokens(
      rng: rng,
      owners: walletAddresses,
      totalCount: 200,
    );
    final List<PillarInfo> pillars = _buildPillars(
      rng: rng,
      walletAddresses: walletAddresses,
      totalCount: 150,
    );
    final List<SentinelInfo> sentinels = _buildSentinels(
      rng: rng,
      totalCount: 15,
    );
    final List<AccountBlock> accountBlocks = _buildAccountBlocks(
      rng: rng,
      primaryAddress: walletAddresses.first,
      counterparties: counterpartyAddresses,
      tokens: tokens,
      pillars: pillars,
      totalCount: 200,
    );
    final List<AccountBlock> pendingReceives = _buildPendingReceives(
      rng: rng,
      recipient: walletAddresses.first,
      counterparties: counterpartyAddresses,
      tokens: tokens,
      totalCount: 50,
    );

    return BenchmarkFixtures._(
      walletAddresses: walletAddresses,
      walletAddressLabels: walletAddressLabels,
      counterpartyAddresses: counterpartyAddresses,
      contacts: contacts,
      tokens: tokens,
      pillars: pillars,
      sentinels: sentinels,
      accountBlocks: accountBlocks,
      pendingReceives: pendingReceives,
    );
  }

  BenchmarkFixtures._({
    required this.walletAddresses,
    required this.walletAddressLabels,
    required this.counterpartyAddresses,
    required this.contacts,
    required this.tokens,
    required this.pillars,
    required this.sentinels,
    required this.accountBlocks,
    required this.pendingReceives,
  });

  /// Deterministic base Unix timestamp (seconds) for fixture blocks/momentums.
  static const int baseTimestampSec = 1760000000;

  /// Deterministic frontier momentum height.
  static const int frontierHeight = 3281904;

  /// Twenty deterministic wallet addresses.
  final List<Address> walletAddresses;

  /// Deterministic human-readable labels for [walletAddresses].
  final Map<String, String> walletAddressLabels;

  /// Thirty deterministic counterparty addresses.
  final List<Address> counterpartyAddresses;

  /// Thirty deterministic contacts (`address -> label`).
  final Map<String, String> contacts;

  /// Two hundred deterministic ZTS tokens (`ZNN`, `QSR`, plus 198 custom ZTS).
  final List<Token> tokens;

  /// One hundred fifty deterministic [PillarInfo] entries (5 pages of 30).
  final List<PillarInfo> pillars;

  /// Fifteen deterministic active [SentinelInfo] entries.
  final List<SentinelInfo> sentinels;

  /// Two hundred deterministic [AccountBlock]s spanning Send, Receive, Zap,
  /// Plasma, Stake, Pillar, and Token ABI payloads.
  final List<AccountBlock> accountBlocks;

  /// Fifty deterministic unreceived [AccountBlock]s.
  final List<AccountBlock> pendingReceives;

  /// Primary wallet address string (`walletAddresses.first`).
  String get primaryAddress => walletAddresses.first.toString();

  /// Returns the first [count] wallet addresses as strings.
  List<String> addressStrings(int count) => walletAddresses
      .take(count)
      .map((Address a) => a.toString())
      .toList(growable: false);

  /// Returns a valid `SyncInfo` JSON payload (`SyncState.syncDone`).
  Map<String, dynamic> syncInfoJson() => <String, dynamic>{
    'state': SyncState.syncDone.index,
    'currentHeight': frontierHeight,
    'targetHeight': frontierHeight,
  };

  /// Returns a valid `NetworkInfo` JSON payload with 12 deterministic peers.
  Map<String, dynamic> networkInfoJson() => <String, dynamic>{
    'numPeers': 12,
    'self': <String, dynamic>{
      'publicKey': 'bench-self-public-key-0001',
      'ip': '127.0.0.1',
    },
    'peers': List<Map<String, dynamic>>.generate(
      12,
      (int i) => <String, dynamic>{
        'publicKey': 'bench-peer-pk-${(i + 1).toString().padLeft(2, '0')}',
        'ip': '10.0.0.${i + 10}',
      },
      growable: false,
    ),
  };

  /// Returns a valid `ProcessInfo` JSON payload.
  Map<String, dynamic> processInfoJson() => const <String, dynamic>{
    'version': 'v0.0.8',
    'commit': 'bench0001',
  };

  /// Returns a valid `OsInfo` JSON payload.
  Map<String, dynamic> osInfoJson() => const <String, dynamic>{
    'os': 'darwin',
    'platform': 'macos',
    'platformFamily': 'darwin',
    'platformVersion': '15.0',
    'kernelVersion': '25.0.0',
    'memoryTotal': 51539607552,
    'memoryFree': 25769803776,
    'numCPU': 18,
    'numGoroutine': 42,
  };

  /// Returns a valid frontier `Momentum` JSON payload.
  Map<String, dynamic> frontierMomentumJson({int? height}) {
    final int effectiveHeight = height ?? frontierHeight;
    return <String, dynamic>{
      'version': 1,
      'chainIdentifier': 1,
      'hash': _hexHash(0x9000 + effectiveHeight),
      'previousHash': _hexHash(0x9000 + effectiveHeight - 1),
      'height': effectiveHeight,
      'timestamp': baseTimestampSec,
      'data': '',
      'content': const <dynamic>[],
      'changesHash': emptyHash.toString(),
      'publicKey': '',
      'signature': '',
      'producer': pillars.first.producerAddress.toString(),
    };
  }

  /// Returns a funded `AccountInfo` JSON payload for [address].
  Map<String, dynamic> accountInfoJson(String address) {
    final int idx = walletAddresses.indexWhere(
      (Address a) => a.toString() == address,
    );
    final int multiplier = idx >= 0 ? idx + 1 : 1;
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    final Map<String, dynamic> balanceInfoMap = <String, dynamic>{
      kZnnCoin.tokenStandard.toString(): <String, dynamic>{
        'token': kZnnCoin.toJson(),
        'balance': (BigInt.from(125 * multiplier) * unit).toString(),
      },
      kQsrCoin.tokenStandard.toString(): <String, dynamic>{
        'token': kQsrCoin.toJson(),
        'balance': (BigInt.from(1450 * multiplier) * unit).toString(),
      },
    };
    // Add 14 held custom ZTS tokens so Dashboard accordion and Tokens tab have
    // realistic multi-asset balances.
    for (int i = 2; i < 16 && i < tokens.length; i += 1) {
      final Token token = tokens[i];
      balanceInfoMap[token.tokenStandard.toString()] = <String, dynamic>{
        'token': token.toJson(),
        'balance': (BigInt.from(50 * (i + 1)) * unit).toString(),
      };
    }
    return <String, dynamic>{
      'address': address,
      'accountHeight': accountBlocks.length,
      'balanceInfoMap': balanceInfoMap,
    };
  }

  /// Returns a valid `PlasmaInfo` JSON payload for [address].
  Map<String, dynamic> plasmaInfoJson(String address) {
    final BigInt qsr = BigInt.from(120) * BigInt.from(10).pow(coinDecimals);
    return <String, dynamic>{
      'currentPlasma': 1000000,
      'maxPlasma': 1000000,
      'qsrAmount': qsr.toString(),
    };
  }

  /// Returns a valid `UncollectedReward` JSON payload for [address].
  Map<String, dynamic> uncollectedRewardJson(
    String address, {
    int znnWhole = 3,
    int qsrWhole = 18,
  }) {
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    return <String, dynamic>{
      'address': address,
      'znnAmount': (BigInt.from(znnWhole) * unit).toString(),
      'qsrAmount': (BigInt.from(qsrWhole) * unit).toString(),
    };
  }

  /// Returns a valid `DelegationInfo` JSON payload.
  Map<String, dynamic> delegationInfoJson() => <String, dynamic>{
    'name': pillars.first.name,
    'status': 1,
    'weight': pillars.first.weight.toString(),
  };

  /// Returns a paginated `RewardHistoryList` JSON payload.
  Map<String, dynamic> rewardHistoryJson({
    required int pageIndex,
    required int pageSize,
  }) {
    const int total = 30;
    final int start = pageIndex * pageSize;
    final int end = min(start + pageSize, total);
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    final List<Map<String, dynamic>> entries = <Map<String, dynamic>>[];
    for (int i = start; i < end; i += 1) {
      entries.add(<String, dynamic>{
        'epoch': 400 - i,
        'znnAmount': (BigInt.from(2 + (i % 5)) * unit).toString(),
        'qsrAmount': (BigInt.from(10 + (i % 7)) * unit).toString(),
      });
    }
    return <String, dynamic>{'count': total, 'list': entries};
  }

  /// Returns a valid `FusionEntryList` JSON payload for [address].
  Map<String, dynamic> fusionEntriesJson(
    String address, {
    required int pageIndex,
    required int pageSize,
  }) {
    final BigInt qsr = BigInt.from(60) * BigInt.from(10).pow(coinDecimals);
    final List<Map<String, dynamic>> all = List<Map<String, dynamic>>.generate(
      2,
      (int i) => <String, dynamic>{
        'qsrAmount': qsr.toString(),
        'beneficiary': address,
        'expirationHeight': frontierHeight + 1000 + i * 100,
        'id': _hexHash(0xA000 + i),
      },
      growable: false,
    );
    final List<Map<String, dynamic>> page = _slice(all, pageIndex, pageSize);
    return <String, dynamic>{
      'count': all.length,
      'qsrAmount': (qsr * BigInt.from(2)).toString(),
      'list': page,
    };
  }

  /// Returns a valid `StakeList` JSON payload for [address].
  Map<String, dynamic> stakeEntriesJson(
    String address, {
    required int pageIndex,
    required int pageSize,
  }) {
    final BigInt znn = BigInt.from(50) * BigInt.from(10).pow(coinDecimals);
    final List<Map<String, dynamic>> all = List<Map<String, dynamic>>.generate(
      2,
      (int i) => <String, dynamic>{
        'amount': znn.toString(),
        'weightedAmount': (znn * BigInt.from(i + 1)).toString(),
        'startTimestamp': baseTimestampSec - 86400 * (30 + i * 15),
        'expirationTimestamp': baseTimestampSec + 86400 * (60 + i * 30),
        'address': address,
        'id': _hexHash(0xB000 + i),
      },
      growable: false,
    );
    final List<Map<String, dynamic>> page = _slice(all, pageIndex, pageSize);
    return <String, dynamic>{
      'count': all.length,
      'totalAmount': (znn * BigInt.from(2)).toString(),
      'totalWeightedAmount': (znn * BigInt.from(3)).toString(),
      'list': page,
    };
  }

  static Address _deterministicAddress(Random rng, {required int tag}) {
    final List<int> core = List<int>.filled(Address.coreSize, 0);
    core[0] = Address.userByte;
    core[1] = tag & 0xFF;
    core[2] = (tag >> 8) & 0xFF;
    for (int i = 3; i < Address.coreSize; i += 1) {
      core[i] = rng.nextInt(256);
    }
    return Address(Address.prefix, core);
  }

  static TokenStandard _deterministicZts(Random rng, {required int index}) {
    final List<int> bytes = List<int>.filled(TokenStandard.coreSize, 0);
    bytes[0] = (index >> 8) & 0xFF;
    bytes[1] = index & 0xFF;
    for (int i = 2; i < TokenStandard.coreSize; i += 1) {
      bytes[i] = rng.nextInt(256);
    }
    return TokenStandard.fromBytes(bytes);
  }

  static String _hexHash(int value) => value.toRadixString(16).padLeft(64, '0');

  static List<Token> _buildTokens({
    required Random rng,
    required List<Address> owners,
    required int totalCount,
  }) {
    final List<Token> result = <Token>[kZnnCoin, kQsrCoin];
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    for (int i = 2; i < totalCount; i += 1) {
      final String id = (i - 1).toString().padLeft(3, '0');
      final BigInt totalSupply = BigInt.from(100000 + i * 2500) * unit;
      result.add(
        Token(
          'Zenon Asset $id',
          'ZTS$id',
          'asset$id.zenon.network',
          totalSupply,
          coinDecimals,
          owners[i % owners.length],
          _deterministicZts(rng, index: i),
          totalSupply * BigInt.from(2),
          i.isEven,
          i % 3 == 0,
          true,
        ),
      );
    }
    return List<Token>.unmodifiable(result);
  }

  static List<PillarInfo> _buildPillars({
    required Random rng,
    required List<Address> walletAddresses,
    required int totalCount,
  }) {
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    final List<PillarInfo> result = <PillarInfo>[];
    for (int i = 0; i < totalCount; i += 1) {
      final int rank = i + 1;
      final Address owner = i == 0
          ? walletAddresses.first
          : _deterministicAddress(rng, tag: 0x100 + i);
      final Address producer = _deterministicAddress(rng, tag: 0x300 + i);
      final Address withdraw = _deterministicAddress(rng, tag: 0x500 + i);
      final BigInt weight = BigInt.from(350000 - i * 1800) * unit;
      final int produced = 90 + (i % 11);
      const int expected = 100;
      result.add(
        PillarInfo.fromJson(<String, dynamic>{
          'name': 'Pillar${rank.toString().padLeft(3, '0')}',
          'rank': rank,
          'type': i < 30
              ? PillarInfo.legacyPillarType
              : PillarInfo.regularPillarType,
          'ownerAddress': owner.toString(),
          'producerAddress': producer.toString(),
          'withdrawAddress': withdraw.toString(),
          'giveMomentumRewardPercentage': 5 + (i % 20),
          'giveDelegateRewardPercentage': 55 + ((i * 7) % 46),
          'isRevocable': false,
          'revokeCooldown': 0,
          'revokeTimestamp': 0,
          'currentStats': <String, dynamic>{
            'producedMomentums': produced,
            'expectedMomentums': expected,
          },
          'weight': weight.toString(),
        }),
      );
    }
    return List<PillarInfo>.unmodifiable(result);
  }

  static List<SentinelInfo> _buildSentinels({
    required Random rng,
    required int totalCount,
  }) {
    return List<SentinelInfo>.generate(
      totalCount,
      (int i) => SentinelInfo.fromJson(<String, dynamic>{
        'owner': _deterministicAddress(rng, tag: 0x700 + i).toString(),
        'registrationTimestamp': baseTimestampSec - 86400 * (i + 1),
        'isRevocable': i.isEven,
        'revokeCooldown': 0,
        'active': true,
      }),
      growable: false,
    );
  }

  static List<AccountBlock> _buildAccountBlocks({
    required Random rng,
    required Address primaryAddress,
    required List<Address> counterparties,
    required List<Token> tokens,
    required List<PillarInfo> pillars,
    required int totalCount,
  }) {
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    final List<AccountBlock> blocks = <AccountBlock>[];
    for (int i = 0; i < totalCount; i += 1) {
      final int height = totalCount - i;
      final Address counterparty = counterparties[i % counterparties.length];
      final int kind = i % 7;

      int blockType = BlockTypeEnum.userSend.index;
      Address fromAddr = primaryAddress;
      Address toAddr = counterparty;
      Token token = kZnnCoin;
      BigInt amount = BigInt.from(1 + (i % 40)) * unit;
      List<int> dataBytes = const <int>[];

      switch (kind) {
        case 0:
          // Plain user send
          blockType = BlockTypeEnum.userSend.index;
          fromAddr = primaryAddress;
          toAddr = counterparty;
          token = kZnnCoin;
        case 1:
          // Plain user receive
          blockType = BlockTypeEnum.userReceive.index;
          fromAddr = counterparty;
          toAddr = primaryAddress;
          token = kQsrCoin;
        case 2:
          // Zap message payload
          blockType = i.isEven
              ? BlockTypeEnum.userSend.index
              : BlockTypeEnum.userReceive.index;
          fromAddr = i.isEven ? primaryAddress : counterparty;
          toAddr = i.isEven ? counterparty : primaryAddress;
          token = kZnnCoin;
          dataBytes = ZapMessageCodec.encode(
            'Benchmark zap memo #${(i + 1).toString().padLeft(3, '0')}',
          );
        case 3:
          // Plasma Fuse ABI payload
          blockType = BlockTypeEnum.userSend.index;
          fromAddr = primaryAddress;
          toAddr = plasmaAddress;
          token = kQsrCoin;
          amount = BigInt.from(20) * unit;
          dataBytes = Definitions.plasma.encodeFunction('Fuse', <dynamic>[
            primaryAddress,
          ]);
        case 4:
          // Stake ABI payload
          blockType = BlockTypeEnum.userSend.index;
          fromAddr = primaryAddress;
          toAddr = stakeAddress;
          token = kZnnCoin;
          amount = BigInt.from(10) * unit;
          dataBytes = Definitions.stake.encodeFunction('Stake', <dynamic>[
            stakeTimeMinSec.toString(),
          ]);
        case 5:
          // Pillar Delegate ABI payload
          blockType = BlockTypeEnum.userSend.index;
          fromAddr = primaryAddress;
          toAddr = pillarAddress;
          token = kZnnCoin;
          amount = BigInt.zero;
          dataBytes = Definitions.pillar.encodeFunction('Delegate', <dynamic>[
            pillars[i % pillars.length].name,
          ]);
        default:
          // Token Burn / Mint ABI payload
          blockType = BlockTypeEnum.userSend.index;
          fromAddr = primaryAddress;
          toAddr = tokenAddress;
          final Token zts = tokens[2 + (i % (tokens.length - 2))];
          token = zts;
          amount = BigInt.from(5) * unit;
          dataBytes = i.isEven
              ? Definitions.token.encodeFunction('Burn', const <dynamic>[])
              : Definitions.token.encodeFunction('Mint', <dynamic>[
                  zts.tokenStandard,
                  amount,
                  primaryAddress,
                ]);
      }

      blocks.add(
        AccountBlock.fromJson(<String, dynamic>{
          'version': 1,
          'chainIdentifier': 1,
          'blockType': blockType,
          'hash': _hexHash(0x10000 + i),
          'previousHash': i == totalCount - 1
              ? emptyHash.toString()
              : _hexHash(0x10000 + i + 1),
          'height': height,
          'momentumAcknowledged': <String, dynamic>{
            'hash': _hexHash(0x20000 + i),
            'height': frontierHeight - i,
          },
          'address': fromAddr.toString(),
          'toAddress': toAddr.toString(),
          'amount': amount.toString(),
          'tokenStandard': token.tokenStandard.toString(),
          'fromBlockHash': blockType == BlockTypeEnum.userReceive.index
              ? _hexHash(0x30000 + i)
              : emptyHash.toString(),
          'descendantBlocks': const <dynamic>[],
          'data': dataBytes.isEmpty ? '' : base64Encode(dataBytes),
          'fusedPlasma': 21000,
          'difficulty': 0,
          'nonce': '0000000000000000',
          'basePlasma': 21000,
          'usedPlasma': 21000,
          'changesHash': emptyHash.toString(),
          'publicKey': '',
          'signature': '',
          'token': token.toJson(),
          'confirmationDetail': <String, dynamic>{
            'numConfirmations': 10 + i,
            'momentumHeight': frontierHeight - i,
            'momentumHash': _hexHash(0x20000 + i),
            'momentumTimestamp': baseTimestampSec - i * 90 - rng.nextInt(15),
          },
        }),
      );
    }
    return List<AccountBlock>.unmodifiable(blocks);
  }

  static List<AccountBlock> _buildPendingReceives({
    required Random rng,
    required Address recipient,
    required List<Address> counterparties,
    required List<Token> tokens,
    required int totalCount,
  }) {
    final BigInt unit = BigInt.from(10).pow(coinDecimals);
    return List<AccountBlock>.generate(totalCount, (int i) {
      final Address sender = counterparties[i % counterparties.length];
      final Token token = i.isEven ? kZnnCoin : kQsrCoin;
      final BigInt amount = BigInt.from(2 + (i % 25)) * unit;
      final List<int> data = i % 5 == 0
          ? ZapMessageCodec.encode('Pending zap #${i + 1}')
          : const <int>[];
      return AccountBlock.fromJson(<String, dynamic>{
        'version': 1,
        'chainIdentifier': 1,
        'blockType': BlockTypeEnum.userSend.index,
        'hash': _hexHash(0x50000 + i),
        'previousHash': emptyHash.toString(),
        'height': i + 1,
        'momentumAcknowledged': <String, dynamic>{
          'hash': _hexHash(0x60000 + i),
          'height': frontierHeight - i,
        },
        'address': sender.toString(),
        'toAddress': recipient.toString(),
        'amount': amount.toString(),
        'tokenStandard': token.tokenStandard.toString(),
        'fromBlockHash': emptyHash.toString(),
        'descendantBlocks': const <dynamic>[],
        'data': data.isEmpty ? '' : base64Encode(data),
        'fusedPlasma': 21000,
        'difficulty': 0,
        'nonce': '0000000000000000',
        'basePlasma': 21000,
        'usedPlasma': 21000,
        'changesHash': emptyHash.toString(),
        'publicKey': '',
        'signature': '',
        'token': token.toJson(),
        'confirmationDetail': <String, dynamic>{
          'numConfirmations': 3 + i,
          'momentumHeight': frontierHeight - i,
          'momentumHash': _hexHash(0x60000 + i),
          'momentumTimestamp': baseTimestampSec - (i + 1) * 60 - rng.nextInt(5),
        },
      });
    }, growable: false);
  }

  static List<T> _slice<T>(List<T> source, int pageIndex, int pageSize) {
    if (pageSize <= 0 || pageIndex < 0) {
      return <T>[];
    }
    final int start = pageIndex * pageSize;
    if (start >= source.length) {
      return <T>[];
    }
    final int end = min(start + pageSize, source.length);
    return source.sublist(start, end);
  }
}

/// Deterministic fake [WsClient] attached directly to singleton [Zenon] so
/// 100% of RPCs (via `sl<Zenon>()`, `Zenon()`, and global `zenon!`) are
/// intercepted, delayed by [syntheticLatency], and recorded with exact
/// per-method, deduplication, concurrency, and timing metrics.
class BenchmarkFakeWsClient extends WsClient {
  /// Creates a [BenchmarkFakeWsClient].
  BenchmarkFakeWsClient({
    BenchmarkFixtures? fixtures,
    this.syntheticLatency = const Duration(milliseconds: 20),
    this.useZeroUnreceived = false,
    String fakeUrl = 'wss://bench.local:35998',
    int Function()? nowUsProvider,
  }) : fixtures = fixtures ?? BenchmarkFixtures(),
       _nowUsProvider = nowUsProvider ?? _defaultNowUs {
    url = fakeUrl;
    _status = WebsocketStatus.running;
  }

  /// Seeded deterministic fixtures returned for RPC calls.
  final BenchmarkFixtures fixtures;

  /// Configurable synthetic per-RPC network latency.
  Duration syntheticLatency;

  /// When `true`, `ledger.getUnreceivedBlocksByAddress` returns 0 pending
  /// blocks (used to model steady-state `U=0` post-unlock bursts).
  bool useZeroUnreceived;

  final int Function() _nowUsProvider;
  final StreamController<Map<String, dynamic>?> _broadcaster =
      StreamController<Map<String, dynamic>?>.broadcast();
  final List<ConnectionEstablishedCallback> _callbacks =
      <ConnectionEstablishedCallback>[];

  WebsocketStatus _status = WebsocketStatus.running;
  bool _closed = false;

  int _totalRpcCalls = 0;
  int _inFlight = 0;
  int _maxInFlight = 0;
  int _firstStartUs = 0;
  int _lastEndUs = 0;
  int _cumulativeRpcUs = 0;
  final Map<String, int> _callsByMethod = <String, int>{};
  final Map<String, int> _callsByDedupKey = <String, int>{};
  final List<RpcCallRecord> _records = <RpcCallRecord>[];
  final List<String> _unhandledMethods = <String>[];
  int _subscriptionCounter = 0;
  CoalescingRpcClient? _coalescingClient;

  static final Stopwatch _wallStopwatch = Stopwatch()..start();
  static int _defaultNowUs() => _wallStopwatch.elapsedMicroseconds;

  /// Attaches this client to the singleton [Zenon] instance and wires both
  /// `sl<Zenon>()` and global `app.zenon` so 100% of RPCs are captured.
  Future<Zenon> attachToSingleton() async {
    final Zenon z = Zenon()..wsClient = this;
    z.ledger.setClient(this);
    z.stats.setClient(this);
    z.embedded.setClient(this);
    z.subscribe.setClient(this);
    _coalescingClient = installCoalescingRpcClient(
      z,
      nowMsProvider: () => _nowUsProvider() ~/ 1000,
    );
    if (app.sl.isRegistered<Zenon>()) {
      await app.sl.unregister<Zenon>();
    }
    app.sl.registerSingleton<Zenon>(z);
    app.zenon = z;
    return z;
  }

  /// Total number of RPC calls handled since construction or [resetMetrics].
  int get totalRpcCalls => _totalRpcCalls;

  /// Number of RPC calls currently in flight.
  int get inFlight => _inFlight;

  /// Peak number of concurrent in-flight RPCs observed since [resetMetrics].
  int get maxInFlight => _maxInFlight;

  /// Total duplicate `(method, paramsJson)` RPC calls observed.
  int get duplicateRpcCalls {
    int duplicates = 0;
    for (final int count in _callsByDedupKey.values) {
      if (count > 1) {
        duplicates += count - 1;
      }
    }
    return duplicates;
  }

  /// Per-method call counts.
  Map<String, int> get callsByMethod =>
      Map<String, int>.unmodifiable(_callsByMethod);

  /// Extra duplicate counts keyed by `'$method|$paramsJson'`.
  Map<String, int> get duplicateCallsByKey =>
      Map<String, int>.unmodifiable(<String, int>{
        for (final MapEntry<String, int> e in _callsByDedupKey.entries)
          if (e.value > 1) e.key: e.value - 1,
      });

  /// Sum of per-RPC durations in microseconds.
  int get cumulativeRpcUs => _cumulativeRpcUs;

  /// Elapsed wall-clock span in microseconds from first RPC start to last RPC
  /// completion since [resetMetrics].
  int get elapsedSpanUs =>
      _totalRpcCalls == 0 ? 0 : max(0, _lastEndUs - _firstStartUs);

  /// Elapsed wall-clock span in microseconds since [originUs] to last RPC
  /// completion (or 0 if no RPCs ran).
  int elapsedSinceUs(int originUs) =>
      _totalRpcCalls == 0 ? 0 : max(0, _lastEndUs - originUs);

  /// Elapsed simulated span in microseconds from [originUs] to the latest
  /// completion timestamp among records added at or after [startRecordIndex]
  /// (or 0 if no records were added since [startRecordIndex]).
  int elapsedForRecordsSince({
    required int startRecordIndex,
    required int originUs,
  }) {
    if (startRecordIndex >= _records.length) {
      return 0;
    }
    int maxEndUs = originUs;
    for (int i = startRecordIndex; i < _records.length; i += 1) {
      final int endUs = _records[i].endUs;
      if (endUs > maxEndUs) {
        maxEndUs = endUs;
      }
    }
    return max(0, maxEndUs - originUs);
  }

  /// Ordered list of recorded RPC invocations.
  List<RpcCallRecord> get records => List<RpcCallRecord>.unmodifiable(_records);

  /// Unhandled RPC method names observed since construction or [resetMetrics].
  List<String> get unhandledMethods =>
      List<String>.unmodifiable(_unhandledMethods);

  /// Count of unhandled RPC method invocations observed since [resetMetrics].
  int get unhandledMethodCount => _unhandledMethods.length;

  /// Current timestamp in microseconds from the active clock.
  int nowUs() => _nowUsProvider();

  /// Clears all recorded metrics and call logs.
  void resetMetrics() {
    _totalRpcCalls = 0;
    _inFlight = 0;
    _maxInFlight = 0;
    _firstStartUs = 0;
    _lastEndUs = 0;
    _cumulativeRpcUs = 0;
    _callsByMethod.clear();
    _callsByDedupKey.clear();
    _records.clear();
    _unhandledMethods.clear();
  }

  /// Returns a JSON-serializable snapshot of recorded RPC metrics.
  Map<String, dynamic> metricsSnapshot() => <String, dynamic>{
    'total_rpc_calls': totalRpcCalls,
    'duplicate_rpc_calls': duplicateRpcCalls,
    'max_in_flight': maxInFlight,
    'elapsed_span_us': elapsedSpanUs,
    'cumulative_rpc_us': cumulativeRpcUs,
    'calls_by_method': callsByMethod,
    'duplicates_by_key': duplicateCallsByKey,
    'unhandled_method_count': unhandledMethodCount,
  };

  /// Broadcast stream of simulated server push messages.
  Stream<Map<String, dynamic>?> get responseBroadcaster => _broadcaster.stream;

  /// Closes the internal broadcast stream controllers without blocking on
  /// downstream `asBroadcastStream` cancellation futures.
  void dispose() {
    _coalescingClient?.invalidateAll();
    _coalescingClient = null;
    _closed = true;
    _status = WebsocketStatus.stopped;
    if (!_broadcaster.isClosed) {
      unawaited(_broadcaster.close());
    }
    if (!restartedStreamController.isClosed) {
      unawaited(restartedStreamController.close());
    }
  }

  @override
  bool isClosed() => _closed;

  @override
  WebsocketStatus status() => _status;

  @override
  Future<bool> initialize(String url, {bool retry = true}) async {
    this.url = url;
    _closed = false;
    _status = WebsocketStatus.running;
    for (final ConnectionEstablishedCallback cb in _callbacks) {
      cb(_broadcaster.stream);
    }
    return true;
  }

  @override
  void addOnConnectionEstablishedCallback(
    ConnectionEstablishedCallback callback,
  ) {
    _callbacks.add(callback);
    if (_status == WebsocketStatus.running && !_closed) {
      callback(_broadcaster.stream);
    }
  }

  @override
  void restart() {
    _closed = false;
    _status = WebsocketStatus.running;
    if (!restartedStreamController.isClosed) {
      restartedStreamController.add(true);
    }
  }

  @override
  void stop() {
    _closed = true;
    _status = WebsocketStatus.stopped;
  }

  @override
  Future<dynamic> sendRequest(String method, [dynamic parameters]) async {
    if (_closed) {
      throw noConnectionException;
    }
    final List<dynamic> paramsList = parameters is List<dynamic>
        ? parameters
        : (parameters == null ? const <dynamic>[] : <dynamic>[parameters]);
    final String paramsJson = _safeJsonEncode(paramsList);
    final int startUs = _nowUsProvider();

    _totalRpcCalls += 1;
    if (_totalRpcCalls == 1) {
      _firstStartUs = startUs;
    }
    _inFlight += 1;
    if (_inFlight > _maxInFlight) {
      _maxInFlight = _inFlight;
    }
    _callsByMethod[method] = (_callsByMethod[method] ?? 0) + 1;
    final String dedupKey = '$method|$paramsJson';
    _callsByDedupKey[dedupKey] = (_callsByDedupKey[dedupKey] ?? 0) + 1;

    try {
      if (syntheticLatency > Duration.zero) {
        await Future<void>.delayed(syntheticLatency);
      }
      return _dispatch(method, paramsList);
    } finally {
      _inFlight = max(0, _inFlight - 1);
      final int endUs = _nowUsProvider();
      if (endUs > _lastEndUs) {
        _lastEndUs = endUs;
      }
      final int durUs = max(0, endUs - startUs);
      _cumulativeRpcUs += durUs;
      _records.add(
        RpcCallRecord(
          method: method,
          paramsJson: paramsJson,
          startUs: startUs,
          endUs: endUs,
          durationUs: durUs,
        ),
      );
    }
  }

  String _safeJsonEncode(dynamic value) {
    try {
      return jsonEncode(value);
    } on Object {
      return value.toString();
    }
  }

  dynamic _dispatch(String method, List<dynamic> params) {
    switch (method) {
      // --- Ledger API ---
      case 'ledger.getFrontierMomentum':
        return fixtures.frontierMomentumJson();
      case 'ledger.getAccountInfoByAddress':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.accountInfoJson(addr);
      case 'ledger.getAccountBlocksByPage':
        final int pageIndex = params.length > 1 ? _asInt(params[1]) : 0;
        final int pageSize = params.length > 2 ? _asInt(params[2]) : 25;
        final List<AccountBlock> slice = _sliceList<AccountBlock>(
          fixtures.accountBlocks,
          pageIndex,
          pageSize,
        );
        return <String, dynamic>{
          'count': fixtures.accountBlocks.length,
          'list': slice.map((AccountBlock b) => b.toJson()).toList(),
          'more': (pageIndex + 1) * pageSize < fixtures.accountBlocks.length,
        };
      case 'ledger.getAccountBlocksByHeight':
        final int height = params.length > 1 ? _asInt(params[1]) : 1;
        final int count = params.length > 2 ? _asInt(params[2]) : 50;
        final int start = max(0, height - 1);
        final int end = min(fixtures.accountBlocks.length, start + count);
        final List<AccountBlock> slice = start >= fixtures.accountBlocks.length
            ? const <AccountBlock>[]
            : fixtures.accountBlocks.sublist(start, end);
        return <String, dynamic>{
          'count': slice.length,
          'list': slice.map((AccountBlock b) => b.toJson()).toList(),
          'more': false,
        };
      case 'ledger.getUnreceivedBlocksByAddress':
        if (useZeroUnreceived) {
          return const <String, dynamic>{
            'count': 0,
            'list': <dynamic>[],
            'more': false,
          };
        }
        final int pageIndex = params.length > 1 ? _asInt(params[1]) : 0;
        final int pageSize = params.length > 2 ? _asInt(params[2]) : 50;
        final List<AccountBlock> slice = _sliceList<AccountBlock>(
          fixtures.pendingReceives,
          pageIndex,
          pageSize,
        );
        return <String, dynamic>{
          'count': fixtures.pendingReceives.length,
          'list': slice.map((AccountBlock b) => b.toJson()).toList(),
          'more': (pageIndex + 1) * pageSize < fixtures.pendingReceives.length,
        };
      case 'ledger.getUnconfirmedBlocksByAddress':
        return const <String, dynamic>{
          'count': 0,
          'list': <dynamic>[],
          'more': false,
        };
      case 'ledger.getFrontierAccountBlock':
        return fixtures.accountBlocks.first.toJson();
      case 'ledger.getAccountBlockByHash':
        return fixtures.accountBlocks.first.toJson();
      case 'ledger.getMomentumBeforeTime':
      case 'ledger.getMomentumByHash':
        return fixtures.frontierMomentumJson();
      case 'ledger.getMomentumsByHeight':
      case 'ledger.getMomentumsByPage':
        return <String, dynamic>{
          'count': 1,
          'list': <Map<String, dynamic>>[fixtures.frontierMomentumJson()],
        };
      case 'ledger.getDetailedMomentumsByHeight':
        final int height = params.isNotEmpty
            ? _asInt(params[0])
            : BenchmarkFixtures.frontierHeight;
        final int count = params.length > 1 ? min(_asInt(params[1]), 10) : 1;
        return <String, dynamic>{
          'count': count,
          'list': List<Map<String, dynamic>>.generate(
            count,
            (int i) => <String, dynamic>{
              'momentum': fixtures.frontierMomentumJson(height: height + i),
              'blocks': <Map<String, dynamic>>[
                fixtures.accountBlocks[i % fixtures.accountBlocks.length]
                    .toJson(),
              ],
            },
            growable: false,
          ),
        };
      case 'ledger.subscribe':
        _subscriptionCounter += 1;
        return 'bench-sub-$_subscriptionCounter';
      case 'ledger.publishRawTransaction':
        return null;

      // --- Stats API ---
      case 'stats.syncInfo':
        return fixtures.syncInfoJson();
      case 'stats.networkInfo':
        return fixtures.networkInfoJson();
      case 'stats.processInfo':
        return fixtures.processInfoJson();
      case 'stats.osInfo':
        return fixtures.osInfoJson();

      // --- Embedded Plasma API ---
      case 'embedded.plasma.get':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.plasmaInfoJson(addr);
      case 'embedded.plasma.getEntriesByAddress':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.fusionEntriesJson(
          addr,
          pageIndex: params.length > 1 ? _asInt(params[1]) : 0,
          pageSize: params.length > 2 ? _asInt(params[2]) : 25,
        );
      case 'embedded.plasma.getRequiredFusionAmount':
        return 10 * oneQsr;
      case 'embedded.plasma.getRequiredPoWForAccountBlock':
        return const <String, dynamic>{
          'availablePlasma': 1000000,
          'basePlasma': 21000,
          'requiredDifficulty': 0,
        };

      // --- Embedded Pillar API ---
      case 'embedded.pillar.getAll':
        final int pageIndex = params.isNotEmpty ? _asInt(params[0]) : 0;
        final int pageSize = params.length > 1 ? _asInt(params[1]) : 30;
        final List<PillarInfo> slice = _sliceList<PillarInfo>(
          fixtures.pillars,
          pageIndex,
          pageSize,
        );
        return <String, dynamic>{
          'count': fixtures.pillars.length,
          'list': slice.map((PillarInfo p) => p.toJson()).toList(),
        };
      case 'embedded.pillar.getByOwner':
        final String owner = params.isNotEmpty ? params.first.toString() : '';
        return fixtures.pillars
            .where((PillarInfo p) => p.ownerAddress.toString() == owner)
            .map((PillarInfo p) => p.toJson())
            .toList();
      case 'embedded.pillar.getByName':
        final String name = params.isNotEmpty ? params.first.toString() : '';
        for (final PillarInfo p in fixtures.pillars) {
          if (p.name == name) {
            return p.toJson();
          }
        }
        return null;
      case 'embedded.pillar.checkNameAvailability':
        return true;
      case 'embedded.pillar.getDelegatedPillar':
        return fixtures.delegationInfoJson();
      case 'embedded.pillar.getUncollectedReward':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.uncollectedRewardJson(addr, znnWhole: 4, qsrWhole: 12);
      case 'embedded.pillar.getFrontierRewardByPage':
        return fixtures.rewardHistoryJson(
          pageIndex: params.length > 1 ? _asInt(params[1]) : 0,
          pageSize: params.length > 2 ? _asInt(params[2]) : 10,
        );
      case 'embedded.pillar.getDepositedQsr':
        return '0';
      case 'embedded.pillar.getQsrRegistrationCost':
        return pillarRegisterQsrAmount.toString();
      case 'embedded.pillar.getPillarEpochHistory':
      case 'embedded.pillar.getPillarsHistoryByEpoch':
        return const <String, dynamic>{'count': 0, 'list': <dynamic>[]};

      // --- Embedded Sentinel API ---
      case 'embedded.sentinel.getAllActive':
        final int pageIndex = params.isNotEmpty ? _asInt(params[0]) : 0;
        final int pageSize = params.length > 1 ? _asInt(params[1]) : 25;
        final List<SentinelInfo> slice = _sliceList<SentinelInfo>(
          fixtures.sentinels,
          pageIndex,
          pageSize,
        );
        return <String, dynamic>{
          'count': fixtures.sentinels.length,
          'list': slice.map((SentinelInfo s) => s.toJson()).toList(),
        };
      case 'embedded.sentinel.getByOwner':
        return null;
      case 'embedded.sentinel.getDepositedQsr':
        return '0';
      case 'embedded.sentinel.getUncollectedReward':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.uncollectedRewardJson(addr, znnWhole: 1, qsrWhole: 5);
      case 'embedded.sentinel.getFrontierRewardByPage':
        return fixtures.rewardHistoryJson(
          pageIndex: params.length > 1 ? _asInt(params[1]) : 0,
          pageSize: params.length > 2 ? _asInt(params[2]) : 10,
        );

      // --- Embedded Stake API ---
      case 'embedded.stake.getEntriesByAddress':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.stakeEntriesJson(
          addr,
          pageIndex: params.length > 1 ? _asInt(params[1]) : 0,
          pageSize: params.length > 2 ? _asInt(params[2]) : 25,
        );
      case 'embedded.stake.getUncollectedReward':
        final String addr = params.isNotEmpty
            ? params.first.toString()
            : fixtures.primaryAddress;
        return fixtures.uncollectedRewardJson(addr, znnWhole: 0, qsrWhole: 24);
      case 'embedded.stake.getFrontierRewardByPage':
        return fixtures.rewardHistoryJson(
          pageIndex: params.length > 1 ? _asInt(params[1]) : 0,
          pageSize: params.length > 2 ? _asInt(params[2]) : 10,
        );

      // --- Embedded Token API ---
      case 'embedded.token.getAll':
        final int pageIndex = params.isNotEmpty ? _asInt(params[0]) : 0;
        final int pageSize = params.length > 1 ? _asInt(params[1]) : 25;
        final List<Token> slice = _sliceList<Token>(
          fixtures.tokens,
          pageIndex,
          pageSize,
        );
        return <String, dynamic>{
          'count': fixtures.tokens.length,
          'list': slice.map((Token t) => t.toJson()).toList(),
        };
      case 'embedded.token.getByOwner':
        final String owner = params.isNotEmpty ? params.first.toString() : '';
        final int pageIndex = params.length > 1 ? _asInt(params[1]) : 0;
        final int pageSize = params.length > 2 ? _asInt(params[2]) : 25;
        final List<Token> owned = fixtures.tokens
            .where((Token t) => t.owner.toString() == owner)
            .toList(growable: false);
        final List<Token> slice = _sliceList<Token>(owned, pageIndex, pageSize);
        return <String, dynamic>{
          'count': owned.length,
          'list': slice.map((Token t) => t.toJson()).toList(),
        };
      case 'embedded.token.getByZts':
        final String zts = params.isNotEmpty ? params.first.toString() : '';
        for (final Token t in fixtures.tokens) {
          if (t.tokenStandard.toString() == zts) {
            return t.toJson();
          }
        }
        return null;

      // --- Embedded Accelerator / Spork / HTLC APIs ---
      case 'embedded.accelerator.getAll':
        return const <String, dynamic>{'count': 0, 'list': <dynamic>[]};
      case 'embedded.accelerator.getPillarVotes':
        return const <dynamic>[];
      case 'embedded.spork.getAll':
        return const <String, dynamic>{'count': 0, 'list': <dynamic>[]};
      case 'embedded.htlc.getById':
        return null;
      case 'embedded.htlc.getProxyUnlockStatus':
        return false;

      default:
        _unhandledMethods.add(method);
        throw UnsupportedError(
          'BenchmarkFakeWsClient: unhandled RPC method "$method" '
          'with params $params',
        );
    }
  }

  static int _asInt(dynamic value) {
    if (value is int) {
      return value;
    }
    return int.tryParse(value.toString()) ?? 0;
  }

  static List<T> _sliceList<T>(List<T> source, int pageIndex, int pageSize) {
    if (pageSize <= 0 || pageIndex < 0) {
      return <T>[];
    }
    final int start = pageIndex * pageSize;
    if (start >= source.length) {
      return <T>[];
    }
    final int end = min(start + pageSize, source.length);
    return source.sublist(start, end);
  }
}
