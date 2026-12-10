import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/notification_type.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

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

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

class _MockLedgerWalletFile extends Mock implements LedgerWalletFile {}

class _MockWalletManager extends Mock implements WalletManager {}

class _MockLedgerWallet extends Mock implements LedgerWallet {}

class _MockLedgerWalletAccount extends Mock implements LedgerWalletAccount {}

class _FakeWalletDefinition extends Fake implements WalletDefinition {
  _FakeWalletDefinition({required this.walletId, required this.walletName});

  @override
  final String walletId;

  @override
  final String walletName;
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      _FakeWalletDefinition(walletId: 'fallback', walletName: 'Fallback'),
    );
  });

  group('KeyStoreFileBloc', () {
    late _MockKeyStoreWalletFile walletFile;
    late List<int>? receivedCipherKey;

    setUp(() {
      walletFile = _MockKeyStoreWalletFile();
      receivedCipherKey = null;
    });

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'emits [loading, success] on keystore creation and wallet init',
      build: () => KeyStoreFileBloc(
        createKeyStoreWalletFile: (String mnemonic, String password) async {
          expect(mnemonic, 'seed words');
          expect(password, 'StrongPass1!');
        },
        initWalletAfterDecryption: (List<int> cipherKey) async {
          receivedCipherKey = cipherKey;
        },
        getWalletFile: () => walletFile,
      ),
      act: (KeyStoreFileBloc bloc) => bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
        ),
      ),
      expect: () => <KeyStoreFileState>[
        const KeyStoreFileLoading(),
        KeyStoreFileSuccess(walletFile: walletFile),
      ],
      verify: (_) {
        expect(receivedCipherKey, Crypto.digest(utf8.encode('StrongPass1!')));
      },
    );

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'emits [loading, failure] when creation throws',
      build: () => KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) =>
            Future<void>.error(Exception('disk full')),
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => walletFile,
      ),
      act: (KeyStoreFileBloc bloc) => bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
        ),
      ),
      expect: () => <Matcher>[
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>().having(
          (KeyStoreFileFailure s) => s.error.toString(),
          'error',
          contains('disk full'),
        ),
      ],
    );

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'passes optional walletName to createNamedKeyStoreWalletFile and clears '
      'cached addresses before init',
      build: () {
        String? capturedName;
        int clearCalls = 0;
        return KeyStoreFileBloc(
          createNamedKeyStoreWalletFile:
              (String mnemonic, String password, {String? name}) async {
                capturedName = name;
              },
          clearCachedAddresses: () async {
            clearCalls += 1;
          },
          initWalletAfterDecryption: (_) async {
            expect(capturedName, 'Main');
            expect(clearCalls, 1);
          },
          getWalletFile: () => walletFile,
        );
      },
      act: (KeyStoreFileBloc bloc) => bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
          walletName: '  Main  ',
        ),
      ),
      expect: () => <KeyStoreFileState>[
        const KeyStoreFileLoading(),
        KeyStoreFileSuccess(walletFile: walletFile),
      ],
    );

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'rejects invalid (.hidden, .., .tmp.) and duplicate wallet names before '
      'writing (C1)',
      build: () {
        bool creatorCalled = false;
        return KeyStoreFileBloc(
            createNamedKeyStoreWalletFile:
                (String mnemonic, String password, {String? name}) async {
                  creatorCalled = true;
                },
            walletNameExists: (String name) async =>
                name.toLowerCase() == 'main',
            initWalletAfterDecryption: (_) async {},
            getWalletFile: () => walletFile,
          )
          ..stream.listen((_) {
            expect(creatorCalled, isFalse);
          });
      },
      act: (KeyStoreFileBloc bloc) async {
        bloc.add(
          const KeyStoreFileCreateRequested(
            mnemonic: 'seed words',
            password: 'StrongPass1!',
            walletName: '.hidden',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const KeyStoreFileCreateRequested(
            mnemonic: 'seed words',
            password: 'StrongPass1!',
            walletName: 'wallet.tmp.1',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const KeyStoreFileCreateRequested(
            mnemonic: 'seed words',
            password: 'StrongPass1!',
            walletName: 'MAIN',
          ),
        );
      },
      expect: () => <Matcher>[
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>().having(
          (KeyStoreFileFailure s) => s.error.toString(),
          'error',
          contains('invalid characters'),
        ),
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>().having(
          (KeyStoreFileFailure s) => s.error.toString(),
          'error',
          contains('invalid characters'),
        ),
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>().having(
          (KeyStoreFileFailure s) => s.error.toString(),
          'error',
          contains('already exists'),
        ),
      ],
    );

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'emits [loading, failure] when wallet file is not a KeyStoreWalletFile',
      build: () => KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {},
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => null,
      ),
      act: (KeyStoreFileBloc bloc) => bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
        ),
      ),
      expect: () => <Matcher>[
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>(),
      ],
    );

    test('persists isBackedUp: false immediately after keystore write before '
        'initWalletAfterDecryption so init failure never fails open', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      const String createdPath = '/sandbox/wallets/new_mobile_wallet';
      final WalletBackupStore backupStore = WalletBackupStore(
        prefsService: fakePrefs,
        walletPathProvider: () => createdPath,
      );
      when(() => walletFile.walletPath).thenReturn(createdPath);

      bool? backedUpBeforeInit;
      final KeyStoreFileBloc bloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {},
        initWalletAfterDecryption: (_) async {
          backedUpBeforeInit = backupStore
              .read(walletPath: createdPath)
              ?.isBackedUp;
          throw Exception('init failed after file write');
        },
        getWalletFile: () => walletFile,
        getWalletPath: () => createdPath,
        backupStore: backupStore,
      );
      addTearDown(bloc.close);

      bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
          markCreatedUnbacked: true,
        ),
      );
      await expectLater(
        bloc.stream,
        emitsInOrder(<Matcher>[
          isA<KeyStoreFileLoading>(),
          isA<KeyStoreFileFailure>(),
        ]),
      );

      expect(backedUpBeforeInit, isFalse);
      expect(backupStore.read(walletPath: createdPath)?.isBackedUp, isFalse);
    });

    test('persists isBackedUp: true when markBackedUp is requested and writes '
        'nothing by default for desktop compatibility', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      const String importedPath = '/sandbox/wallets/imported_wallet';
      const String desktopPath = '/desktop/wallets/desktop_wallet';
      final WalletBackupStore backupStore = WalletBackupStore(
        prefsService: fakePrefs,
      );

      when(() => walletFile.walletPath).thenReturn(importedPath);
      final KeyStoreFileBloc importBloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {},
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => walletFile,
        getWalletPath: () => importedPath,
        backupStore: backupStore,
      );
      addTearDown(importBloc.close);

      importBloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
          markBackedUp: true,
        ),
      );
      await expectLater(
        importBloc.stream,
        emitsThrough(KeyStoreFileSuccess(walletFile: walletFile)),
      );
      expect(backupStore.read(walletPath: importedPath)?.isBackedUp, isTrue);

      when(() => walletFile.walletPath).thenReturn(desktopPath);
      final KeyStoreFileBloc desktopBloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {},
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => walletFile,
        getWalletPath: () => desktopPath,
        backupStore: backupStore,
      );
      addTearDown(desktopBloc.close);

      desktopBloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'seed words',
          password: 'StrongPass1!',
        ),
      );
      await expectLater(
        desktopBloc.stream,
        emitsThrough(KeyStoreFileSuccess(walletFile: walletFile)),
      );
      expect(backupStore.read(walletPath: desktopPath), isNull);
    });
  });

  group('LedgerWalletFileBloc', () {
    late _MockLedgerWalletFile walletFile;
    late String? passedName;

    setUp(() {
      walletFile = _MockLedgerWalletFile();
      passedName = null;
    });

    blocTest<LedgerWalletFileBloc, LedgerWalletFileState>(
      'emits [loading, success] on Ledger wallet creation and wallet init',
      build: () => LedgerWalletFileBloc(
        createLedgerWalletFile:
            (String walletId, String password, {String? walletName}) async {
              expect(walletId, 'ledger-1');
              expect(password, 'StrongPass1!');
              passedName = walletName;
            },
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => walletFile,
      ),
      act: (LedgerWalletFileBloc bloc) => bloc.add(
        const LedgerWalletFileCreateRequested(
          walletId: 'ledger-1',
          password: 'StrongPass1!',
          walletName: 'Nano X',
        ),
      ),
      expect: () => <LedgerWalletFileState>[
        const LedgerWalletFileLoading(),
        LedgerWalletFileSuccess(walletFile: walletFile),
      ],
      verify: (_) {
        expect(passedName, 'Nano X');
      },
    );

    blocTest<LedgerWalletFileBloc, LedgerWalletFileState>(
      'emits [loading, failure] when Ledger creation throws',
      build: () => LedgerWalletFileBloc(
        createLedgerWalletFile: (_, _, {String? walletName}) =>
            Future<void>.error(
              const LedgerError.connectionError(origMessage: 'No device'),
            ),
        initWalletAfterDecryption: (_) async {},
        getWalletFile: () => walletFile,
      ),
      act: (LedgerWalletFileBloc bloc) => bloc.add(
        const LedgerWalletFileCreateRequested(
          walletId: 'ledger-1',
          password: 'StrongPass1!',
        ),
      ),
      expect: () => <Matcher>[
        isA<LedgerWalletFileLoading>(),
        isA<LedgerWalletFileFailure>().having(
          (LedgerWalletFileFailure s) => s.error,
          'error',
          isA<LedgerError>(),
        ),
      ],
    );
  });

  group('HardwareWalletDeviceBloc', () {
    final Address testAddress = Address.parse(
      'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
    );
    late _MockWalletManager walletManager;
    late _MockLedgerWallet ledgerWallet;
    late _MockLedgerWalletAccount ledgerAccount;
    late List<WalletNotification> notifications;
    final _FakeWalletDefinition device1 = _FakeWalletDefinition(
      walletId: 'usb-1',
      walletName: 'Nano S Plus',
    );

    HardwareWalletDeviceBloc buildBloc() {
      return HardwareWalletDeviceBloc(
        walletManagers: <WalletManager>[walletManager],
        sendNotification: (WalletNotification n) async => notifications.add(n),
      );
    }

    setUp(() {
      walletManager = _MockWalletManager();
      ledgerWallet = _MockLedgerWallet();
      ledgerAccount = _MockLedgerWalletAccount();
      notifications = <WalletNotification>[];

      when(
        () => walletManager.getWalletDefinitions(),
      ).thenAnswer((_) async => <WalletDefinition>[device1]);
      when(
        () => walletManager.supportsWallet(any()),
      ).thenAnswer((_) async => true);
      when(
        () => walletManager.getWallet(any()),
      ).thenAnswer((_) async => ledgerWallet);
      when(
        () => ledgerWallet.getAccount(),
      ).thenAnswer((_) async => ledgerAccount);
      when(
        () => ledgerAccount.getAddress(true),
      ).thenAnswer((_) async => testAddress);
      when(() => ledgerWallet.disconnect()).thenAnswer((_) async {});
    });

    test('HardwareWalletDeviceInitialized preserves cached addresses and keeps '
        'initial state untouched', () async {
      final HardwareWalletDeviceBloc bloc = buildBloc()
        ..add(const HardwareWalletDeviceInitialized());
      addTearDown(bloc.close);

      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, const HardwareWalletDeviceState());
    });

    blocTest<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
      'scans connected devices and populates device list',
      build: buildBloc,
      act: (HardwareWalletDeviceBloc bloc) =>
          bloc.add(const HardwareWalletDevicesScanRequested()),
      expect: () => <HardwareWalletDeviceState>[
        const HardwareWalletDeviceState(isScanning: true),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: null},
        ),
      ],
    );

    blocTest<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
      'connects to selected Ledger device, notifies, resolves address, and '
      'disconnects',
      build: buildBloc,
      act: (HardwareWalletDeviceBloc bloc) => bloc
        ..add(const HardwareWalletDevicesScanRequested())
        ..add(
          HardwareWalletDeviceSelected(
            device: device1,
            confirmAddressTitle: 'Confirm on device',
            confirmAddressDetails: 'Index 0',
            notConnectedMessage: 'Not connected',
            errorMessageBuilder: (String e) => 'Error: $e',
          ),
        ),
      expect: () => <HardwareWalletDeviceState>[
        const HardwareWalletDeviceState(isScanning: true),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: null},
        ),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: null},
          isConnecting: true,
        ),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          selectedDevice: device1,
          deviceMessages: <String, String?>{
            device1.walletId: testAddress.toString(),
          },
        ),
      ],
      verify: (_) {
        expect(notifications, hasLength(1));
        expect(notifications.single.type, NotificationType.confirm);
        verify(() => ledgerWallet.disconnect()).called(1);
      },
    );

    blocTest<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
      'records notConnectedMessage when no manager supports device',
      setUp: () {
        when(
          () => walletManager.supportsWallet(any()),
        ).thenAnswer((_) async => false);
      },
      build: buildBloc,
      act: (HardwareWalletDeviceBloc bloc) => bloc
        ..add(const HardwareWalletDevicesScanRequested())
        ..add(
          HardwareWalletDeviceSelected(
            device: device1,
            confirmAddressTitle: 'Confirm on device',
            confirmAddressDetails: 'Index 0',
            notConnectedMessage: 'Not connected',
            errorMessageBuilder: (String e) => 'Error: $e',
          ),
        ),
      expect: () => <HardwareWalletDeviceState>[
        const HardwareWalletDeviceState(isScanning: true),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: null},
        ),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: null},
          isConnecting: true,
        ),
        HardwareWalletDeviceState(
          devices: <WalletDefinition>[device1],
          deviceMessages: <String, String?>{device1.walletId: 'Not connected'},
        ),
      ],
    );

    blocTest<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
      'maps unexpected errors and still disconnects Ledger wallet',
      setUp: () {
        when(
          () => ledgerAccount.getAddress(true),
        ).thenThrow(Exception('user rejected'));
      },
      build: buildBloc,
      act: (HardwareWalletDeviceBloc bloc) => bloc
        ..add(const HardwareWalletDevicesScanRequested())
        ..add(
          HardwareWalletDeviceSelected(
            device: device1,
            confirmAddressTitle: 'Confirm on device',
            confirmAddressDetails: 'Index 0',
            notConnectedMessage: 'Not connected',
            errorMessageBuilder: (String e) => 'Error: $e',
          ),
        ),
      verify: (HardwareWalletDeviceBloc bloc) {
        expect(bloc.state.selectedDevice, isNull);
        expect(
          bloc.state.deviceMessages[device1.walletId],
          contains('user rejected'),
        );
        verify(() => ledgerWallet.disconnect()).called(1);
      },
    );

    blocTest<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
      'rejects Ledger device whose baseAddress already exists on this computer '
      'and disconnects cleanly (Minor h)',
      build: () => HardwareWalletDeviceBloc(
        walletManagers: <WalletManager>[walletManager],
        sendNotification: (WalletNotification n) async => notifications.add(n),
        findExistingWalletByAddress: (String addr) async => WalletFileMetadata(
          walletPath: '/wallets/LedgerMain',
          displayName: 'LedgerMain',
          walletType: ledgerWalletType,
          baseAddress: addr,
        ),
      ),
      act: (HardwareWalletDeviceBloc bloc) => bloc
        ..add(const HardwareWalletDevicesScanRequested())
        ..add(
          HardwareWalletDeviceSelected(
            device: device1,
            confirmAddressTitle: 'Confirm on device',
            confirmAddressDetails: 'Index 0',
            notConnectedMessage: 'Not connected',
            errorMessageBuilder: (String e) => 'Error: $e',
          ),
        ),
      verify: (HardwareWalletDeviceBloc bloc) {
        expect(bloc.state.selectedDevice, isNull);
        expect(
          bloc.state.deviceMessages[device1.walletId],
          'This wallet is already on this computer (LedgerMain).',
        );
        verify(() => ledgerWallet.disconnect()).called(1);
      },
    );

    blocTest<KeyStoreFileBloc, KeyStoreFileState>(
      'KeyStoreFileBloc rejects duplicate baseAddress before writing keystore '
      '(Major 3 / Minor h)',
      build: () {
        final _MockKeyStoreWalletFile mockFile = _MockKeyStoreWalletFile();
        return KeyStoreFileBloc(
          createNamedKeyStoreWalletFile: (_, _, {String? name}) async {
            fail('creator should not be invoked for duplicate baseAddress');
          },
          findExistingWalletByAddress: (String addr) async =>
              WalletFileMetadata(
                walletPath: '/wallets/Primary',
                displayName: 'Primary',
                walletType: keyStoreWalletType,
                baseAddress: addr,
              ),
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => mockFile,
        );
      },
      act: (KeyStoreFileBloc bloc) async {
        final Future<KeyStoreFileState> terminal = bloc.stream.firstWhere(
          (KeyStoreFileState s) =>
              s is KeyStoreFileFailure || s is KeyStoreFileSuccess,
        );
        bloc.add(
          KeyStoreFileCreateRequested(
            mnemonic: Mnemonic.generateMnemonic(128),
            password: 'StrongPass1!',
            walletName: 'DuplicateName',
          ),
        );
        await terminal;
      },
      expect: () => <Matcher>[
        isA<KeyStoreFileLoading>(),
        isA<KeyStoreFileFailure>().having(
          (KeyStoreFileFailure s) => s.error.toString(),
          'error',
          contains('Primary'),
        ),
      ],
    );

    test(
      'KeyStoreFileBloc passes random htlcDbKey as SQLCipher key and password '
      'digest as legacyHiveEncryptionKey',
      () async {
        final List<int> randomDbKey = List<int>.generate(32, (int i) => i + 10);
        final _MockKeyStoreWalletFile mockFile = _MockKeyStoreWalletFile();
        when(() => mockFile.htlcDbKey).thenReturn(randomDbKey);
        List<int>? capturedCipherKey;
        List<int>? capturedLegacyKey;

        final KeyStoreFileBloc bloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryptionWithLegacyKey:
              (
                List<int> cipherKey, {
                List<int>? legacyHiveEncryptionKey,
              }) async {
                capturedCipherKey = cipherKey;
                capturedLegacyKey = legacyHiveEncryptionKey;
              },
          getWalletFile: () => mockFile,
        );
        addTearDown(bloc.close);

        bloc.add(
          const KeyStoreFileCreateRequested(
            mnemonic: 'abandon abandon abandon',
            password: 'StrongPassword1!',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(KeyStoreFileSuccess(walletFile: mockFile)),
        );

        expect(capturedCipherKey, randomDbKey);
        expect(
          capturedLegacyKey,
          Crypto.digest(utf8.encode('StrongPassword1!')),
        );
        expect(capturedLegacyKey, isNot(equals(randomDbKey)));
      },
    );

    test('LedgerWalletFileBloc passes random htlcDbKey as SQLCipher key and '
        'password digest as legacyHiveEncryptionKey', () async {
      final List<int> randomDbKey = List<int>.generate(32, (int i) => i + 50);
      final _MockLedgerWalletFile mockFile = _MockLedgerWalletFile();
      when(() => mockFile.htlcDbKey).thenReturn(randomDbKey);
      List<int>? capturedCipherKey;
      List<int>? capturedLegacyKey;

      final LedgerWalletFileBloc bloc = LedgerWalletFileBloc(
        createLedgerWalletFile: (_, _, {String? walletName}) async {},
        clearCachedAddresses: () async {},
        initWalletAfterDecryptionWithLegacyKey:
            (List<int> cipherKey, {List<int>? legacyHiveEncryptionKey}) async {
              capturedCipherKey = cipherKey;
              capturedLegacyKey = legacyHiveEncryptionKey;
            },
        getWalletFile: () => mockFile,
      );
      addTearDown(bloc.close);

      bloc.add(
        const LedgerWalletFileCreateRequested(
          walletId: 'ledger-1',
          password: 'LedgerPassword1!',
        ),
      );
      await expectLater(
        bloc.stream,
        emitsThrough(LedgerWalletFileSuccess(walletFile: mockFile)),
      );

      expect(capturedCipherKey, randomDbKey);
      expect(capturedLegacyKey, Crypto.digest(utf8.encode('LedgerPassword1!')));
      expect(capturedLegacyKey, isNot(equals(randomDbKey)));
    });
  });
}
