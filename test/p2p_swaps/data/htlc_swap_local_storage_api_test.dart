import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swaps_database.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

HtlcSwapEntry _entry(String id) => HtlcSwapEntry(
  id: id,
  chainId: 1,
  state: 'active',
  direction: 'outgoing',
  hashLock: 'hash-$id',
  initialHtlcId: 'htlc-$id',
  startTime: 1700000000,
  payloadJson: '{"id":"$id"}',
);

void main() {
  group('HtlcSwapLocalStorageApi per-wallet isolation (C3)', () {
    late Directory cacheDir;
    late HtlcSwapLocalStorageApi api;

    final List<int> keyA = Crypto.digest(utf8.encode('wallet-a-pass'));
    final List<int> keyB = Crypto.digest(utf8.encode('wallet-b-pass'));
    const String walletA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
    const String walletB = 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl';

    setUp(() async {
      cacheDir = await Directory.systemTemp.createTemp('syrius_c3_swaps_');
      api = HtlcSwapLocalStorageApi(cacheDirectory: cacheDir);
    });

    tearDown(() async {
      await api.close();
      if (cacheDir.existsSync()) {
        await cacheDir.delete(recursive: true);
      }
    });

    test('isolates encrypted SQLCipher databases per wallet and closes prior '
        'connection when switching wallets', () async {
      await api.open(keyA, walletId: walletA);
      await api.writeSwapEntry(
        _entry('swap-a'),
        maximumStoredSwaps: 100,
        pruneChainId: null,
        prunableStates: const <String>[],
      );

      // Switch directly to wallet B with a different encryption key.
      await api.open(keyB, walletId: walletB);
      expect(await api.readAllSwapEntries(), isEmpty);
      await api.writeSwapEntry(
        _entry('swap-b'),
        maximumStoredSwaps: 100,
        pruneChainId: null,
        prunableStates: const <String>[],
      );
      expect(
        (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
        <String>['swap-b'],
      );

      // Switch back to wallet A and confirm its swaps remained intact.
      await api.open(keyA, walletId: walletA);
      expect(
        (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
        <String>['swap-a'],
      );

      // Deleting wallet A's DB leaves wallet B's DB intact.
      await api.deleteDatabaseForWallet(walletA);
      expect(
        HtlcSwapLocalStorageApi.databaseFileForWallet(
          walletA,
          cacheDirectory: cacheDir,
        ).existsSync(),
        isFalse,
      );
      expect(
        HtlcSwapLocalStorageApi.databaseFileForWallet(
          walletB,
          cacheDirectory: cacheDir,
        ).existsSync(),
        isTrue,
      );

      await api.open(keyB, walletId: walletB);
      expect(
        (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
        <String>['swap-b'],
      );
    });

    test(
      'migrates legacy single htlc_swaps.sqlite only for the wallet whose key '
      'decrypts it and leaves it intact for other wallets',
      () async {
        final File legacyFile = File('${cacheDir.path}/$kHtlcSwapsDatabase');
        final HtlcSwapLocalStorageApi legacyApi = HtlcSwapLocalStorageApi(
          databaseFile: legacyFile,
        );
        await legacyApi.open(keyA);
        await legacyApi.writeSwapEntry(
          _entry('legacy-swap'),
          maximumStoredSwaps: 100,
          pruneChainId: null,
          prunableStates: const <String>[],
        );
        await legacyApi.close();

        // Wallet B has a different key -> must NOT steal or fail on legacy DB.
        await api.open(keyB, walletId: walletB);
        expect(await api.readAllSwapEntries(), isEmpty);
        expect(legacyFile.existsSync(), isTrue);

        // Wallet A unlocks with keyA -> claims and migrates legacy DB.
        await api.open(keyA, walletId: walletA);
        expect(
          (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
          <String>['legacy-swap'],
        );
        expect(legacyFile.existsSync(), isFalse);
        expect(
          HtlcSwapLocalStorageApi.databaseFileForWallet(
            walletA,
            cacheDirectory: cacheDir,
          ).existsSync(),
          isTrue,
        );
      },
    );

    test(
      'quarantines an unreadable/key-mismatched per-wallet swap DB and opens a '
      'fresh DB instead of blocking unlock (Major 3 Probe 1)',
      () async {
        // Seed walletA's per-wallet DB with keyA.
        await api.open(keyA, walletId: walletA);
        await api.writeSwapEntry(
          _entry('old-key-swap'),
          maximumStoredSwaps: 100,
          pruneChainId: null,
          prunableStates: const <String>[],
        );
        await api.close();

        // Opening the same walletId with a different key (e.g. legacy
        // duplicate keystore encrypted under another password) must quarantine
        // the unreadable DB and succeed cleanly.
        await api.open(keyB, walletId: walletA);
        expect(await api.readAllSwapEntries(), isEmpty);

        await api.writeSwapEntry(
          _entry('fresh-swap'),
          maximumStoredSwaps: 100,
          pruneChainId: null,
          prunableStates: const <String>[],
        );
        expect(
          (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
          <String>['fresh-swap'],
        );

        final List<FileSystemEntity> quarantined = cacheDir
            .listSync()
            .where((FileSystemEntity e) => e.path.contains('.corrupt.'))
            .toList();
        expect(quarantined, hasLength(1));
      },
    );

    test(
      'skips legacy htlc_swaps.sqlite migration when allowLegacyMigration is '
      'false even if encryptionKey matches (Minor d)',
      () async {
        final File legacyFile = File('${cacheDir.path}/$kHtlcSwapsDatabase');
        final HtlcSwapLocalStorageApi legacyApi = HtlcSwapLocalStorageApi(
          databaseFile: legacyFile,
        );
        await legacyApi.open(keyA);
        await legacyApi.writeSwapEntry(
          _entry('wallet-a-legacy-swap'),
          maximumStoredSwaps: 100,
          pruneChainId: null,
          prunableStates: const <String>[],
        );
        await legacyApi.close();

        // Wallet B reuses keyA, but is NOT the recorded owner -> must not steal
        // legacy htlc_swaps.sqlite.
        await api.open(keyA, walletId: walletB, allowLegacyMigration: false);
        expect(await api.readAllSwapEntries(), isEmpty);
        expect(legacyFile.existsSync(), isTrue);

        // Wallet A (recorded owner) still migrates it cleanly.
        await api.open(keyA, walletId: walletA);
        expect(
          (await api.readAllSwapEntries()).map((HtlcSwapEntry e) => e.id),
          <String>['wallet-a-legacy-swap'],
        );
        expect(legacyFile.existsSync(), isFalse);
      },
    );
  });
}
