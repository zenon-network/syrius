import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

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

void main() {
  group('WalletUnlockBloc', () {
    late _MockWalletFile walletFile;
    late bool walletInitCompleted;
    late int failedAttempts;
    late int autoEraseLimit;
    late String? walletPath;
    late WalletFile? storedWalletFile;
    late List<int>? receivedCipherKey;
    late int fetchBalanceCalls;
    late int afterInitCalls;
    late String? unlockedPassword;
    late List<(Object, String)> sentNotifications;

    WalletUnlockSubmitted buildEvent([String password = 'Password1!']) {
      return WalletUnlockSubmitted(
        password: password,
        incorrectPasswordTitle: 'Incorrect password',
        unlockFailedTitle: 'Unlock failed',
        ledgerErrorTitleBuilder: (String details) => 'Ledger: $details',
      );
    }

    WalletUnlockBloc buildBloc({
      Future<WalletFile> Function(String path, String password)? decryptWallet,
      Future<void> Function(List<int> cipherKey)? initWallet,
      Future<void> Function(int numAttempts)? saveNumFailedAttempts,
      Future<void> Function(Object error, String title)? sendErrorNotification,
      void Function()? afterInitCallback,
    }) {
      return WalletUnlockBloc(
        afterUnlockCallback: (String password) async {
          unlockedPassword = password;
        },
        afterInitCallback: afterInitCallback ?? () => afterInitCalls += 1,
        decryptWallet: decryptWallet ?? (_, _) async => walletFile,
        initWalletAfterDecryption:
            initWallet ??
            (List<int> cipherKey) async {
              receivedCipherKey = cipherKey;
              walletInitCompleted = true;
            },
        getWalletPath: () => walletPath,
        setWalletFile: (WalletFile file) => storedWalletFile = file,
        isWalletInitCompleted: () => walletInitCompleted,
        getNumFailedAttempts: () => failedAttempts,
        saveNumFailedAttempts:
            saveNumFailedAttempts ??
            (int value) async {
              failedAttempts = value;
            },
        getAutoEraseWalletLimit: () => autoEraseLimit,
        onFetchBalances: () => fetchBalanceCalls += 1,
        sendErrorNotification:
            sendErrorNotification ??
            (Object error, String title) async {
              sentNotifications.add((error, title));
            },
      );
    }

    setUp(() {
      walletFile = _MockWalletFile();
      walletInitCompleted = false;
      failedAttempts = 0;
      autoEraseLimit = 3;
      walletPath = '/tmp/wallet';
      storedWalletFile = null;
      receivedCipherKey = null;
      fetchBalanceCalls = 0;
      afterInitCalls = 0;
      unlockedPassword = null;
      sentNotifications = <(Object, String)>[];
    });

    test(
      'computes initial remaining attempts from limit and failed attempts',
      () {
        failedAttempts = 1;
        autoEraseLimit = 3;
        final WalletUnlockBloc bloc = buildBloc();
        addTearDown(bloc.close);

        expect(bloc.state, const WalletUnlockState(remainingAttempts: 2));
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'ignores empty password submission',
      build: buildBloc,
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('')),
      expect: () => const <WalletUnlockState>[],
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'runs first-time initialization flow on initial unlock',
      setUp: () {
        failedAttempts = 2;
      },
      build: buildBloc,
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('MyPass123!')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 1,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.initializing,
          remainingAttempts: 1,
          nonce: 2,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.success,
          remainingAttempts: 3,
          nonce: 3,
        ),
      ],
      verify: (_) {
        expect(storedWalletFile, walletFile);
        expect(receivedCipherKey, Crypto.digest(utf8.encode('MyPass123!')));
        expect(fetchBalanceCalls, 1);
        expect(afterInitCalls, 1);
        expect(unlockedPassword, isNull);
        expect(failedAttempts, 0);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'runs subsequent unlock callback when wallet is already initialized',
      setUp: () {
        walletInitCompleted = true;
        failedAttempts = 1;
      },
      build: buildBloc,
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('MyPass123!')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 2,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.success,
          remainingAttempts: 3,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(unlockedPassword, 'MyPass123!');
        expect(receivedCipherKey, isNull);
        expect(afterInitCalls, 0);
        expect(failedAttempts, 0);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'increments failed attempts on IncorrectPasswordException',
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 1);
        expect(sentNotifications, hasLength(1));
        expect(sentNotifications.single.$2, 'Incorrect password');
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'triggers auto-erase when failed attempts reach limit',
      setUp: () {
        failedAttempts = 2;
        autoEraseLimit = 3;
      },
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 1,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 3);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'reports LedgerError without incrementing failed attempts',
      build: () => buildBloc(
        decryptWallet: (_, _) => Future<WalletFile>.error(
          const LedgerError.connectionError(origMessage: 'Device disconnected'),
        ),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('MyPass123!')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 0);
        expect(sentNotifications, hasLength(1));
        expect(sentNotifications.single.$2, startsWith('Ledger: '));
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'reports generic unlock failure when wallet path is null',
      setUp: () {
        walletPath = null;
      },
      build: buildBloc,
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('MyPass123!')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 0);
        expect(sentNotifications, hasLength(1));
        expect(sentNotifications.single.$2, 'Unlock failed');
      },
    );

    test('drops concurrent unlock submissions while busy', () async {
      int decryptCalls = 0;
      final Completer<WalletFile> completer = Completer<WalletFile>();
      walletInitCompleted = true;

      final WalletUnlockBloc bloc = buildBloc(
        decryptWallet: (_, _) {
          decryptCalls += 1;
          return completer.future;
        },
      );
      addTearDown(bloc.close);

      bloc
        ..add(buildEvent('first'))
        ..add(buildEvent('second'));

      await Future<void>.delayed(Duration.zero);
      completer.complete(walletFile);
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.success,
          ),
        ),
      );

      expect(decryptCalls, 1);
    });

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'runs afterInitCallback before failed-attempt reset even if reset throws',
      build: () => buildBloc(
        afterInitCallback: () => afterInitCalls += 1,
        saveNumFailedAttempts: (_) =>
            Future<void>.error(StateError('prefs write failed')),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('MyPass123!')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.initializing,
          remainingAttempts: 3,
          nonce: 2,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 3,
        ),
      ],
      errors: () => <Matcher>[isA<StateError>()],
      verify: (_) {
        expect(afterInitCalls, 1);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'emits failure and reports error when attempt persistence fails below '
      'limit',
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
        saveNumFailedAttempts: (_) =>
            Future<void>.error(StateError('disk full')),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 2,
        ),
      ],
      errors: () => <Matcher>[
        isA<IncorrectPasswordException>(),
        isA<StateError>(),
      ],
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'still emits autoEraseTriggered when attempt persistence fails at limit',
      setUp: () {
        failedAttempts = 2;
        autoEraseLimit = 3;
      },
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
        saveNumFailedAttempts: (_) =>
            Future<void>.error(StateError('disk full')),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 1,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 2,
        ),
      ],
      errors: () => <Matcher>[
        isA<IncorrectPasswordException>(),
        isA<StateError>(),
      ],
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'still emits failure when error notification itself throws',
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
        sendErrorNotification: (_, _) =>
            Future<void>.error(StateError('notify failed')),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 2,
        ),
      ],
      errors: () => <Matcher>[
        isA<IncorrectPasswordException>(),
        isA<StateError>(),
      ],
      verify: (_) {
        expect(failedAttempts, 1);
      },
    );

    test(
      'default setWalletFile closes previously active distinct kWalletFile on '
      'unlock',
      () async {
        final WalletFile? originalWalletFile = kWalletFile;
        addTearDown(() {
          kWalletFile = originalWalletFile;
        });

        final _MockWalletFile previousWalletFile = _MockWalletFile();
        when(previousWalletFile.close).thenAnswer((_) async {});
        when(walletFile.close).thenAnswer((_) async {});
        kWalletFile = previousWalletFile;
        walletInitCompleted = true;

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => walletFile,
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/wallet',
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
        );
        addTearDown(bloc.close);

        bloc.add(buildEvent('MyPass123!'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>().having(
              (WalletUnlockState s) => s.status,
              'status',
              WalletUnlockStatus.success,
            ),
          ),
        );

        expect(kWalletFile, same(walletFile));
        verify(previousWalletFile.close).called(1);
        verifyNever(walletFile.close);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'never triggers auto-erase when autoEraseLimit is disabled (0)',
      setUp: () {
        autoEraseLimit = 0;
        failedAttempts = 5;
      },
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('bad')),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 0,
          autoEraseEnabled: false,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 0,
          autoEraseEnabled: false,
          nonce: 2,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 6);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'WalletUnlockWalletChanged clears transient failure status without '
      'resetting failed attempts or weakening auto-erase threshold',
      setUp: () {
        failedAttempts = 1;
        autoEraseLimit = 3;
      },
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
      ),
      act: (WalletUnlockBloc bloc) async {
        bloc.add(buildEvent('bad-1'));
        await Future<void>.delayed(Duration.zero);
        bloc.add(const WalletUnlockWalletChanged());
        await Future<void>.delayed(Duration.zero);
        bloc.add(buildEvent('bad-2'));
      },
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 2,
          nonce: 1,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 1,
          nonce: 2,
        ),
        WalletUnlockState(remainingAttempts: 1, nonce: 3),
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 1,
          nonce: 4,
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 5,
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 3);
      },
    );
  });

  group('WalletUnlockBloc per-wallet failed-attempt isolation', () {
    late SharedPrefsService? originalSharedPrefs;
    late int? originalNumFailedAttempts;
    late String? originalWalletPath;
    late _FakeSharedPrefsService fakePrefs;
    late _MockWalletFile mockWalletB;

    WalletUnlockSubmitted submitPassword(String password) {
      return WalletUnlockSubmitted(
        password: password,
        incorrectPasswordTitle: 'Incorrect password',
        unlockFailedTitle: 'Unlock failed',
        ledgerErrorTitleBuilder: (String details) => 'Ledger: $details',
      );
    }

    setUp(() {
      originalSharedPrefs = sharedPrefsService;
      originalNumFailedAttempts = kNumFailedUnlockAttempts;
      originalWalletPath = kWalletPath;
      fakePrefs = _FakeSharedPrefsService();
      sharedPrefsService = fakePrefs;
      kNumFailedUnlockAttempts = 0;
      kWalletPath = null;
      mockWalletB = _MockWalletFile();
    });

    tearDown(() {
      sharedPrefsService = originalSharedPrefs;
      kNumFailedUnlockAttempts = originalNumFailedAttempts;
      kWalletPath = originalWalletPath;
    });

    test(
      'failing N-1 times on Wallet A then switching to Wallet B gives '
      'Wallet B full remaining attempts and 1 miss on B does NOT erase B',
      () async {
        const String walletA = '/wallets/wallet_a';
        const String walletB = '/wallets/wallet_b';
        String activeWallet = walletA;

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => throw IncorrectPasswordException(),
          getWalletPath: () => activeWallet,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
          clearBiometricCredential: () async {},
          clearWalletBackupStatus: () async {},
          prefsService: fakePrefs,
        );
        addTearDown(bloc.close);

        expect(bloc.state.remainingAttempts, 3);

        // Fail twice on Wallet A (limit = 3 -> 1 remaining).
        bloc.add(submitPassword('wrong-a-1'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            const WalletUnlockState(
              status: WalletUnlockStatus.failure,
              remainingAttempts: 2,
              nonce: 2,
            ),
          ),
        );
        bloc.add(submitPassword('wrong-a-2'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            const WalletUnlockState(
              status: WalletUnlockStatus.failure,
              remainingAttempts: 1,
              nonce: 4,
            ),
          ),
        );
        expect(fakePrefs.get('unlock_failed_attempts_v1_wallet_a'), 2);
        expect(kNumFailedUnlockAttempts, 2);

        // Switch to Wallet B -> remainingAttempts reloads to full 3.
        activeWallet = walletB;
        bloc.add(const WalletUnlockWalletChanged());
        await expectLater(
          bloc.stream,
          emitsThrough(const WalletUnlockState(remainingAttempts: 3, nonce: 5)),
        );
        expect(kNumFailedUnlockAttempts, 0);

        // Failing once on Wallet B must NOT trigger auto-erase on Wallet B.
        bloc.add(submitPassword('wrong-b-1'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            const WalletUnlockState(
              status: WalletUnlockStatus.failure,
              remainingAttempts: 2,
              nonce: 7,
            ),
          ),
        );
        expect(bloc.state.status, WalletUnlockStatus.failure);
        expect(fakePrefs.get('unlock_failed_attempts_v1_wallet_b'), 1);
        expect(fakePrefs.get('unlock_failed_attempts_v1_wallet_a'), 2);
      },
    );

    test('unlocking Wallet B does NOT reset Wallet A failure count when '
        'switching back to A', () async {
      const String walletA = '/wallets/victim_wallet_a';
      const String walletB = '/wallets/throwaway_wallet_b';
      String activeWallet = walletA;

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (String path, String password) async {
          if (path == walletB && password == 'pass-b') {
            return mockWalletB;
          }
          throw IncorrectPasswordException();
        },
        getWalletPath: () => activeWallet,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: () async {},
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      // Fail twice on Wallet A (2 of 3).
      bloc.add(submitPassword('wrong-a-1'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.remainingAttempts,
            'remainingAttempts',
            2,
          ),
        ),
      );
      bloc.add(submitPassword('wrong-a-2'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.remainingAttempts,
            'remainingAttempts',
            1,
          ),
        ),
      );
      expect(fakePrefs.get('unlock_failed_attempts_v1_victim_wallet_a'), 2);

      // Switch to throwaway Wallet B and unlock it successfully.
      activeWallet = walletB;
      bloc.add(const WalletUnlockWalletChanged());
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.remainingAttempts,
            'remainingAttempts',
            3,
          ),
        ),
      );

      bloc.add(submitPassword('pass-b'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.success,
          ),
        ),
      );
      expect(fakePrefs.get('unlock_failed_attempts_v1_throwaway_wallet_b'), 0);
      expect(fakePrefs.get('unlock_failed_attempts_v1_victim_wallet_a'), 2);

      // Switch back to Victim Wallet A -> still has 2 failed attempts (1 left).
      activeWallet = walletA;
      bloc.add(const WalletUnlockWalletChanged());
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>()
              .having(
                (WalletUnlockState s) => s.status,
                'status',
                WalletUnlockStatus.initial,
              )
              .having(
                (WalletUnlockState s) => s.remainingAttempts,
                'remainingAttempts',
                1,
              ),
        ),
      );
      expect(kNumFailedUnlockAttempts, 2);

      // One more wrong password on Wallet A hits the limit and triggers
      // auto-erase on Wallet A.
      bloc.add(submitPassword('wrong-a-3'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>()
              .having(
                (WalletUnlockState s) => s.status,
                'status',
                WalletUnlockStatus.autoEraseTriggered,
              )
              .having(
                (WalletUnlockState s) => s.remainingAttempts,
                'remainingAttempts',
                0,
              ),
        ),
      );
      expect(fakePrefs.get('unlock_failed_attempts_v1_victim_wallet_a'), 3);
      expect(fakePrefs.get('unlock_failed_attempts_v1_throwaway_wallet_b'), 0);
    });

    test('migrates non-zero legacy global counter to active wallet once '
        'without leaking it onto other wallets', () async {
      await fakePrefs.put(kNumUnlockFailedAttemptsKey, 2);

      const String walletA = '/sandbox/uuid-1/wallets/legacy_a';
      const String walletB = '/sandbox/uuid-1/wallets/fresh_b';
      String activeWallet = walletA;

      final int synced = await WalletUnlockBloc.syncFailedAttemptsForWallet(
        walletA,
        prefsService: fakePrefs,
      );
      expect(synced, 2);
      expect(kNumFailedUnlockAttempts, 2);
      expect(fakePrefs.get('unlock_failed_attempts_v1_legacy_a'), 2);
      expect(fakePrefs.get(kNumUnlockFailedAttemptsKey), 0);

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async => throw IncorrectPasswordException(),
        getWalletPath: () => activeWallet,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      expect(bloc.state.remainingAttempts, 1);

      activeWallet = walletB;
      bloc.add(const WalletUnlockWalletChanged());
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.remainingAttempts,
            'remainingAttempts',
            3,
          ),
        ),
      );
      expect(kNumFailedUnlockAttempts, 0);
    });
  });
}
