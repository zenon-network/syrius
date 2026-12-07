import 'dart:convert';
import 'dart:io';

import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Valid 64-byte (128 hex character) `enode://` public key identity for tests.
const String kTestValidEnodeIdA =
    '2155ec9ee05593174451fa0109224f590b039811748274ea754eff2d541c6831'
    'cec4c4ab33184e0482e249c245707f88c2588722ca329556f19bfbaf8560be72';

/// Second valid 64-byte (128 hex character) `enode://` identity for tests.
const String kTestValidEnodeIdB =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

/// Valid Zenon user address used in test genesis fixtures.
const String kTestGenesisUserAddress =
    'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';

/// Builds a complete `go-zenon` `CheckGenesis`-valid genesis JSON map for
/// [chainId].
Map<String, dynamic> buildValidGoZenonGenesisJson({
  required int chainId,
  bool camelCaseKeys = false,
  bool stringBigInts = false,
  bool stringBalanceListAmounts = false,
}) {
  Object encodeAmount(int value) => stringBigInts ? value.toString() : value;
  Object encodeBalanceAmount(int value) =>
      stringBalanceListAmounts ? value.toString() : value;

  const int pillarStakeZnn = 1500000000000;
  const int userZnn = 8500000000000;
  const int totalZnn = pillarStakeZnn + userZnn;

  const int plasmaFusionQsr = 5000000000000;
  const int userQsr = 15000000000000;
  const int totalQsr = plasmaFusionQsr + userQsr;

  if (camelCaseKeys) {
    return <String, dynamic>{
      'chainIdentifier': chainId,
      'extraData': '',
      'genesisTimestampSec': 1700000000,
      'sporkAddress': kTestGenesisUserAddress,
      'pillarConfig': <String, dynamic>{
        'pillars': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'P1',
            'amount': encodeAmount(pillarStakeZnn),
          },
        ],
      },
      'plasmaConfig': <String, dynamic>{
        'fusions': <Map<String, dynamic>>[
          <String, dynamic>{
            'address': kTestGenesisUserAddress,
            'amount': encodeAmount(plasmaFusionQsr),
          },
        ],
      },
      'swapConfig': <String, dynamic>{
        'entries': <Map<String, dynamic>>[
          <String, dynamic>{
            'qsr': encodeAmount(100000000),
            'znn': encodeAmount(200000000),
          },
        ],
      },
      'tokenConfig': <String, dynamic>{
        'tokens': <Map<String, dynamic>>[
          <String, dynamic>{
            'tokenStandard': znnTokenStandard,
            'totalSupply': encodeAmount(totalZnn),
          },
          <String, dynamic>{
            'tokenStandard': qsrTokenStandard,
            'totalSupply': encodeAmount(totalQsr),
          },
        ],
      },
      'genesisBlocks': <String, dynamic>{
        'blocks': <Map<String, dynamic>>[
          <String, dynamic>{
            'address': pillarAddress.toString(),
            'balanceList': <String, dynamic>{
              znnTokenStandard: encodeBalanceAmount(pillarStakeZnn),
            },
          },
          <String, dynamic>{
            'address': plasmaAddress.toString(),
            'balanceList': <String, dynamic>{
              qsrTokenStandard: encodeBalanceAmount(plasmaFusionQsr),
            },
          },
          <String, dynamic>{
            'address': swapAddress.toString(),
            'balanceList': <String, dynamic>{
              znnTokenStandard: encodeBalanceAmount(0),
              qsrTokenStandard: encodeBalanceAmount(0),
            },
          },
          <String, dynamic>{
            'address': kTestGenesisUserAddress,
            'balanceList': <String, dynamic>{
              znnTokenStandard: encodeBalanceAmount(userZnn),
              qsrTokenStandard: encodeBalanceAmount(userQsr),
            },
          },
        ],
      },
    };
  }

  return <String, dynamic>{
    'ChainIdentifier': chainId,
    'ExtraData': '',
    'GenesisTimestampSec': 1700000000,
    'SporkAddress': kTestGenesisUserAddress,
    'PillarConfig': <String, dynamic>{
      'Pillars': <Map<String, dynamic>>[
        <String, dynamic>{'Name': 'P1', 'Amount': encodeAmount(pillarStakeZnn)},
      ],
    },
    'PlasmaConfig': <String, dynamic>{
      'Fusions': <Map<String, dynamic>>[
        <String, dynamic>{
          'Address': kTestGenesisUserAddress,
          'Amount': encodeAmount(plasmaFusionQsr),
        },
      ],
    },
    'SwapConfig': <String, dynamic>{
      'Entries': <Map<String, dynamic>>[
        <String, dynamic>{
          'Qsr': encodeAmount(100000000),
          'Znn': encodeAmount(200000000),
        },
      ],
    },
    'TokenConfig': <String, dynamic>{
      'Tokens': <Map<String, dynamic>>[
        <String, dynamic>{
          'TokenStandard': znnTokenStandard,
          'TotalSupply': encodeAmount(totalZnn),
        },
        <String, dynamic>{
          'TokenStandard': qsrTokenStandard,
          'TotalSupply': encodeAmount(totalQsr),
        },
      ],
    },
    'GenesisBlocks': <String, dynamic>{
      'Blocks': <Map<String, dynamic>>[
        <String, dynamic>{
          'Address': pillarAddress.toString(),
          'BalanceList': <String, dynamic>{
            znnTokenStandard: encodeBalanceAmount(pillarStakeZnn),
          },
        },
        <String, dynamic>{
          'Address': plasmaAddress.toString(),
          'BalanceList': <String, dynamic>{
            qsrTokenStandard: encodeBalanceAmount(plasmaFusionQsr),
          },
        },
        <String, dynamic>{
          'Address': swapAddress.toString(),
          'BalanceList': <String, dynamic>{
            znnTokenStandard: encodeBalanceAmount(0),
            qsrTokenStandard: encodeBalanceAmount(0),
          },
        },
        <String, dynamic>{
          'Address': kTestGenesisUserAddress,
          'BalanceList': <String, dynamic>{
            znnTokenStandard: encodeBalanceAmount(userZnn),
            qsrTokenStandard: encodeBalanceAmount(userQsr),
          },
        },
      ],
    },
  };
}

/// Writes a valid `go-zenon` genesis file for [chainId] to [filePath].
File writeValidGoZenonGenesisFile(
  String filePath, {
  required int chainId,
  bool camelCaseKeys = false,
  bool stringBigInts = false,
  bool stringBalanceListAmounts = false,
}) {
  final File file = File(filePath);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    json.encode(
      buildValidGoZenonGenesisJson(
        chainId: chainId,
        camelCaseKeys: camelCaseKeys,
        stringBigInts: stringBigInts,
        stringBalanceListAmounts: stringBalanceListAmounts,
      ),
    ),
  );
  return file;
}
