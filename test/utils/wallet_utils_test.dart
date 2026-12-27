import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

class _MockLedgerWalletFile extends Mock implements LedgerWalletFile {}

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  bool Function(String key, dynamic value)? shouldFailPut;

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (shouldFailPut?.call(key, value) ?? false) {
      throw StateError('simulated prefs write failure on $key');
    }
    store[key] = value;
  }
}

class _InMemoryCredentialStore implements SecureCredentialStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<bool> containsKey({required String key}) async =>
      values.containsKey(key);

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}

class _AlwaysPassAuthenticator implements BiometricAuthenticator {
  @override
  Future<bool> authenticate({required String localizedReason}) async => true;

  @override
  Future<bool> canCheckBiometrics() async => true;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async =>
      const <BiometricType>[BiometricType.face];

  @override
  Future<bool> isDeviceSupported() async => true;
}

Map<String, dynamic> _validEncryptedFileJson({
  String? baseAddress,
  String? walletType = keyStoreWalletType,
}) {
  return <String, dynamic>{
    baseAddressKey: ?baseAddress,
    walletTypeKey: ?walletType,
    'timestamp': 1700000000,
    'version': 1,
    'crypto': <String, dynamic>{
      'argon2Params': <String, dynamic>{
        'salt': '0x00112233445566778899aabbccddeeff',
      },
      'cipherData':
          '0x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
      'cipherName': 'aes-256-gcm',
      'kdf': 'argon2.IDKey',
      'nonce': '0x00112233445566778899aabb',
    },
  };
}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockSubscribeApi extends Mock implements SubscribeApi {}

class _MockAutoReceiveTxWorker extends Mock implements AutoReceiveTxWorker {}

class _FakeAddress extends Fake implements Address {}

class _FakeHash extends Fake implements Hash {}

class _FakeMomentum extends Fake implements Momentum {
  @override
  int get chainIdentifier => 1;
}

class _FakeAccountBlock extends Fake implements AccountBlock {
  _FakeAccountBlock(this.hash);

  @override
  final Hash hash;
}

class _FakeAccountBlockList extends Fake implements AccountBlockList {
  _FakeAccountBlockList(this.list);

  @override
  final List<AccountBlock>? list;
}

class _InMemorySharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> values = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    if (!values.containsKey(key) || values[key] == null) {
      return defaultValue;
    }
    return values[key];
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> checkIfBoxIsOpen() async {}
}

void main() {
  group('WalletUtils WalletFile lifecycle', () {
    late WalletFile? originalWalletFile;
    late String? originalWalletPath;

    setUp(() {
      originalWalletFile = kWalletFile;
      originalWalletPath = kWalletPath;
      kWalletFile = null;
      kWalletPath = null;
    });

    tearDown(() {
      kWalletFile = originalWalletFile;
      kWalletPath = originalWalletPath;
    });

    test('setWalletFile replaces kWalletFile and closes distinct previous '
        'instance', () async {
      final _MockWalletFile previous = _MockWalletFile();
      final _MockWalletFile next = _MockWalletFile();
      when(previous.close).thenAnswer((_) async {});
      when(next.close).thenAnswer((_) async {});

      kWalletFile = previous;

      await WalletUtils.setWalletFile(next);

      expect(kWalletFile, same(next));
      verify(previous.close).called(1);
      verifyNever(next.close);
    });

    test('setWalletFile does not close wallet when replaced with identical '
        'instance', () async {
      final _MockWalletFile active = _MockWalletFile();
      when(active.close).thenAnswer((_) async {});

      kWalletFile = active;

      await WalletUtils.setWalletFile(active);

      expect(kWalletFile, same(active));
      verifyNever(active.close);
    });

    test(
      'setWalletFile closes previous wallet when cleared with null',
      () async {
        final _MockWalletFile active = _MockWalletFile();
        when(active.close).thenAnswer((_) async {});
        kWalletFile = active;

        await WalletUtils.setWalletFile(null);

        expect(kWalletFile, isNull);
        verify(active.close).called(1);
      },
    );

    test(
      'setWalletFile still installs next wallet and logs warning if previous '
      'close throws',
      () async {
        final _MockWalletFile previous = _MockWalletFile();
        final _MockWalletFile next = _MockWalletFile();
        when(previous.close).thenThrow(StateError('close failed'));
        when(next.close).thenAnswer((_) async {});

        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> sub = Logger(
          'WalletUtils',
        ).onRecord.listen(logs.add);
        addTearDown(sub.cancel);

        kWalletFile = previous;

        await WalletUtils.setWalletFile(next);

        expect(kWalletFile, same(next));
        verify(previous.close).called(1);
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING &&
                r.error is StateError &&
                r.error.toString().contains('close failed'),
          ),
          isTrue,
        );
      },
    );

    test(
      'createKeyStoreWalletFile closes previous kWalletFile on success',
      () async {
        final _MockWalletFile previous = _MockWalletFile();
        final _MockKeyStoreWalletFile created = _MockKeyStoreWalletFile();
        when(previous.close).thenAnswer((_) async {});
        when(created.close).thenAnswer((_) async {});
        when(() => created.walletPath).thenReturn('/tmp/new-keystore');

        kWalletFile = previous;
        kWalletPath = '/tmp/old-keystore';
        String? storedPath;

        await WalletUtils.createKeyStoreWalletFile(
          'seed',
          'Pass123!',
          createWalletFile: (_, _, {String? name}) async => created,
          storeWalletPath: (String? path) async {
            storedPath = path;
          },
        );

        expect(storedPath, '/tmp/new-keystore');
        expect(kWalletFile, same(created));
        expect(kWalletPath, '/tmp/new-keystore');
        verify(previous.close).called(1);
        verifyNever(created.close);
      },
    );

    test('createKeyStoreWalletFile closes newly created wallet and preserves '
        'existing kWalletFile when storing wallet path fails', () async {
      final _MockWalletFile previous = _MockWalletFile();
      final _MockKeyStoreWalletFile created = _MockKeyStoreWalletFile();
      when(previous.close).thenAnswer((_) async {});
      when(created.close).thenAnswer((_) async {});
      when(() => created.walletPath).thenReturn('/tmp/new-keystore');

      kWalletFile = previous;
      kWalletPath = '/tmp/old-keystore';

      await expectLater(
        WalletUtils.createKeyStoreWalletFile(
          'seed',
          'Pass123!',
          createWalletFile: (_, _, {String? name}) async => created,
          storeWalletPath: (_) => Future<void>.error(StateError('hive fail')),
        ),
        throwsA(isA<StateError>()),
      );

      expect(kWalletFile, same(previous));
      expect(kWalletPath, '/tmp/old-keystore');
      verify(created.close).called(1);
      verifyNever(previous.close);
    });

    test(
      'createLedgerWalletFile closes previous kWalletFile on success',
      () async {
        final _MockWalletFile previous = _MockWalletFile();
        final _MockLedgerWalletFile created = _MockLedgerWalletFile();
        when(previous.close).thenAnswer((_) async {});
        when(created.close).thenAnswer((_) async {});
        when(() => created.walletPath).thenReturn('/tmp/new-ledger');

        kWalletFile = previous;
        kWalletPath = '/tmp/old-wallet';
        String? storedPath;

        await WalletUtils.createLedgerWalletFile(
          'usb-1',
          'Pass123!',
          walletName: 'Nano X',
          createWalletFile: (_, _, {String? walletName}) async => created,
          storeWalletPath: (String? path) async {
            storedPath = path;
          },
        );

        expect(storedPath, '/tmp/new-ledger');
        expect(kWalletFile, same(created));
        expect(kWalletPath, '/tmp/new-ledger');
        verify(previous.close).called(1);
        verifyNever(created.close);
      },
    );

    test('createLedgerWalletFile closes newly created wallet and preserves '
        'existing kWalletFile when storing wallet path fails', () async {
      final _MockWalletFile previous = _MockWalletFile();
      final _MockLedgerWalletFile created = _MockLedgerWalletFile();
      when(previous.close).thenAnswer((_) async {});
      when(created.close).thenAnswer((_) async {});
      when(() => created.walletPath).thenReturn('/tmp/new-ledger');

      kWalletFile = previous;
      kWalletPath = '/tmp/old-wallet';

      await expectLater(
        WalletUtils.createLedgerWalletFile(
          'usb-1',
          'Pass123!',
          createWalletFile: (_, _, {String? walletName}) async => created,
          storeWalletPath: (_) => Future<void>.error(StateError('hive fail')),
        ),
        throwsA(isA<StateError>()),
      );

      expect(kWalletFile, same(previous));
      expect(kWalletPath, '/tmp/old-wallet');
      verify(created.close).called(1);
      verifyNever(previous.close);
    });

    test('discoverWallets returns metadata for keystore & ledger files and '
        'ignores hidden/invalid files', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_utils_discover_test_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await WalletFile.write(
        p.join(tempDir.path, 'Main'),
        'Pass123!',
        utf8.encode('secret-1'),
        metadata: const <String, dynamic>{
          baseAddressKey: 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
          walletTypeKey: keyStoreWalletType,
        },
      );
      await WalletFile.write(
        p.join(tempDir.path, 'Ledger'),
        'Pass123!',
        utf8.encode('Ledger Nano X'),
        metadata: <String, dynamic>{
          baseAddressKey: 'z1qzmzssx28dc0fmvlca05hyxk2kgkgu7n0cj8pl',
          walletTypeKey: ledgerWalletType,
        },
      );
      File(p.join(tempDir.path, '.DS_Store')).writeAsStringSync('ignore');
      File(p.join(tempDir.path, 'not_a_wallet.txt')).writeAsStringSync('{}');

      final List<WalletFileMetadata> wallets =
          await WalletUtils.discoverWallets(walletDirectory: tempDir);

      expect(wallets, hasLength(2));
      expect(wallets[0].displayName, 'Ledger');
      expect(wallets[0].isHardwareWallet, isTrue);
      expect(wallets[0].shortBaseAddress, 'z1qzmz…j8pl');
      expect(wallets[1].displayName, 'Main');
      expect(wallets[1].isHardwareWallet, isFalse);
      expect(wallets[1].shortBaseAddress, 'z1qq9n…g0mq');
    });

    test('discoverWallets shortens raw z1 address filenames and rejects '
        'oversized non-keystore files (M1)', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_utils_z1_name_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const String rawAddr = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
      await WalletFile.write(
        p.join(tempDir.path, rawAddr),
        'Pass123!',
        utf8.encode('secret'),
        metadata: const <String, dynamic>{
          baseAddressKey: rawAddr,
          walletTypeKey: keyStoreWalletType,
        },
      );
      // Oversized file beyond metadata peek ceiling must be skipped cleanly.
      File(
        p.join(tempDir.path, 'huge_non_wallet'),
      ).writeAsStringSync('x' * (WalletFile.maxMetadataPeekBytes + 128));

      final List<WalletFileMetadata> wallets =
          await WalletUtils.discoverWallets(walletDirectory: tempDir);

      expect(wallets, hasLength(1));
      expect(wallets.single.displayName, 'z1qq9n…g0mq');
      expect(wallets.single.shortBaseAddress, 'z1qq9n…g0mq');
    });

    test('KeyStoreWalletFile.create rejects invalid names and case-insensitive '
        'duplicates without overwriting existing keystores (C1)', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_utils_c1_create_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final String mnemonic1 = Mnemonic.generateMnemonic(128);
      final String mnemonic2 = Mnemonic.generateMnemonic(128);

      final KeyStoreWalletFile first = await KeyStoreWalletFile.create(
        mnemonic1,
        'Pass123!',
        name: 'Main',
        walletDirectory: tempDir,
      );
      addTearDown(first.close);
      final String originalBytes = File(first.walletPath).readAsStringSync();

      // Case-insensitive duplicate must throw and leave original untouched.
      await expectLater(
        KeyStoreWalletFile.create(
          mnemonic2,
          'OtherPass1!',
          name: 'main',
          walletDirectory: tempDir,
        ),
        throwsA(isA<WalletException>()),
      );
      expect(File(first.walletPath).readAsStringSync(), originalBytes);

      // Invalid filenames (., .., leading dot, .tmp.) must be rejected.
      for (final String bad in <String>['.', '..', '.hidden', 'a.tmp.b']) {
        await expectLater(
          KeyStoreWalletFile.create(
            mnemonic2,
            'OtherPass1!',
            name: bad,
            walletDirectory: tempDir,
          ),
          throwsA(isA<WalletException>()),
        );
      }

      // Unnamed creation twice with the same seed (simulating Retry) must not
      // silently overwrite the existing base-address keystore file.
      final KeyStoreWalletFile unnamed = await KeyStoreWalletFile.create(
        mnemonic2,
        'OtherPass1!',
        walletDirectory: tempDir,
      );
      addTearDown(unnamed.close);
      await expectLater(
        KeyStoreWalletFile.create(
          mnemonic2,
          'OtherPass1!',
          walletDirectory: tempDir,
        ),
        throwsA(isA<WalletException>()),
      );
    });

    test('per-wallet failed unlock attempts migrate legacy counter once and '
        'never leak across wallets (C2)', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final int? originalAttempts = kNumFailedUnlockAttempts;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      addTearDown(() {
        sharedPrefsService = originalPrefs;
        kNumFailedUnlockAttempts = originalAttempts;
      });

      // Legacy single-wallet app had 2 failed attempts stored globally.
      await prefs.put(kNumUnlockFailedAttemptsKey, 2);
      kWalletPath = '/wallets/Main';

      await WalletUtils.migrateLegacyFailedUnlockAttempts(
        activeWalletPath: '/wallets/Main',
      );

      // Legacy global key is cleared; Main inherited 2; WalletB starts at 0.
      expect(prefs.get(kNumUnlockFailedAttemptsKey), isNull);
      expect(WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/Main'), 2);
      expect(
        WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/WalletB'),
        0,
      );

      // Saving attempts for WalletB must not write the legacy global key or
      // alter Main's count.
      await WalletUtils.saveFailedUnlockAttemptsForWallet(
        '/wallets/WalletB',
        1,
      );
      expect(prefs.get(kNumUnlockFailedAttemptsKey), isNull);
      expect(WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/Main'), 2);
      expect(
        WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/WalletB'),
        1,
      );

      await WalletUtils.migrateFailedUnlockAttemptsOnRename(
        '/wallets/WalletB',
        '/wallets/Treasury',
      );
      expect(
        WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/WalletB'),
        0,
      );
      expect(
        WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/Treasury'),
        1,
      );

      await WalletUtils.clearFailedUnlockAttemptsForWallet('/wallets/Treasury');
      expect(
        WalletUtils.getFailedUnlockAttemptsForWallet('/wallets/Treasury'),
        0,
      );
    });

    test(
      'clearFailedUnlockAttemptsForWallet clears both persisted and in-memory '
      'attempt fallbacks exclusively for the affected wallet',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final int? originalAttempts = kNumFailedUnlockAttempts;
        final _FakeSharedPrefsService prefs = _FakeSharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() {
          WalletUnlockBloc.resetUnpersistedFailedAttemptsForTesting();
          sharedPrefsService = originalPrefs;
          kNumFailedUnlockAttempts = originalAttempts;
        });

        const String walletA = '/wallets/ReplacedWallet';
        const String walletB = '/wallets/SurvivingWallet';

        // Simulate failed persistence for both wallets so counts live in
        // WalletUnlockBloc's in-memory fallback maps.
        prefs.shouldFailPut = (_, _) => true;
        await expectLater(
          WalletUnlockBloc.saveFailedAttemptsForWallet(
            walletA,
            3,
            prefsService: prefs,
          ),
          throwsStateError,
        );
        await expectLater(
          WalletUnlockBloc.saveUnfinishedAttemptForWallet(
            walletA,
            unfinished: true,
            prefsService: prefs,
          ),
          throwsStateError,
        );
        await expectLater(
          WalletUnlockBloc.saveFailedAttemptsForWallet(
            walletB,
            2,
            prefsService: prefs,
          ),
          throwsStateError,
        );
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletA,
            prefsService: prefs,
          ),
          3,
        );
        expect(
          WalletUnlockBloc.readUnfinishedAttemptForWallet(
            walletA,
            prefsService: prefs,
          ),
          isTrue,
        );

        // Storage recovers during wallet removal/replacement of walletA.
        prefs.shouldFailPut = null;
        await WalletUtils.clearFailedUnlockAttemptsForWallet(walletA);

        // Wallet A's in-memory exhausted count and unfinished marker must be
        // cleared so a replacement keystore with the same name starts clean,
        // while Wallet B keeps its in-memory count.
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletA,
            prefsService: prefs,
          ),
          0,
        );
        expect(
          WalletUnlockBloc.readUnfinishedAttemptForWallet(
            walletA,
            prefsService: prefs,
          ),
          isFalse,
        );
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletB,
            prefsService: prefs,
          ),
          2,
        );
      },
    );

    test('migrateFailedUnlockAttemptsOnRename rolls back partial writes when a '
        'preference write fails and succeeds cleanly on retry', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final _FakeSharedPrefsService prefs = _FakeSharedPrefsService();
      sharedPrefsService = prefs;
      addTearDown(() {
        WalletUnlockBloc.resetUnpersistedFailedAttemptsForTesting();
        sharedPrefsService = originalPrefs;
      });

      const String oldPath = '/wallets/OldName';
      const String newPath = '/wallets/NewName';
      final String oldFailedKey = unlockFailedAttemptsStorageKey(oldPath)!;
      final String newFailedKey = unlockFailedAttemptsStorageKey(newPath)!;
      final String oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(
        oldPath,
      )!;
      final String newUnfinishedKey = unlockUnfinishedAttemptStorageKey(
        newPath,
      )!;

      await prefs.put(oldFailedKey, 2);
      await prefs.put(oldUnfinishedKey, true);
      await prefs.put(InitUtils.legacyHtlcSwapOwnerWalletPathKey, oldPath);
      final WalletBackupStore backupStore = WalletBackupStore(
        prefsService: prefs,
      );
      await backupStore.markBackedUp(walletPath: oldPath);
      expect(backupStore.read(walletPath: oldPath)?.isBackedUp, isTrue);

      // Fail specifically on clearing the old unfinished key (after 4 writes
      // already succeeded): rollback must restore all prior writes including
      // the backup record so no metadata is duplicated under both keys.
      prefs.shouldFailPut = (String key, dynamic value) =>
          key == oldUnfinishedKey && value == null;
      await expectLater(
        WalletUtils.migrateFailedUnlockAttemptsOnRename(oldPath, newPath),
        throwsStateError,
      );

      expect(prefs.get(oldFailedKey), 2);
      expect(prefs.get(newFailedKey), isNull);
      expect(prefs.get(oldUnfinishedKey), isTrue);
      expect(prefs.get(newUnfinishedKey), isNull);
      expect(backupStore.read(walletPath: oldPath)?.isBackedUp, isTrue);
      expect(backupStore.read(walletPath: newPath), isNull);
      expect(prefs.get(InitUtils.legacyHtlcSwapOwnerWalletPathKey), oldPath);

      // Storage recovers -> retry succeeds cleanly with zero duplicate keys
      // and preserves backup status under newPath.
      prefs.shouldFailPut = null;
      await WalletUtils.migrateFailedUnlockAttemptsOnRename(oldPath, newPath);

      expect(prefs.get(oldFailedKey), isNull);
      expect(prefs.get(newFailedKey), 2);
      expect(prefs.get(oldUnfinishedKey), isNull);
      expect(prefs.get(newUnfinishedKey), isTrue);
      expect(backupStore.read(walletPath: oldPath), isNull);
      expect(backupStore.read(walletPath: newPath)?.isBackedUp, isTrue);
      expect(prefs.get(InitUtils.legacyHtlcSwapOwnerWalletPathKey), newPath);
    });

    test(
      'migrateFailedUnlockAttemptsOnRename preserves destination count when '
      'source restoration fails during rollback and recovers via snapshot',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _FakeSharedPrefsService prefs = _FakeSharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() {
          WalletUnlockBloc.resetUnpersistedFailedAttemptsForTesting();
          sharedPrefsService = originalPrefs;
        });

        const String oldPath = '/wallets/RollbackSrc';
        const String newPath = '/wallets/RollbackDst';
        final String oldFailedKey = unlockFailedAttemptsStorageKey(oldPath)!;
        final String newFailedKey = unlockFailedAttemptsStorageKey(newPath)!;
        final String oldUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          oldPath,
        )!;
        final String newUnfinishedKey = unlockUnfinishedAttemptStorageKey(
          newPath,
        )!;

        await prefs.put(oldFailedKey, 2);
        await prefs.put(oldUnfinishedKey, true);
        final WalletRenameMetadataSnapshot snapshot =
            WalletUtils.snapshotRenameMetadata(oldPath);

        // Fail Phase 2 deletion of oldUnfinishedKey AND fail restoring
        // oldFailedKey during rollback -> rollback must NOT delete newFailedKey
        // (preserving the only durable copy) and must report incomplete undo.
        prefs.shouldFailPut = (String key, dynamic value) =>
            (key == oldUnfinishedKey && value == null) ||
            (key == oldFailedKey && value == 2);
        bool? reportedRollbackComplete;
        await expectLater(
          WalletUtils.migrateFailedUnlockAttemptsOnRename(
            oldPath,
            newPath,
            snapshot: snapshot,
            onRollbackCompleted: ({required bool rollbackComplete}) {
              reportedRollbackComplete = rollbackComplete;
            },
          ),
          throwsStateError,
        );

        expect(reportedRollbackComplete, isFalse);
        expect(prefs.get(oldFailedKey), isNull);
        expect(prefs.get(newFailedKey), 2);

        // Storage recovers -> retrying with the original snapshot completes
        // cleanly without losing the attempt count or unfinished marker.
        prefs.shouldFailPut = null;
        await WalletUtils.migrateFailedUnlockAttemptsOnRename(
          oldPath,
          newPath,
          snapshot: snapshot,
        );

        expect(prefs.get(oldFailedKey), isNull);
        expect(prefs.get(newFailedKey), 2);
        expect(prefs.get(oldUnfinishedKey), isNull);
        expect(prefs.get(newUnfinishedKey), isTrue);
      },
    );

    test(
      'selectWalletPath preserves addresses and ZenonAddressUtils snapshots '
      'and restores per-wallet addresses, default address, and labels (M1)',
      () async {
        final Directory hiveDir = Directory.systemTemp.createTempSync(
          'wallet_utils_m1_hive_',
        );
        final Directory walletDir = Directory.systemTemp.createTempSync(
          'wallet_utils_m1_wallets_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final List<String?> originalAddressList = List<String?>.of(
          kDefaultAddressList,
        );
        final Map<String, String> originalLabelMap = Map<String, String>.of(
          kAddressLabelMap,
        );
        final String? originalSelectedAddress = kSelectedAddress;
        final bool originalInitCompleted = kWalletInitCompleted;

        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        Hive.init(hiveDir.path);

        addTearDown(() async {
          await Hive.close();
          sharedPrefsService = originalPrefs;
          kDefaultAddressList = originalAddressList;
          kAddressLabelMap = originalLabelMap;
          kSelectedAddress = originalSelectedAddress;
          kWalletInitCompleted = originalInitCompleted;
          if (hiveDir.existsSync()) {
            hiveDir.deleteSync(recursive: true);
          }
          if (walletDir.existsSync()) {
            walletDir.deleteSync(recursive: true);
          }
        });

        final String mnemonicA = Mnemonic.generateMnemonic(128);
        final String mnemonicB = Mnemonic.generateMnemonic(128);
        final KeyStoreWalletFile walletA = await KeyStoreWalletFile.create(
          mnemonicA,
          'PassA123!',
          name: 'WalletA',
          walletDirectory: walletDir,
        );
        final KeyStoreWalletFile walletB = await KeyStoreWalletFile.create(
          mnemonicB,
          'PassB123!',
          name: 'WalletB',
          walletDirectory: walletDir,
        );
        addTearDown(() async {
          await walletA.close();
          await walletB.close();
        });

        // Initialize Wallet A and simulate custom label + second address.
        await ZenonAddressUtils.setAddresses(walletA);
        await ZenonAddressUtils.setAddressLabels();
        await ZenonAddressUtils.setDefaultAddress();
        final String addrA0 = kDefaultAddressList.first!;
        final String addrA1 = await walletA.access<String>(
          (Wallet w) async =>
              (await (await w.getAccount(1)).getAddress()).toString(),
        );
        await Hive.box<dynamic>(kAddressesBox).add(addrA1);
        kDefaultAddressList = <String?>[addrA0, addrA1];
        await Hive.box<dynamic>(kAddressLabelsBox).put(addrA0, 'Main Vault');
        await Hive.box<dynamic>(kAddressLabelsBox).put(addrA1, 'Staking');
        kAddressLabelMap[addrA0] = 'Main Vault';
        kAddressLabelMap[addrA1] = 'Staking';
        kSelectedAddress = addrA1;
        await prefs.put(kDefaultAddressKey, addrA1);
        await ZenonAddressUtils.snapshotActiveWalletAddresses();

        // Picking Wallet B in lock dropdown MUST NOT wipe Wallet A's addresses.
        kWalletPath = walletA.walletPath;
        await WalletUtils.selectWalletPath(
          walletB.walletPath,
          teardownSession: () async {
            kWalletInitCompleted = false;
          },
          storeWalletPath: (_) async {},
        );
        expect(kDefaultAddressList, <String?>[addrA0, addrA1]);
        expect(kSelectedAddress, addrA1);

        // Unlocking Wallet B swaps cleanly and seeds missing labels even though
        // kAddressLabelsBox already contains Wallet A's labels.
        await ZenonAddressUtils.setAddresses(walletB);
        await ZenonAddressUtils.setAddressLabels();
        await ZenonAddressUtils.setDefaultAddress();
        final String addrB0 = kDefaultAddressList.first!;
        expect(addrB0, isNot(addrA0));
        expect(kSelectedAddress, addrB0);
        expect(kAddressLabelMap[addrB0], 'Address 1');

        // Switching back to Wallet A restores BOTH derived addresses, custom
        // labels, and selected default address.
        await ZenonAddressUtils.setAddresses(walletA);
        await ZenonAddressUtils.setAddressLabels();
        await ZenonAddressUtils.setDefaultAddress();
        expect(kDefaultAddressList, <String?>[addrA0, addrA1]);
        expect(kSelectedAddress, addrA1);
        expect(kAddressLabelMap[addrA0], 'Main Vault');
        expect(kAddressLabelMap[addrA1], 'Staking');
      },
    );

    test('NodeUtils.ensureSelectedNodeStarted defaults to embedded node and '
        'avoids duplicate start when already running (M4)', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final String? originalNode = kCurrentNode;
      final bool originalRunning = kEmbeddedNodeRunning;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      kCurrentNode = null;
      kEmbeddedNodeRunning = false;

      addTearDown(() {
        sharedPrefsService = originalPrefs;
        kCurrentNode = originalNode;
        kEmbeddedNodeRunning = originalRunning;
      });

      int startCalls = 0;
      await NodeUtils.ensureSelectedNodeStarted(
        startNode: () async {
          startCalls += 1;
          kEmbeddedNodeRunning = true;
        },
      );
      expect(kCurrentNode, kEmbeddedNode);
      expect(prefs.get(kSelectedNodeKey), kEmbeddedNode);
      expect(startCalls, 1);

      // Second call while already running must NOT spawn another isolate.
      await NodeUtils.ensureSelectedNodeStarted(
        startNode: () async {
          startCalls += 1;
        },
      );
      expect(startCalls, 1);

      // Remote node must NOT trigger embedded node startup.
      kCurrentNode = 'wss://remote.node:35998';
      kEmbeddedNodeRunning = false;
      await NodeUtils.ensureSelectedNodeStarted(
        startNode: () async {
          startCalls += 1;
        },
      );
      expect(startCalls, 1);
    });

    test('NodeUtils deduplicates WebSocket callbacks and '
        'InitUtils.teardownWalletSession is idempotent (M5)', () async {
      final Zenon? originalZenon = zenon;
      final bool originalInitCompleted = kWalletInitCompleted;
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);

      zenon = mockZenon;
      NodeUtils.resetWebSocketCallbackStateForTesting();
      addTearDown(() {
        zenon = originalZenon;
        kWalletInitCompleted = originalInitCompleted;
        NodeUtils.resetWebSocketCallbackStateForTesting();
      });

      await NodeUtils.addOnWebSocketConnectedCallback();
      await NodeUtils.addOnWebSocketConnectedCallback();
      verify(() => mockWs.addOnConnectionEstablishedCallback(any())).called(1);

      final List<String> steps = <String>[];
      kWalletInitCompleted = true;
      await InitUtils.teardownWalletSession(
        snapshotAddresses: () async => steps.add('snapshot'),
        stopHtlcSwapSync: () async => steps.add('stopSync'),
        closeHtlcSwapStorage: () async => steps.add('closeDb'),
        clearAutoReceivePool: () => steps.add('clearPool'),
        resetWebSocketSession: () async {
          steps.add('resetWs');
          await NodeUtils.resetWebSocketSession();
        },
        closeActiveWalletFile: () async => steps.add('closeWallet'),
      );

      expect(kWalletInitCompleted, isFalse);
      expect(steps, <String>[
        'snapshot',
        'stopSync',
        'closeDb',
        'clearPool',
        'resetWs',
        'closeWallet',
      ]);

      // Re-registering callback on the same WsClient after teardown still
      // does not duplicate the SDK callback registration.
      await NodeUtils.addOnWebSocketConnectedCallback();
      verifyNever(() => mockWs.addOnConnectionEstablishedCallback(any()));
    });

    test('WalletFile.validateWalletNameSyntax rejects Windows reserved device '
        'names regardless of case or extension', () {
      for (final String bad in const <String>[
        'CON',
        'con',
        'PRN',
        'Aux',
        'NUL',
        'COM1',
        'com9',
        'COM\u00B9',
        'COM\u00B2',
        'COM\u00B3',
        'com\u00B9.json',
        'LPT1',
        'lpt9',
        'LPT\u00B9',
        'LPT\u00B2',
        'LPT\u00B3',
        'lpt\u00B3.wallet',
        'con.json',
        'NUL.txt',
        'com3.wallet',
      ]) {
        expect(
          WalletFile.validateWalletNameSyntax(bad),
          WalletNameValidationError.invalidCharacters,
          reason: 'Expected "$bad" to be rejected',
        );
      }
      for (final String ok in const <String>[
        'Console',
        'COM0',
        'COM10',
        'LPT0',
        'LPT10',
        'Treasury',
      ]) {
        expect(
          WalletFile.validateWalletNameSyntax(ok),
          isNull,
          reason: 'Expected "$ok" to be accepted',
        );
      }
    });

    test('KeyStoreWalletFile.create rejects duplicate baseAddress even under a '
        'different wallet name (Major 3 Probe 1)', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_utils_dup_addr_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final String mnemonic = Mnemonic.generateMnemonic(128);
      final KeyStoreWalletFile first = await KeyStoreWalletFile.create(
        mnemonic,
        'PassA123!',
        name: 'Primary',
        walletDirectory: tempDir,
      );
      addTearDown(first.close);

      await expectLater(
        KeyStoreWalletFile.create(
          mnemonic,
          'PassB123!',
          name: 'SecondCopy',
          walletDirectory: tempDir,
        ),
        throwsA(
          isA<WalletException>().having(
            (WalletException e) => e.message,
            'message',
            contains('Primary'),
          ),
        ),
      );

      final List<FileSystemEntity> entries = tempDir.listSync();
      expect(entries, hasLength(1));
      expect(p.basename(entries.single.path), 'Primary');
    });

    test('cleanupRemovedWalletData preserves shared swap DB and addresses when '
        'another wallet file shares baseAddress (Major 3 Probe 2)', () async {
      final Directory hiveDir = Directory.systemTemp.createTempSync(
        'wallet_utils_shared_hive_',
      );
      final Directory walletDir = Directory.systemTemp.createTempSync(
        'wallet_utils_shared_wallets_',
      );
      final Directory cacheDir = Directory.systemTemp.createTempSync(
        'wallet_utils_shared_cache_',
      );
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final List<String?> originalAddresses = List<String?>.from(
        kDefaultAddressList,
      );
      final Map<String, String> originalLabels = Map<String, String>.from(
        kAddressLabelMap,
      );
      final String? originalSelectedAddress = kSelectedAddress;

      Hive.init(hiveDir.path);
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;

      final HtlcSwapLocalStorageApi swapApi = HtlcSwapLocalStorageApi(
        cacheDirectory: cacheDir,
      );
      final bool hadSwapApi = sl.isRegistered<HtlcSwapLocalStorageApi>();
      final HtlcSwapLocalStorageApi? previousSwapApi = hadSwapApi
          ? sl<HtlcSwapLocalStorageApi>()
          : null;
      if (hadSwapApi) {
        sl.unregister<HtlcSwapLocalStorageApi>();
      }
      sl.registerSingleton<HtlcSwapLocalStorageApi>(swapApi);

      addTearDown(() async {
        await swapApi.close();
        sl.unregister<HtlcSwapLocalStorageApi>();
        if (hadSwapApi && previousSwapApi != null) {
          sl.registerSingleton<HtlcSwapLocalStorageApi>(previousSwapApi);
        }
        await Hive.close();
        sharedPrefsService = originalPrefs;
        kDefaultAddressList = originalAddresses;
        kAddressLabelMap = originalLabels;
        kSelectedAddress = originalSelectedAddress;
        for (final Directory dir in <Directory>[hiveDir, walletDir, cacheDir]) {
          if (dir.existsSync()) {
            dir.deleteSync(recursive: true);
          }
        }
      });

      const String sharedAddr = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
      final String copy1Path = p.join(walletDir.path, 'CopyOne');
      final String copy2Path = p.join(walletDir.path, 'CopyTwo');
      await WalletFile.write(
        copy1Path,
        'PassA123!',
        utf8.encode('seed-1'),
        metadata: const <String, dynamic>{
          baseAddressKey: sharedAddr,
          walletTypeKey: keyStoreWalletType,
        },
      );
      await WalletFile.write(
        copy2Path,
        'PassB123!',
        utf8.encode('seed-2'),
        metadata: const <String, dynamic>{
          baseAddressKey: sharedAddr,
          walletTypeKey: keyStoreWalletType,
        },
      );

      final List<int> swapKey = Crypto.digest(utf8.encode('PassA123!'));
      await swapApi.open(swapKey, walletId: sharedAddr);
      await swapApi.close();
      final File swapDbFile = HtlcSwapLocalStorageApi.databaseFileForWallet(
        sharedAddr,
        cacheDirectory: cacheDir,
      );
      expect(swapDbFile.existsSync(), isTrue);

      kDefaultAddressList = <String?>[sharedAddr];
      kSelectedAddress = sharedAddr;
      kAddressLabelMap = <String, String>{sharedAddr: 'Treasury'};
      await ZenonAddressUtils.snapshotActiveWalletAddresses();
      await WalletUtils.saveFailedUnlockAttemptsForWallet(copy1Path, 2);

      // Removing CopyOne while CopyTwo still exists must keep swap DB + addr.
      File(copy1Path).deleteSync();
      await WalletUtils.cleanupRemovedWalletData(
        copy1Path,
        baseAddress: sharedAddr,
        walletDirectory: walletDir,
      );

      expect(swapDbFile.existsSync(), isTrue);
      expect(prefs.get('wallet_addresses_$sharedAddr'), isNotNull);
      expect(WalletUtils.getFailedUnlockAttemptsForWallet(copy1Path), 0);

      // Removing CopyTwo (last file with sharedAddr) deletes swap DB + addr.
      File(copy2Path).deleteSync();
      await WalletUtils.cleanupRemovedWalletData(
        copy2Path,
        baseAddress: sharedAddr,
        walletDirectory: walletDir,
      );

      expect(swapDbFile.existsSync(), isFalse);
      expect(prefs.get('wallet_addresses_$sharedAddr'), isNull);
    });

    test('clearCachedWalletAddresses snapshots active wallet before clearing '
        '(Minor c) and setAddressLabels scopes kAddressLabelMap strictly to '
        'active wallet (Minor j)', () async {
      final Directory hiveDir = Directory.systemTemp.createTempSync(
        'wallet_utils_minor_cj_',
      );
      final Directory walletDir = Directory.systemTemp.createTempSync(
        'wallet_utils_minor_cj_wallets_',
      );
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final List<String?> originalAddresses = List<String?>.from(
        kDefaultAddressList,
      );
      final Map<String, String> originalLabels = Map<String, String>.from(
        kAddressLabelMap,
      );
      final String? originalSelectedAddress = kSelectedAddress;

      Hive.init(hiveDir.path);
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;

      addTearDown(() async {
        await Hive.close();
        sharedPrefsService = originalPrefs;
        kDefaultAddressList = originalAddresses;
        kAddressLabelMap = originalLabels;
        kSelectedAddress = originalSelectedAddress;
        for (final Directory dir in <Directory>[hiveDir, walletDir]) {
          if (dir.existsSync()) {
            dir.deleteSync(recursive: true);
          }
        }
      });

      final KeyStoreWalletFile walletA = await KeyStoreWalletFile.create(
        Mnemonic.generateMnemonic(128),
        'PassA123!',
        name: 'WalletA',
        walletDirectory: walletDir,
      );
      final KeyStoreWalletFile walletB = await KeyStoreWalletFile.create(
        Mnemonic.generateMnemonic(128),
        'PassB123!',
        name: 'WalletB',
        walletDirectory: walletDir,
      );
      addTearDown(() async {
        await walletA.close();
        await walletB.close();
      });

      await ZenonAddressUtils.setAddresses(walletA);
      await ZenonAddressUtils.setAddressLabels();
      await ZenonAddressUtils.setDefaultAddress();
      final String addrA0 = kDefaultAddressList.first!;
      final String addrA1 = await walletA.access<String>(
        (Wallet w) async =>
            (await (await w.getAccount(1)).getAddress()).toString(),
      );
      await Hive.box<dynamic>(kAddressesBox).add(addrA1);
      kDefaultAddressList = <String?>[addrA0, addrA1];
      await Hive.box<dynamic>(kAddressLabelsBox).put(addrA1, 'WalletA-Extra');
      kAddressLabelMap[addrA1] = 'WalletA-Extra';
      kSelectedAddress = addrA1;

      // Clear cached addresses as onboarding does before initializing Wallet B:
      // must snapshot Wallet A's addresses/labels FIRST!
      await WalletUtils.clearCachedWalletAddresses();
      expect(kDefaultAddressList, isEmpty);
      expect(kAddressLabelMap, isEmpty);

      // Initialize Wallet B: kAddressLabelMap must NOT contain Wallet A's keys.
      await ZenonAddressUtils.setAddresses(walletB);
      await ZenonAddressUtils.setAddressLabels();
      await ZenonAddressUtils.setDefaultAddress();
      final String addrB0 = kDefaultAddressList.first!;
      expect(kAddressLabelMap.keys, <String>[addrB0]);
      expect(kAddressLabelMap[addrB0], 'Address 1');
      expect(kAddressLabelMap.containsKey(addrA0), isFalse);
      expect(kAddressLabelMap.containsKey(addrA1), isFalse);

      // Returning to Wallet A must restore BOTH derived addresses & label!
      await ZenonAddressUtils.setAddresses(walletA);
      await ZenonAddressUtils.setAddressLabels();
      await ZenonAddressUtils.setDefaultAddress();
      expect(kDefaultAddressList, <String?>[addrA0, addrA1]);
      expect(kSelectedAddress, addrA1);
      expect(kAddressLabelMap.keys.toSet(), <String>{addrA0, addrA1});
      expect(kAddressLabelMap[addrA1], 'WalletA-Extra');
      expect(kAddressLabelMap.containsKey(addrB0), isFalse);
    });

    test('NodeUtils reconnects subscriptions while locked (kWalletFile == null,'
        ' kWalletInitCompleted == true) and catches up auto-receive on unlock '
        '(Major 4)', () async {
      registerFallbackValue(_FakeAddress());
      registerFallbackValue(_FakeHash());

      final Zenon? originalZenon = zenon;
      final WalletFile? originalWalletFile = kWalletFile;
      final bool originalInitCompleted = kWalletInitCompleted;
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final List<String?> originalAddresses = List<String?>.from(
        kDefaultAddressList,
      );

      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final _MockLedgerApi mockLedger = _MockLedgerApi();
      final _MockSubscribeApi mockSubscribe = _MockSubscribeApi();
      final _MockAutoReceiveTxWorker mockWorker = _MockAutoReceiveTxWorker();
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      await prefs.put(kAutoReceiveKey, true);

      void Function(Stream<Map<String, dynamic>?>)? registeredCallback;
      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(() => mockZenon.subscribe).thenReturn(mockSubscribe);
      when(mockWs.status).thenReturn(WebsocketStatus.running);
      when(() => mockWs.addOnConnectionEstablishedCallback(any())).thenAnswer((
        Invocation inv,
      ) {
        registeredCallback =
            inv.positionalArguments.first
                as void Function(Stream<Map<String, dynamic>?>);
      });
      when(mockWs.stop).thenReturn(null);
      when(
        mockLedger.getFrontierMomentum,
      ).thenAnswer((_) async => _FakeMomentum());
      when(mockSubscribe.toMomentums).thenAnswer((_) async => 'm1');
      when(mockSubscribe.toAllAccountBlocks).thenAnswer((_) async => 'a1');
      final Hash unreceivedHash = Hash.digest(utf8.encode('tx-1'));
      when(() => mockLedger.getUnreceivedBlocksByAddress(any())).thenAnswer(
        (_) async => _FakeAccountBlockList(<AccountBlock>[
          _FakeAccountBlock(unreceivedHash),
        ]),
      );
      when(() => mockWorker.addHash(any())).thenAnswer((_) async {});
      when(mockWorker.autoReceive).thenAnswer((_) async {});

      final bool hadWorker = sl.isRegistered<AutoReceiveTxWorker>();
      final AutoReceiveTxWorker? prevWorker = hadWorker
          ? sl<AutoReceiveTxWorker>()
          : null;
      if (hadWorker) {
        sl.unregister<AutoReceiveTxWorker>();
      }
      sl.registerSingleton<AutoReceiveTxWorker>(mockWorker);

      zenon = mockZenon;
      sharedPrefsService = prefs;
      kDefaultAddressList = <String?>[
        'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq',
      ];
      kWalletFile = null;
      kWalletInitCompleted = true;
      NodeUtils.resetWebSocketCallbackStateForTesting();

      final StreamController<Map<String, dynamic>?> broadcaster =
          StreamController<Map<String, dynamic>?>.broadcast();

      addTearDown(() async {
        await broadcaster.close();
        NodeUtils.resetWebSocketCallbackStateForTesting();
        sl.unregister<AutoReceiveTxWorker>();
        if (hadWorker && prevWorker != null) {
          sl.registerSingleton<AutoReceiveTxWorker>(prevWorker);
        }
        zenon = originalZenon;
        kWalletFile = originalWalletFile;
        kWalletInitCompleted = originalInitCompleted;
        sharedPrefsService = originalPrefs;
        kDefaultAddressList = originalAddresses;
      });

      await NodeUtils.addOnWebSocketConnectedCallback();
      expect(registeredCallback, isNotNull);

      // Reconnect while locked: must re-subscribe & enqueue unreceived hash,
      // but NOT attempt to sign via autoReceive() while kWalletFile == null.
      registeredCallback!(broadcaster.stream);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      verify(mockSubscribe.toMomentums).called(1);
      verify(mockSubscribe.toAllAccountBlocks).called(1);
      verify(() => mockWorker.addHash(unreceivedHash)).called(1);
      verifyNever(mockWorker.autoReceive);

      // Upon re-unlocking, catchUpAutoReceiveAfterUnlock triggers autoReceive.
      kWalletFile = _MockWalletFile();
      await NodeUtils.catchUpAutoReceiveAfterUnlock();
      verify(mockWorker.autoReceive).called(1);
    });

    test('NodeUtils.resetWebSocketSession invalidates in-flight offline retry '
        'loop via session generation (Minor k)', () async {
      final Zenon? originalZenon = zenon;
      final String? originalNode = kCurrentNode;
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      final Completer<bool> firstConnectCompleter = Completer<bool>();

      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(
        () => mockWs.addOnConnectionEstablishedCallback(any()),
      ).thenReturn(null);
      when(mockWs.stop).thenReturn(null);
      when(
        () => mockWs.initialize(any(), retry: false),
      ).thenAnswer((_) => firstConnectCompleter.future);
      when(() => mockWs.initialize(any())).thenAnswer((_) async => false);

      zenon = mockZenon;
      kCurrentNode = 'wss://offline.node:35998';
      NodeUtils.resetWebSocketCallbackStateForTesting();
      addTearDown(() {
        zenon = originalZenon;
        kCurrentNode = originalNode;
        NodeUtils.resetWebSocketCallbackStateForTesting();
      });

      final Future<void> initFuture = NodeUtils.initWebSocketClient();
      await Future<void>.delayed(Duration.zero);

      // Switching wallets tears down the WS session while connect is in flight.
      await NodeUtils.resetWebSocketSession();
      firstConnectCompleter.complete(false);
      await initFuture;

      // Must NOT kick off the background retry loop for the stale session.
      verifyNever(() => mockWs.initialize('wss://offline.node:35998'));
    });

    test(
      'InitUtils restricts legacy htlc_swaps.sqlite adoption to the '
      'pre-upgrade owner wallet path and follows renames (Minor d)',
      () async {
        final Directory cacheDir = Directory.systemTemp.createTempSync(
          'init_utils_legacy_owner_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final String? originalWalletPath = kWalletPath;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        addTearDown(() {
          sharedPrefsService = originalPrefs;
          kWalletPath = originalWalletPath;
          if (cacheDir.existsSync()) {
            cacheDir.deleteSync(recursive: true);
          }
        });

        final File legacyFile = File(p.join(cacheDir.path, kHtlcSwapsDatabase))
          ..writeAsStringSync('legacy-placeholder');

        kWalletPath = '/wallets/OriginalWallet';
        await InitUtils.recordLegacyHtlcSwapOwnerIfNeeded(
          cacheDirectory: cacheDir,
        );

        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/OriginalWallet',
            cacheDirectory: cacheDir,
          ),
          isTrue,
        );
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/NewWalletB',
            cacheDirectory: cacheDir,
          ),
          isFalse,
        );

        // Renaming the original wallet updates owner tracking.
        await WalletUtils.migrateFailedUnlockAttemptsOnRename(
          '/wallets/OriginalWallet',
          '/wallets/RenamedOriginal',
        );
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/RenamedOriginal',
            cacheDirectory: cacheDir,
          ),
          isTrue,
        );
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/OriginalWallet',
            cacheDirectory: cacheDir,
          ),
          isFalse,
        );

        // If the primary legacy file was moved/deleted but a legacy
        // .rekey-backup still remains (crash mid-migration), owner tracking
        // MUST stay intact and admit ONLY the recorded owner until BOTH files
        // are gone.
        final File legacyBackup = File('${legacyFile.path}.rekey-backup')
          ..writeAsStringSync('legacy-backup-placeholder');
        legacyFile.deleteSync();
        await InitUtils.recordLegacyHtlcSwapOwnerIfNeeded(
          cacheDirectory: cacheDir,
        );
        expect(
          prefs.get(InitUtils.legacyHtlcSwapOwnerWalletPathKey),
          p.normalize('/wallets/RenamedOriginal'),
        );
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/RenamedOriginal',
            cacheDirectory: cacheDir,
          ),
          isTrue,
        );
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/NewWalletB',
            cacheDirectory: cacheDir,
          ),
          isFalse,
        );

        // Once BOTH primary and .rekey-backup are gone, owner sentinel clears.
        legacyBackup.deleteSync();
        await InitUtils.recordLegacyHtlcSwapOwnerIfNeeded(
          cacheDirectory: cacheDir,
        );
        expect(prefs.get(InitUtils.legacyHtlcSwapOwnerWalletPathKey), isNull);
        expect(
          InitUtils.shouldAllowLegacyHtlcMigration(
            walletPath: '/wallets/RenamedOriginal',
            cacheDirectory: cacheDir,
          ),
          isFalse,
        );
      },
    );

    test('selectWalletPath keeps kWalletPath unchanged when persisting fails '
        '(Minor B)', () async {
      kWalletPath = '/wallets/CurrentWallet';

      await expectLater(
        WalletUtils.selectWalletPath(
          '/wallets/NextWallet',
          teardownSession: () async {},
          storeWalletPath: (_) =>
              Future<void>.error(StateError('hive box write failed')),
        ),
        throwsA(isA<StateError>()),
      );

      expect(kWalletPath, '/wallets/CurrentWallet');
    });

    test(
      'NodeUtils.initWebSocketClient avoids launching a duplicate retry loop '
      'when wsClient is already connecting (Minor C)',
      () async {
        final Zenon? originalZenon = zenon;
        final String? originalNode = kCurrentNode;
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();

        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(
          () => mockWs.addOnConnectionEstablishedCallback(any()),
        ).thenReturn(null);
        when(mockWs.stop).thenReturn(null);
        when(
          () => mockWs.initialize(any(), retry: false),
        ).thenAnswer((_) async => false);
        when(mockWs.status).thenReturn(WebsocketStatus.connecting);
        when(() => mockWs.initialize(any())).thenAnswer((_) async => false);

        zenon = mockZenon;
        kCurrentNode = 'wss://remote.node:35998';
        NodeUtils.resetWebSocketCallbackStateForTesting();
        addTearDown(() {
          zenon = originalZenon;
          kCurrentNode = originalNode;
          NodeUtils.resetWebSocketCallbackStateForTesting();
        });

        await NodeUtils.initWebSocketClient();

        verifyNever(() => mockWs.initialize('wss://remote.node:35998'));
      },
    );

    test(
      'cleanupRemovedWalletData defers base-scoped swap DB and address '
      'deletion when a remaining legacy wallet has null baseAddress',
      () async {
        final Directory hiveDir = Directory.systemTemp.createTempSync(
          'wallet_utils_legacy_null_hive_',
        );
        final Directory walletDir = Directory.systemTemp.createTempSync(
          'wallet_utils_legacy_null_wallets_',
        );
        final Directory cacheDir = Directory.systemTemp.createTempSync(
          'wallet_utils_legacy_null_cache_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final List<String?> originalAddresses = List<String?>.from(
          kDefaultAddressList,
        );
        final Map<String, String> originalLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        final String? originalSelectedAddress = kSelectedAddress;

        Hive.init(hiveDir.path);
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;

        final HtlcSwapLocalStorageApi swapApi = HtlcSwapLocalStorageApi(
          cacheDirectory: cacheDir,
        );
        final bool hadSwapApi = sl.isRegistered<HtlcSwapLocalStorageApi>();
        final HtlcSwapLocalStorageApi? previousSwapApi = hadSwapApi
            ? sl<HtlcSwapLocalStorageApi>()
            : null;
        if (hadSwapApi) {
          sl.unregister<HtlcSwapLocalStorageApi>();
        }
        sl.registerSingleton<HtlcSwapLocalStorageApi>(swapApi);

        addTearDown(() async {
          await swapApi.close();
          sl.unregister<HtlcSwapLocalStorageApi>();
          if (hadSwapApi && previousSwapApi != null) {
            sl.registerSingleton<HtlcSwapLocalStorageApi>(previousSwapApi);
          }
          await Hive.close();
          sharedPrefsService = originalPrefs;
          kDefaultAddressList = originalAddresses;
          kAddressLabelMap = originalLabels;
          kSelectedAddress = originalSelectedAddress;
          for (final Directory dir in <Directory>[
            hiveDir,
            walletDir,
            cacheDir,
          ]) {
            if (dir.existsSync()) {
              dir.deleteSync(recursive: true);
            }
          }
        });

        const String addrA = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        final String removedPath = p.join(walletDir.path, 'ModernWallet');
        final String legacyPath = p.join(walletDir.path, 'LegacyWallet');
        // Write a legacy wallet file with NO baseAddress in unencrypted
        // metadata.
        await WalletFile.write(
          legacyPath,
          'PassLegacy1!',
          utf8.encode('legacy-seed'),
          metadata: const <String, dynamic>{walletTypeKey: keyStoreWalletType},
        );

        final List<int> swapKey = Crypto.digest(utf8.encode('PassA123!'));
        await swapApi.open(swapKey, walletId: addrA);
        await swapApi.close();
        final File swapDbFile = HtlcSwapLocalStorageApi.databaseFileForWallet(
          addrA,
          cacheDirectory: cacheDir,
        );
        expect(swapDbFile.existsSync(), isTrue);

        kDefaultAddressList = <String?>[addrA];
        kSelectedAddress = addrA;
        kAddressLabelMap = <String, String>{addrA: 'Vault'};
        await ZenonAddressUtils.snapshotActiveWalletAddresses();
        await WalletUtils.saveFailedUnlockAttemptsForWallet(removedPath, 2);

        await WalletUtils.cleanupRemovedWalletData(
          removedPath,
          baseAddress: addrA,
          walletDirectory: walletDir,
        );

        // Legacy remaining wallet has unknown baseAddress -> swap DB &
        // addresses MUST be preserved, while path-scoped failed attempts clear.
        expect(swapDbFile.existsSync(), isTrue);
        expect(prefs.get('wallet_addresses_$addrA'), isNotNull);
        expect(WalletUtils.getFailedUnlockAttemptsForWallet(removedPath), 0);
      },
    );

    test('InitUtils hydrates kAutoLockWalletMinutes using kAutoLockEnabledKey '
        '(Edge #267 downgrade safety)', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final int? originalMinutes = kAutoLockWalletMinutes;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;

      addTearDown(() {
        sharedPrefsService = originalPrefs;
        kAutoLockWalletMinutes = originalMinutes;
      });

      // "On close": positive minutes retained for v0.2.5 downgrade safety,
      // disabled via kAutoLockEnabledKey == false -> effective minutes == 0.
      await prefs.put(kAutoLockWalletMinutesKey, 15);
      await prefs.put(kAutoLockEnabledKey, false);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 0);

      // Re-enabled -> restores stored positive interval.
      await prefs.put(kAutoLockEnabledKey, true);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 15);

      // Legacy install without kAutoLockEnabledKey and positive timeout ->
      // preserves stored interval without mutating kAutoLockEnabledKey.
      await prefs.put(kAutoLockEnabledKey, null);
      await prefs.put(kAutoLockWalletMinutesKey, 10);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 10);
      expect(prefs.get(kAutoLockEnabledKey), isNull);

      // Legacy "On close" install (kAutoLockEnabledKey == null and
      // kAutoLockWalletMinutesKey <= 0) -> one-time migration writes
      // kAutoLockEnabledKey = false and restores positive default minutes
      // while keeping effective in-memory kAutoLockWalletMinutes == 0.
      await prefs.put(kAutoLockWalletMinutesKey, 0);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 0);
      expect(prefs.get(kAutoLockEnabledKey), isFalse);
      expect(
        prefs.get(kAutoLockWalletMinutesKey),
        kAutoLockWalletDefaultIntervalMinutes,
      );

      // Idempotent on subsequent startups: once kAutoLockEnabledKey is
      // persisted as false, a customized positive interval is preserved and
      // effective kAutoLockWalletMinutes remains 0.
      await prefs.put(kAutoLockWalletMinutesKey, 30);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 0);
      expect(prefs.get(kAutoLockEnabledKey), isFalse);
      expect(prefs.get(kAutoLockWalletMinutesKey), 30);

      // Negative legacy minutes with unset enabled flag also migrate cleanly.
      await prefs.put(kAutoLockEnabledKey, null);
      await prefs.put(kAutoLockWalletMinutesKey, -5);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 0);
      expect(prefs.get(kAutoLockEnabledKey), isFalse);
      expect(
        prefs.get(kAutoLockWalletMinutesKey),
        kAutoLockWalletDefaultIntervalMinutes,
      );

      // Partial-write recovery: if a prior run persisted
      // kAutoLockEnabledKey = false before crashing prior to updating
      // kAutoLockWalletMinutesKey (still 0), the next startup repairs the
      // stored interval to the positive default while keeping in-memory 0.
      await prefs.put(kAutoLockEnabledKey, false);
      await prefs.put(kAutoLockWalletMinutesKey, 0);
      await InitUtils.setAutoLockWalletTimeIntervalForTesting();
      expect(kAutoLockWalletMinutes, 0);
      expect(prefs.get(kAutoLockEnabledKey), isFalse);
      expect(
        prefs.get(kAutoLockWalletMinutesKey),
        kAutoLockWalletDefaultIntervalMinutes,
      );
    });
  });

  group('WalletUtils multi-wallet discovery & selection', () {
    late WalletFile? originalWalletFile;
    late String? originalWalletPath;
    late bool originalInitCompleted;
    late String? originalSelectedAddress;
    late List<String?> originalAddressList;
    late SharedPrefsService? originalSharedPrefs;

    setUp(() {
      originalWalletFile = kWalletFile;
      originalWalletPath = kWalletPath;
      originalInitCompleted = kWalletInitCompleted;
      originalSelectedAddress = kSelectedAddress;
      originalAddressList = List<String?>.of(kDefaultAddressList);
      originalSharedPrefs = sharedPrefsService;
      kWalletFile = null;
      kWalletPath = null;
      kWalletInitCompleted = false;
      kSelectedAddress = null;
      kDefaultAddressList = <String?>[];
    });

    tearDown(() async {
      kWalletFile = originalWalletFile;
      kWalletPath = originalWalletPath;
      kWalletInitCompleted = originalInitCompleted;
      kSelectedAddress = originalSelectedAddress;
      kDefaultAddressList = originalAddressList;
      sharedPrefsService = originalSharedPrefs;
      if (sl.isRegistered<MobileAuthService>()) {
        await sl.unregister<MobileAuthService>();
      }
    });

    test('listWalletFiles discovers valid keystores, filters noise & hardware '
        'wallets on mobile, and sorts active wallet first', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_list_test_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final File walletB = File(path.join(tempDir.path, 'Bravo'))
        ..writeAsStringSync(
          jsonEncode(
            _validEncryptedFileJson(
              baseAddress: 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
            ),
          ),
        );
      final File walletA = File(path.join(tempDir.path, 'Alpha.json'))
        ..writeAsStringSync(
          jsonEncode(
            _validEncryptedFileJson(
              baseAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            ),
          ),
        );
      final File ledgerWallet = File(path.join(tempDir.path, 'NanoX'))
        ..writeAsStringSync(
          jsonEncode(
            _validEncryptedFileJson(
              baseAddress: 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0',
              walletType: ledgerWalletType,
            ),
          ),
        );

      // Noise files that must be ignored:
      Directory(path.join(tempDir.path, 'subdir')).createSync();
      File(
        path.join(tempDir.path, '.hidden_wallet'),
      ).writeAsStringSync(jsonEncode(_validEncryptedFileJson()));
      File(
        path.join(tempDir.path, 'Bravo.tmp'),
      ).writeAsStringSync(jsonEncode(_validEncryptedFileJson()));
      File(
        path.join(tempDir.path, 'Bravo.tmp.123.456.0'),
      ).writeAsStringSync(jsonEncode(_validEncryptedFileJson()));
      File(path.join(tempDir.path, 'corrupt.json')).writeAsStringSync('not{}');
      File(path.join(tempDir.path, 'unsupported')).writeAsStringSync(
        jsonEncode(_validEncryptedFileJson(walletType: 'unknown_type')),
      );
      File(path.join(tempDir.path, 'oversized')).writeAsBytesSync(
        List<int>.filled(WalletFile.maxWalletFileSizeBytes + 16, 65),
      );

      // On mobile: excludes Ledger wallet, puts active wallet (Bravo) first.
      final List<WalletFileEntry> mobileEntries =
          await WalletUtils.listWalletFiles(
            walletDirectory: tempDir,
            capabilities: const RuntimePlatformCapabilities.ios(),
            activeWalletPath: walletB.path,
          );
      expect(mobileEntries, hasLength(2));
      expect(mobileEntries[0].path, walletB.path);
      expect(mobileEntries[0].displayName, 'Bravo');
      expect(
        mobileEntries[0].baseAddress,
        'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2',
      );
      expect(mobileEntries[0].isHardwareWallet, isFalse);
      expect(mobileEntries[1].path, walletA.path);
      expect(mobileEntries[1].displayName, 'Alpha');
      expect(
        mobileEntries[1].baseAddress,
        'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
      );

      // On desktop: includes Ledger wallet and sorts alphabetically after
      // active.
      final List<WalletFileEntry> desktopEntries =
          await WalletUtils.listWalletFiles(
            walletDirectory: tempDir,
            capabilities: const RuntimePlatformCapabilities.macOS(),
            activeWalletPath: walletB.path,
          );
      expect(desktopEntries, hasLength(3));
      expect(
        desktopEntries.map((WalletFileEntry e) => e.displayName).toList(),
        <String>['Bravo', 'Alpha', 'NanoX'],
      );
      expect(desktopEntries[2].path, ledgerWallet.path);
      expect(desktopEntries[2].isHardwareWallet, isTrue);
    });

    test(
      'listWalletFiles returns empty list when directory does not exist',
      () async {
        final int nonce = DateTime.now().microsecondsSinceEpoch;
        final Directory missing = Directory(
          path.join(
            Directory.systemTemp.path,
            'syrius_nonexistent_wallets_$nonce',
          ),
        );
        final List<WalletFileEntry> entries = await WalletUtils.listWalletFiles(
          walletDirectory: missing,
        );
        expect(entries, isEmpty);
      },
    );

    test('selectWalletPath persists encoded path, closes open WalletFile, '
        'flushes previous default address, resets init flag, and preserves '
        'other wallets credentials and backup status', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_select_test_',
      );
      Hive.init(tempDir.path);
      addTearDown(() async {
        await Hive.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      sharedPrefsService = fakePrefs;

      final _InMemoryCredentialStore credStore = _InMemoryCredentialStore();
      final DefaultMobileAuthService authService = DefaultMobileAuthService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        authenticator: _AlwaysPassAuthenticator(),
        credentialStore: credStore,
      );
      sl.registerSingleton<MobileAuthService>(authService);

      final String walletAPath = path.join(tempDir.path, 'wallet_a');
      final String walletBPath = path.join(tempDir.path, 'wallet_b');

      kWalletPath = walletAPath;
      await authService.enableBiometricUnlock(
        password: 'PassA1!',
        localizedReason: 'Unlock',
      );
      final WalletBackupStore backupStore = WalletBackupStore(
        prefsService: fakePrefs,
      );
      await backupStore.markCreatedUnbacked(walletPath: walletAPath);
      await backupStore.markBackedUp(walletPath: walletBPath);

      const String addrA0 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      const String addrA1 = 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2';
      kDefaultAddressList = <String?>[addrA0, addrA1];
      kSelectedAddress = addrA1;
      kWalletInitCompleted = true;

      final _MockWalletFile openWalletA = _MockWalletFile();
      when(openWalletA.close).thenAnswer((_) async {});
      when(() => openWalletA.walletPath).thenReturn(walletAPath);
      kWalletFile = openWalletA;

      int stopSyncCalls = 0;
      int closeSwapDbCalls = 0;

      await WalletUtils.selectWalletPath(
        walletBPath,
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: tempDir,
        stopHtlcSwapSync: () async => stopSyncCalls += 1,
        closeHtlcSwapStorage: () async => closeSwapDbCalls += 1,
      );

      expect(kWalletPath, walletBPath);
      expect(kWalletFile, isNull);
      expect(kWalletInitCompleted, isFalse);
      verify(openWalletA.close).called(1);
      expect(stopSyncCalls, 1);
      expect(closeSwapDbCalls, 1);

      // Mobile persists basename only to kKeyStoreBox for wallets inside
      // walletDirectory.
      final Box<dynamic> keyStoreBox = Hive.box<dynamic>(kKeyStoreBox);
      expect(keyStoreBox.get(0), 'wallet_b');

      // Wallets outside walletDirectory preserve their full absolute path.
      final String externalWalletPath = path.join(
        tempDir.parent.path,
        'external_wallet',
      );
      await WalletUtils.selectWalletPath(
        externalWalletPath,
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: tempDir,
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
      );
      expect(keyStoreBox.get(0), externalWalletPath);

      // Previous wallet's selected address was flushed to per-wallet key.
      expect(
        fakePrefs.get(ZenonAddressUtils.walletDefaultAddressStorageKey(addrA0)),
        addrA1,
      );

      // Wallet A's biometric credential and both backup records remain intact.
      expect(
        credStore.values.containsKey(
          '${kMobileBiometricCredentialStorageKey}_wallet_a',
        ),
        isTrue,
      );
      expect(backupStore.read(walletPath: walletAPath)?.isBackedUp, isFalse);
      expect(backupStore.read(walletPath: walletBPath)?.isBackedUp, isTrue);
    });

    test('createKeyStoreWalletFile preserves previous wallet biometric '
        'credential and backup status when creating a second wallet', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      sharedPrefsService = fakePrefs;

      final _InMemoryCredentialStore credStore = _InMemoryCredentialStore();
      final DefaultMobileAuthService authService = DefaultMobileAuthService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        authenticator: _AlwaysPassAuthenticator(),
        credentialStore: credStore,
      );
      sl.registerSingleton<MobileAuthService>(authService);

      const String walletAPath = '/sandbox/wallet/wallet_a';
      const String walletBPath = '/sandbox/wallet/wallet_b';

      // Seed Wallet A credential + backup status AND a stale record for
      // Wallet B.
      kWalletPath = walletAPath;
      await authService.enableBiometricUnlock(
        password: 'PassA1!',
        localizedReason: 'Unlock A',
      );
      credStore.values['${kMobileBiometricCredentialStorageKey}_wallet_b'] =
          'StalePassB!';
      final WalletBackupStore backupStore = WalletBackupStore(
        prefsService: fakePrefs,
      );
      await backupStore.markBackedUp(walletPath: walletAPath);
      await backupStore.markCreatedUnbacked(walletPath: walletBPath);

      final _MockWalletFile previousWallet = _MockWalletFile();
      final _MockKeyStoreWalletFile createdWalletB = _MockKeyStoreWalletFile();
      when(previousWallet.close).thenAnswer((_) async {});
      when(createdWalletB.close).thenAnswer((_) async {});
      when(() => createdWalletB.walletPath).thenReturn(walletBPath);
      kWalletFile = previousWallet;

      await WalletUtils.createKeyStoreWalletFile(
        'seed',
        'PassB2!',
        capabilities: const RuntimePlatformCapabilities.ios(),
        createWalletFile: (_, _, {String? name}) async => createdWalletB,
        storeWalletPath: (_) async {},
      );

      expect(kWalletPath, walletBPath);
      expect(kWalletFile, same(createdWalletB));
      verify(previousWallet.close).called(1);

      // Wallet A's biometric credential and backup status MUST remain
      // untouched.
      expect(
        credStore.values['${kMobileBiometricCredentialStorageKey}_wallet_a'],
        'PassA1!',
      );
      expect(backupStore.read(walletPath: walletAPath)?.isBackedUp, isTrue);

      // Stale metadata for Wallet B's filename MUST have been cleared.
      expect(
        credStore.values.containsKey(
          '${kMobileBiometricCredentialStorageKey}_wallet_b',
        ),
        isFalse,
      );
      expect(backupStore.read(walletPath: walletBPath), isNull);
    });

    test('selectWalletPath, createKeyStoreWalletFile, and '
        'createLedgerWalletFile clear AutoReceiveTxWorker pool', () async {
      final AutoReceiveTxWorker worker = AutoReceiveTxWorker(
        isAutoReceiveEnabled: () => true,
        isHtlcAutoUnlocking: () => false,
        onRefreshPendingTransactions: () {},
        onTransactionReceived: () {},
      );
      sl.registerSingleton<AutoReceiveTxWorker>(worker);
      addTearDown(() async {
        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          await sl.unregister<AutoReceiveTxWorker>();
        }
        await worker.close();
      });

      final Hash pendingHash = Hash.parse(
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );

      // 1. selectWalletPath clears pool on wallet switch.
      kWalletPath = '/wallets/wallet_a';
      worker.enqueueForTesting(pendingHash);
      expect(worker.pool, <Hash>[pendingHash]);

      await WalletUtils.selectWalletPath(
        '/wallets/wallet_b',
        capabilities: const RuntimePlatformCapabilities.ios(),
        storeWalletPath: (_) async {},
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
      );
      expect(worker.pool, isEmpty);

      // 2. createKeyStoreWalletFile clears pool.
      worker.enqueueForTesting(pendingHash);
      expect(worker.pool, <Hash>[pendingHash]);
      final _MockKeyStoreWalletFile createdKs = _MockKeyStoreWalletFile();
      when(createdKs.close).thenAnswer((_) async {});
      when(() => createdKs.walletPath).thenReturn('/wallets/wallet_c');
      await WalletUtils.createKeyStoreWalletFile(
        'seed',
        'Pass123!',
        createWalletFile: (_, _, {String? name}) async => createdKs,
        storeWalletPath: (_) async {},
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: (_) async {},
      );
      expect(worker.pool, isEmpty);

      // 3. createLedgerWalletFile clears pool.
      worker.enqueueForTesting(pendingHash);
      expect(worker.pool, <Hash>[pendingHash]);
      final _MockLedgerWalletFile createdLedger = _MockLedgerWalletFile();
      when(createdLedger.close).thenAnswer((_) async {});
      when(() => createdLedger.walletPath).thenReturn('/wallets/ledger_d');
      await WalletUtils.createLedgerWalletFile(
        'usb-1',
        'Pass123!',
        createWalletFile: (_, _, {String? walletName}) async => createdLedger,
        storeWalletPath: (_) async {},
        clearBiometricCredential: () async {},
      );
      expect(worker.pool, isEmpty);
    });
  });

  group('WalletUtils display helpers', () {
    test('shortenAddress formats long Zenon addresses and preserves short '
        'or empty strings safely', () {
      expect(WalletUtils.shortenAddress(''), '');
      expect(WalletUtils.shortenAddress('   '), '');
      expect(WalletUtils.shortenAddress('z1short'), 'z1short');
      expect(WalletUtils.shortenAddress('12345678901234'), '12345678901234');
      expect(
        WalletUtils.shortenAddress('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'),
        'z1qqjnw…fsww7',
      );
      expect(
        WalletUtils.shortenAddress(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          prefixLength: 6,
          suffixLength: 4,
        ),
        'z1qqjn…sww7',
      );
    });

    test('walletDisplayName derives clean labels, strips extensions, shortens '
        'address filenames, and uses fallbackLabel when empty', () {
      expect(
        WalletUtils.walletDisplayName(null, fallbackLabel: 'Main'),
        'Main',
      );
      expect(
        WalletUtils.walletDisplayName('  ', fallbackLabel: 'Main'),
        'Main',
      );
      expect(WalletUtils.walletDisplayName('/', fallbackLabel: 'Main'), 'Main');
      expect(
        WalletUtils.walletDisplayName(
          '/wallets/Alpha.json',
          fallbackLabel: 'Main',
        ),
        'Alpha',
      );
      expect(
        WalletUtils.walletDisplayName(
          '/wallets/Savings',
          fallbackLabel: 'Main',
        ),
        'Savings',
      );
      expect(
        WalletUtils.walletDisplayName(
          '/wallets/z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          fallbackLabel: 'Main',
        ),
        'z1qqjnw…fsww7',
      );
      expect(
        WalletUtils.walletDisplayName(
          '/wallets/z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7.json',
          fallbackLabel: 'Main',
        ),
        'z1qqjnw…fsww7',
      );
      expect(
        WalletUtils.walletDisplayName(
          '/wallets/custom_base_address_value',
          fallbackLabel: 'Main',
          baseAddress: 'custom_base_address_value',
        ),
        'custom_…value',
      );
    });

    test('setWalletPath encodes mobile paths relative to walletDirectory '
        'when saving and resolving', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_set_path_test_',
      );
      final Directory walletDir = Directory(path.join(tempDir.path, 'wallets'))
        ..createSync(recursive: true);
      final Directory externalDir = Directory(
        path.join(tempDir.path, 'external'),
      )..createSync(recursive: true);
      Hive.init(tempDir.path);
      addTearDown(() async {
        await Hive.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final String internalWallet = path.join(walletDir.path, 'inside_wallet');
      final String externalWallet = path.join(
        externalDir.path,
        'outside_wallet',
      );
      File(internalWallet).writeAsStringSync('{}');
      File(externalWallet).writeAsStringSync('{}');

      // Saving an internal path collapses to basename.
      kWalletPath = internalWallet;
      await WalletUtils.setWalletPath(
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: walletDir,
      );
      final Box<dynamic> keyStoreBox = Hive.box<dynamic>(kKeyStoreBox);
      expect(keyStoreBox.get(0), 'inside_wallet');

      // Saving an external path preserves the full absolute path.
      kWalletPath = externalWallet;
      await WalletUtils.setWalletPath(
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: walletDir,
      );
      expect(keyStoreBox.get(0), externalWallet);

      // Restoring an external absolute path preserves it on disk & in box.
      kWalletPath = null;
      await WalletUtils.setWalletPath(
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: walletDir,
      );
      expect(kWalletPath, externalWallet);
      expect(keyStoreBox.get(0), externalWallet);
    });

    test('snapshotRenameMetadata matches legacyWalletConnectOwnerWalletPathKey '
        'using isSameWalletPath across relocated mobile containers and '
        'equivalent paths', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      addTearDown(() {
        sharedPrefsService = originalPrefs;
      });

      await prefs.put(
        InitUtils.legacyWalletConnectOwnerWalletPathKey,
        '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/wallets/Main',
      );

      final WalletRenameMetadataSnapshot relocatedSnapshot =
          WalletUtils.snapshotRenameMetadata(
            '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/wallets/Main',
            capabilities: const RuntimePlatformCapabilities.ios(),
          );
      expect(relocatedSnapshot.legacyWcOwnerMatched, isTrue);

      final WalletRenameMetadataSnapshot differentWalletSnapshot =
          WalletUtils.snapshotRenameMetadata(
            '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/wallets/Other',
            capabilities: const RuntimePlatformCapabilities.ios(),
          );
      expect(differentWalletSnapshot.legacyWcOwnerMatched, isFalse);

      // Migrate the matched snapshot so ownership follows the renamed wallet.
      await WalletUtils.migrateFailedUnlockAttemptsOnRename(
        '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/wallets/Main',
        '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/wallets/Treasury',
        snapshot: relocatedSnapshot,
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
        '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/wallets/Treasury',
      );
    });

    test('cleanupRemovedWalletData retains legacy WalletConnect owner across '
        'deferred same-address sibling deletion and purges legacy login '
        'Keychain when the final wallet file is deleted', () async {
      final Directory walletDir = Directory.systemTemp.createTempSync(
        'wallet_utils_legacy_owner_retain_',
      );
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final IWeb3WalletService? previousWc =
          sl.isRegistered<IWeb3WalletService>()
          ? sl<IWeb3WalletService>()
          : null;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
      when(
        () => mockWc.deleteWalletStore(
          any(),
          cacheDirectory: any(named: 'cacheDirectory'),
          purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
          skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
        ),
      ).thenAnswer((_) async => LegacyWalletConnectCleanupStatus.completed);
      if (sl.isRegistered<IWeb3WalletService>()) {
        await sl.unregister<IWeb3WalletService>();
      }
      sl.registerSingleton<IWeb3WalletService>(mockWc);
      addTearDown(() async {
        sharedPrefsService = originalPrefs;
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        if (previousWc != null) {
          sl.registerSingleton<IWeb3WalletService>(previousWc);
        }
        if (walletDir.existsSync()) {
          walletDir.deleteSync(recursive: true);
        }
      });

      const String sharedAddr = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      final String copy1Path = p.join(walletDir.path, 'CopyOne');
      final String copy2Path = p.join(walletDir.path, 'CopyTwo');
      await WalletFile.write(
        copy1Path,
        'PassA123!',
        utf8.encode('seed-1'),
        metadata: const <String, dynamic>{
          baseAddressKey: sharedAddr,
          walletTypeKey: keyStoreWalletType,
        },
      );
      await WalletFile.write(
        copy2Path,
        'PassB123!',
        utf8.encode('seed-2'),
        metadata: const <String, dynamic>{
          baseAddressKey: sharedAddr,
          walletTypeKey: keyStoreWalletType,
        },
      );
      await prefs.put(
        InitUtils.legacyWalletConnectOwnerWalletPathKey,
        p.normalize(copy1Path),
      );

      // Removing CopyOne while CopyTwo (same base address) survives defers
      // cleanup AND retains legacy ownership on sharedAddr.
      File(copy1Path).deleteSync();
      await WalletUtils.cleanupRemovedWalletData(
        copy1Path,
        baseAddress: sharedAddr,
        walletDirectory: walletDir,
      );
      verifyNever(
        () => mockWc.deleteWalletStore(
          any(),
          cacheDirectory: any(named: 'cacheDirectory'),
          purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
        ),
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
        sharedAddr,
      );

      // Removing CopyTwo (the last file with sharedAddr) MUST invoke
      // deleteWalletStore with purgeLegacyLoginKeychain: true and clear both
      // owner markers.
      File(copy2Path).deleteSync();
      await WalletUtils.cleanupRemovedWalletData(
        copy2Path,
        baseAddress: sharedAddr,
        walletDirectory: walletDir,
      );
      verify(
        () => mockWc.deleteWalletStore(
          sharedAddr,
          purgeLegacyLoginKeychain: true,
        ),
      ).called(1);
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
        isNull,
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
        isNull,
      );
    });

    test('InitUtils rejects blank retained base addresses, preserves trimmed '
        'matches, and revokes deleted path authority after deferred deletion '
        'even if a new wallet reuses the deleted filename', () async {
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      addTearDown(() {
        sharedPrefsService = originalPrefs;
      });

      const String baseOwner = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      const String baseDifferent = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
      const String mainPath = '/tmp/wallets/Main';
      const String copyPath = '/tmp/wallets/Copy';

      // 1. Whitespace-only retained base must NOT throw and falls back cleanly.
      await prefs.put(InitUtils.legacyWalletConnectOwnerBaseAddressKey, '   ');
      expect(
        InitUtils.isRecordedLegacyWalletConnectOwner(
          walletPath: copyPath,
          baseAddress: baseDifferent,
        ),
        isFalse,
      );

      // 2. Surrounding whitespace on a valid retained base still matches.
      await prefs.put(
        InitUtils.legacyWalletConnectOwnerBaseAddressKey,
        '  $baseOwner  ',
      );
      expect(
        InitUtils.isRecordedLegacyWalletConnectOwner(
          walletPath: copyPath,
          baseAddress: ' $baseOwner ',
        ),
        isTrue,
      );

      // 3. Deferred deletion records baseOwner and clears Main's path. Even if
      // a newly created wallet reuses Main's path (or even if a stale path key
      // remained), baseOwner is the sole authority for both migration & purge.
      await prefs.put(
        InitUtils.legacyWalletConnectOwnerWalletPathKey,
        mainPath,
      );
      await InitUtils.retainLegacyWalletConnectOwnerForBaseAddress(baseOwner);
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
        isNull,
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
        baseOwner,
      );

      // Even if a stale path value were present alongside the retained base,
      // the deleted path MUST NOT authorize a different-address wallet!
      await prefs.put(
        InitUtils.legacyWalletConnectOwnerWalletPathKey,
        mainPath,
      );
      expect(
        InitUtils.isRecordedLegacyWalletConnectOwner(
          walletPath: mainPath,
          baseAddress: baseDifferent,
        ),
        isFalse,
      );
      expect(
        await InitUtils.shouldAllowLegacyWalletConnectMigration(
          walletPath: mainPath,
          baseAddress: baseDifferent,
        ),
        isFalse,
      );
      // Surviving Copy sharing baseOwner remains authorized for both!
      expect(
        InitUtils.isRecordedLegacyWalletConnectOwner(
          walletPath: copyPath,
          baseAddress: baseOwner,
        ),
        isTrue,
      );
      expect(
        await InitUtils.shouldAllowLegacyWalletConnectMigration(
          walletPath: copyPath,
          baseAddress: baseOwner,
        ),
        isTrue,
      );
    });

    test('InitUtils.unlockWeb3WalletForActiveSession contains WalletConnect '
        'unlock errors so wallet initialization is never blocked', () async {
      final IWeb3WalletService? previousWc =
          sl.isRegistered<IWeb3WalletService>()
          ? sl<IWeb3WalletService>()
          : null;
      final _MockWeb3WalletService failingWc = _MockWeb3WalletService();
      when(
        () => failingWc.unlockForWallet(
          walletId: any(named: 'walletId'),
          encryptionKey: any(named: 'encryptionKey'),
          allowLegacyPlaintextMigration: any(
            named: 'allowLegacyPlaintextMigration',
          ),
          cacheDirectory: any(named: 'cacheDirectory'),
          startBackgroundInit: any(named: 'startBackgroundInit'),
        ),
      ).thenThrow(StateError('simulated wc unlock failure'));
      if (sl.isRegistered<IWeb3WalletService>()) {
        await sl.unregister<IWeb3WalletService>();
      }
      sl.registerSingleton<IWeb3WalletService>(failingWc);
      addTearDown(() async {
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        if (previousWc != null) {
          sl.registerSingleton<IWeb3WalletService>(previousWc);
        }
      });

      await expectLater(
        InitUtils.unlockWeb3WalletForActiveSession(
          List<int>.filled(32, 7),
          walletBaseAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        ),
        completes,
      );
    });

    test('cleanupRemovedWalletData keeps base-address legacy ownership when '
        'deleteWalletStore returns inMemoryRetryOnly', () async {
      final Directory walletDir = Directory.systemTemp.createTempSync(
        'wallet_utils_in_mem_retry_',
      );
      final SharedPrefsService? originalPrefs = sharedPrefsService;
      final IWeb3WalletService? previousWc =
          sl.isRegistered<IWeb3WalletService>()
          ? sl<IWeb3WalletService>()
          : null;
      final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
      sharedPrefsService = prefs;
      final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
      when(
        () => mockWc.deleteWalletStore(
          any(),
          cacheDirectory: any(named: 'cacheDirectory'),
          purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
          skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
        ),
      ).thenAnswer(
        (_) async => LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
      );
      if (sl.isRegistered<IWeb3WalletService>()) {
        await sl.unregister<IWeb3WalletService>();
      }
      sl.registerSingleton<IWeb3WalletService>(mockWc);
      addTearDown(() async {
        sharedPrefsService = originalPrefs;
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        if (previousWc != null) {
          sl.registerSingleton<IWeb3WalletService>(previousWc);
        }
        if (walletDir.existsSync()) {
          walletDir.deleteSync(recursive: true);
        }
      });

      const String sharedAddr = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      final String ownerPath = p.join(walletDir.path, 'MainOwner');
      await prefs.put(
        InitUtils.legacyWalletConnectOwnerWalletPathKey,
        p.normalize(ownerPath),
      );

      await WalletUtils.cleanupRemovedWalletData(
        ownerPath,
        baseAddress: sharedAddr,
        walletDirectory: walletDir,
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerWalletPathKey),
        isNull,
      );
      expect(
        prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
        sharedAddr,
      );
    });

    test(
      'discoverWallets(throwOnDirectoryListError: true) propagates directory '
      'listing failures while treating an absent directory as empty',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'wallet_utils_discover_err_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        // Absent directory -> empty list (genuinely no wallets).
        expect(
          await WalletUtils.discoverWallets(
            walletDirectory: Directory(p.join(tempDir.path, 'missing_dir')),
            includeActiveWalletPath: false,
            throwOnDirectoryListError: true,
          ),
          isEmpty,
        );

        // Regular file at directory path -> directory listing fails
        // cross-platform (ENOTDIR) and MUST propagate instead of returning [].
        final File notADir = File(p.join(tempDir.path, 'not_a_dir'))
          ..writeAsStringSync('blocker');
        await expectLater(
          WalletUtils.discoverWallets(
            walletDirectory: Directory(notADir.path),
            includeActiveWalletPath: false,
            throwOnDirectoryListError: true,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'WalletFile.peekMetadata(throwOnIoError: true) propagates non-ENOENT '
      'I/O errors and cleanupRemovedWalletData defers shared cleanup on '
      'incomplete sibling discovery',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'wallet_utils_unreadable_sibling_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(mockWc);
        addTearDown(() async {
          sharedPrefsService = originalPrefs;
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        // Absent file returns null even with throwOnIoError: true.
        expect(
          await WalletFile.peekMetadata(
            p.join(tempDir.path, 'missing_wallet'),
            throwOnIoError: true,
          ),
          isNull,
        );
        // Non-wallet JSON returns null even with throwOnIoError: true.
        final File notesFile = File(p.join(tempDir.path, 'notes.txt'))
          ..writeAsStringSync('plain text');
        expect(
          await WalletFile.peekMetadata(notesFile.path, throwOnIoError: true),
          isNull,
        );
        // Regular file whose open fails with non-ENOENT FileSystemException
        // (e.g., EACCES) propagates when throwOnIoError: true, and still
        // returns null when throwOnIoError: false.
        final File unreadableSibling = File(
          p.join(tempDir.path, 'unreadable_sibling'),
        )..writeAsStringSync('{}');
        Future<RandomAccessFile> failOpen(File file) async {
          throw FileSystemException(
            'Permission denied',
            file.path,
            const OSError('Permission denied', 13),
          );
        }

        expect(
          await WalletFile.peekMetadata(
            unreadableSibling.path,
            openFileOverride: failOpen,
          ),
          isNull,
        );
        await expectLater(
          WalletFile.peekMetadata(
            unreadableSibling.path,
            throwOnIoError: true,
            openFileOverride: failOpen,
          ),
          throwsA(isA<FileSystemException>()),
        );

        // When sibling discovery fails during cleanupRemovedWalletData, shared
        // WalletConnect store MUST NOT be deleted and legacy ownership is
        // retained on the base address.
        const String sharedAddr = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final String ownerPath = p.join(tempDir.path, 'MainOwner');
        await prefs.put(
          InitUtils.legacyWalletConnectOwnerWalletPathKey,
          p.normalize(ownerPath),
        );
        await WalletUtils.cleanupRemovedWalletData(
          ownerPath,
          baseAddress: sharedAddr,
          walletDirectory: tempDir,
          discoverRemainingWallets: () async {
            throw const FileSystemException(
              'Permission denied',
              '/tmp/unreadable_sibling',
              OSError('Permission denied', 13),
            );
          },
        );
        verifyNever(
          () => mockWc.deleteWalletStore(
            any(),
            cacheDirectory: any(named: 'cacheDirectory'),
            purgeLegacyLoginKeychain: any(named: 'purgeLegacyLoginKeychain'),
            skipLocalStoreDeletion: any(named: 'skipLocalStoreDeletion'),
          ),
        );
        expect(
          prefs.get(InitUtils.legacyWalletConnectOwnerBaseAddressKey),
          sharedAddr,
        );
      },
    );

    test(
      'InitUtils.unlockWeb3WalletForActiveSession skips WalletConnect unlock '
      'and account registration when session validity is invalidated '
      'mid-flight',
      () async {
        final IWeb3WalletService? previousWc =
            sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null;
        final _MockWeb3WalletService mockWc = _MockWeb3WalletService();
        bool sessionValid = true;
        when(
          () => mockWc.unlockForWallet(
            walletId: any(named: 'walletId'),
            encryptionKey: any(named: 'encryptionKey'),
            allowLegacyPlaintextMigration: any(
              named: 'allowLegacyPlaintextMigration',
            ),
            cacheDirectory: any(named: 'cacheDirectory'),
            startBackgroundInit: any(named: 'startBackgroundInit'),
            isSessionStillValid: any(named: 'isSessionStillValid'),
          ),
        ).thenAnswer((Invocation inv) async {
          final bool Function()? check =
              inv.namedArguments[#isSessionStillValid] as bool Function()?;
          expect(check, isNotNull);
          expect(check!(), isTrue);
          // Simulate concurrent lock firing while unlockForWallet is awaiting.
          sessionValid = false;
        });
        when(() => mockWc.activeWalletId).thenReturn('wallet-id');
        if (sl.isRegistered<IWeb3WalletService>()) {
          await sl.unregister<IWeb3WalletService>();
        }
        sl.registerSingleton<IWeb3WalletService>(mockWc);
        addTearDown(() async {
          if (sl.isRegistered<IWeb3WalletService>()) {
            await sl.unregister<IWeb3WalletService>();
          }
          if (previousWc != null) {
            sl.registerSingleton<IWeb3WalletService>(previousWc);
          }
        });

        // Already invalid -> never calls unlockForWallet at all.
        await InitUtils.unlockWeb3WalletForActiveSession(
          List<int>.filled(32, 3),
          walletBaseAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          isSessionStillValid: () => false,
        );
        verifyNever(
          () => mockWc.unlockForWallet(
            walletId: any(named: 'walletId'),
            encryptionKey: any(named: 'encryptionKey'),
            allowLegacyPlaintextMigration: any(
              named: 'allowLegacyPlaintextMigration',
            ),
            cacheDirectory: any(named: 'cacheDirectory'),
            startBackgroundInit: any(named: 'startBackgroundInit'),
            isSessionStillValid: any(named: 'isSessionStillValid'),
          ),
        );

        // Invalidated during unlockForWallet -> never calls
        // registerAccountsIfNeeded.
        await InitUtils.unlockWeb3WalletForActiveSession(
          List<int>.filled(32, 3),
          walletBaseAddress: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          isSessionStillValid: () => sessionValid,
        );
        verifyNever(mockWc.registerAccountsIfNeeded);
      },
    );
  });
}
