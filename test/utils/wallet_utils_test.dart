import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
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

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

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
  });
}
