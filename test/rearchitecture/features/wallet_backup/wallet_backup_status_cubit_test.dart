import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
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

class _ThrowingSharedPrefsService extends SharedPrefsService {
  @override
  dynamic get(String key, {dynamic defaultValue}) => defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    throw StateError('Simulated SharedPrefs write failure');
  }
}

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockWalletFile extends Mock implements WalletFile {}

AccountInfo _accountInfo({
  required String address,
  BigInt? znn,
  BigInt? qsr,
  List<BalanceInfoListItem>? extraItems,
}) {
  return AccountInfo(
    address: address,
    blockCount: 1,
    balanceInfoList: <BalanceInfoListItem>[
      BalanceInfoListItem(token: kZnnCoin, balance: znn ?? BigInt.zero),
      BalanceInfoListItem(token: kQsrCoin, balance: qsr ?? BigInt.zero),
      ...?extraItems,
    ],
  );
}

AccountBlock _samplePendingBlock(String address) {
  return AccountBlock.fromJson(<String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': BlockTypeEnum.userSend.index,
    'hash': emptyHash.toString(),
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 10,
    },
    'address': address,
    'toAddress': address,
    'amount': '100000000',
    'tokenStandard': znnTokenStandard,
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': '',
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': kZnnCoin.toJson(),
  });
}

void main() {
  const String primaryAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String secondaryAddress = 'z1qxemdeddedxstakexxxxxxxxxxxxxxxxjv8v62';

  group('computeBackupUrgency', () {
    final DateTime baseTime = DateTime.utc(2026, 11, 29, 10);

    test('returns none for backed-up software wallet even when funded', () {
      expect(
        computeBackupUrgency(
          isBackedUp: true,
          hasNonZeroBalance: true,
          isHardwareWallet: false,
          now: baseTime,
        ),
        BackupUrgency.none,
      );
    });

    test('returns none for hardware wallet even if unbacked and funded', () {
      expect(
        computeBackupUrgency(
          isBackedUp: false,
          hasNonZeroBalance: true,
          isHardwareWallet: true,
          now: baseTime,
        ),
        BackupUrgency.none,
      );
    });

    test('returns gentle for unbacked wallet with zero balance', () {
      expect(
        computeBackupUrgency(
          isBackedUp: false,
          hasNonZeroBalance: false,
          isHardwareWallet: false,
          now: baseTime,
        ),
        BackupUrgency.gentle,
      );
    });

    test(
      'returns criticalFunded for unbacked wallet with non-zero balance',
      () {
        expect(
          computeBackupUrgency(
            isBackedUp: false,
            hasNonZeroBalance: true,
            isHardwareWallet: false,
            now: baseTime,
          ),
          BackupUrgency.criticalFunded,
        );
      },
    );

    test('returns gentle while 24h snooze window is active and escalates back '
        'to criticalFunded at and after snooze expiry', () {
      final DateTime snoozedUntil = baseTime.add(const Duration(hours: 24));

      // Inside snooze window -> gentle (never none).
      expect(
        computeBackupUrgency(
          isBackedUp: false,
          hasNonZeroBalance: true,
          isHardwareWallet: false,
          snoozedUntil: snoozedUntil,
          now: baseTime.add(const Duration(hours: 23, minutes: 59)),
        ),
        BackupUrgency.gentle,
      );

      // Exact expiry -> criticalFunded.
      expect(
        computeBackupUrgency(
          isBackedUp: false,
          hasNonZeroBalance: true,
          isHardwareWallet: false,
          snoozedUntil: snoozedUntil,
          now: snoozedUntil,
        ),
        BackupUrgency.criticalFunded,
      );

      // Past expiry -> criticalFunded.
      expect(
        computeBackupUrgency(
          isBackedUp: false,
          hasNonZeroBalance: true,
          isHardwareWallet: false,
          snoozedUntil: snoozedUntil,
          now: snoozedUntil.add(const Duration(minutes: 1)),
        ),
        BackupUrgency.criticalFunded,
      );
    });
  });

  group('WalletBackupStore', () {
    late _FakeSharedPrefsService prefs;
    late String? activeWalletPath;
    late DateTime currentNow;
    late WalletBackupStore store;

    setUp(() {
      prefs = _FakeSharedPrefsService();
      activeWalletPath = '/var/mobile/UUID-1/Documents/znn/wallet/alpha';
      currentNow = DateTime.utc(2026, 11, 29, 12);
      store = WalletBackupStore(
        prefsService: prefs,
        walletPathProvider: () => activeWalletPath,
        now: () => currentNow,
      );
    });

    test('persists exact JSON contract keyed by wallet filename', () async {
      await store.markCreatedUnbacked(createdAt: currentNow);

      const String expectedKey = 'wallet_backup_status_v1_alpha';
      expect(prefs.store.containsKey(expectedKey), isTrue);

      final Map<String, dynamic> decoded =
          jsonDecode(prefs.store[expectedKey] as String)
              as Map<String, dynamic>;
      expect(decoded, <String, Object?>{
        'isBackedUp': false,
        'createdAtMs': currentNow.millisecondsSinceEpoch,
        'snoozedUntilMs': null,
        'firstReceivePromptShown': false,
      });

      // Same wallet filename under a rotated iOS container UUID reads the same
      // record transparently.
      activeWalletPath = '/var/mobile/UUID-2/Documents/znn/wallet/alpha';
      final WalletBackupRecord? record = store.read();
      expect(record, isNotNull);
      expect(record!.isBackedUp, isFalse);
      expect(record.createdAtMs, currentNow.millisecondsSinceEpoch);
      expect(record.snoozedUntilMs, isNull);
      expect(record.firstReceivePromptShown, isFalse);
    });

    test(
      'scopes records by wallet filename so distinct wallets never collide',
      () async {
        await store.markCreatedUnbacked(
          walletPath: '/wallets/wallet_one',
          createdAt: currentNow,
        );
        await store.markBackedUp(walletPath: '/wallets/wallet_two');

        expect(
          store.read(walletPath: '/wallets/wallet_one')!.isBackedUp,
          isFalse,
        );
        expect(
          store.read(walletPath: '/wallets/wallet_two')!.isBackedUp,
          isTrue,
        );

        await store.clear(walletPath: '/wallets/wallet_one');
        expect(store.read(walletPath: '/wallets/wallet_one'), isNull);
        expect(
          store.read(walletPath: '/wallets/wallet_two')!.isBackedUp,
          isTrue,
        );
      },
    );

    test(
      'snooze sets 24h expiry without marking backed up and preserves flags',
      () async {
        await store.markCreatedUnbacked(createdAt: currentNow);
        await store.markFirstReceivePromptShown();
        await store.snooze(now: currentNow);

        final WalletBackupRecord record = store.read()!;
        expect(record.isBackedUp, isFalse);
        expect(record.firstReceivePromptShown, isTrue);
        expect(record.snoozedUntil, currentNow.add(const Duration(hours: 24)));

        // Marking backed up clears snooze while retaining createdAt and
        // firstReceivePromptShown.
        await store.markBackedUp();
        final WalletBackupRecord backed = store.read()!;
        expect(backed.isBackedUp, isTrue);
        expect(backed.snoozedUntilMs, isNull);
        expect(backed.firstReceivePromptShown, isTrue);

        // Snoozing an already backed-up wallet is a no-op.
        await store.snooze(now: currentNow);
        expect(store.read()!.isBackedUp, isTrue);
      },
    );
  });

  group('WalletBackupStatusCubit', () {
    late _FakeSharedPrefsService prefs;
    late String? activeWalletPath;
    late DateTime currentNow;
    late bool isHardwareWallet;
    late WalletBackupStore store;
    late _MockMultipleBalanceBloc balanceBloc;
    late _MockPendingTransactionsBloc pendingBloc;

    setUp(() {
      prefs = _FakeSharedPrefsService();
      activeWalletPath = '/wallets/primary_wallet';
      currentNow = DateTime.utc(2026, 11, 29, 12);
      isHardwareWallet = false;
      store = WalletBackupStore(
        prefsService: prefs,
        walletPathProvider: () => activeWalletPath,
        now: () => currentNow,
      );
      balanceBloc = _MockMultipleBalanceBloc();
      pendingBloc = _MockPendingTransactionsBloc();
      when(() => balanceBloc.state).thenReturn(const MultipleBalanceState());
      when(
        () => balanceBloc.stream,
      ).thenAnswer((_) => const Stream<MultipleBalanceState>.empty());
      when(() => pendingBloc.state).thenReturn(
        const InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.initial,
        ),
      );
      when(() => pendingBloc.stream).thenAnswer(
        (_) => const Stream<InfiniteListState<AccountBlock>>.empty(),
      );
    });

    tearDown(() async {
      await balanceBloc.close();
      await pendingBloc.close();
    });

    test(
      'treats missing record as backed up (none) for legacy/desktop wallets',
      () {
        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => isHardwareWallet,
          now: () => currentNow,
        );
        addTearDown(cubit.close);

        expect(cubit.state.isBackedUp, isTrue);
        expect(cubit.state.urgency, BackupUrgency.none);
      },
    );

    test(
      'transitions 0 balance -> gentle, funded derived address / ZTS / pending '
      '-> criticalFunded, 24h snooze -> gentle -> expires -> criticalFunded, '
      'markBackedUp -> none',
      () async {
        await store.markCreatedUnbacked(createdAt: currentNow);

        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => isHardwareWallet,
          now: () => currentNow,
        );
        addTearDown(cubit.close);

        // 0 balance -> gentle.
        expect(cubit.state.isBackedUp, isFalse);
        expect(cubit.state.urgency, BackupUrgency.gentle);

        // Non-zero balance on secondary derived address -> criticalFunded.
        cubit.updateBalances(<String, AccountInfo>{
          primaryAddress: _accountInfo(address: primaryAddress),
          secondaryAddress: _accountInfo(
            address: secondaryAddress,
            znn: BigInt.from(100000000),
          ),
        });
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);

        // 24h snooze active -> gentle (never backed up).
        await cubit.snooze();
        expect(cubit.state.isBackedUp, isFalse);
        expect(cubit.state.urgency, BackupUrgency.gentle);

        // Advance 23h -> still gentle.
        currentNow = currentNow.add(const Duration(hours: 23));
        cubit.refresh();
        expect(cubit.state.urgency, BackupUrgency.gentle);

        // Advance past 24h -> escalates back to criticalFunded.
        currentNow = currentNow.add(const Duration(hours: 2));
        cubit.refresh();
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);

        // Zero settled balance with pending incoming tx -> criticalFunded.
        cubit.updateBalances(<String, AccountInfo>{
          primaryAddress: _accountInfo(address: primaryAddress),
        });
        expect(cubit.state.urgency, BackupUrgency.gentle);
        cubit.updatePendingTransactions(<AccountBlock>[
          _samplePendingBlock(primaryAddress),
        ]);
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);

        // Zero settled + no pending, but non-zero ZTS token -> criticalFunded.
        cubit.updatePendingTransactions(const <AccountBlock>[]);
        final Token ztsToken = Token.fromJson(<String, dynamic>{
          'name': 'Test ZTS',
          'symbol': 'TST',
          'domain': 'test.example',
          'totalSupply': '1000',
          'decimals': 8,
          'owner': primaryAddress,
          'tokenStandard': TokenStandard.fromBytes(<int>[
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
            9,
            10,
          ]).toString(),
          'maxSupply': '1000',
          'isBurnable': true,
          'isMintable': true,
          'isUtility': true,
        });
        cubit.updateBalances(<String, AccountInfo>{
          primaryAddress: _accountInfo(
            address: primaryAddress,
            extraItems: <BalanceInfoListItem>[
              BalanceInfoListItem(token: ztsToken, balance: BigInt.one),
            ],
          ),
        });
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);

        // Mark backed up -> none.
        await cubit.markBackedUp();
        expect(cubit.state.isBackedUp, isTrue);
        expect(cubit.state.urgency, BackupUrgency.none);
      },
    );

    test(
      'fails closed (isBackedUp: false) when SharedPrefs record is missing but '
      'keystore file metadata carries mobileDeferredBackup: true',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'wallet_backup_fail_closed_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final String mnemonic = Mnemonic.generateMnemonic(128);
        final KeyStoreWalletFile mobileWallet = await KeyStoreWalletFile.create(
          mnemonic,
          'StrongPass1!',
          name: 'mobile_deferred',
          mobileDeferredBackup: true,
          walletDirectory: tempDir,
        );
        await mobileWallet.close();

        final WalletFileEntry? mobileEntry =
            await WalletUtils.readWalletFileEntry(mobileWallet.walletPath);
        expect(mobileEntry, isNotNull);
        expect(mobileEntry!.mobileDeferredBackup, isTrue);

        // No SharedPrefs record exists, yet keystore metadata forces
        // isBackedUp: false immediately (sync + async).
        activeWalletPath = mobileWallet.walletPath;
        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => false,
          now: () => currentNow,
        );
        addTearDown(cubit.close);

        expect(store.read(), isNull);
        expect(cubit.state.isBackedUp, isFalse);
        expect(cubit.state.urgency, BackupUrgency.gentle);

        // Once explicitly backed up in SharedPrefs, record overrides marker.
        await cubit.markBackedUp();
        expect(cubit.state.isBackedUp, isTrue);
        expect(cubit.state.urgency, BackupUrgency.none);

        // Standard desktop/legacy keystore without marker still defaults true.
        final String desktopMnemonic = Mnemonic.generateMnemonic(128);
        final KeyStoreWalletFile desktopWallet =
            await KeyStoreWalletFile.create(
              desktopMnemonic,
              'StrongPass1!',
              name: 'desktop_legacy',
              walletDirectory: tempDir,
            );
        await desktopWallet.close();

        final WalletFileEntry? desktopEntry =
            await WalletUtils.readWalletFileEntry(desktopWallet.walletPath);
        expect(desktopEntry, isNotNull);
        expect(desktopEntry!.mobileDeferredBackup, isFalse);

        activeWalletPath = desktopWallet.walletPath;
        final WalletBackupStatusCubit desktopCubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => false,
          now: () => currentNow,
        );
        addTearDown(desktopCubit.close);
        expect(desktopCubit.state.isBackedUp, isTrue);
        expect(desktopCubit.state.urgency, BackupUrgency.none);
      },
    );

    test(
      'escalates to criticalFunded when a secondary derived address has '
      'pending incoming transactions even while selected address has none',
      () async {
        await store.markCreatedUnbacked(createdAt: currentNow);

        List<String>? checkedAddresses;
        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => false,
          now: () => currentNow,
          derivedAddressesProvider: () => <String>[
            primaryAddress,
            secondaryAddress,
          ],
          checkPendingIncomingForAddresses: (List<String> addresses) async {
            checkedAddresses = addresses;
            return addresses.contains(secondaryAddress);
          },
        );
        addTearDown(cubit.close);

        await Future<void>.delayed(Duration.zero);
        expect(checkedAddresses, <String>[primaryAddress, secondaryAddress]);
        expect(cubit.state.hasPendingIncoming, isTrue);
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);
      },
    );

    test(
      'automatically recomputes urgency via Timer when snooze expires without '
      'manual refresh',
      () async {
        final WalletBackupStore realClockStore = WalletBackupStore(
          prefsService: prefs,
          walletPathProvider: () => activeWalletPath,
        );
        await realClockStore.markCreatedUnbacked();

        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: realClockStore,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => false,
          derivedAddressesProvider: () => const <String>[],
        );
        addTearDown(cubit.close);

        cubit.updateBalances(<String, AccountInfo>{
          primaryAddress: _accountInfo(
            address: primaryAddress,
            znn: BigInt.from(100000000),
          ),
        });
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);

        await cubit.snooze(duration: const Duration(milliseconds: 50));
        expect(cubit.state.urgency, BackupUrgency.gentle);

        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(cubit.state.urgency, BackupUrgency.criticalFunded);
      },
    );

    test(
      'returns none for hardware wallet even if store says unbacked',
      () async {
        await store.markCreatedUnbacked(createdAt: currentNow);
        isHardwareWallet = true;

        final WalletBackupStatusCubit cubit = WalletBackupStatusCubit(
          store: store,
          multipleBalanceBloc: balanceBloc,
          pendingTransactionsBloc: pendingBloc,
          isHardwareWalletProvider: () => isHardwareWallet,
          now: () => currentNow,
        );
        addTearDown(cubit.close);

        cubit.updateBalances(<String, AccountInfo>{
          primaryAddress: _accountInfo(
            address: primaryAddress,
            qsr: BigInt.from(500),
          ),
        });
        expect(cubit.state.urgency, BackupUrgency.none);
      },
    );
  });

  group('Wallet reset, auto-erase, and missing-file clearing hooks', () {
    late SharedPrefsService? previousPrefs;
    late String? previousWalletPath;
    late _FakeSharedPrefsService fakePrefs;

    setUp(() {
      previousPrefs = sharedPrefsService;
      previousWalletPath = kWalletPath;
      fakePrefs = _FakeSharedPrefsService();
      sharedPrefsService = fakePrefs;
    });

    tearDown(() {
      sharedPrefsService = previousPrefs;
      kWalletPath = previousWalletPath;
    });

    test(
      'SplashBloc reset preserves per-wallet backup status until wallet file '
      'deletion succeeds, then clears it',
      () async {
        const String walletPath = '/tmp/reset_target_wallet';
        kWalletPath = walletPath;
        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => walletPath,
        );
        await store.markCreatedUnbacked();
        expect(store.read(), isNotNull);

        bool stillPresentBeforeDelete = false;
        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (_) async {},
          deleteWeb3Cache: () async {},
          deleteHtlcDatabase: () async {},
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            stillPresentBeforeDelete = store.read()?.isBackedUp == false;
            kWalletPath = null;
          },
          clearBiometricCredential: () async {},
          getWalletPath: () => kWalletPath,
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );

        expect(stillPresentBeforeDelete, isTrue);
        expect(store.read(walletPath: walletPath), isNull);
      },
    );

    test(
      'WalletUnlockBloc keeps backup status until the wallet is erased, so an '
      'interrupted auto-erase still applies after a restart',
      () async {
        const String walletPath = '/tmp/auto_erase_wallet';
        final WalletBackupStore store = WalletBackupStore(
          prefsService: fakePrefs,
          walletPathProvider: () => walletPath,
        );
        await store.markCreatedUnbacked();

        int failedAttempts = 0;
        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => throw IncorrectPasswordException(),
          getWalletPath: () => walletPath,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => failedAttempts,
          saveNumFailedAttempts: (int n) async => failedAttempts = n,
          getAutoEraseWalletLimit: () => 2,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
          clearBiometricCredential: () async {},
        );
        addTearDown(bloc.close);

        // Stale biometric attempt must NOT clear backup status.
        bloc.add(
          WalletUnlockSubmitted(
            password: 'stale',
            incorrectPasswordTitle: 'Incorrect',
            unlockFailedTitle: 'Failed',
            ledgerErrorTitleBuilder: (String s) => s,
            fromBiometrics: true,
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>().having(
              (WalletUnlockState s) => s.status,
              'status',
              WalletUnlockStatus.failure,
            ),
          ),
        );
        expect(store.read(), isNotNull);

        // First manual failure (1 of 2) must NOT clear backup status.
        bloc.add(
          WalletUnlockSubmitted(
            password: 'wrong1',
            incorrectPasswordTitle: 'Incorrect',
            unlockFailedTitle: 'Failed',
            ledgerErrorTitleBuilder: (String s) => s,
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>().having(
              (WalletUnlockState s) => s.status,
              'status',
              WalletUnlockStatus.failure,
            ),
          ),
        );
        expect(store.read(), isNotNull);

        // Second manual failure (2 of 2) triggers auto-erase. The record must
        // stay until SplashBloc has deleted the wallet file: without it a
        // backed-up wallet could count as unbacked, which turns auto-erase off.
        bloc.add(
          WalletUnlockSubmitted(
            password: 'wrong2',
            incorrectPasswordTitle: 'Incorrect',
            unlockFailedTitle: 'Failed',
            ledgerErrorTitleBuilder: (String s) => s,
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>().having(
              (WalletUnlockState s) => s.status,
              'status',
              WalletUnlockStatus.autoEraseTriggered,
            ),
          ),
        );
        expect(store.read(), isNotNull);
      },
    );

    test('WalletUtils.setWalletPath clears stale backup status when mobile '
        'wallet file is missing on disk', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_utils_backup_clear_',
      );
      Hive.init(tempDir.path);
      addTearDown(() async {
        await Hive.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final Box<dynamic> box = await Hive.openBox<dynamic>(kKeyStoreBox);
      await box.put(0, 'missing_mobile_wallet');
      kWalletPath = null;

      final WalletBackupStore store = WalletBackupStore(
        prefsService: fakePrefs,
        walletPathProvider: () =>
            path.join(tempDir.path, 'missing_mobile_wallet'),
      );
      await store.markCreatedUnbacked();
      expect(store.read(), isNotNull);

      await WalletUtils.setWalletPath(
        capabilities: const RuntimePlatformCapabilities.ios(),
        walletDirectory: tempDir,
        fileExists: (_) => false,
        clearBiometricCredential: () async {},
      );

      expect(kWalletPath, isNull);
      expect(store.read(), isNull);
    });

    test('KeyStoreFileBloc persists isBackedUp: false before '
        'initWalletAfterDecryption so init failure leaves wallet '
        'unbacked', () async {
      const String walletPath = '/tmp/mobile_created_wallet';
      final WalletBackupStore store = WalletBackupStore(
        prefsService: fakePrefs,
        walletPathProvider: () => walletPath,
      );
      final _MockWalletFile createdHandle = _MockWalletFile();
      when(() => createdHandle.walletPath).thenReturn(walletPath);

      final KeyStoreFileBloc bloc = KeyStoreFileBloc(
        createKeyStoreWalletFile: (_, _) async {
          kWalletPath = walletPath;
        },
        initWalletAfterDecryption: (_) async {
          throw StateError('network/db init failed');
        },
        getWalletFile: () => createdHandle,
        getWalletPath: () => kWalletPath,
        backupStore: store,
      );
      addTearDown(bloc.close);

      bloc.add(
        const KeyStoreFileCreateRequested(
          mnemonic: 'abandon abandon abandon',
          password: 'StrongPassword1!',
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

      expect(store.read(walletPath: walletPath)?.isBackedUp, isFalse);
    });

    test(
      'KeyStoreFileBloc passes mobileDeferredBackup: true and still succeeds '
      'when SharedPrefs markCreatedUnbacked throws',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'keystore_bloc_deferred_meta_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        bool? passedMobileDeferred;
        KeyStoreWalletFile? created;
        final _ThrowingSharedPrefsService throwingPrefs =
            _ThrowingSharedPrefsService();
        final WalletBackupStore throwingStore = WalletBackupStore(
          prefsService: throwingPrefs,
          walletPathProvider: () => created?.walletPath,
        );

        final KeyStoreFileBloc bloc = KeyStoreFileBloc(
          createKeyStoreWalletFileWithMetadata:
              (
                String mnemonic,
                String password, {
                String? name,
                bool mobileDeferredBackup = false,
              }) async {
                passedMobileDeferred = mobileDeferredBackup;
                created = await KeyStoreWalletFile.create(
                  mnemonic,
                  password,
                  name: name ?? 'deferred_wallet',
                  mobileDeferredBackup: mobileDeferredBackup,
                  walletDirectory: tempDir,
                );
                kWalletPath = created!.walletPath;
              },
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => created,
          getWalletPath: () => kWalletPath,
          backupStore: throwingStore,
        );
        addTearDown(() async {
          await bloc.close();
          await created?.close();
        });

        bloc.add(
          KeyStoreFileCreateRequested(
            mnemonic: Mnemonic.generateMnemonic(128),
            password: 'StrongPassword1!',
            markCreatedUnbacked: true,
          ),
        );
        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<KeyStoreFileLoading>(),
            isA<KeyStoreFileSuccess>(),
          ]),
        );

        expect(passedMobileDeferred, isTrue);
        final WalletFileEntry? entry = await WalletUtils.readWalletFileEntry(
          created!.walletPath,
        );
        expect(entry?.mobileDeferredBackup, isTrue);
      },
    );

    test('SplashBloc reset of Wallet A preserves Wallet B isBackedUp: false '
        'across kSharedPrefsBox wipe', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'wallet_backup_reset_preserve_',
      );
      Hive.init(tempDir.path);
      addTearDown(() async {
        await Hive.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final SharedPrefsService realPrefs =
          (await SharedPrefsService.getInstance())!;
      sharedPrefsService = realPrefs;

      final String walletAPath = path.join(tempDir.path, 'wallet_a');
      final String walletBPath = path.join(tempDir.path, 'wallet_b');
      File(walletAPath).writeAsStringSync('{}');
      File(walletBPath).writeAsStringSync('{}');

      final WalletBackupStore store = WalletBackupStore(
        prefsService: realPrefs,
      );
      await store.markCreatedUnbacked(walletPath: walletAPath);
      await store.markCreatedUnbacked(walletPath: walletBPath);

      kWalletPath = walletAPath;

      final SplashBloc bloc = SplashBloc(
        setWalletInitIncomplete: () {},
        clearLastNotification: () async {},
        stopWebSocketClient: () {},
        clearAutoReceivePool: () {},
        stopHtlcSwapSync: () async {},
        closeHtlcSwapStorage: () async {},
        deleteWeb3Cache: () async {},
        deleteHtlcDatabase: () async {},
        deleteLegacyHtlcBoxes: () async {},
        clearBiometricCredential: () async {},
        discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);

      bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async {
            await realPrefs.checkIfBoxIsOpen();
          },
        ),
      );
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(store.read(walletPath: walletAPath), isNull);
      expect(store.read(walletPath: walletBPath)?.isBackedUp, isFalse);
    });

    test('unused mock wallet helper type check', () {
      final _MockWalletFile mockFile = _MockWalletFile();
      when(() => mockFile.isHardwareWallet).thenReturn(false);
      expect(mockFile.isHardwareWallet, isFalse);
    });
  });
}
