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
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  bool failPut = false;

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (failPut) {
      throw StateError('simulated prefs.put failure');
    }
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
      Future<List<int>> Function(
        String path,
        String currentPassword,
        String previousPassword,
      )?
      recoverHtlcDbKey,
      Future<void> Function()? clearBiometricCredential,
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
        recoverHtlcDbKey: recoverHtlcDbKey,
        clearBiometricCredential: clearBiometricCredential,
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

        expect(
          bloc.state,
          const WalletUnlockState(
            remainingAttempts: 2,
            selectedWalletPath: '/tmp/wallet',
          ),
        );
        expect(
          const WalletUnlockState(
            remainingAttempts: 2,
            selectedWalletPath: '/tmp/wallet-a',
          ),
          isNot(
            const WalletUnlockState(
              remainingAttempts: 2,
              selectedWalletPath: '/tmp/wallet-b',
            ),
          ),
        );
        expect(
          const WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: 2,
            isIncorrectPassword: true,
          ),
          isNot(
            const WalletUnlockState(
              status: WalletUnlockStatus.failure,
              remainingAttempts: 2,
            ),
          ),
        );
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.initializing,
          remainingAttempts: 1,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.success,
          remainingAttempts: 3,
          nonce: 3,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.success,
          remainingAttempts: 3,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 2,
          isIncorrectPassword: true,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.initializing,
          remainingAttempts: 3,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 3,
          selectedWalletPath: '/tmp/wallet',
        ),
      ],
      errors: () => <Matcher>[isA<StateError>()],
      verify: (_) {
        expect(afterInitCalls, 1);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'surfaces storage failure without reporting durable decrement when '
      'attempt persistence fails below limit, and blocks further decryptions '
      'until reconciled',
      build: () => buildBloc(
        decryptWallet: (_, _) =>
            Future<WalletFile>.error(IncorrectPasswordException()),
        saveNumFailedAttempts: (_) =>
            Future<void>.error(StateError('disk full')),
      ),
      act: (WalletUnlockBloc bloc) async {
        bloc.add(buildEvent('bad-1'));
        await Future<void>.delayed(Duration.zero);
        bloc.add(buildEvent('bad-2'));
      },
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 3,
          nonce: 1,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 3,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 3,
          lastAttemptUnfinished: true,
          selectedWalletPath: '/tmp/wallet',
        ),
      ],
      errors: () => <Matcher>[
        isA<IncorrectPasswordException>(),
        isA<StateError>(),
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 2,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 2,
          nonce: 2,
          isIncorrectPassword: true,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 0,
          autoEraseEnabled: false,
          nonce: 2,
          isIncorrectPassword: true,
          selectedWalletPath: '/tmp/wallet',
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
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.failure,
          remainingAttempts: 1,
          nonce: 2,
          isIncorrectPassword: true,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          remainingAttempts: 1,
          nonce: 3,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.decrypting,
          remainingAttempts: 1,
          nonce: 4,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          status: WalletUnlockStatus.autoEraseTriggered,
          remainingAttempts: 0,
          nonce: 5,
          selectedWalletPath: '/tmp/wallet',
        ),
      ],
      verify: (_) {
        expect(failedAttempts, 3);
      },
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'switches active wallet via switching status and recomputes attempts on '
      'WalletUnlockWalletSelected',
      setUp: () {
        failedAttempts = 2;
      },
      build: () => WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => walletPath,
        selectWalletPath: (String nextPath) async {
          walletPath = nextPath;
          failedAttempts = 0;
        },
        getNumFailedAttempts: () => failedAttempts,
        saveNumFailedAttempts: (int value) async => failedAttempts = value,
        getAutoEraseWalletLimit: () => autoEraseLimit,
      ),
      act: (WalletUnlockBloc bloc) => bloc.add(
        const WalletUnlockWalletSelected(walletPath: '/tmp/second-wallet'),
      ),
      expect: () => const <WalletUnlockState>[
        WalletUnlockState(
          status: WalletUnlockStatus.switching,
          remainingAttempts: 1,
          nonce: 1,
          selectedWalletPath: '/tmp/wallet',
        ),
        WalletUnlockState(
          remainingAttempts: 3,
          nonce: 2,
          selectedWalletPath: '/tmp/second-wallet',
        ),
      ],
      verify: (WalletUnlockBloc bloc) {
        expect(walletPath, '/tmp/second-wallet');
        expect(bloc.state.selectedWalletPath, '/tmp/second-wallet');
      },
    );

    test('serializes/drops unlock while wallet switch is in flight (M1/Major 2 '
        'Probe 3) and vice versa', () async {
      final Completer<void> switchCompleter = Completer<void>();
      int decryptCalls = 0;
      String? decryptedPath;

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => walletPath,
        selectWalletPath: (String nextPath) async {
          await switchCompleter.future;
          walletPath = nextPath;
        },
        decryptWallet: (String path, String password) async {
          decryptCalls += 1;
          decryptedPath = path;
          return walletFile;
        },
        initWalletAfterDecryption: (_) async {},
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getAutoEraseWalletLimit: () => 3,
      );
      addTearDown(bloc.close);

      bloc
        ..add(const WalletUnlockWalletSelected(walletPath: '/tmp/wallet-b'))
        ..add(buildEvent('MyPass123!'));

      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.status, WalletUnlockStatus.switching);
      expect(bloc.state.isBusy, isTrue);

      switchCompleter.complete();
      await expectLater(
        bloc.stream,
        emitsThrough(
          const WalletUnlockState(
            remainingAttempts: 3,
            nonce: 2,
            selectedWalletPath: '/tmp/wallet-b',
          ),
        ),
      );

      // Unlock submitted during the switch must be dropped rather than
      // decrypting the stale wallet path.
      expect(walletPath, '/tmp/wallet-b');
      expect(bloc.state.selectedWalletPath, '/tmp/wallet-b');
      expect(decryptCalls, 0);
      expect(decryptedPath, isNull);
    });

    test('aborts WalletUnlockSubmitted when explicit walletPath does not match '
        'active selectedWalletPath (Major 2 Probe 3)', () async {
      int decryptCalls = 0;
      int savedFailedAttempts = 0;
      walletPath = '/tmp/wallet-b';

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => walletPath,
        decryptWallet: (String path, String password) async {
          decryptCalls += 1;
          throw IncorrectPasswordException();
        },
        initWalletAfterDecryption: (_) async {},
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (int n) async => savedFailedAttempts = n,
        getAutoEraseWalletLimit: () => 3,
        sendErrorNotification: (_, _) async {},
      );
      addTearDown(bloc.close);

      bloc.add(
        WalletUnlockSubmitted(
          password: 'WalletAPassword!',
          walletPath: '/tmp/wallet-a',
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String d) => d,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(decryptCalls, 0);
      expect(savedFailedAttempts, 0);
      expect(bloc.state.status, WalletUnlockStatus.initial);
      expect(bloc.state.selectedWalletPath, '/tmp/wallet-b');
    });

    test('drops wallet selection mid-decrypt and charges wrong-password attempt'
        ' exclusively to submitted wallet (Major 2 Probe 3)', () async {
      final Completer<WalletFile> decryptCompleter = Completer<WalletFile>();
      int selectCalls = 0;
      final List<String> decryptedPaths = <String>[];
      walletPath = '/tmp/wallet-a';

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => walletPath,
        selectWalletPath: (String nextPath) async {
          selectCalls += 1;
          walletPath = nextPath;
        },
        decryptWallet: (String path, String password) {
          decryptedPaths.add(path);
          return decryptCompleter.future;
        },
        initWalletAfterDecryption: (_) async {},
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => failedAttempts,
        saveNumFailedAttempts: (int n) async => failedAttempts = n,
        getAutoEraseWalletLimit: () => 3,
        sendErrorNotification: (_, _) async {},
      );
      addTearDown(bloc.close);

      bloc
        ..add(
          WalletUnlockSubmitted(
            password: 'wrong',
            walletPath: '/tmp/wallet-a',
            incorrectPasswordTitle: 'Incorrect password',
            unlockFailedTitle: 'Unlock failed',
            ledgerErrorTitleBuilder: (String d) => d,
          ),
        )
        ..add(const WalletUnlockWalletSelected(walletPath: '/tmp/wallet-b'));

      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.status, WalletUnlockStatus.decrypting);

      decryptCompleter.completeError(IncorrectPasswordException());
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

      expect(selectCalls, 0);
      expect(decryptedPaths, <String>['/tmp/wallet-a']);
      expect(walletPath, '/tmp/wallet-a');
      expect(bloc.state.selectedWalletPath, '/tmp/wallet-a');
      expect(failedAttempts, 1);
    });

    test('triggers catchUpAutoReceiveAfterUnlock without blocking re-unlock '
        'success when the node stalls (Major 4 / Minor A)', () async {
      int catchUpCalls = 0;
      final Completer<void> stalledCatchUp = Completer<void>();
      walletInitCompleted = true;

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async => walletFile,
        initWalletAfterDecryption: (_) async {},
        getWalletPath: () => walletPath,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        onCatchUpAutoReceive: () {
          catchUpCalls += 1;
          return stalledCatchUp.future;
        },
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

      expect(catchUpCalls, 1);
      expect(stalledCatchUp.isCompleted, isFalse);
    });

    test('refuses to decrypt and re-triggers auto-erase when failedAttempts >= '
        'limit (fail-closed)', () async {
      failedAttempts = 3;
      autoEraseLimit = 3;
      bool decryptCalled = false;
      final WalletUnlockBloc bloc = buildBloc(
        decryptWallet: (_, _) async {
          decryptCalled = true;
          return walletFile;
        },
      );
      addTearDown(bloc.close);

      final Future<WalletUnlockState> nextState = bloc.stream.first;
      bloc.add(buildEvent('CorrectPassword1!'));
      final WalletUnlockState state = await nextState;

      expect(decryptCalled, isFalse);
      expect(state.status, WalletUnlockStatus.autoEraseTriggered);
      expect(state.remainingAttempts, 0);
      expect(failedAttempts, 3);
    });

    test('persists unfinished-attempt marker BEFORE decryption starts without '
        'incrementing confirmed failures, and clears it on non-password I/O '
        'errors', () async {
      failedAttempts = 1;
      autoEraseLimit = 3;
      bool isUnfinished = false;
      int? attemptsObservedInsideDecrypt;
      bool? unfinishedObservedInsideDecrypt;
      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async {
          attemptsObservedInsideDecrypt = failedAttempts;
          unfinishedObservedInsideDecrypt = isUnfinished;
          throw StateError('transient disk error');
        },
        initWalletAfterDecryption: (_) async {},
        getWalletPath: () => '/tmp/wallet',
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => failedAttempts,
        saveNumFailedAttempts: (int n) async => failedAttempts = n,
        getUnfinishedAttempt: () => isUnfinished,
        saveUnfinishedAttempt: ({required bool unfinished}) async {
          isUnfinished = unfinished;
        },
        getAutoEraseWalletLimit: () => autoEraseLimit,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
      );
      addTearDown(bloc.close);

      final Future<WalletUnlockState> done = bloc.stream.firstWhere(
        (WalletUnlockState s) => s.status == WalletUnlockStatus.failure,
      );
      bloc.add(buildEvent('MyPass123!'));
      await done;

      expect(attemptsObservedInsideDecrypt, 1);
      expect(unfinishedObservedInsideDecrypt, isTrue);
      expect(failedAttempts, 1);
      expect(isUnfinished, isFalse);
    });

    group('stale HTLC database key rekey', () {
      WalletUnlockRekeySubmitted buildRekeyEvent(
        String previousPassword, {
        String walletPath = '/tmp/wallet',
      }) {
        return WalletUnlockRekeySubmitted(
          previousPassword: previousPassword,
          walletPath: walletPath,
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String details) => 'Ledger: $details',
        );
      }

      blocTest<WalletUnlockBloc, WalletUnlockState>(
        'emits rekeyRequired without charging auto-erase when the outer '
        'password is verified',
        setUp: () {
          failedAttempts = 2;
          autoEraseLimit = 3;
        },
        build: () => buildBloc(
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException()),
        ),
        act: (WalletUnlockBloc bloc) => bloc.add(buildEvent('NewPass2!')),
        expect: () => const <WalletUnlockState>[
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 1,
            nonce: 1,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.rekeyRequired,
            remainingAttempts: 1,
            nonce: 2,
            selectedWalletPath: '/tmp/wallet',
          ),
        ],
        verify: (_) {
          expect(failedAttempts, 2);
          expect(storedWalletFile, isNull);
          expect(afterInitCalls, 0);
          expect(sentNotifications, isEmpty);
        },
      );

      test('uses the resolved error wallet path and exact submitted current '
          'password for recovery', () async {
        const String resolvedPath = '/tmp/resolved/wallet';
        int decryptCalls = 0;
        final List<(String, String, String)> recoveries =
            <(String, String, String)>[];
        final WalletUnlockBloc bloc = buildBloc(
          decryptWallet: (String path, String password) {
            decryptCalls += 1;
            if (decryptCalls == 1) {
              throw HtlcDbKeyRekeyRequiredException(walletPath: resolvedPath);
            }
            expect(path, resolvedPath);
            expect(password, 'NewPass2!');
            return Future<WalletFile>.value(walletFile);
          },
          recoverHtlcDbKey:
              (String path, String current, String previous) async {
                recoveries.add((path, current, previous));
                return List<int>.generate(32, (int i) => i);
              },
        );
        addTearDown(bloc.close);

        bloc.add(buildEvent('NewPass2!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.status == WalletUnlockStatus.rekeyRequired,
        );
        expect(bloc.state.selectedWalletPath, resolvedPath);

        bloc.add(buildRekeyEvent('OldPass1!', walletPath: resolvedPath));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.status == WalletUnlockStatus.success,
        );
        expect(recoveries, <(String, String, String)>[
          (resolvedPath, 'NewPass2!', 'OldPass1!'),
        ]);
        expect(failedAttempts, 0);
      });

      test('surfaces recovery write failure and retains exact secret context '
          'for a successful retry', () async {
        int decryptCalls = 0;
        int recoveryCalls = 0;
        final List<String> recoveredPasswords = <String>[];
        final WalletUnlockBloc bloc = buildBloc(
          decryptWallet: (_, _) {
            decryptCalls += 1;
            if (decryptCalls == 1) {
              throw HtlcDbKeyRekeyRequiredException();
            }
            return Future<WalletFile>.value(walletFile);
          },
          recoverHtlcDbKey: (_, String current, _) async {
            recoveryCalls += 1;
            recoveredPasswords.add(current);
            if (recoveryCalls == 1) {
              throw StateError('disk full');
            }
            return List<int>.generate(32, (int i) => i);
          },
        );
        addTearDown(bloc.close);

        bloc.add(buildEvent('NewPass2!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.status == WalletUnlockStatus.rekeyRequired,
        );
        bloc.add(buildRekeyEvent('OldPass1!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.rekeyRecoveryFailed,
        );
        expect(bloc.state.status, WalletUnlockStatus.rekeyRequired);
        expect(bloc.state.rekeyPreviousPasswordIncorrect, isFalse);
        expect(failedAttempts, 0);

        bloc.add(buildRekeyEvent('OldPass1!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.status == WalletUnlockStatus.success,
        );
        expect(recoveryCalls, 2);
        expect(recoveredPasswords, <String>['NewPass2!', 'NewPass2!']);
      });

      test('biometric stale-key discovery requires manual current-password '
          'entry before previous-password recovery', () async {
        int recoveryCalls = 0;
        String? recoveredCurrentPassword;
        final WalletUnlockBloc bloc = buildBloc(
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException()),
          recoverHtlcDbKey: (_, String current, _) async {
            recoveryCalls += 1;
            recoveredCurrentPassword = current;
            return List<int>.generate(32, (int i) => i);
          },
        );
        addTearDown(bloc.close);

        final WalletUnlockSubmitted manualEvent = buildEvent('BiometricPass1!');
        bloc.add(
          WalletUnlockSubmitted(
            password: manualEvent.password,
            fromBiometrics: true,
            incorrectPasswordTitle: manualEvent.incorrectPasswordTitle,
            unlockFailedTitle: manualEvent.unlockFailedTitle,
            ledgerErrorTitleBuilder: manualEvent.ledgerErrorTitleBuilder,
          ),
        );
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => s.rekeyCurrentPasswordRequired,
        );
        bloc.add(buildRekeyEvent('OldPass1!'));
        await Future<void>.delayed(Duration.zero);
        expect(recoveryCalls, 0);

        bloc.add(buildEvent('ManualPass2!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) =>
              s.status == WalletUnlockStatus.rekeyRequired &&
              !s.rekeyCurrentPasswordRequired,
        );
        bloc.add(buildRekeyEvent('OldPass1!'));
        await bloc.stream.firstWhere(
          (WalletUnlockState s) => recoveryCalls == 1,
        );
        expect(recoveredCurrentPassword, 'ManualPass2!');
        expect(failedAttempts, 0);
      });

      blocTest<WalletUnlockBloc, WalletUnlockState>(
        'rejects a wrong previous password without charging attempts, then '
        'recovers and unlocks with the re-wrapped key',
        setUp: () {
          failedAttempts = 2;
          autoEraseLimit = 3;
        },
        build: () {
          int decryptCalls = 0;
          final List<int> recoveredKey = List<int>.generate(32, (int i) => i);
          return buildBloc(
            decryptWallet: (_, _) {
              decryptCalls += 1;
              if (decryptCalls == 1) {
                return Future<WalletFile>.error(
                  HtlcDbKeyRekeyRequiredException(),
                );
              }
              when(() => walletFile.htlcDbKey).thenReturn(recoveredKey);
              return Future<WalletFile>.value(walletFile);
            },
            recoverHtlcDbKey: (_, String current, String previous) async {
              if (previous != 'OldPass1!') {
                throw IncorrectPasswordException();
              }
              return recoveredKey;
            },
          );
        },
        act: (WalletUnlockBloc bloc) async {
          bloc.add(buildEvent('NewPass2!'));
          await bloc.stream.firstWhere(
            (WalletUnlockState s) =>
                s.status == WalletUnlockStatus.rekeyRequired,
          );
          bloc.add(buildRekeyEvent('WrongOld!'));
          await bloc.stream.firstWhere(
            (WalletUnlockState s) => s.rekeyPreviousPasswordIncorrect,
          );
          bloc.add(buildRekeyEvent('OldPass1!'));
        },
        expect: () => const <WalletUnlockState>[
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 1,
            nonce: 1,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.rekeyRequired,
            remainingAttempts: 1,
            nonce: 2,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 1,
            nonce: 3,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.rekeyRequired,
            remainingAttempts: 1,
            nonce: 4,
            rekeyPreviousPasswordIncorrect: true,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 1,
            nonce: 5,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 1,
            nonce: 6,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.initializing,
            remainingAttempts: 1,
            nonce: 7,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.success,
            remainingAttempts: 3,
            nonce: 8,
            selectedWalletPath: '/tmp/wallet',
          ),
        ],
        verify: (_) {
          expect(failedAttempts, 0);
          expect(receivedCipherKey, List<int>.generate(32, (int i) => i));
          expect(afterInitCalls, 1);
          expect(storedWalletFile, walletFile);
        },
      );

      blocTest<WalletUnlockBloc, WalletUnlockState>(
        'clears biometric credential and prompts for rekey on biometric unlock',
        build: () => buildBloc(
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException()),
        ),
        act: (WalletUnlockBloc bloc) => bloc.add(
          WalletUnlockSubmitted(
            password: 'NewPass2!',
            fromBiometrics: true,
            incorrectPasswordTitle: 'Incorrect password',
            unlockFailedTitle: 'Unlock failed',
            ledgerErrorTitleBuilder: (String details) => 'Ledger: $details',
          ),
        ),
        expect: () => const <WalletUnlockState>[
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 3,
            nonce: 1,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.rekeyRequired,
            remainingAttempts: 3,
            nonce: 2,
            rekeyCurrentPasswordRequired: true,
            selectedWalletPath: '/tmp/wallet',
          ),
        ],
        verify: (_) {
          expect(failedAttempts, 0);
        },
      );

      blocTest<WalletUnlockBloc, WalletUnlockState>(
        'dismisses the rekey prompt back to initial without touching disk',
        build: () => buildBloc(
          decryptWallet: (_, _) =>
              Future<WalletFile>.error(HtlcDbKeyRekeyRequiredException()),
        ),
        act: (WalletUnlockBloc bloc) async {
          bloc.add(buildEvent('NewPass2!'));
          await bloc.stream.firstWhere(
            (WalletUnlockState s) =>
                s.status == WalletUnlockStatus.rekeyRequired,
          );
          bloc.add(const WalletUnlockRekeyDismissed());
        },
        expect: () => const <WalletUnlockState>[
          WalletUnlockState(
            status: WalletUnlockStatus.decrypting,
            remainingAttempts: 3,
            nonce: 1,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            status: WalletUnlockStatus.rekeyRequired,
            remainingAttempts: 3,
            nonce: 2,
            selectedWalletPath: '/tmp/wallet',
          ),
          WalletUnlockState(
            remainingAttempts: 3,
            nonce: 3,
            selectedWalletPath: '/tmp/wallet',
          ),
        ],
        verify: (_) {
          expect(failedAttempts, 0);
          expect(storedWalletFile, isNull);
        },
      );
    });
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
      WalletUnlockBloc.resetUnpersistedFailedAttemptsForTesting();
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
              isIncorrectPassword: true,
              selectedWalletPath: walletA,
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
              isIncorrectPassword: true,
              selectedWalletPath: walletA,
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
          emitsThrough(
            const WalletUnlockState(
              remainingAttempts: 3,
              nonce: 5,
              selectedWalletPath: walletB,
            ),
          ),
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
              isIncorrectPassword: true,
              selectedWalletPath: walletB,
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

    test('retains pending confirmed failure in memory when prefs.put fails, '
        'blocks further decryptions until reconciled, and clears it once '
        'persistence or clear succeeds', () async {
      const String walletA = '/wallets/storage_fail_a';
      const String walletB = '/wallets/storage_fail_b';
      fakePrefs.failPut = true;
      int decryptCalls = 0;
      final List<(Object, String)> notifications = <(Object, String)>[];

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async {
          decryptCalls += 1;
          throw IncorrectPasswordException();
        },
        getWalletPath: () => walletA,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (Object error, String title) async {
          notifications.add((error, title));
        },
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: () async {},
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      // First wrong password: prefs.put throws -> in-memory high-water mark
      // holds 1, but UI receives storage failure (isIncorrectPassword: false)
      // rather than claiming a durably recorded wrong-password decrement.
      bloc.add(submitPassword('bad-1'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          const WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: 3,
            nonce: 2,
            selectedWalletPath: walletA,
          ),
        ),
      );
      expect(decryptCalls, 1);
      expect(notifications.single.$1, isA<StateError>());
      expect(notifications.single.$2, 'Unlock failed');
      expect(fakePrefs.get('unlock_failed_attempts_v1_storage_fail_a'), null);
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        1,
      );
      // Distinct wallet remains unaffected.
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletB,
          prefsService: fakePrefs,
        ),
        0,
      );

      // Second submission while storage is still failing must refuse to run
      // decryption until the pending confirmed failure is persisted.
      bloc.add(submitPassword('bad-2'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          const WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: 2,
            nonce: 3,
            lastAttemptUnfinished: true,
            selectedWalletPath: walletA,
          ),
        ),
      );
      expect(decryptCalls, 1);

      // Storage recovers: next submission reconciles 1 to disk, then runs
      // decryption and records 2 durably.
      fakePrefs.failPut = false;
      bloc.add(submitPassword('bad-2'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          const WalletUnlockState(
            status: WalletUnlockStatus.failure,
            remainingAttempts: 1,
            nonce: 5,
            isIncorrectPassword: true,
            selectedWalletPath: walletA,
          ),
        ),
      );
      expect(decryptCalls, 2);
      expect(fakePrefs.get('unlock_failed_attempts_v1_storage_fail_a'), 2);

      // Third wrong password reaches autoEraseTriggered even if prefs.put
      // fails at the erase limit (fail-closed).
      fakePrefs.failPut = true;
      bloc.add(submitPassword('bad-3'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          const WalletUnlockState(
            status: WalletUnlockStatus.autoEraseTriggered,
            remainingAttempts: 0,
            nonce: 7,
            selectedWalletPath: walletA,
          ),
        ),
      );
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        3,
      );

      // Failing clearFailedAttemptsForWallet does NOT clear the high-water
      // mark.
      await expectLater(
        WalletUnlockBloc.clearFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        throwsStateError,
      );
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        3,
      );

      // Once prefs.put recovers, clearFailedAttemptsForWallet clears it.
      fakePrefs.failPut = false;
      await WalletUnlockBloc.clearFailedAttemptsForWallet(
        walletA,
        prefsService: fakePrefs,
      );
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        0,
      );

      // Successful saveFailedAttemptsForWallet also clears an earlier
      // unpersisted entry (e.g. reset to 0 after successful unlock).
      fakePrefs.failPut = true;
      await expectLater(
        WalletUnlockBloc.saveFailedAttemptsForWallet(
          walletA,
          2,
          prefsService: fakePrefs,
        ),
        throwsStateError,
      );
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        2,
      );

      fakePrefs.failPut = false;
      await WalletUnlockBloc.saveFailedAttemptsForWallet(
        walletA,
        0,
        prefsService: fakePrefs,
      );
      expect(
        WalletUnlockBloc.readFailedAttemptsForWallet(
          walletA,
          prefsService: fakePrefs,
        ),
        0,
      );
    });

    test('clears persisted failed attempts immediately after authentication '
        'succeeds so repeated post-decryption init failures never trigger '
        'auto-erase', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      const String walletA = '/tmp/wallets/init_fail_wallet';
      await WalletUnlockBloc.saveFailedAttemptsForWallet(
        walletA,
        2,
        prefsService: fakePrefs,
      );

      final _MockWalletFile mockWalletFile = _MockWalletFile();
      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async => mockWalletFile,
        initWalletAfterDecryption: (_) =>
            Future<void>.error(StateError('swap DB I/O failure')),
        getWalletPath: () => walletA,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => false,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: () async {},
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      // Repeat 4 times with the correct password while init keeps failing:
      // counter must reset to 0 after authentication and never auto-erase.
      for (int attempt = 0; attempt < 4; attempt += 1) {
        bloc.add(submitPassword('CorrectPassword1!'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.status,
                  'status',
                  WalletUnlockStatus.failure,
                )
                .having(
                  (WalletUnlockState s) => s.remainingAttempts,
                  'remainingAttempts',
                  3,
                ),
          ),
        );
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletA,
            prefsService: fakePrefs,
          ),
          0,
        );
        expect(fakePrefs.get('unlock_failed_attempts_v1_init_fail_wallet'), 0);
      }
    });

    test('retries pending authenticated reset when zero-write fails after '
        'successful decryption without bumping confirmed failures or leaking '
        'across wallets', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      const String walletA = '/tmp/wallets/zero_write_fail_a';
      const String walletB = '/tmp/wallets/zero_write_fail_b';
      await WalletUnlockBloc.saveFailedAttemptsForWallet(
        walletA,
        2,
        prefsService: fakePrefs,
      );
      await WalletUnlockBloc.saveFailedAttemptsForWallet(
        walletB,
        3,
        prefsService: fakePrefs,
      );

      bool failZeroWriteOnce = true;
      final _MockWalletFile mockWalletFile = _MockWalletFile();
      int walletBDecryptCalls = 0;

      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, String password) async {
          if (password != 'CorrectPassword1!') {
            throw IncorrectPasswordException();
          }
          if (failZeroWriteOnce) {
            failZeroWriteOnce = false;
            fakePrefs.failPut = true;
          }
          return mockWalletFile;
        },
        initWalletAfterDecryption: (_) async {},
        getWalletPath: () => walletA,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => false,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: () async {},
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      // Attempt 1 (count=2, limit=3): pre-decrypt marks unfinished=true
      // WITHOUT bumping confirmed failures to 3; decryption succeeds, then
      // zero-write fails transiently.
      bloc.add(submitPassword('CorrectPassword1!'));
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
      expect(fakePrefs.get('unlock_failed_attempts_v1_zero_write_fail_a'), 2);
      expect(
        fakePrefs.get('unlock_unfinished_attempt_v1_zero_write_fail_a'),
        isTrue,
      );

      // Storage recovers. Check distinct walletB (genuinely exhausted at 3)
      // BEFORE retrying walletA while walletA's reset is still pending:
      // walletB must still auto-erase with 0 decryption calls.
      fakePrefs.failPut = false;
      final WalletUnlockBloc blocB = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async {
          walletBDecryptCalls += 1;
          return mockWalletFile;
        },
        initWalletAfterDecryption: (_) async {},
        getWalletPath: () => walletB,
        setWalletFile: (_) {},
        isWalletInitCompleted: () => false,
        getAutoEraseWalletLimit: () => 3,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {},
        clearWalletBackupStatus: () async {},
        prefsService: fakePrefs,
      );
      addTearDown(blocB.close);

      blocB.add(submitPassword('CorrectPassword1!'));
      await expectLater(
        blocB.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.autoEraseTriggered,
          ),
        ),
      );
      expect(walletBDecryptCalls, 0);
      expect(fakePrefs.get('unlock_failed_attempts_v1_zero_write_fail_b'), 3);

      // Retrying walletA flushes the pending reset (failed=0, unfinished=null)
      // and unlocks cleanly.
      bloc.add(submitPassword('CorrectPassword1!'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<WalletUnlockState>()
              .having(
                (WalletUnlockState s) => s.status,
                'status',
                WalletUnlockStatus.success,
              )
              .having(
                (WalletUnlockState s) => s.remainingAttempts,
                'remainingAttempts',
                3,
              )
              .having(
                (WalletUnlockState s) => s.lastAttemptUnfinished,
                'lastAttemptUnfinished',
                isFalse,
              ),
        ),
      );
      expect(fakePrefs.get('unlock_failed_attempts_v1_zero_write_fail_a'), 0);
      expect(
        fakePrefs.get('unlock_unfinished_attempt_v1_zero_write_fail_a'),
        isNull,
      );
    });

    test(
      'repeated interrupted unlocks during decryption mark unfinished '
      'without counting as confirmed failures or triggering auto-erase',
      () async {
        final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
        const String walletA = '/tmp/wallets/crash_loop_wallet';
        const String walletB = '/tmp/wallets/other_wallet';
        final _MockWalletFile mockWalletFile = _MockWalletFile();

        // Simulate 4 consecutive force-quits / OOM crashes mid-Argon2id with
        // limit=3: confirmed failures must remain 0 and wallet must never
        // auto-erase.
        for (int crash = 0; crash < 4; crash += 1) {
          final Completer<void> enteredDecrypt = Completer<void>();
          final Completer<WalletFile> neverCompletes = Completer<WalletFile>();
          final WalletUnlockBloc bloc = WalletUnlockBloc(
            afterUnlockCallback: (_) async {},
            afterInitCallback: () {},
            decryptWallet: (_, _) {
              enteredDecrypt.complete();
              return neverCompletes.future;
            },
            initWalletAfterDecryption: (_) async {},
            getWalletPath: () => walletA,
            setWalletFile: (_) {},
            isWalletInitCompleted: () => true,
            getAutoEraseWalletLimit: () => 3,
            onFetchBalances: () {},
            sendErrorNotification: (_, _) async {},
            prefsService: fakePrefs,
          );
          if (crash > 0) {
            expect(bloc.state.lastAttemptUnfinished, isTrue);
            expect(bloc.state.remainingAttempts, 3);
            expect(bloc.state.status, WalletUnlockStatus.initial);
          }

          bloc.add(submitPassword('CorrectPassword1!'));
          await enteredDecrypt.future;

          // Mid-decrypt: unfinished marker is persisted, confirmed failures
          // remain untouched at 0.
          expect(
            fakePrefs.get('unlock_unfinished_attempt_v1_crash_loop_wallet'),
            isTrue,
          );
          expect(
            WalletUnlockBloc.readFailedAttemptsForWallet(
              walletA,
              prefsService: fakePrefs,
            ),
            0,
          );
          unawaited(bloc.close());
        }

        // Next launch shows unfinished notice on walletA (not walletB), still
        // has all 3 attempts left, and succeeds cleanly once decryption
        // finishes.
        String activeWallet = walletA;
        final WalletUnlockBloc recovered = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => mockWalletFile,
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => activeWallet,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
          prefsService: fakePrefs,
        );
        addTearDown(recovered.close);

        expect(recovered.state.lastAttemptUnfinished, isTrue);
        expect(recovered.state.remainingAttempts, 3);

        // Switching to walletB does not inherit walletA's unfinished notice.
        activeWallet = walletB;
        recovered.add(const WalletUnlockWalletChanged());
        await expectLater(
          recovered.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.selectedWalletPath,
                  'selectedWalletPath',
                  walletB,
                )
                .having(
                  (WalletUnlockState s) => s.lastAttemptUnfinished,
                  'lastAttemptUnfinished',
                  isFalse,
                ),
          ),
        );

        // Switching back to walletA restores the unfinished notice; valid
        // unlock clears it.
        activeWallet = walletA;
        recovered.add(const WalletUnlockWalletChanged());
        await expectLater(
          recovered.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.selectedWalletPath,
                  'selectedWalletPath',
                  walletA,
                )
                .having(
                  (WalletUnlockState s) => s.lastAttemptUnfinished,
                  'lastAttemptUnfinished',
                  isTrue,
                ),
          ),
        );

        recovered.add(submitPassword('CorrectPassword1!'));
        await expectLater(
          recovered.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.status,
                  'status',
                  WalletUnlockStatus.success,
                )
                .having(
                  (WalletUnlockState s) => s.lastAttemptUnfinished,
                  'lastAttemptUnfinished',
                  isFalse,
                ),
          ),
        );
        expect(
          fakePrefs.get('unlock_unfinished_attempt_v1_crash_loop_wallet'),
          isNull,
        );
      },
    );

    test(
      'wrong password promotes unfinished marker to confirmed failure BEFORE '
      'error notification or UI emission',
      () async {
        final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
        const String walletA = '/tmp/wallets/promote_before_notify';
        await WalletUnlockBloc.saveFailedAttemptsForWallet(
          walletA,
          2,
          prefsService: fakePrefs,
        );

        Object? storedCountDuringNotification;
        Object? unfinishedDuringNotification;

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => throw IncorrectPasswordException(),
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => walletA,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {
            storedCountDuringNotification = fakePrefs.get(
              'unlock_failed_attempts_v1_promote_before_notify',
            );
            unfinishedDuringNotification = fakePrefs.get(
              'unlock_unfinished_attempt_v1_promote_before_notify',
            );
          },
          clearBiometricCredential: () async {},
          clearWalletBackupStatus: () async {},
          prefsService: fakePrefs,
        );
        addTearDown(bloc.close);

        bloc.add(submitPassword('wrong-3'));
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
                )
                .having(
                  (WalletUnlockState s) => s.lastAttemptUnfinished,
                  'lastAttemptUnfinished',
                  isFalse,
                ),
          ),
        );

        expect(storedCountDuringNotification, 3);
        expect(unfinishedDuringNotification, isNull);
      },
    );

    test(
      'preserves authoritative post-authentication count when zero-write and '
      'subsequent wrong-password writes fail without opening dashboard, '
      'merging stale pre-auth count, or discarding new failures',
      () async {
        final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
        const String walletA = '/tmp/wallets/post_auth_authoritative_a';
        await WalletUnlockBloc.saveFailedAttemptsForWallet(
          walletA,
          2,
          prefsService: fakePrefs,
        );
        final _MockWalletFile mockWalletFile = _MockWalletFile();
        when(mockWalletFile.close).thenAnswer((_) async {});
        int afterInitCalls = 0;
        int decryptCalls = 0;

        final WalletUnlockBloc bloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () => afterInitCalls += 1,
          decryptWallet: (_, String password) async {
            decryptCalls += 1;
            if (password == 'CorrectPassword1!') {
              fakePrefs.failPut = true;
              return mockWalletFile;
            }
            throw IncorrectPasswordException();
          },
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => walletA,
          setWalletFile: (_) {},
          isWalletInitCompleted: () => false,
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
          clearBiometricCredential: () async {},
          clearWalletBackupStatus: () async {},
          prefsService: fakePrefs,
        );
        addTearDown(bloc.close);

        // 1. Correct password succeeds (stored=2, limit=3), zero-write fails ->
        // authoritative post-auth count is 0 while stored stays 2, and
        // afterInitCallback is NOT called so the dashboard cannot open with a
        // stale count on disk.
        bloc.add(submitPassword('CorrectPassword1!'));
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
        expect(afterInitCalls, 0);
        verify(mockWalletFile.close).called(1);
        expect(
          fakePrefs.get('unlock_failed_attempts_v1_post_auth_authoritative_a'),
          2,
        );
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletA,
            prefsService: fakePrefs,
          ),
          0,
        );

        // 2. Wrong password #1 while storage is still failing: reset retry
        // fails and writing count=1 also fails -> authoritative count advances
        // to 1 (does NOT merge stale stored=2), and storage failure is surfaced
        // instead of claiming a durable wrong-password decrement.
        bloc.add(submitPassword('wrong-1'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.status,
                  'status',
                  WalletUnlockStatus.failure,
                )
                .having(
                  (WalletUnlockState s) => s.isIncorrectPassword,
                  'isIncorrectPassword',
                  isFalse,
                ),
          ),
        );
        expect(decryptCalls, 2);
        expect(
          WalletUnlockBloc.readFailedAttemptsForWallet(
            walletA,
            prefsService: fakePrefs,
          ),
          1,
        );

        // 3. Another manual submission while storage is still failing refuses
        // to decrypt until pending confirmed failure (1) is persisted.
        bloc.add(submitPassword('wrong-blocked'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.status,
                  'status',
                  WalletUnlockStatus.failure,
                )
                .having(
                  (WalletUnlockState s) => s.isIncorrectPassword,
                  'isIncorrectPassword',
                  isFalse,
                ),
          ),
        );
        expect(decryptCalls, 2);

        // 4. Storage recovers before wrong password #2: retry persists the
        // authoritative post-auth count (1, NOT 0 and NOT stale 2!), then
        // wrong password #2 records 2 (remaining=1, MUST NOT auto-erase!).
        fakePrefs.failPut = false;
        bloc.add(submitPassword('wrong-2'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<WalletUnlockState>()
                .having(
                  (WalletUnlockState s) => s.status,
                  'status',
                  WalletUnlockStatus.failure,
                )
                .having(
                  (WalletUnlockState s) => s.remainingAttempts,
                  'remainingAttempts',
                  1,
                )
                .having(
                  (WalletUnlockState s) => s.isIncorrectPassword,
                  'isIncorrectPassword',
                  isTrue,
                ),
          ),
        );
        expect(decryptCalls, 3);
        expect(
          fakePrefs.get('unlock_failed_attempts_v1_post_auth_authoritative_a'),
          2,
        );

        // 5. Wrong password #3 reaches limit=3 -> triggers auto-erase.
        bloc.add(submitPassword('wrong-3'));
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
        expect(
          fakePrefs.get('unlock_failed_attempts_v1_post_auth_authoritative_a'),
          3,
        );
      },
    );

    test('WalletUnlockWalletSelected to an already exhausted wallet emits '
        'autoEraseTriggered immediately', () async {
      final _FakeSharedPrefsService fakePrefs = _FakeSharedPrefsService();
      const String walletA = '/tmp/wallets/select_healthy_a';
      const String walletB = '/tmp/wallets/select_exhausted_b';
      await WalletUnlockBloc.saveFailedAttemptsForWallet(
        walletB,
        3,
        prefsService: fakePrefs,
      );

      String activeWallet = walletA;
      int biometricCleared = 0;
      int backupCleared = 0;
      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => activeWallet,
        selectWalletPath: (String nextPath) async => activeWallet = nextPath,
        getAutoEraseWalletLimit: () => 3,
        clearBiometricCredential: () async => biometricCleared += 1,
        clearWalletBackupStatus: () async => backupCleared += 1,
        prefsService: fakePrefs,
      );
      addTearDown(bloc.close);

      expect(bloc.state.status, WalletUnlockStatus.initial);
      expect(bloc.state.remainingAttempts, 3);

      bloc.add(const WalletUnlockWalletSelected(walletPath: walletB));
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
              )
              .having(
                (WalletUnlockState s) => s.selectedWalletPath,
                'selectedWalletPath',
                walletB,
              ),
        ),
      );
      expect(biometricCleared, 1);
      expect(backupCleared, 1);
    });

    test('WalletUnlockBloc aborts cleanly without emitting success or running '
        'post-init/post-unlock callbacks when session generation is invalidated '
        'mid-flight', () async {
      final _MockWalletFile mockWalletFile = _MockWalletFile();
      when(() => mockWalletFile.htlcDbKey).thenReturn(null);
      when(() => mockWalletFile.isClosed).thenReturn(false);

      // 1. First-time unlock invalidated during initWalletAfterDecryption.
      int fetchBalancesCalls = 0;
      int afterInitCalls = 0;
      int errorNotifications = 0;
      final Completer<void> initEntered = Completer<void>();
      final Completer<void> releaseInit = Completer<void>();
      final WalletUnlockBloc firstBloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () => afterInitCalls++,
        decryptWallet: (_, _) async => mockWalletFile,
        initWalletAfterDecryption: (_) async {
          initEntered.complete();
          await releaseInit.future;
        },
        getWalletPath: () => '/tmp/wallets/cancel_first_unlock',
        setWalletFile: (_) {},
        isWalletInitCompleted: () => false,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getUnfinishedAttempt: () => false,
        saveUnfinishedAttempt: ({required bool unfinished}) async {},
        getAutoEraseWalletLimit: () => 5,
        onFetchBalances: () => fetchBalancesCalls++,
        sendErrorNotification: (_, _) async => errorNotifications++,
      );
      addTearDown(firstBloc.close);

      final List<WalletUnlockStatus> firstStatuses = <WalletUnlockStatus>[];
      final StreamSubscription<WalletUnlockState> firstSub = firstBloc.stream
          .listen((WalletUnlockState s) => firstStatuses.add(s.status));
      addTearDown(firstSub.cancel);

      firstBloc.add(submitPassword('CorrectPassword1!'));
      await initEntered.future;

      // Simulate concurrent lock/switch invalidating the session generation.
      InitUtils.invalidateWalletSessionGeneration();
      releaseInit.complete();
      await expectLater(
        firstBloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.initial,
          ),
        ),
      );
      expect(firstStatuses, isNot(contains(WalletUnlockStatus.success)));
      expect(firstStatuses, isNot(contains(WalletUnlockStatus.failure)));
      expect(fetchBalancesCalls, 0);
      expect(afterInitCalls, 0);
      expect(errorNotifications, 0);

      // 2. Warm re-unlock invalidated during WalletConnect session unlock.
      int afterUnlockCalls = 0;
      int catchUpCalls = 0;
      final Completer<void> wcUnlockEntered = Completer<void>();
      final Completer<void> releaseWcUnlock = Completer<void>();
      final WalletUnlockBloc warmBloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async => afterUnlockCalls++,
        afterInitCallback: () {},
        decryptWallet: (_, _) async => mockWalletFile,
        onUnlockWeb3WalletSession: (_, _) async {
          wcUnlockEntered.complete();
          await releaseWcUnlock.future;
        },
        onCatchUpAutoReceive: () async => catchUpCalls++,
        getWalletPath: () => '/tmp/wallets/cancel_warm_unlock',
        setWalletFile: (_) {},
        isWalletInitCompleted: () => true,
        getNumFailedAttempts: () => 0,
        saveNumFailedAttempts: (_) async {},
        getUnfinishedAttempt: () => false,
        saveUnfinishedAttempt: ({required bool unfinished}) async {},
        getAutoEraseWalletLimit: () => 5,
        onFetchBalances: () {},
        sendErrorNotification: (_, _) async => errorNotifications++,
      );
      addTearDown(warmBloc.close);

      final List<WalletUnlockStatus> warmStatuses = <WalletUnlockStatus>[];
      final StreamSubscription<WalletUnlockState> warmSub = warmBloc.stream
          .listen((WalletUnlockState s) => warmStatuses.add(s.status));
      addTearDown(warmSub.cancel);

      warmBloc.add(submitPassword('CorrectPassword1!'));
      await wcUnlockEntered.future;

      InitUtils.invalidateWalletSessionGeneration();
      releaseWcUnlock.complete();
      await expectLater(
        warmBloc.stream,
        emitsThrough(
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.initial,
          ),
        ),
      );
      expect(warmStatuses, isNot(contains(WalletUnlockStatus.success)));
      expect(warmStatuses, isNot(contains(WalletUnlockStatus.failure)));
      expect(afterUnlockCalls, 0);
      expect(catchUpCalls, 0);
      expect(errorNotifications, 0);
    });
  });
}
