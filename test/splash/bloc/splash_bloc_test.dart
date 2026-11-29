import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('SplashBloc', () {
    late List<String> callLog;
    late String? walletPath;
    late String? selectedNode;

    SplashBloc buildBloc() {
      return SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        stopHtlcSwapSync: () async => callLog.add('stopHtlcSwapSync'),
        closeHtlcSwapStorage: () async => callLog.add('closeHtlcSwapStorage'),
        closeHive: () async => callLog.add('closeHive'),
        deleteCacheBox: (String boxName) async =>
            callLog.add('deleteCacheBox:$boxName'),
        deleteWeb3Cache: () async => callLog.add('deleteWeb3Cache'),
        deleteHtlcDatabase: () async => callLog.add('deleteHtlcDatabase'),
        deleteLegacyHtlcBoxes: () async => callLog.add('deleteLegacyHtlcBoxes'),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async {
          callLog.add('closeAndDeleteWalletFile');
          walletPath = null;
        },
        getWalletPath: () => walletPath,
        getSelectedNode: () => selectedNode,
        exitApp: () => callLog.add('exitApp'),
      );
    }

    setUp(() {
      callLog = <String>[];
      walletPath = null;
      selectedNode = null;
    });

    test('initial state is SplashInitial', () {
      final SplashBloc bloc = buildBloc();
      addTearDown(bloc.close);

      expect(bloc.state, const SplashInitial());
    });

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to accessWallet when no wallet path exists',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.accessWallet),
      ],
      verify: (_) => expect(callLog, <String>['initApp']),
    );

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to home when wallet path and selected node exist',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = kEmbeddedNode;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'normal flow navigates to nodeManagement when wallet exists without node',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = null;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.nodeManagement),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'development flow navigates directly to home when wallet path exists',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = null;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.development,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.home),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'deleteCache flow preserves HTLC database and keystore, deletes caches, '
      'and exits',
      setUp: () {
        walletPath = '/tmp/wallet';
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.deleteCache,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashCacheDeleted(),
      ],
      verify: (_) {
        expect(callLog, <String>[
          'deleteWeb3Cache',
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'closeHive',
          for (final String box in kCacheBoxesToBeDeleted)
            'deleteCacheBox:$box',
          'exitApp',
        ]);
      },
    );

    blocTest<SplashBloc, SplashState>(
      'resetWallet flow executes full reset sequence in exact order and '
      'navigates to accessWallet',
      setUp: () {
        walletPath = '/tmp/wallet';
        selectedNode = kEmbeddedNode;
      },
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => const <SplashState>[
        SplashInProgress(),
        SplashNavigateTo(SplashDestination.accessWallet),
      ],
      verify: (_) {
        expect(callLog, <String>[
          'setWalletInitIncomplete',
          'clearLastNotification',
          'stopWebSocketClient',
          'clearAutoReceivePool',
          'deleteWeb3Cache',
          'stopHtlcSwapSync',
          'closeHtlcSwapStorage',
          'closeHive',
          for (final String box in kCacheBoxesToBeDeleted)
            'deleteCacheBox:$box',
          'deleteHtlcDatabase',
          'deleteLegacyHtlcBoxes',
          'deleteKeyStoreBox',
          'closeAndDeleteWalletFile',
          'initApp',
        ]);
      },
    );

    blocTest<SplashBloc, SplashState>(
      'emits SplashFailure(failedWhileClearing: true) when deleteWeb3Cache '
      'throws during resetWallet without deleting wallet files',
      build: () => SplashBloc(
        setWalletInitIncomplete: () => callLog.add('setWalletInitIncomplete'),
        clearLastNotification: () async => callLog.add('clearLastNotification'),
        stopWebSocketClient: () => callLog.add('stopWebSocketClient'),
        clearAutoReceivePool: () => callLog.add('clearAutoReceivePool'),
        deleteWeb3Cache: () => Future<void>.error(StateError('wc reset hung')),
        deleteKeyStoreBox: () async => callLog.add('deleteKeyStoreBox'),
        closeAndDeleteWalletFile: () async =>
            callLog.add('closeAndDeleteWalletFile'),
      ),
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () async => callLog.add('initApp'),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>()
            .having(
              (SplashFailure s) => s.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            )
            .having(
              (SplashFailure s) => s.error.toString(),
              'error',
              contains('wc reset hung'),
            ),
      ],
      verify: (_) {
        expect(callLog, isNot(contains('deleteKeyStoreBox')));
        expect(callLog, isNot(contains('closeAndDeleteWalletFile')));
      },
    );

    blocTest<SplashBloc, SplashState>(
      'emits SplashFailure(failedWhileClearing: false) when initApp throws '
      'after clearing finishes in resetWallet',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.resetWallet,
          initApp: () => Future<void>.error(Exception('post-reset init boom')),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>().having(
          (SplashFailure s) => s.failedWhileClearing,
          'failedWhileClearing',
          isFalse,
        ),
      ],
    );

    blocTest<SplashBloc, SplashState>(
      'emits SplashFailure when initialization throws',
      build: buildBloc,
      act: (SplashBloc bloc) => bloc.add(
        SplashStarted(
          flow: SplashFlow.normal,
          initApp: () => Future<void>.error(Exception('init boom')),
        ),
      ),
      expect: () => <Matcher>[
        isA<SplashInProgress>(),
        isA<SplashFailure>().having(
          (SplashFailure s) => s.error.toString(),
          'error',
          contains('init boom'),
        ),
      ],
    );

    test('drops duplicate SplashStarted events while running', () async {
      int initCalls = 0;
      final Completer<void> completer = Completer<void>();
      final SplashBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(
          SplashStarted(
            flow: SplashFlow.normal,
            initApp: () {
              initCalls += 1;
              return completer.future;
            },
          ),
        )
        ..add(
          SplashStarted(
            flow: SplashFlow.normal,
            initApp: () async {
              initCalls += 1;
            },
          ),
        );

      await Future<void>.delayed(Duration.zero);
      completer.complete();
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(initCalls, 1);
    });

    test('resetWallet waits for in-flight walletFile.access before deleting '
        'keystore file and never releases mutex prematurely', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'splash_reset_wallet_lock_',
      );
      final WalletFile? previousWalletFile = kWalletFile;
      final String? previousWalletPath = kWalletPath;
      addTearDown(() {
        kWalletFile = previousWalletFile;
        kWalletPath = previousWalletPath;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final String tempWalletPath = path.join(tempDir.path, 'keystore');
      final KeyStore keyStore = await KeyStore.newRandom();
      final Address baseAddress = await (await keyStore.getAccount())
          .getAddress();
      await WalletFile.write(
        tempWalletPath,
        'reset-pass-123',
        HEX.decode(keyStore.entropy),
        metadata: <String, dynamic>{
          baseAddressKey: baseAddress.toString(),
          walletTypeKey: keyStoreWalletType,
        },
      );
      final KeyStoreWalletFile activeWallet = await KeyStoreWalletFile.decrypt(
        tempWalletPath,
        'reset-pass-123',
      );

      kWalletFile = activeWallet;
      kWalletPath = tempWalletPath;

      final Completer<void> accessEntered = Completer<void>();
      final Completer<void> releaseAccess = Completer<void>();
      bool queuedEntered = false;

      final Future<String?> activeOp = activeWallet.access<String?>((
        Wallet wallet,
      ) async {
        accessEntered.complete();
        await releaseAccess.future;
        return (wallet as KeyStore).mnemonic;
      });
      await accessEntered.future;

      final Future<void> queuedOp = activeWallet.access<void>((_) async {
        queuedEntered = true;
      });
      final Future<void> queuedRejection = expectLater(
        queuedOp,
        throwsA(isA<WalletException>()),
      );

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
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);

      bloc.add(
        SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Reset has invalidated and cleared kWalletFile, but must still be
      // waiting on the active access() before deleting the keystore file.
      expect(kWalletFile, isNull);
      expect(activeWallet.isClosed, isTrue);
      expect(activeWallet.isOpen, isTrue);
      expect(queuedEntered, isFalse);
      expect(File(tempWalletPath).existsSync(), isTrue);

      releaseAccess.complete();
      expect(await activeOp, keyStore.mnemonic);
      await queuedRejection;
      await expectLater(
        bloc.stream,
        emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
      );

      expect(queuedEntered, isFalse);
      expect(activeWallet.isOpen, isFalse);
      expect(kWalletPath, isNull);
      expect(File(tempWalletPath).existsSync(), isFalse);
    });

    test(
      'resetWallet preserves other wallets per-wallet backup status, failed '
      'attempts, derived addresses, and default address across kSharedPrefsBox '
      'deletion while clearing target wallet records and global settings',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'splash_reset_preserve_other_wallets_',
        );
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        final WalletFile? previousWalletFile = kWalletFile;
        final String? previousWalletPath = kWalletPath;
        final int? previousFailedAttempts = kNumFailedUnlockAttempts;
        Hive.init(tempDir.path);
        addTearDown(() async {
          await Hive.close();
          sharedPrefsService = previousPrefs;
          kWalletFile = previousWalletFile;
          kWalletPath = previousWalletPath;
          kNumFailedUnlockAttempts = previousFailedAttempts;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        sharedPrefsService = await SharedPrefsService.getInstance();

        final KeyStore ksA = await KeyStore.newRandom();
        final KeyStore ksB = await KeyStore.newRandom();
        final String baseA = (await (await ksA.getAccount()).getAddress())
            .toString();
        final String baseB = (await (await ksB.getAccount()).getAddress())
            .toString();
        final String secondaryB = (await (await ksB.getAccount(
          1,
        )).getAddress()).toString();

        final String walletAPath = path.join(tempDir.path, 'wallet_a');
        final String walletBPath = path.join(tempDir.path, 'wallet_b');
        await WalletFile.write(
          walletAPath,
          'PassA123!',
          HEX.decode(ksA.entropy),
          metadata: <String, dynamic>{
            baseAddressKey: baseA,
            walletTypeKey: keyStoreWalletType,
          },
        );
        await WalletFile.write(
          walletBPath,
          'PassB123!',
          HEX.decode(ksB.entropy),
          metadata: <String, dynamic>{
            baseAddressKey: baseB,
            walletTypeKey: keyStoreWalletType,
          },
        );

        final WalletBackupStore backupStore = WalletBackupStore();
        await backupStore.markCreatedUnbacked(walletPath: walletAPath);
        await backupStore.markCreatedUnbacked(walletPath: walletBPath);
        await WalletUnlockBloc.saveFailedAttemptsForWallet(walletAPath, 2);
        await WalletUnlockBloc.saveFailedAttemptsForWallet(walletBPath, 1);
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletAddressesStorageKey(baseA),
          jsonEncode(<String>[baseA]),
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletDefaultAddressStorageKey(baseA),
          baseA,
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletAddressesStorageKey(baseB),
          jsonEncode(<String>[baseB, secondaryB]),
        );
        await sharedPrefsService!.put(
          ZenonAddressUtils.walletDefaultAddressStorageKey(baseB),
          secondaryB,
        );
        await sharedPrefsService!.put(
          kSelectedNodeKey,
          'wss://node.zenonhub.io:35998',
        );

        kWalletPath = walletAPath;
        kWalletFile = null;
        String? deletedHtlcBaseAddress;

        final SplashBloc bloc = SplashBloc(
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          deleteWeb3Cache: () async {},
          deleteHtlcDatabaseForWallet: (String? baseAddr) async {
            deletedHtlcBaseAddress = baseAddr;
          },
          deleteLegacyHtlcBoxes: () async {},
          clearBiometricCredential: () async {},
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        bloc.add(
          SplashStarted(
            flow: SplashFlow.resetWallet,
            initApp: () async {
              await sharedPrefsService!.checkIfBoxIsOpen();
            },
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(const SplashNavigateTo(SplashDestination.accessWallet)),
        );

        // C1: plaintext baseAddress of Wallet A was passed for swap DB delete.
        expect(deletedHtlcBaseAddress, baseA);
        expect(File(walletAPath).existsSync(), isFalse);
        expect(File(walletBPath).existsSync(), isTrue);

        // Target Wallet A records and global settings are wiped.
        expect(backupStore.read(walletPath: walletAPath), isNull);
        expect(
          sharedPrefsService!.get(unlockFailedAttemptsStorageKey(walletAPath)!),
          isNull,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletAddressesStorageKey(baseA),
          ),
          isNull,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletDefaultAddressStorageKey(baseA),
          ),
          isNull,
        );
        expect(sharedPrefsService!.get(kSelectedNodeKey), isNull);

        // Surviving Wallet B records remain completely intact!
        expect(backupStore.read(walletPath: walletBPath)?.isBackedUp, isFalse);
        expect(
          sharedPrefsService!.get(unlockFailedAttemptsStorageKey(walletBPath)!),
          1,
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletAddressesStorageKey(baseB),
          ),
          jsonEncode(<String>[baseB, secondaryB]),
        );
        expect(
          sharedPrefsService!.get(
            ZenonAddressUtils.walletDefaultAddressStorageKey(baseB),
          ),
          secondaryB,
        );
      },
    );
  });
}
