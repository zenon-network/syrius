import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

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
  });
}
