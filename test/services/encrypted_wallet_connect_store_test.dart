import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';

bool _containsSubsequence(Uint8List haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) {
    return false;
  }
  for (int i = 0; i <= haystack.length - needle.length; i++) {
    bool match = true;
    for (int j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      return true;
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
  const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';

  late Directory tempDir;
  late List<int> keyA;
  late List<int> keyB;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('syrius_wc_enc_store_');
    keyA = List<int>.generate(32, (int i) => (i * 7 + 11) & 0xff);
    keyB = List<int>.generate(32, (int i) => (251 - i * 5) & 0xff);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('EncryptedWalletConnectStore', () {
    test(
      'encrypts all session and keychain material at rest with zero plaintext '
      'leakage and randomized IVs',
      () async {
        const String secretClientSeed =
            'deadbeefcafebabe0123456789abcdef0123456789abcdef0123456789abcdef';
        const String secretSessionSymKey =
            'feedface8899aabbccddeeff00112233445566778899aabbccddeeff00112233';
        const String secretSessionTopic =
            'session-topic-99887766554433221100aabbccddeeff';

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await store.init();

        await store.set('0.3//keychain', <String, dynamic>{
          'CLIENT_SEED': secretClientSeed,
          secretSessionTopic: secretSessionSymKey,
        });
        await store.set('session', <String, dynamic>{
          secretSessionTopic: <String, dynamic>{
            'topic': secretSessionTopic,
            'pairingTopic': 'pairing-topic-1234',
          },
        });

        final File encFile = store.storeFile;
        expect(encFile.existsSync(), isTrue);

        final Uint8List rawBytes1 = encFile.readAsBytesSync();
        // Verify SYRWC01\x00 magic header.
        expect(rawBytes1.sublist(0, 8), equals(ascii.encode('SYRWC01\x00')));
        // Verify zero plaintext leakage of secrets, topics, or JSON keys.
        for (final String forbiddenPlaintext in <String>[
          secretClientSeed,
          secretSessionSymKey,
          secretSessionTopic,
          'CLIENT_SEED',
          '0.3//keychain',
          'pairing-topic-1234',
          '"entries"',
        ]) {
          expect(
            _containsSubsequence(rawBytes1, utf8.encode(forbiddenPlaintext)),
            isFalse,
            reason:
                'Ciphertext file must not contain plaintext '
                '"$forbiddenPlaintext"',
          );
        }

        // Re-writing identical logical content must produce distinct ciphertext
        // because each write generates a fresh cryptographic 128-bit IV.
        await store.update('0.3//keychain', <String, dynamic>{
          'CLIENT_SEED': secretClientSeed,
          secretSessionTopic: secretSessionSymKey,
        });
        final Uint8List rawBytes2 = encFile.readAsBytesSync();
        expect(rawBytes2, isNot(equals(rawBytes1)));

        await store.close();

        // Re-open from disk with the same walletId and key.
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await reopened.init();
        expect(reopened.get('0.3//keychain'), <String, dynamic>{
          'CLIENT_SEED': secretClientSeed,
          secretSessionTopic: secretSessionSymKey,
        });
        expect(
          (reopened.get('session')![secretSessionTopic]
              as Map<String, dynamic>)['pairingTopic'],
          'pairing-topic-1234',
        );
        await reopened.close();
      },
    );

    test(
      'authenticates ciphertext and walletId AAD against wrong key, bit flips, '
      'and cross-wallet file substitution',
      () async {
        final EncryptedWalletConnectStore writer = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await writer.init();
        await writer.set('0.3//keychain', <String, dynamic>{
          'topic-a': 'sym-key-a',
        });
        final Uint8List validBytes = writer.storeFile.readAsBytesSync();
        await writer.close();

        // 1. Wrong key fails MAC verification before decryption.
        final EncryptedWalletConnectStore wrongKeyReader =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyB,
              cacheDirectory: tempDir,
              quarantineOnCorruptOrWrongKey: false,
            );
        await expectLater(
          wrongKeyReader.init(),
          throwsA(isA<EncryptedWalletConnectStoreCorruptException>()),
        );

        // 2. Copying Wallet A's encrypted file onto Wallet B's path under the
        // SAME master key must fail MAC verification due to walletId AAD &
        // domain-separated key derivation.
        final File walletBFile = EncryptedWalletConnectStore.storeFileForWallet(
          walletB,
          cacheDirectory: tempDir,
        )..writeAsBytesSync(validBytes, flush: true);
        final EncryptedWalletConnectStore swappedReader =
            EncryptedWalletConnectStore(
              walletId: walletB,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              quarantineOnCorruptOrWrongKey: false,
            );
        await expectLater(
          swappedReader.init(),
          throwsA(isA<EncryptedWalletConnectStoreCorruptException>()),
        );
        walletBFile.deleteSync();

        // 3. Single bit-flip in ciphertext body is rejected.
        final Uint8List tampered = Uint8List.fromList(validBytes);
        tampered[16] ^= 0x01;
        writer.storeFile.writeAsBytesSync(tampered, flush: true);
        final EncryptedWalletConnectStore tamperedReader =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              quarantineOnCorruptOrWrongKey: false,
            );
        await expectLater(
          tamperedReader.init(),
          throwsA(isA<EncryptedWalletConnectStoreCorruptException>()),
        );
      },
    );

    test(
      'quarantines unreadable primary file and probes .corrupt.* siblings when '
      'two keystores share a base address with distinct passwords',
      () async {
        final EncryptedWalletConnectStore first = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await first.init();
        await first.set('0.3//keychain', <String, dynamic>{'owner': 'keyA'});
        await first.close();

        // Duplicate keystore sharing walletA base address unlocked with keyB:
        // quarantines keyA's file and starts fresh for keyB.
        final EncryptedWalletConnectStore second = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
        );
        await second.init();
        expect(second.has('0.3//keychain'), isFalse);
        expect(() => second.get('0.3//keychain'), throwsA(anything));
        await second.set('0.3//keychain', <String, dynamic>{'owner': 'keyB'});
        await second.close();

        // Switching back to keyA quarantines keyB's file and recovers keyA's
        // preserved .corrupt.* sibling intact.
        final EncryptedWalletConnectStore recoveredFirst =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await recoveredFirst.init();
        expect(recoveredFirst.get('0.3//keychain'), <String, dynamic>{
          'owner': 'keyA',
        });
        await recoveredFirst.close();
      },
    );

    test('supports 2-phase password rotation (commit, rollback, and crash '
        'recovery from .rekey-backup under both old and new keys)', () async {
      final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
        walletId: walletA,
        encryptionKey: keyA,
        cacheDirectory: tempDir,
      );
      await store.init();
      await store.set('0.3//keychain', <String, dynamic>{
        'session-1': 'secret-key-1',
      });

      // Rollback path: keystore write failed after beginRekey.
      await store.beginRekey(oldEncryptionKey: keyA, newEncryptionKey: keyB);
      expect(store.rekeyBackupFile.existsSync(), isTrue);
      await store.rollbackRekey(keyA);
      expect(store.rekeyBackupFile.existsSync(), isFalse);
      expect(store.get('0.3//keychain'), <String, dynamic>{
        'session-1': 'secret-key-1',
      });

      // Commit path: keystore write succeeded.
      await store.beginRekey(oldEncryptionKey: keyA, newEncryptionKey: keyB);
      await store.commitRekey();
      expect(store.rekeyBackupFile.existsSync(), isFalse);
      await store.close();

      // Verify reopened store unlocks under keyB and rejects keyA.
      final EncryptedWalletConnectStore oldKeyAttempt =
          EncryptedWalletConnectStore(
            walletId: walletA,
            encryptionKey: keyA,
            cacheDirectory: tempDir,
            quarantineOnCorruptOrWrongKey: false,
          );
      await expectLater(
        oldKeyAttempt.init(),
        throwsA(isA<EncryptedWalletConnectStoreCorruptException>()),
      );

      final EncryptedWalletConnectStore reopenedWithNew =
          EncryptedWalletConnectStore(
            walletId: walletA,
            encryptionKey: keyB,
            cacheDirectory: tempDir,
          );
      await reopenedWithNew.init();
      expect(reopenedWithNew.get('0.3//keychain'), <String, dynamic>{
        'session-1': 'secret-key-1',
      });

      // Simulated crash Scenario A: beginRekey completed (primary encrypted
      // with keyA, .rekey-backup encrypted with keyB), process died BEFORE
      // keystore persisted keyA -> next unlock supplies keyB (old key).
      await reopenedWithNew.beginRekey(
        oldEncryptionKey: keyB,
        newEncryptionKey: keyA,
      );
      expect(reopenedWithNew.rekeyBackupFile.existsSync(), isTrue);
      await reopenedWithNew.close();

      final EncryptedWalletConnectStore crashRecoveredOldKey =
          EncryptedWalletConnectStore(
            walletId: walletA,
            encryptionKey: keyB,
            cacheDirectory: tempDir,
          );
      await crashRecoveredOldKey.init();
      expect(crashRecoveredOldKey.rekeyBackupFile.existsSync(), isFalse);
      expect(crashRecoveredOldKey.get('0.3//keychain'), <String, dynamic>{
        'session-1': 'secret-key-1',
      });

      // Simulated crash Scenario B: beginRekey completed AND keystore
      // persisted keyA, process died BEFORE commitRekey -> next unlock
      // supplies keyA (new key) and cleans up .rekey-backup.
      await crashRecoveredOldKey.beginRekey(
        oldEncryptionKey: keyB,
        newEncryptionKey: keyA,
      );
      await crashRecoveredOldKey.close();

      final EncryptedWalletConnectStore crashRecoveredNewKey =
          EncryptedWalletConnectStore(
            walletId: walletA,
            encryptionKey: keyA,
            cacheDirectory: tempDir,
          );
      await crashRecoveredNewKey.init();
      expect(crashRecoveredNewKey.rekeyBackupFile.existsSync(), isFalse);
      expect(crashRecoveredNewKey.get('0.3//keychain'), <String, dynamic>{
        'session-1': 'secret-key-1',
      });
      await crashRecoveredNewKey.close();
    });

    test(
      'migrates legacy plaintext SharedPreferences wc@2:core:* entries into '
      'encrypted storage for owner wallet only and scrubs SharedPreferences',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
          defaultValue: <String, Map<String, dynamic>>{
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain':
                <String, dynamic>{
                  'CLIENT_SEED': 'legacy-plaintext-seed',
                  'legacy-session-topic': 'legacy-sym-key',
                },
            '${ReownConstants.CORE_STORAGE_PREFIX}pairing': <String, dynamic>{
              'legacy-pairing-topic': <String, dynamic>{
                'topic': 'legacy-pairing-topic',
                'active': true,
              },
            },
            '${ReownConstants.CORE_STORAGE_PREFIX}secure_store_fallback_mode':
                <String, dynamic>{'active': true, 'authoritative': true},
            'non_wc_app_preference': <String, dynamic>{'theme': 'dark'},
          },
        );

        // Non-owner wallet (allowLegacyPlaintextMigration: false) must NOT
        // hijack or scrub the pre-upgrade owner wallet's legacy entries.
        final EncryptedWalletConnectStore nonOwner =
            EncryptedWalletConnectStore(
              walletId: walletB,
              encryptionKey: keyB,
              cacheDirectory: tempDir,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await nonOwner.init();
        expect(nonOwner.has('0.3//keychain'), isFalse);
        expect(() => nonOwner.get('0.3//keychain'), throwsA(anything));
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isTrue,
        );
        await nonOwner.close();

        // Owner wallet (allowLegacyPlaintextMigration: true) imports, encrypts,
        // downgrades authoritative fallback flag for future signed-build DPK
        // migration, and scrubs all wc@2:core:* keys from SharedPreferences.
        final EncryptedWalletConnectStore owner = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
        );
        await owner.init();
        expect(owner.get('0.3//keychain'), <String, dynamic>{
          'CLIENT_SEED': 'legacy-plaintext-seed',
          'legacy-session-topic': 'legacy-sym-key',
        });
        expect(owner.get('secure_store_fallback_mode'), <String, dynamic>{
          'active': true,
          'authoritative': false,
          'enabled': true,
          'keys': <String>['0.3//keychain'],
        });
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isFalse,
        );

        expect(
          legacyPrefs.map.keys.where(
            (String k) => k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
          ),
          isEmpty,
        );
        expect(legacyPrefs.map['non_wc_app_preference'], <String, dynamic>{
          'theme': 'dark',
        });
        await owner.close();
      },
    );

    test('isolates and deletes individual or all wallet stores cleanly and '
        'blocks operations after close()', () async {
      final EncryptedWalletConnectStore storeA = EncryptedWalletConnectStore(
        walletId: walletA,
        encryptionKey: keyA,
        cacheDirectory: tempDir,
      );
      final EncryptedWalletConnectStore storeB = EncryptedWalletConnectStore(
        walletId: walletB,
        encryptionKey: keyB,
        cacheDirectory: tempDir,
      );
      await storeA.init();
      await storeB.init();
      await storeA.set('0.3//keychain', <String, dynamic>{'w': 'A'});
      await storeB.set('0.3//keychain', <String, dynamic>{'w': 'B'});

      await storeA.close();
      expect(storeA.isClosed, isTrue);
      expect(() => storeA.get('0.3//keychain'), throwsA(anything));

      // Deleting wallet A leaves wallet B intact.
      await EncryptedWalletConnectStore.deleteStoreForWallet(
        walletA,
        cacheDirectory: tempDir,
      );
      expect(storeA.storeFile.existsSync(), isFalse);
      expect(storeB.storeFile.existsSync(), isTrue);

      await storeB.close();

      // Deleting all wallet stores sweeps wallet B as well.
      expect(
        await EncryptedWalletConnectStore.deleteAllWalletStores(
          cacheDirectory: tempDir,
          legacyPrefsStoreOverride: SharedPrefsStores(memoryStore: true),
        ),
        isTrue,
      );
      expect(storeB.storeFile.existsSync(), isFalse);
    });

    test(
      'gates concurrent writes during 2-phase rekey so rollback preserves '
      'updates under old key and commit persists under new key',
      () async {
        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await store.init();
        await store.set('0.3//session', <String, dynamic>{'v': 'initial'});

        // 1. Start rekey, issue a concurrent set(), then roll back.
        await store.beginRekey(oldEncryptionKey: keyA, newEncryptionKey: keyB);
        bool writeCompleted = false;
        final Future<void> pendingWrite = store
            .set('0.3//session', <String, dynamic>{'v': 'during-rollback'})
            .then((_) {
              writeCompleted = true;
            });
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(writeCompleted, isFalse);

        await store.rollbackRekey(keyA);
        await pendingWrite;
        expect(writeCompleted, isTrue);
        await store.close();

        // Reopening under old key must retain the update accepted during rekey.
        final EncryptedWalletConnectStore afterRollback =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await afterRollback.init();
        expect(
          afterRollback.get('0.3//session'),
          <String, dynamic>{'v': 'during-rollback'},
        );

        // 2. Start rekey, issue a concurrent set(), then commit.
        await afterRollback.beginRekey(
          oldEncryptionKey: keyA,
          newEncryptionKey: keyB,
        );
        bool commitWriteCompleted = false;
        final Future<void> pendingCommitWrite = afterRollback
            .set('0.3//session', <String, dynamic>{'v': 'during-commit'})
            .then((_) {
              commitWriteCompleted = true;
            });
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(commitWriteCompleted, isFalse);

        await afterRollback.commitRekey();
        await pendingCommitWrite;
        expect(commitWriteCompleted, isTrue);
        await afterRollback.close();

        final EncryptedWalletConnectStore afterCommit =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyB,
              cacheDirectory: tempDir,
            );
        await afterCommit.init();
        expect(
          afterCommit.get('0.3//session'),
          <String, dynamic>{'v': 'during-commit'},
        );
        await afterCommit.close();
      },
    );

    test(
      'recovers quarantined .corrupt.* sibling even when neither primary nor '
      'rekey backup exists',
      () async {
        // Keystore 1 saves a session for walletA.
        final EncryptedWalletConnectStore keystore1 =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await keystore1.init();
        await keystore1.set('0.3//session', <String, dynamic>{
          'owner': 'keystore-1',
        });
        await keystore1.close();

        // Keystore 2 (same base address, distinct password) unlocks ->
        // quarantines keystore 1's primary file, then locks WITHOUT writing a
        // new primary file.
        final EncryptedWalletConnectStore keystore2 =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyB,
              cacheDirectory: tempDir,
            );
        await keystore2.init();
        await keystore2.close();

        final File primary = EncryptedWalletConnectStore.storeFileForWallet(
          walletA,
          cacheDirectory: tempDir,
        );
        final File backup = File('${primary.path}.rekey-backup');
        expect(primary.existsSync(), isFalse);
        expect(backup.existsSync(), isFalse);

        // Keystore 1 unlocks again and must recover its quarantined snapshot.
        final EncryptedWalletConnectStore keystore1Recovered =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await keystore1Recovered.init();
        expect(
          keystore1Recovered.get('0.3//session'),
          <String, dynamic>{'owner': 'keystore-1'},
        );
        expect(primary.existsSync(), isTrue);
        await keystore1Recovered.close();
      },
    );

    test(
      'imports legacy SharedPreferences instead of blindly scrubbing them '
      'after an empty quarantine recovery',
      () async {
        // Seed an unreadable primary .enc file (corrupt or wrong key).
        EncryptedWalletConnectStore.storeFileForWallet(
          walletA,
          cacheDirectory: tempDir,
        ).writeAsBytesSync(utf8.encode('corrupted-not-valid-envelope'));

        // Legacy plaintext SharedPreferences still hold the owner's session.
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic': 'legacy-surviving-topic',
        });

        final EncryptedWalletConnectStore owner = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
        );
        await owner.init();

        // Legacy session was imported into the encrypted store BEFORE legacy
        // SharedPreferences were scrubbed.
        expect(
          owner.get('0.3//session'),
          <String, dynamic>{'topic': 'legacy-surviving-topic'},
        );
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isFalse,
        );
        expect(owner.hasPendingLegacyPlaintextCleanup, isFalse);
        await owner.close();
      },
    );

    test(
      'tracks pending legacy SharedPreferences cleanup when scrub returns '
      'false, retries with reloadPrefs: true, and returns false on full-wipe '
      'scrub failure',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//keychain', <String, dynamic>{
          'topic-1': 'secret-symkey-1',
        });

        final List<bool> scrubReloadArgs = <bool>[];
        bool allowScrub = false;
        Future<bool> fakeScrubber({required bool reloadPrefs}) async {
          scrubReloadArgs.add(reloadPrefs);
          if (!allowScrub) {
            return false;
          }
          await EncryptedWalletConnectStore
              .scrubLegacyPlaintextSharedPreferences(
                legacyPrefsStoreOverride: legacyPrefs,
                reloadPrefs: reloadPrefs,
              );
          return true;
        }

        final EncryptedWalletConnectStore owner = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
          legacyScrubberOverride: fakeScrubber,
        );
        await owner.init();

        // Initial migration tried reloadPrefs=false, then reloadPrefs=true.
        expect(scrubReloadArgs, <bool>[false, true]);
        expect(owner.hasPendingLegacyPlaintextCleanup, isTrue);
        expect(
          owner.get('0.3//keychain'),
          <String, dynamic>{'topic-1': 'secret-symkey-1'},
        );

        // Retry after SharedPreferences recovers reloads first and clears flag.
        allowScrub = true;
        scrubReloadArgs.clear();
        expect(await owner.retryLegacyPlaintextCleanup(), isTrue);
        expect(scrubReloadArgs, <bool>[true]);
        expect(owner.hasPendingLegacyPlaintextCleanup, isFalse);
        await owner.close();

        // Full-wipe deleteAllWalletStores reports false when scrub fails and
        // retries with reloadPrefs=true.
        final List<bool> wipeReloadArgs = <bool>[];
        expect(
          await EncryptedWalletConnectStore.deleteAllWalletStores(
            cacheDirectory: tempDir,
            legacyScrubberOverride: ({required bool reloadPrefs}) async {
              wipeReloadArgs.add(reloadPrefs);
              return false;
            },
          ),
          isFalse,
        );
        expect(wipeReloadArgs, <bool>[false, true]);
      },
    );

    test(
      'resumes legacy SharedPreferences migration on next unlock after '
      'initial prefs open failure without overwriting newer encrypted entries',
      () async {
        final _FailInitSharedPrefsStore legacyPrefs =
            _FailInitSharedPrefsStore()..failInit = true;
        // Seed legacy SharedPreferences directly in its underlying map.
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//session'] =
            <String, dynamic>{'legacy-topic': 'legacy-session'};
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain'] =
            <String, dynamic>{
              'legacy-topic': 'legacy-symkey',
              'shared-key': 'older-legacy-value',
            };

        // 1. First unlock: SharedPreferences init fails -> migration stays
        // pending, wallet writes newer encrypted entries.
        final EncryptedWalletConnectStore firstOpen =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await firstOpen.init();
        expect(firstOpen.hasPendingLegacyPlaintextCleanup, isTrue);
        await firstOpen.set('0.3//keychain', <String, dynamic>{
          'shared-key': 'newer-encrypted-value',
          'new-topic': 'new-symkey',
        });
        await firstOpen.close();

        // 2. Second unlock after SharedPreferences recovers: merges missing
        // legacy entries without overwriting newer encrypted values, verifies,
        // and scrubs legacy prefs.
        legacyPrefs.failInit = false;
        final EncryptedWalletConnectStore secondOpen =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await secondOpen.init();
        expect(secondOpen.hasPendingLegacyPlaintextCleanup, isFalse);
        expect(
          secondOpen.get('0.3//session'),
          <String, dynamic>{'legacy-topic': 'legacy-session'},
        );
        expect(
          secondOpen.get('0.3//keychain'),
          <String, dynamic>{
            'legacy-topic': 'legacy-symkey',
            'shared-key': 'newer-encrypted-value',
            'new-topic': 'new-symkey',
          },
        );
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isFalse,
        );
        await secondOpen.close();
      },
    );

    test(
      'closes store and rejects queued writes when rollbackRekey fails '
      'instead of resuming under the uncommitted new key',
      () async {
        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await store.init();
        await store.set('0.3//session', <String, dynamic>{'v': 'original'});

        await store.beginRekey(oldEncryptionKey: keyA, newEncryptionKey: keyB);
        // Corrupt the rekey backup so rollbackRekey(keyA) fails authentication.
        File(
          '${store.storeFile.path}.rekey-backup',
        ).writeAsBytesSync(utf8.encode('corrupted-backup'));

        final Future<void> queuedWrite = store.set(
          '0.3//session',
          <String, dynamic>{'v': 'must-not-write-under-new-key'},
        );
        final Future<void> queuedWriteExpectation = expectLater(
          queuedWrite,
          throwsA(anything),
        );

        await expectLater(
          store.rollbackRekey(keyA),
          throwsA(isA<EncryptedWalletConnectStoreCorruptException>()),
        );
        await queuedWriteExpectation;
        expect(store.isClosed, isTrue);
        expect(
          () => store.set('0.3//session', <String, dynamic>{'v': 'after'}),
          throwsA(anything),
        );
      },
    );

    test(
      'retains legacy SharedPreferences when migration parent-directory fsync '
      'fails and completes migration on retry after fsync recovers',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic': 'durable-before-scrub',
        });

        bool allowDirSync = false;
        final EncryptedWalletConnectStore owner = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
          dirSyncOverride: (_) => allowDirSync,
        );
        await owner.init();

        // Directory fsync failed -> legacy prefs MUST remain intact and
        // cleanup remains pending.
        expect(owner.hasPendingLegacyPlaintextCleanup, isTrue);
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isTrue,
        );
        await owner.close();

        // Opening a FRESH store instance while directory fsync is STILL failing
        // must recheck directory sync before resuming the scrub and retain
        // legacy SharedPreferences.
        final EncryptedWalletConnectStore reopenedStillFailing =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
              dirSyncOverride: (_) => allowDirSync,
            );
        await reopenedStillFailing.init();
        expect(reopenedStillFailing.hasPendingLegacyPlaintextCleanup, isTrue);
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isTrue,
        );

        // Once directory fsync succeeds, retry confirms directory durability
        // and completes scrubbing legacy prefs.
        allowDirSync = true;
        expect(
          await reopenedStillFailing.retryLegacyPlaintextCleanup(),
          isTrue,
        );
        expect(reopenedStillFailing.hasPendingLegacyPlaintextCleanup, isFalse);
        expect(
          reopenedStillFailing.get('0.3//session'),
          <String, dynamic>{'topic': 'durable-before-scrub'},
        );
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isFalse,
        );
        await reopenedStillFailing.close();
      },
    );

    test(
      'preserves distinct legacy session and pairing topics during delayed '
      'migration while newer records win collisions and recorded deletions '
      'prevent resurrecting removed topics',
      () async {
        final _FailInitSharedPrefsStore legacyPrefs =
            _FailInitSharedPrefsStore()..failInit = true;
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//session'] =
            <String, dynamic>{
              'legacy-session': <String, dynamic>{'v': 'legacy'},
              'shared-session': <String, dynamic>{'v': 'older'},
              'removed-session': <String, dynamic>{'v': 'deleted'},
            };
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//pairing'] =
            <String, dynamic>{
              'legacy-pairing': <String, dynamic>{'p': 'legacy'},
            };

        // 1. First unlock: prefs unavailable -> wallet creates new session &
        // pairing, updates shared-session, and removes removed-session.
        final EncryptedWalletConnectStore firstOpen =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await firstOpen.init();
        await firstOpen.set('0.3//session', <String, dynamic>{
          'new-session': <String, dynamic>{'v': 'new'},
          'shared-session': <String, dynamic>{'v': 'newer'},
          'removed-session': <String, dynamic>{'v': 'temp'},
        });
        await firstOpen.set('0.3//session', <String, dynamic>{
          'new-session': <String, dynamic>{'v': 'new'},
          'shared-session': <String, dynamic>{'v': 'newer'},
        });
        await firstOpen.set('0.3//pairing', <String, dynamic>{
          'new-pairing': <String, dynamic>{'p': 'new'},
        });
        await firstOpen.close();

        // 2. Second unlock after prefs recover: merges distinct legacy topics,
        // lets newer encrypted records win collisions, and never resurrects
        // removed-session.
        legacyPrefs.failInit = false;
        final EncryptedWalletConnectStore secondOpen =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await secondOpen.init();

        expect(secondOpen.get('0.3//session'), <String, dynamic>{
          'legacy-session': <String, dynamic>{'v': 'legacy'},
          'new-session': <String, dynamic>{'v': 'new'},
          'shared-session': <String, dynamic>{'v': 'newer'},
        });
        expect(secondOpen.get('0.3//pairing'), <String, dynamic>{
          'legacy-pairing': <String, dynamic>{'p': 'legacy'},
          'new-pairing': <String, dynamic>{'p': 'new'},
        });
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isFalse,
        );
        await secondOpen.close();
      },
    );

    test(
      'keeps cleanup pending when only malformed legacy SharedPreferences '
      'entries exist and removal fails, then clears once removal succeeds',
      () async {
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        const String malformedKey =
            'flutter.${ReownConstants.CORE_STORAGE_PREFIX}0.3//session';
        final Map<String, Object> diskPrefs = <String, Object>{
          malformedKey: '{not-valid-json',
        };
        bool failRemove = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  return Map<String, Object>.from(diskPrefs);
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  if (failRemove) {
                    return false;
                  }
                  diskPrefs.remove(key);
                  return true;
                default:
                  return true;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final EncryptedWalletConnectStore owner = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
        );
        await owner.init();
        expect(owner.hasPendingLegacyPlaintextCleanup, isTrue);
        expect(diskPrefs.containsKey(malformedKey), isTrue);

        // Once SharedPreferences.remove succeeds, retry clears the malformed
        // entry and marks cleanup complete.
        failRemove = false;
        expect(await owner.retryLegacyPlaintextCleanup(), isTrue);
        expect(owner.hasPendingLegacyPlaintextCleanup, isFalse);
        expect(diskPrefs.containsKey(malformedKey), isFalse);
        await owner.close();
      },
    );

    test(
      'hasPendingLegacyLoginKeychainMigration returns false once the last '
      'session and pairing are removed and does not re-arm for later sessions',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'legacy-session': <String, dynamic>{'topic': 'legacy-session'},
        });
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          'legacy-pairing': <String, dynamic>{'topic': 'legacy-pairing'},
        });

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
        );
        await store.init();
        expect(store.hasPendingLegacyLoginKeychainMigration, isTrue);

        // Removing the session while a pairing still exists keeps it pending.
        await store.set('0.3//session', <String, dynamic>{});
        expect(store.hasPendingLegacyLoginKeychainMigration, isTrue);

        // Removing the last pairing clears pending login-Keychain migration.
        await store.set('0.3//pairing', <String, dynamic>{});
        expect(store.hasPendingLegacyLoginKeychainMigration, isFalse);

        // Creating a fresh session BEFORE any 0.3//keychain bucket exists must
        // NOT re-arm legacy login-Keychain migration through the empty-keychain
        // fallback heuristic.
        await store.set('0.3//session', <String, dynamic>{
          'brand-new': <String, dynamic>{'topic': 'brand-new'},
        });
        expect(store.has('0.3//keychain'), isFalse);
        expect(store.hasPendingLegacyLoginKeychainMigration, isFalse);
        await store.close();

        // Persisted state across reopen stays false even without 0.3//keychain.
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await reopened.init();
        expect(reopened.has('0.3//keychain'), isFalse);
        expect(reopened.hasPendingLegacyLoginKeychainMigration, isFalse);
        await reopened.close();
      },
    );

    test(
      'importLegacyOsKeychainBuckets preserves pending legacy preference '
      'deletion metadata when SharedPreferences are still unavailable',
      () async {
        final _FailInitSharedPrefsStore legacyPrefs =
            _FailInitSharedPrefsStore()..failInit = true;
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//session'] =
            <String, dynamic>{
              'keep-session': <String, dynamic>{'v': 'keep'},
              'deleted-session': <String, dynamic>{'v': 'remove-me'},
            };
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//pairing'] =
            <String, dynamic>{
              'deleted-pairing': <String, dynamic>{'p': 'remove-me'},
            };

        final EncryptedWalletConnectStore firstOpen =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await firstOpen.init();
        // Record both a sub-key deletion and a whole-bucket deletion while
        // SharedPreferences cannot be opened.
        await firstOpen.set('0.3//session', <String, dynamic>{
          'keep-session': <String, dynamic>{'v': 'keep'},
          'deleted-session': <String, dynamic>{'v': 'temp'},
        });
        await firstOpen.set('0.3//session', <String, dynamic>{
          'keep-session': <String, dynamic>{'v': 'keep'},
        });
        await firstOpen.delete('0.3//pairing');

        // Run login-Keychain bucket import before SharedPreferences recover.
        expect(
          await firstOpen.importLegacyOsKeychainBuckets(
            <String, Map<String, dynamic>>{
              '0.3//keychain': <String, dynamic>{'topic-a': 'symkey-a'},
            },
          ),
          isTrue,
        );
        await firstOpen.close();

        // Once SharedPreferences recover, delayed migration must still honor
        // the recorded bucket and sub-key deletions.
        legacyPrefs.failInit = false;
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await reopened.init();

        expect(reopened.get('0.3//session'), <String, dynamic>{
          'keep-session': <String, dynamic>{'v': 'keep'},
        });
        expect(reopened.has('0.3//pairing'), isFalse);
        expect(reopened.get('0.3//keychain'), <String, dynamic>{
          'topic-a': 'symkey-a',
        });
        await reopened.close();
      },
    );

    test(
      'retryLegacyPlaintextCleanup waits for active rekey completion before '
      'importing recovered SharedPreferences so rollback preserves records '
      'under the old key',
      () async {
        final List<int> keyRotated = List<int>.generate(32, (int i) => i + 77);
        final _FailInitSharedPrefsStore legacyPrefs =
            _FailInitSharedPrefsStore()..failInit = true;
        legacyPrefs.map['${ReownConstants.CORE_STORAGE_PREFIX}0.3//session'] =
            <String, dynamic>{
              'legacy-topic': <String, dynamic>{'v': 'preserved'},
            };

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
        );
        await store.init();
        await store.set('0.3//pairing', <String, dynamic>{'p': 'initial'});

        // Begin 2-phase rekey and recover preferences while keystore write is
        // still pending.
        await store.beginRekey(
          oldEncryptionKey: keyA,
          newEncryptionKey: keyRotated,
        );
        legacyPrefs.failInit = false;

        bool retryFinished = false;
        final Future<bool> retryFuture = store
            .retryLegacyPlaintextCleanup()
            .then((bool result) {
              retryFinished = true;
              return result;
            });

        // Must wait on _rekeyGate without touching or scrubbing preferences.
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(retryFinished, isFalse);
        expect(
          await EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences(
            legacyPrefsStoreOverride: legacyPrefs,
          ),
          isTrue,
        );

        // Roll back rekey -> retry now runs under old key (keyA) and imports
        // the legacy session cleanly without losing it!
        await store.rollbackRekey(keyA);
        expect(await retryFuture, isTrue);
        expect(retryFinished, isTrue);
        expect(store.get('0.3//session'), <String, dynamic>{
          'legacy-topic': <String, dynamic>{'v': 'preserved'},
        });
        await store.close();

        // Reopen with old keyA verifies imported session persisted under keyA.
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await reopened.init();
        expect(reopened.get('0.3//session'), <String, dynamic>{
          'legacy-topic': <String, dynamic>{'v': 'preserved'},
        });
        await reopened.close();
      },
    );

    test(
      'older encrypted snapshot with session, no 0.3//keychain, and absent '
      'migration markers preserves pending legacy login-Keychain migration '
      'when legacy SharedPreferences are empty',
      () async {
        // Craft an authentic v1 encrypted store written by an older release
        // that predates `legacyPrefsMigrated` and
        // `pendingLegacyLoginKeychainMigration` envelope fields, holding a
        // migrated session without `0.3//keychain`.
        final String normalizedId =
            EncryptedWalletConnectStore.normalizeWalletId(walletA);
        final Uint8List encKey = Uint8List.fromList(
          Hmac(
            sha256,
            keyA,
          ).convert(utf8.encode('syrius-wc-store-enc-v1|$normalizedId')).bytes,
        );
        final Uint8List macKey = Uint8List.fromList(
          Hmac(
            sha256,
            keyA,
          ).convert(utf8.encode('syrius-wc-store-mac-v1|$normalizedId')).bytes,
        );
        final List<int> magic = ascii.encode('SYRWC01\x00');
        final Uint8List plain = Uint8List.fromList(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'version': 1,
              'entries': <String, dynamic>{
                '${ReownConstants.CORE_STORAGE_PREFIX}0.3//session':
                    <String, dynamic>{
                      'legacy-session': <String, dynamic>{
                        'topic': 'legacy-session',
                      },
                    },
              },
            }),
          ),
        );
        final HiveAesCipher cipher = HiveAesCipher(encKey);
        final Uint8List cipherBuf = Uint8List(cipher.maxEncryptedSize(plain));
        final int cipherLen = cipher.encrypt(
          plain,
          0,
          plain.length,
          cipherBuf,
          0,
        );
        final Uint8List ciphertextWithIv = Uint8List.sublistView(
          cipherBuf,
          0,
          cipherLen,
        );
        final List<int> aad = utf8.encode(normalizedId);
        final ByteData aadLen = ByteData(4)..setUint32(0, aad.length);
        final BytesBuilder macInput = BytesBuilder(copy: false)
          ..add(magic)
          ..add(aadLen.buffer.asUint8List())
          ..add(aad)
          ..add(ciphertextWithIv);
        final List<int> tag = Hmac(
          sha256,
          macKey,
        ).convert(macInput.toBytes()).bytes;
        final BytesBuilder envelope = BytesBuilder(copy: false)
          ..add(magic)
          ..add(ciphertextWithIv)
          ..add(tag);

        final File storeFile = EncryptedWalletConnectStore.storeFileForWallet(
          walletA,
          cacheDirectory: tempDir,
        );
        await storeFile.writeAsBytes(envelope.toBytes(), flush: true);

        // Empty legacy SharedPreferences: init() merges into the existing
        // snapshot and upgrades `legacyPrefsMigrated`, but MUST NOT clear
        // `hasPendingLegacyLoginKeychainMigration`.
        final SharedPrefsStores emptyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await emptyPrefs.init();

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: emptyPrefs,
        );
        await store.init();
        expect(store.hasPendingLegacyLoginKeychainMigration, isTrue);

        // Even if Reown subsequently writes a fresh CLIENT_SEED before the
        // user approves the legacy Keychain prompt, reopening MUST still
        // report `hasPendingLegacyLoginKeychainMigration == true`.
        await store.set('0.3//keychain', <String, dynamic>{
          'CLIENT_SEED': 'fresh-seed',
        });
        await store.close();

        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: emptyPrefs,
            );
        await reopened.init();
        expect(reopened.hasPendingLegacyLoginKeychainMigration, isTrue);
        await reopened.close();
      },
    );

    test(
      'deleteStoreForWallet and deleteAllWalletStores with '
      'throwOnDeleteFailure propagate unlink errors (even when exists() '
      'would fail) while treating absent files as success',
      () async {
        // Already-absent file succeeds cleanly even with throwOnDeleteFailure.
        await EncryptedWalletConnectStore.deleteStoreForWallet(
          walletA,
          cacheDirectory: tempDir,
          throwOnDeleteFailure: true,
        );
        expect(
          await EncryptedWalletConnectStore.deleteAllWalletStores(
            cacheDirectory: Directory(
              '${tempDir.path}${Platform.pathSeparator}nonexistent_dir',
            ),
            throwOnDeleteFailure: true,
            legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
          ),
          isTrue,
        );

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await store.init();
        await store.set('0.3//session', <String, dynamic>{'s': 'v'});
        await store.close();
        final File encFile = EncryptedWalletConnectStore.storeFileForWallet(
          walletA,
          cacheDirectory: tempDir,
        );
        expect(encFile.existsSync(), isTrue);

        // Privilege-independent injected EACCES unlink failure must propagate
        // from both deleteStoreForWallet and deleteAllWalletStores, while
        // ENOENT (code 2) is suppressed as already-absent.
        int targetedDeleteCalls = 0;
        await expectLater(
          EncryptedWalletConnectStore.deleteStoreForWallet(
            walletA,
            cacheDirectory: tempDir,
            throwOnDeleteFailure: true,
            deleteFileOverride: (File file) async {
              targetedDeleteCalls++;
              if (file.path == encFile.path) {
                throw FileSystemException(
                  'injected unlink failure',
                  file.path,
                  const OSError('Permission denied', 13),
                );
              }
              throw FileSystemException(
                'not found',
                file.path,
                const OSError('No such file or directory', 2),
              );
            },
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(targetedDeleteCalls, 1);
        expect(encFile.existsSync(), isTrue);

        await expectLater(
          EncryptedWalletConnectStore.deleteAllWalletStores(
            cacheDirectory: tempDir,
            throwOnDeleteFailure: true,
            legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
            deleteFileOverride: (File file) async {
              throw FileSystemException(
                'injected full-purge unlink failure',
                file.path,
                const OSError('Permission denied', 13),
              );
            },
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(encFile.existsSync(), isTrue);

        // Strict delete invokes deletion directly without relying on exists()
        // and treats ENOENT as an idempotent no-op.
        await EncryptedWalletConnectStore.deleteStoreForWallet(
          'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7',
          cacheDirectory: tempDir,
          throwOnDeleteFailure: true,
          deleteFileOverride: (File file) async {
            throw FileSystemException(
              'already absent',
              file.path,
              const OSError('No such file or directory', 2),
            );
          },
        );

        await EncryptedWalletConnectStore.deleteStoreForWallet(
          walletA,
          cacheDirectory: tempDir,
          throwOnDeleteFailure: true,
        );
        expect(encFile.existsSync(), isFalse);
      },
    );

    test(
      'discardKeylessLegacySessionsAndPairings drops only keyless sessions '
      'and pairings, preserves keyed entries, and clears pending '
      'login-Keychain migration',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'legacy-session-keyless': <String, dynamic>{
            'topic': 'legacy-session-keyless',
          },
        });
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          'legacy-pairing-keyless': <String, dynamic>{
            'topic': 'legacy-pairing-keyless',
          },
        });

        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
        );
        await store.init();
        expect(store.hasPendingLegacyLoginKeychainMigration, isTrue);

        // Add a fresh session/pairing whose transport keys are present locally
        // alongside CLIENT_SEED.
        await store.set('0.3//keychain', <String, dynamic>{
          'CLIENT_SEED': 'fresh-seed',
          'new-session-keyed': 'symkey-session',
          'new-pairing-keyed': 'symkey-pairing',
        });
        await store.set('0.3//session', <String, dynamic>{
          'legacy-session-keyless': <String, dynamic>{
            'topic': 'legacy-session-keyless',
          },
          'new-session-keyed': <String, dynamic>{'topic': 'new-session-keyed'},
        });
        await store.set('0.3//pairing', <String, dynamic>{
          'legacy-pairing-keyless': <String, dynamic>{
            'topic': 'legacy-pairing-keyless',
          },
          'new-pairing-keyed': <String, dynamic>{'topic': 'new-pairing-keyed'},
        });

        final ({
          bool persisted,
          Set<String> droppedSessionTopics,
          Set<String> droppedPairingTopics,
        })
        result = await store.discardKeylessLegacySessionsAndPairings();
        expect(result.persisted, isTrue);
        expect(result.droppedSessionTopics, <String>{'legacy-session-keyless'});
        expect(result.droppedPairingTopics, <String>{'legacy-pairing-keyless'});
        expect(store.hasPendingLegacyLoginKeychainMigration, isFalse);
        expect(store.get('0.3//session'), <String, dynamic>{
          'new-session-keyed': <String, dynamic>{'topic': 'new-session-keyed'},
        });
        expect(store.get('0.3//pairing'), <String, dynamic>{
          'new-pairing-keyed': <String, dynamic>{'topic': 'new-pairing-keyed'},
        });
        await store.close();

        // Persisted state survives reopen and does not re-arm migration.
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await reopened.init();
        expect(reopened.hasPendingLegacyLoginKeychainMigration, isFalse);
        expect(reopened.get('0.3//session'), <String, dynamic>{
          'new-session-keyed': <String, dynamic>{'topic': 'new-session-keyed'},
        });
        expect(reopened.get('0.3//pairing'), <String, dynamic>{
          'new-pairing-keyed': <String, dynamic>{'topic': 'new-pairing-keyed'},
        });
        await reopened.close();
      },
    );

    test(
      'discardKeylessLegacySessionsAndPairings keeps store open on pre-rename '
      'failure and closes store fail-closed on post-rename dirSync failure',
      () async {
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'legacy-session-keyless': <String, dynamic>{
            'topic': 'legacy-session-keyless',
          },
        });
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          'legacy-pairing-keyless': <String, dynamic>{
            'topic': 'legacy-pairing-keyless',
          },
        });

        bool failDirSync = false;
        final EncryptedWalletConnectStore store = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          legacyPrefsStoreOverride: legacyPrefs,
          dirSyncOverride: (Directory dir) {
            if (failDirSync) {
              throw FileSystemException(
                'simulated post-rename dirSync failure',
                dir.path,
                const OSError('I/O error', 5),
              );
            }
            return true;
          },
        );
        await store.init();
        expect(store.hasPendingLegacyLoginKeychainMigration, isTrue);

        // Post-rename dirSync failure: replacement snapshot is already on disk,
        // so store MUST close fail-closed so subsequent writes cannot resurrect
        // the dropped keyless topics.
        failDirSync = true;
        final ({
          bool persisted,
          Set<String> droppedSessionTopics,
          Set<String> droppedPairingTopics,
        })
        failedPostRename = await store
            .discardKeylessLegacySessionsAndPairings();
        expect(failedPostRename.persisted, isFalse);
        expect(store.isClosed, isTrue);
        await expectLater(
          () => store.set('0.3//custom', <String, dynamic>{'k': 'v'}),
          throwsA(isA<ReownCoreError>()),
        );

        // Reopening from disk loads the pruned post-rename snapshot cleanly.
        failDirSync = false;
        final EncryptedWalletConnectStore reopened =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
              allowLegacyPlaintextMigration: true,
              legacyPrefsStoreOverride: legacyPrefs,
            );
        await reopened.init();
        expect(reopened.hasPendingLegacyLoginKeychainMigration, isFalse);
        expect(reopened.has('0.3//session'), isFalse);
        expect(reopened.has('0.3//pairing'), isFalse);
        await reopened.close();
      },
    );

    test('posixErrnoSymbolForPlatform selects Darwin, Android Bionic, and '
        'glibc Linux errno symbols correctly', () {
      expect(
        posixErrnoSymbolForPlatform(
          isMacOS: true,
          isIOS: false,
          isAndroid: false,
        ),
        '__error',
      );
      expect(
        posixErrnoSymbolForPlatform(
          isMacOS: false,
          isIOS: true,
          isAndroid: false,
        ),
        '__error',
      );
      expect(
        posixErrnoSymbolForPlatform(
          isMacOS: false,
          isIOS: false,
          isAndroid: true,
        ),
        '__errno',
      );
      expect(
        posixErrnoSymbolForPlatform(
          isMacOS: false,
          isIOS: false,
          isAndroid: false,
        ),
        '__errno_location',
      );
    });
  });
}

class _FailInitSharedPrefsStore extends SharedPrefsStores {
  _FailInitSharedPrefsStore() : super(memoryStore: true);

  bool failInit = false;

  @override
  Future<void> init() async {
    if (failInit) {
      throw StateError('injected SharedPreferences init failure');
    }
    await super.init();
  }
}
