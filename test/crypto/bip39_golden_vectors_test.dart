import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Golden BIP-39 -> entropy -> seed -> SLIP-0010 (`m/44'/73404'/i'`) -> Ed25519
/// public key -> Zenon Bech32 (`z1...`) derivation vectors.
///
/// Independently cross-checked against PBKDF2-HMAC-SHA512 (2048 iterations,
/// salt `"mnemonic"`), SLIP-0010 Ed25519 hardened derivation, RFC 8032 Ed25519,
/// SHA3-256 (`0x00 || sha3_256(pubkey)[0..19]`), and BIP-173 Bech32
/// (`hrp="z"`).
///
/// Guards against silent derivation regressions across `znn_sdk_dart`,
/// `bip39_mnemonic`, and `bip32_plus` upgrades.
void main() {
  group('BIP-39 -> seed -> z1 address golden vectors', () {
    test('12-word standard BIP-39 all-zeros entropy vector', () async {
      const String mnemonic =
          'abandon abandon abandon abandon abandon abandon '
          'abandon abandon abandon abandon abandon about';
      const String expectedEntropy = '00000000000000000000000000000000';
      const String expectedSeed =
          '5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc1'
          '9a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4';
      const List<String> expectedPubKeys = <String>[
        '0676964bd73881f251782a9c40cda2e6063381fdc06e11c083ffae0170821379',
        '916084ad379ac044554d65ce890b067daf4564f49eade584148148c1adf5584c',
        '58eb67d8d36a5fed3b93a59ba6e2339f97d6b0db5f555d00154c97d391a56967',
      ];
      const List<String> expectedAddresses = <String>[
        'z1qpvmy2md6as6p5au5pylsnrp66egw5gfx6dllm',
        'z1qpkmcwhgxda6vdlkhmzfextpxgseglna9vns02',
        'z1qqedul2z6dwwpjsus3hdh5hzngvzvhcs7cfxss',
      ];

      final KeyStore fromMnemonic = KeyStore.fromMnemonic(mnemonic);
      expect(fromMnemonic.entropy, expectedEntropy);
      expect(fromMnemonic.seed, expectedSeed);

      final KeyStore fromEntropy = KeyStore.fromEntropy(expectedEntropy);
      expect(fromEntropy.mnemonic, mnemonic);
      expect(fromEntropy.seed, expectedSeed);

      for (int i = 0; i < expectedAddresses.length; i += 1) {
        final KeyPair kp = fromMnemonic.getKeyPair(i);
        final List<int> pubKey = await kp.getPublicKey();
        final Address address = await kp.getAddress();
        expect(HEX.encode(pubKey), expectedPubKeys[i]);
        expect(address.toString(), expectedAddresses[i]);

        final Address fromEntropyAddr = await fromEntropy
            .getKeyPair(i)
            .getAddress();
        expect(fromEntropyAddr.toString(), expectedAddresses[i]);
      }
    });

    test('24-word go-zenon public devnet mnemonic vector', () async {
      const String mnemonic =
          'abstract affair idle position alien fluid board ordinary '
          'exist afraid chapter wood wood guide sun walnut '
          'crew perfect place firm poverty model side million';
      const String expectedSeed =
          'd4bf9b125457bfbbeae172189c133e7c92c368f63365bcd9702a3d10bab09faf'
          'ed96df391e8380f9160acddd3529df5da730e8fa81b512f6403c7caee8f75fe8';
      const List<String> expectedPubKeys = <String>[
        '881967d6529347a07f73ee2c5f0596b1b4bce44b828ac0a1fd77a0c3f1903559',
        'c1c26e1e4136cea727d5bf4554a790cc7237d8145cb3cacc07619479c89134cb',
        '7aa9a957a7634e0b3caf776ae5dea202613c7d8d7d3401a559f1875bcb40807f',
      ];
      const List<String> expectedAddresses = <String>[
        'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
        'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
      ];

      final KeyStore ks = KeyStore.fromMnemonic(mnemonic);
      expect(ks.seed, expectedSeed);
      expect(ks.entropy.length, 64);

      final KeyStore roundTripped = KeyStore.fromEntropy(ks.entropy);
      expect(roundTripped.mnemonic, mnemonic);
      expect(roundTripped.seed, expectedSeed);

      for (int i = 0; i < expectedAddresses.length; i += 1) {
        final KeyPair kp = ks.getKeyPair(i);
        expect(HEX.encode(await kp.getPublicKey()), expectedPubKeys[i]);
        expect((await kp.getAddress()).toString(), expectedAddresses[i]);
      }
    });

    test('znn_sign domain-separated Ed25519 golden verification vector (F1)',
        () async {
      const String mnemonic =
          'abandon abandon abandon abandon abandon abandon '
          'abandon abandon abandon abandon abandon about';
      final KeyPair kp = KeyStore.fromMnemonic(mnemonic).getKeyPair();
      final List<int> pubKey = await kp.getPublicKey();

      // ASCII message
      final List<int> asciiPayload = NoMService.encodeSignedMessagePayload(
        'Hello Zenon',
      );
      expect(
        HEX.encode(asciiPayload),
        '195a656e6f6e205369676e6564204d6573736167653a0a31310a'
        '48656c6c6f205a656e6f6e',
      );
      final List<int> sig = await kp.sign(asciiPayload);
      expect(await kp.verify(sig, asciiPayload), isTrue);
      // Must NOT verify against raw unprefixed bytes.
      expect(
        await kp.verify(sig, Uint8List.fromList(utf8.encode('Hello Zenon'))),
        isFalse,
      );

      // Multi-byte UTF-8 message ("é" is 2 UTF-8 bytes, 1 UTF-16 code unit)
      final List<int> utf8Payload = NoMService.encodeSignedMessagePayload('é');
      expect(
        HEX.encode(utf8Payload),
        '195a656e6f6e205369676e6564204d6573736167653a0a320ac3a9',
      );
      final List<int> utf8Sig = await kp.sign(utf8Payload);
      expect(await Crypto.verify(utf8Sig, utf8Payload, pubKey), isTrue);
    });
  });
}
