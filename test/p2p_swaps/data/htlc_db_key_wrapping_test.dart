import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('Keystore-wrapped random HTLC DB key (P1)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('syrius_p1_htlc_key_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'KeyStoreWalletFile.create wraps a random 32-byte DB key decoupled from '
      'SHA3(password) and unwraps it on decrypt',
      () async {
        const String password = 'StrongPassword1!';
        final String mnemonic = Mnemonic.generateMnemonic(128);
        final Directory walletDir = Directory(path.join(tempDir.path, 'wallet'))
          ..createSync(recursive: true);

        final KeyStoreWalletFile created = await KeyStoreWalletFile.create(
          mnemonic,
          password,
          name: 'p1_wallet',
          walletDirectory: walletDir,
        );
        final List<int>? createdKey = created.htlcDbKey;
        expect(createdKey, isNotNull);
        expect(createdKey, hasLength(32));
        expect(createdKey, isNot(equals(Crypto.digest(utf8.encode(password)))));

        // Verify metadata envelope is encrypted (does not leak raw key hex).
        final String rawFile = File(created.walletPath).readAsStringSync();
        expect(rawFile, contains(htlcDbKeyMetadataKey));
        expect(rawFile.toLowerCase(), isNot(contains(HEX.encode(createdKey!))));

        // Closing wipes in-memory key.
        await created.close();
        expect(created.htlcDbKey, isNull);

        // Decrypting unwraps the exact same 32-byte key.
        final KeyStoreWalletFile reopened = await KeyStoreWalletFile.decrypt(
          created.walletPath,
          password,
        );
        expect(reopened.htlcDbKey, equals(createdKey));

        // Open SQLCipher DB with random key; SHA3(password) must fail to open.
        final File dbFile = File(path.join(tempDir.path, 'htlc.sqlite'));
        final HtlcSwapLocalStorageApi api = HtlcSwapLocalStorageApi(
          databaseFile: dbFile,
        );
        await api.open(createdKey, quarantineOnOpenFailure: false);
        await api.close();

        final HtlcSwapLocalStorageApi attackerProbe = HtlcSwapLocalStorageApi(
          databaseFile: dbFile,
        );
        await expectLater(
          attackerProbe.open(
            Crypto.digest(utf8.encode(password)),
            quarantineOnOpenFailure: false,
          ),
          throwsA(anything),
        );
        await attackerProbe.close();

        // Rotating password + DB key updates the wrapped envelope atomically.
        const String newPassword = 'RotatedPassword2@';
        final List<int> rotatedKey = WalletFile.generateRandomHtlcDbKey();
        expect(rotatedKey, isNot(equals(createdKey)));

        await api.open(createdKey, quarantineOnOpenFailure: false);
        await api.beginRekey(
          oldEncryptionKey: createdKey,
          newEncryptionKey: rotatedKey,
        );
        await reopened.changePassword(
          password,
          newPassword,
          newHtlcDbKey: rotatedKey,
        );
        await api.commitRekey();
        expect(reopened.htlcDbKey, equals(rotatedKey));
        await reopened.close();
        await api.close();

        final KeyStoreWalletFile afterRotate = await KeyStoreWalletFile.decrypt(
          created.walletPath,
          newPassword,
        );
        expect(afterRotate.htlcDbKey, equals(rotatedKey));
        await afterRotate.close();
      },
    );

    test(
      'legacy keystore without wrapped DB key decrypts with null htlcDbKey '
      'and upgrades cleanly via persistHtlcDbKey',
      () async {
        const String password = 'LegacyPassword1!';
        final KeyStore keyStore = await KeyStore.newRandom();
        final Address baseAddress = await (await keyStore.getAccount())
            .getAddress();
        final String legacyPath = path.join(tempDir.path, 'legacy_wallet');
        await WalletFile.write(
          legacyPath,
          password,
          HEX.decode(keyStore.entropy),
          metadata: <String, dynamic>{
            baseAddressKey: baseAddress.toString(),
            walletTypeKey: keyStoreWalletType,
          },
        );

        final KeyStoreWalletFile legacyWallet =
            await KeyStoreWalletFile.decrypt(legacyPath, password);
        expect(legacyWallet.htlcDbKey, isNull);

        final List<int> upgradedKey = WalletFile.generateRandomHtlcDbKey();
        await legacyWallet.persistHtlcDbKey(password, upgradedKey);
        expect(legacyWallet.htlcDbKey, equals(upgradedKey));
        await legacyWallet.close();

        final KeyStoreWalletFile reloaded = await KeyStoreWalletFile.decrypt(
          legacyPath,
          password,
        );
        expect(reloaded.htlcDbKey, equals(upgradedKey));
        await reloaded.close();
      },
    );
  });
}
