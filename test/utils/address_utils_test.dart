import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mutex/mutex.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockMultipleBalanceBloc extends Mock implements MultipleBalanceBloc {}

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class _FixedWalletAccount implements WalletAccount {
  _FixedWalletAccount(this._address);

  final Address _address;

  @override
  Future<Address> getAddress([bool confirm = false]) async => _address;

  @override
  Future<List<int>> getPublicKey() async => const <int>[];

  @override
  Future<List<int>> sign(List<int> message) async => const <int>[];

  @override
  Future<List<int>> signTx(AccountBlockTemplate tx) async => const <int>[];
}

class _FixedAddressWallet implements Wallet {
  _FixedAddressWallet(this._addresses);

  final List<String> _addresses;

  @override
  Future<WalletAccount> getAccount([int accountIndex = 0]) async {
    return _FixedWalletAccount(Address.parse(_addresses[accountIndex]));
  }
}

class _ThrowingWallet implements Wallet {
  _ThrowingWallet(this._error);

  final Error _error;

  @override
  Future<WalletAccount> getAccount([int accountIndex = 0]) async {
    throw _error;
  }
}

class _TestWalletFile extends WalletFile {
  _TestWalletFile({this.wallet, this.openError}) : super('/tmp/test-wallet');

  final Wallet? wallet;
  final Exception? openError;
  final Mutex _lock = Mutex();
  int releaseCalls = 0;

  @override
  String get walletType => keyStoreWalletType;

  @override
  bool get isOpen => _lock.isLocked;

  @override
  bool get isHardwareWallet => false;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) {
    return _lock.protect<T>(() async {
      if (openError != null) {
        throw openError!;
      }
      try {
        return await accessSection(wallet!);
      } finally {
        releaseCalls++;
      }
    });
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('ZenonAddressUtils.generateNewAddress', () {
    late WalletFile? previousWalletFile;
    late List<String?> previousAddressList;

    setUp(() {
      previousWalletFile = kWalletFile;
      previousAddressList = List<String?>.from(kDefaultAddressList);
    });

    tearDown(() {
      kWalletFile = previousWalletFile;
      kDefaultAddressList = previousAddressList;
    });

    test('throws SyriusException when wallet is not unlocked', () async {
      kWalletFile = null;

      await expectLater(
        ZenonAddressUtils.generateNewAddress,
        throwsA(isA<SyriusException>()),
      );
    });

    test('rethrows errors from walletFile.open without swallowing', () async {
      final _TestWalletFile walletFile = _TestWalletFile(
        openError: WalletException('device disconnected'),
      );
      kWalletFile = walletFile;

      await expectLater(
        ZenonAddressUtils.generateNewAddress,
        throwsA(
          isA<WalletException>().having(
            (WalletException e) => e.message,
            'message',
            'device disconnected',
          ),
        ),
      );
      expect(walletFile.isOpen, isFalse);
    });

    test(
      'rethrows errors from wallet.getAccount and closes wallet lock',
      () async {
        final _TestWalletFile walletFile = _TestWalletFile(
          wallet: _ThrowingWallet(StateError('derivation failed')),
        );
        kWalletFile = walletFile;
        kDefaultAddressList = <String?>[
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        ];

        await expectLater(
          ZenonAddressUtils.generateNewAddress,
          throwsA(
            isA<StateError>().having(
              (StateError e) => e.message,
              'message',
              'derivation failed',
            ),
          ),
        );
        expect(walletFile.isOpen, isFalse);
        expect(walletFile.releaseCalls, 1);
      },
    );
  });

  group('ZenonAddressUtils per-wallet address, label & default isolation', () {
    const String walletA0 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
    const String walletA1 = 'z1qr4pexnnfaexqqz8nscjjcsajy5hdqf9vzmrv2';
    const String walletB0 = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
    const String walletB1 = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';

    late Directory tempDir;
    late _FakeSharedPrefsService fakePrefs;
    late SharedPrefsService? previousSharedPrefs;
    late List<String?> previousAddressList;
    late Map<String, String> previousLabelMap;
    late String? previousSelectedAddress;

    setUp(() {
      previousSharedPrefs = sharedPrefsService;
      previousAddressList = List<String?>.of(kDefaultAddressList);
      previousLabelMap = Map<String, String>.of(kAddressLabelMap);
      previousSelectedAddress = kSelectedAddress;

      tempDir = Directory.systemTemp.createTempSync('address_utils_multi_');
      Hive.init(tempDir.path);
      fakePrefs = _FakeSharedPrefsService();
      sharedPrefsService = fakePrefs;
      kDefaultAddressList = <String?>[];
      kAddressLabelMap = <String, String>{};
      kSelectedAddress = null;
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
      sharedPrefsService = previousSharedPrefs;
      kDefaultAddressList = previousAddressList;
      kAddressLabelMap = previousLabelMap;
      kSelectedAddress = previousSelectedAddress;
    });

    test('isolates derived addresses, migrates legacy kAddressesBox, and '
        'restores each wallet list across switches', () async {
      final _TestWalletFile walletA = _TestWalletFile(
        wallet: _FixedAddressWallet(<String>[walletA0, walletA1]),
      );
      final _TestWalletFile walletB = _TestWalletFile(
        wallet: _FixedAddressWallet(<String>[walletB0, walletB1]),
      );

      // Pre-populate legacy single-wallet kAddressesBox for Wallet A (2 addrs).
      final Box<dynamic> box = await Hive.openBox<dynamic>(kAddressesBox);
      await box.addAll(<String>[walletA0, walletA1]);

      // Opening Wallet A migrates its existing 2 addresses into per-wallet
      // prefs.
      await ZenonAddressUtils.setAddresses(walletA);
      expect(kDefaultAddressList, <String>[walletA0, walletA1]);
      expect(
        fakePrefs.get(ZenonAddressUtils.walletAddressesStorageKey(walletA0)),
        isNotNull,
      );

      // Switching to Wallet B replaces kAddressesBox so Wallet A never leaks!
      await ZenonAddressUtils.setAddresses(walletB);
      expect(kDefaultAddressList, <String>[walletB0]);
      expect(box.values.toList(), <String>[walletB0]);

      // Switching back to Wallet A restores both of Wallet A's addresses.
      await ZenonAddressUtils.setAddresses(walletA);
      expect(kDefaultAddressList, <String>[walletA0, walletA1]);
      expect(box.values.toList(), <String>[walletA0, walletA1]);
    });

    test('setAddressLabels fills defaults for newly active wallet without '
        'overwriting custom labels of previous wallet', () async {
      final Box<dynamic> labelsBox = await Hive.openBox<dynamic>(
        kAddressLabelsBox,
      );
      await labelsBox.put(walletA0, 'Vault');

      kDefaultAddressList = <String?>[walletA0, walletA1];
      await ZenonAddressUtils.setAddressLabels();
      expect(kAddressLabelMap[walletA0], 'Vault');
      expect(kAddressLabelMap[walletA1], 'Address 2');

      // Switch to Wallet B — box is already non-empty, yet Wallet B gets
      // labels and kAddressLabelMap isolates to only the active wallet while
      // Wallet A's custom label remains preserved in kAddressLabelsBox!
      kDefaultAddressList = <String?>[walletB0, walletB1];
      await ZenonAddressUtils.setAddressLabels();
      expect(kAddressLabelMap[walletB0], 'Address 1');
      expect(kAddressLabelMap[walletB1], 'Address 2');
      expect(kAddressLabelMap.containsKey(walletA0), isFalse);
      expect(labelsBox.get(walletA0), 'Vault');

      // Switching back to Wallet A restores its custom label.
      kDefaultAddressList = <String?>[walletA0, walletA1];
      await ZenonAddressUtils.setAddressLabels();
      expect(kAddressLabelMap[walletA0], 'Vault');
    });

    test(
      'setDefaultAddress isolates selected address per wallet and falls '
      'back to index 0 when stored address belongs to another wallet',
      () async {
        // Wallet A selects Address 2.
        kDefaultAddressList = <String?>[walletA0, walletA1];
        await ZenonAddressUtils.persistDefaultAddress(walletA1);
        await ZenonAddressUtils.setDefaultAddress();
        expect(kSelectedAddress, walletA1);

        // Switch to Wallet B: global key holds walletA1 (not in Wallet B!) ->
        // MUST fall back to walletB0.
        kDefaultAddressList = <String?>[walletB0, walletB1];
        await ZenonAddressUtils.setDefaultAddress();
        expect(kSelectedAddress, walletB0);
        expect(fakePrefs.get(kDefaultAddressKey), walletB0);

        // Select walletB1 on Wallet B.
        await ZenonAddressUtils.persistDefaultAddress(walletB1);
        expect(
          fakePrefs.get(
            ZenonAddressUtils.walletDefaultAddressStorageKey(walletB0),
          ),
          walletB1,
        );

        // Switch back to Wallet A -> restores walletA1!
        kDefaultAddressList = <String?>[walletA0, walletA1];
        await ZenonAddressUtils.setDefaultAddress();
        expect(kSelectedAddress, walletA1);

        // Switch back to Wallet B -> restores walletB1!
        kDefaultAddressList = <String?>[walletB0, walletB1];
        await ZenonAddressUtils.setDefaultAddress();
        expect(kSelectedAddress, walletB1);
      },
    );

    test(
      'generateNewAddress resyncs kAddressesBox from kDefaultAddressList when '
      'the box is shorter than in-memory addresses',
      () async {
        const String walletA2 = 'z1qxemdeddedxplasmaxxxxxxxxxxxxxxxxsctrp';
        registerFallbackValue(Address.parse(walletA0));
        registerFallbackValue(
          const MultipleBalanceFetch(addresses: <String>[]),
        );

        final Zenon? previousZenon = zenon;
        final WalletFile? previousWalletFile = kWalletFile;
        final _MockZenon mockZenon = _MockZenon();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockMultipleBalanceBloc mockBalanceBloc =
            _MockMultipleBalanceBloc();
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockLedger.getUnreceivedBlocksByAddress(any())).thenAnswer(
          (_) async => AccountBlockList(count: 0, list: <AccountBlock>[]),
        );
        when(
          () => mockBalanceBloc.add(any<MultipleBalanceEvent>()),
        ).thenReturn(null);

        if (sl.isRegistered<MultipleBalanceBloc>()) {
          await sl.unregister<MultipleBalanceBloc>();
        }
        sl.registerSingleton<MultipleBalanceBloc>(mockBalanceBloc);
        zenon = mockZenon;
        addTearDown(() async {
          zenon = previousZenon;
          kWalletFile = previousWalletFile;
          if (sl.isRegistered<MultipleBalanceBloc>()) {
            await sl.unregister<MultipleBalanceBloc>();
          }
        });

        // Open both boxes, leaving kAddressesBox empty to simulate drift while
        // kDefaultAddressList holds Wallet A's existing 2 addresses.
        final Box<dynamic> addressesBox = await Hive.openBox<dynamic>(
          kAddressesBox,
        );
        await Hive.openBox<dynamic>(kAddressLabelsBox);
        kDefaultAddressList = <String?>[walletA0, walletA1];
        kWalletFile = _TestWalletFile(
          wallet: _FixedAddressWallet(<String>[walletA0, walletA1, walletA2]),
        );

        await ZenonAddressUtils.generateNewAddress();

        expect(kDefaultAddressList, <String>[walletA0, walletA1, walletA2]);
        expect(addressesBox.values.toList(), <String>[
          walletA0,
          walletA1,
          walletA2,
        ]);
        expect(
          fakePrefs.get(ZenonAddressUtils.walletAddressesStorageKey(walletA0)),
          <String>[walletA0, walletA1, walletA2],
        );
      },
    );
  });
}
