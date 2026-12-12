import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/change_wallet_password/change_wallet_password.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/legacy_htlc_swaps_migrator.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockWalletFile extends Mock implements WalletFile {}

class MockHtlcSwapSyncService extends Mock implements HtlcSwapSyncService {}

class MockHtlcSwapLocalStorageApi extends Mock
    implements HtlcSwapLocalStorageApi {}

class MockLegacyHtlcSwapsMigrator extends Mock
    implements LegacyHtlcSwapsMigrator {}

class MockWeb3WalletService extends Mock implements IWeb3WalletService {}

void main() {
  group('ChangeWalletPasswordBloc', () {
    const String walletPath = '/tmp/test-wallet';
    const String baseAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
    const String currentPassword = 'OldPassword1!';
    const String newPassword = 'NewPassword2@';

    late List<int> oldKey;
    late List<int> newKey;
    late MockWalletFile mockWalletFile;
    late MockHtlcSwapSyncService mockSyncService;
    late MockHtlcSwapLocalStorageApi mockStorageApi;
    late MockLegacyHtlcSwapsMigrator mockMigrator;
    late List<String> reportedErrorTitles;

    setUp(() {
      oldKey = List<int>.generate(32, (int i) => i + 1);
      newKey = List<int>.generate(32, (int i) => 200 + (i % 50));
      mockWalletFile = MockWalletFile();
      mockSyncService = MockHtlcSwapSyncService();
      mockStorageApi = MockHtlcSwapLocalStorageApi();
      mockMigrator = MockLegacyHtlcSwapsMigrator();
      reportedErrorTitles = <String>[];

      when(() => mockWalletFile.htlcDbKey).thenReturn(oldKey);
      when(() => mockSyncService.stop()).thenAnswer((_) async {});
      when(() => mockSyncService.start()).thenReturn(null);
      when(
        () => mockMigrator.migrateIfNeeded(
          walletBaseAddress: any(named: 'walletBaseAddress'),
          encryptionKey: any(named: 'encryptionKey'),
        ),
      ).thenAnswer(
        (_) async => const LegacyHtlcSwapsMigrationResult(
          migratedCount: 0,
          failedCount: 0,
          deletedLegacyBoxes: true,
        ),
      );
      when(
        () => mockStorageApi.beginRekey(
          oldEncryptionKey: any(named: 'oldEncryptionKey'),
          newEncryptionKey: any(named: 'newEncryptionKey'),
        ),
      ).thenAnswer((_) async {});
      when(() => mockStorageApi.commitRekey()).thenAnswer((_) async {});
      when(() => mockStorageApi.rollbackRekey(any())).thenAnswer((_) async {});
      when(
        () => mockWalletFile.changePassword(
          any(),
          any(),
          newHtlcDbKey: any(named: 'newHtlcDbKey'),
        ),
      ).thenAnswer((_) async {});
    });

    ChangeWalletPasswordBloc buildBloc({
      Future<WalletFile> Function(String path, String password)? decrypt,
      String? baseAddressValue = baseAddress,
    }) => ChangeWalletPasswordBloc(
      decryptWalletFile: decrypt ?? (_, _) async => mockWalletFile,
      walletPathProvider: () => walletPath,
      walletFileProvider: () => mockWalletFile,
      walletBaseAddressProvider: () => baseAddressValue,
      syncService: mockSyncService,
      storageApi: mockStorageApi,
      legacyMigrator: mockMigrator,
      generateHtlcDbKey: () => newKey,
      reportError: (Object error, String title) async {
        reportedErrorTitles.add(title);
      },
    );

    blocTest<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      'emits IncorrectCurrentPassword without stopping sync or rekeying',
      build: () => buildBloc(
        decrypt: (_, _) async => throw IncorrectPasswordException(),
      ),
      act: (ChangeWalletPasswordBloc bloc) => bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: 'wrong',
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      ),
      expect: () => const <ChangeWalletPasswordState>[
        ChangeWalletPasswordLoading(),
        ChangeWalletPasswordIncorrectCurrentPassword(),
      ],
      verify: (_) {
        verifyNever(() => mockSyncService.stop());
        verifyNever(
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
          ),
        );
        expect(reportedErrorTitles, isEmpty);
      },
    );

    blocTest<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      'executes atomic stop -> migrate -> beginRekey -> changePassword -> '
      'commitRekey -> start in exact order',
      build: buildBloc,
      act: (ChangeWalletPasswordBloc bloc) => bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      ),
      expect: () => const <ChangeWalletPasswordState>[
        ChangeWalletPasswordLoading(),
        ChangeWalletPasswordSuccess(),
      ],
      verify: (_) {
        final List<int> legacyHiveKey = Crypto.digest(
          utf8.encode(currentPassword),
        );
        verifyInOrder(<Object? Function()>[
          () => mockSyncService.stop(),
          () => mockMigrator.migrateIfNeeded(
            walletBaseAddress: baseAddress,
            encryptionKey: legacyHiveKey,
          ),
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
          ),
          () => mockWalletFile.changePassword(
            currentPassword,
            newPassword,
            newHtlcDbKey: newKey,
          ),
          () => mockStorageApi.commitRekey(),
          () => mockSyncService.start(),
        ]);
        verifyNever(() => mockStorageApi.rollbackRekey(any()));
      },
    );

    blocTest<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      'rolls back rekey and restarts sync service if changePassword fails',
      setUp: () {
        when(
          () => mockWalletFile.changePassword(
            any(),
            any(),
            newHtlcDbKey: any(named: 'newHtlcDbKey'),
          ),
        ).thenThrow(StateError('write failed'));
      },
      build: buildBloc,
      act: (ChangeWalletPasswordBloc bloc) => bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      ),
      expect: () => <Matcher>[
        isA<ChangeWalletPasswordLoading>(),
        isA<ChangeWalletPasswordFailure>(),
      ],
      verify: (_) {
        final List<int> legacyHiveKey = Crypto.digest(
          utf8.encode(currentPassword),
        );
        verifyInOrder(<Object? Function()>[
          () => mockSyncService.stop(),
          () => mockMigrator.migrateIfNeeded(
            walletBaseAddress: baseAddress,
            encryptionKey: legacyHiveKey,
          ),
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
          ),
          () => mockWalletFile.changePassword(
            currentPassword,
            newPassword,
            newHtlcDbKey: newKey,
          ),
          () => mockStorageApi.rollbackRekey(oldKey),
          () => mockSyncService.start(),
        ]);
        verifyNever(() => mockStorageApi.commitRekey());
        expect(reportedErrorTitles, <String>['Change error']);
      },
    );

    blocTest<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      'still restarts sync service if pre-rekey migration throws',
      setUp: () {
        when(
          () => mockMigrator.migrateIfNeeded(
            walletBaseAddress: any(named: 'walletBaseAddress'),
            encryptionKey: any(named: 'encryptionKey'),
          ),
        ).thenThrow(StateError('migration failed'));
      },
      build: buildBloc,
      act: (ChangeWalletPasswordBloc bloc) => bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      ),
      expect: () => <Matcher>[
        isA<ChangeWalletPasswordLoading>(),
        isA<ChangeWalletPasswordFailure>(),
      ],
      verify: (_) {
        verify(() => mockSyncService.stop()).called(1);
        verify(() => mockSyncService.start()).called(1);
        verifyNever(
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
          ),
        );
      },
    );

    test(
      'drops concurrent submissions while a rekey is already in progress',
      () async {
        final Completer<WalletFile> decryptCompleter = Completer<WalletFile>();
        final ChangeWalletPasswordBloc bloc = buildBloc(
          decrypt: (_, _) => decryptCompleter.future,
        );
        addTearDown(bloc.close);

        const ChangeWalletPasswordSubmitted event =
            ChangeWalletPasswordSubmitted(
              currentPassword: currentPassword,
              newPassword: newPassword,
              decryptErrorTitle: 'Decrypt error',
              changePasswordErrorTitle: 'Change error',
            );

        bloc
          ..add(event)
          ..add(event);

        await Future<void>.delayed(Duration.zero);
        decryptCompleter.complete(mockWalletFile);
        await expectLater(
          bloc.stream,
          emitsThrough(const ChangeWalletPasswordSuccess()),
        );

        verify(() => mockSyncService.stop()).called(1);
        verify(
          () => mockWalletFile.changePassword(
            currentPassword,
            newPassword,
            newHtlcDbKey: newKey,
          ),
        ).called(1);
        verify(() => mockStorageApi.commitRekey()).called(1);
        verifyNever(() => mockStorageApi.rollbackRekey(any()));
      },
    );

    test(
      'serializes password-change transactions across separate bloc instances',
      () async {
        final List<String> trace = <String>[];
        final Completer<WalletFile> firstDecrypt = Completer<WalletFile>();
        final ChangeWalletPasswordBloc bloc1 = buildBloc(
          decrypt: (_, _) {
            trace.add('decrypt1-start');
            return firstDecrypt.future;
          },
        );
        final ChangeWalletPasswordBloc bloc2 = buildBloc(
          decrypt: (_, _) async {
            trace.add('decrypt2-start');
            throw IncorrectPasswordException();
          },
        );
        addTearDown(() async {
          await bloc1.close();
          await bloc2.close();
        });

        when(() => mockStorageApi.commitRekey()).thenAnswer((_) async {
          trace.add('commit1');
        });

        const ChangeWalletPasswordSubmitted event =
            ChangeWalletPasswordSubmitted(
              currentPassword: currentPassword,
              newPassword: newPassword,
              decryptErrorTitle: 'Decrypt error',
              changePasswordErrorTitle: 'Change error',
            );

        bloc1.add(event);
        await Future<void>.delayed(Duration.zero);
        bloc2.add(event);
        await Future<void>.delayed(Duration.zero);

        // Second bloc must not begin until the first transaction finishes.
        expect(trace, <String>['decrypt1-start']);

        firstDecrypt.complete(mockWalletFile);
        await expectLater(
          bloc2.stream,
          emitsThrough(const ChangeWalletPasswordIncorrectCurrentPassword()),
        );
        expect(trace, <String>['decrypt1-start', 'commit1', 'decrypt2-start']);
      },
    );

    test(
      'closes temporary verification WalletFile without closing active wallet '
      'on success path',
      () async {
        final MockWalletFile tempWalletFile = MockWalletFile();
        when(tempWalletFile.close).thenAnswer((_) async {});
        when(mockWalletFile.close).thenAnswer((_) async {});

        final ChangeWalletPasswordBloc bloc = buildBloc(
          decrypt: (_, _) async => tempWalletFile,
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: currentPassword,
            newPassword: newPassword,
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsThrough(const ChangeWalletPasswordSuccess()),
        );

        verify(tempWalletFile.close).called(1);
        verifyNever(mockWalletFile.close);
      },
    );

    test(
      'closes temporary verification WalletFile even when rekey fails',
      () async {
        final MockWalletFile tempWalletFile = MockWalletFile();
        when(tempWalletFile.close).thenAnswer((_) async {});
        when(mockWalletFile.close).thenAnswer((_) async {});
        when(
          () => mockWalletFile.changePassword(
            any(),
            any(),
            newHtlcDbKey: any(named: 'newHtlcDbKey'),
          ),
        ).thenThrow(StateError('write failed'));

        final ChangeWalletPasswordBloc bloc = buildBloc(
          decrypt: (_, _) async => tempWalletFile,
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: currentPassword,
            newPassword: newPassword,
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsThrough(isA<ChangeWalletPasswordFailure>()),
        );

        verify(tempWalletFile.close).called(1);
        verifyNever(mockWalletFile.close);
      },
    );

    test('does not close active wallet when decrypt returns the identical '
        'WalletFile instance', () async {
      when(mockWalletFile.close).thenAnswer((_) async {});

      final ChangeWalletPasswordBloc bloc = buildBloc(
        decrypt: (_, _) async => mockWalletFile,
      );
      addTearDown(bloc.close);

      bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      );

      await expectLater(
        bloc.stream,
        emitsThrough(const ChangeWalletPasswordSuccess()),
      );

      verifyNever(mockWalletFile.close);
    });

    test(
      'rekeys and commits active encrypted WalletConnect store atomically '
      'alongside swap storage',
      () async {
        final MockWeb3WalletService mockWc = MockWeb3WalletService();
        when(
          () => mockWc.beginRekeyActiveWalletStore(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
            expectedWalletId: any(named: 'expectedWalletId'),
          ),
        ).thenAnswer((_) async {});
        when(mockWc.commitRekeyActiveWalletStore).thenAnswer((_) async {});
        when(
          () => mockWc.rollbackRekeyActiveWalletStore(any()),
        ).thenAnswer((_) async {});
        final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
          decryptWalletFile: (_, _) async => mockWalletFile,
          walletPathProvider: () => walletPath,
          walletFileProvider: () => mockWalletFile,
          walletBaseAddressProvider: () => baseAddress,
          syncService: mockSyncService,
          storageApi: mockStorageApi,
          legacyMigrator: mockMigrator,
          web3WalletService: mockWc,
          generateHtlcDbKey: () => newKey,
          reportError: (Object error, String title) async {
            reportedErrorTitles.add(title);
          },
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: currentPassword,
            newPassword: newPassword,
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(const <ChangeWalletPasswordState>[
            ChangeWalletPasswordLoading(),
            ChangeWalletPasswordSuccess(),
          ]),
        );

        verifyInOrder(<Object? Function()>[
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
          ),
          () => mockWc.beginRekeyActiveWalletStore(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
            expectedWalletId: baseAddress,
          ),
          () => mockWalletFile.changePassword(
            currentPassword,
            newPassword,
            newHtlcDbKey: newKey,
          ),
          () => mockStorageApi.commitRekey(),
          mockWc.commitRekeyActiveWalletStore,
        ]);
        verifyNever(() => mockWc.rollbackRekeyActiveWalletStore(any()));
        verifyNever(() => mockStorageApi.rollbackRekey(any()));
      },
    );

    test('rolls back both WalletConnect store and swap storage rekeys when '
        'walletFile.changePassword throws', () async {
      final MockWeb3WalletService mockWc = MockWeb3WalletService();
      when(
        () => mockWc.beginRekeyActiveWalletStore(
          oldEncryptionKey: any(named: 'oldEncryptionKey'),
          newEncryptionKey: any(named: 'newEncryptionKey'),
          expectedWalletId: any(named: 'expectedWalletId'),
        ),
      ).thenAnswer((_) async {});
      when(mockWc.commitRekeyActiveWalletStore).thenAnswer((_) async {});
      when(
        () => mockWc.rollbackRekeyActiveWalletStore(any()),
      ).thenAnswer((_) async {});
      when(
        () => mockWalletFile.changePassword(
          any(),
          any(),
          newHtlcDbKey: any(named: 'newHtlcDbKey'),
        ),
      ).thenThrow(StateError('keystore write failed'));

      final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
        decryptWalletFile: (_, _) async => mockWalletFile,
        walletPathProvider: () => walletPath,
        walletFileProvider: () => mockWalletFile,
        walletBaseAddressProvider: () => baseAddress,
        syncService: mockSyncService,
        storageApi: mockStorageApi,
        legacyMigrator: mockMigrator,
        web3WalletService: mockWc,
        generateHtlcDbKey: () => newKey,
        reportError: (Object error, String title) async {
          reportedErrorTitles.add(title);
        },
      );
      addTearDown(bloc.close);

      bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      );

      await expectLater(
        bloc.stream,
        emitsThrough(isA<ChangeWalletPasswordFailure>()),
      );

      verifyInOrder(<Object? Function()>[
        () => mockStorageApi.beginRekey(
          oldEncryptionKey: oldKey,
          newEncryptionKey: newKey,
        ),
        () => mockWc.beginRekeyActiveWalletStore(
          oldEncryptionKey: oldKey,
          newEncryptionKey: newKey,
          expectedWalletId: baseAddress,
        ),
        () => mockWalletFile.changePassword(
          currentPassword,
          newPassword,
          newHtlcDbKey: newKey,
        ),
        () => mockWc.rollbackRekeyActiveWalletStore(oldKey),
        () => mockStorageApi.rollbackRekey(oldKey),
      ]);
      verifyNever(mockWc.commitRekeyActiveWalletStore);
      verifyNever(() => mockStorageApi.commitRekey());
    });

    test('fails closed without rekeying if active wallet locks before '
        'beginRekey runs', () async {
      WalletFile? activeWallet = mockWalletFile;
      final MockWeb3WalletService mockWc = MockWeb3WalletService();
      when(() => mockSyncService.stop()).thenAnswer((_) async {
        // Simulate wallet lock/switch completing while sync service stops.
        activeWallet = null;
      });

      final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
        decryptWalletFile: (_, _) async => mockWalletFile,
        walletPathProvider: () => walletPath,
        walletFileProvider: () => activeWallet,
        walletBaseAddressProvider: () => baseAddress,
        syncService: mockSyncService,
        storageApi: mockStorageApi,
        legacyMigrator: mockMigrator,
        web3WalletService: mockWc,
        generateHtlcDbKey: () => newKey,
        reportError: (Object error, String title) async {
          reportedErrorTitles.add(title);
        },
      );
      addTearDown(bloc.close);

      bloc.add(
        const ChangeWalletPasswordSubmitted(
          currentPassword: currentPassword,
          newPassword: newPassword,
          decryptErrorTitle: 'Decrypt error',
          changePasswordErrorTitle: 'Change error',
        ),
      );

      await expectLater(
        bloc.stream,
        emitsThrough(isA<ChangeWalletPasswordFailure>()),
      );

      verifyNever(
        () => mockStorageApi.beginRekey(
          oldEncryptionKey: any(named: 'oldEncryptionKey'),
          newEncryptionKey: any(named: 'newEncryptionKey'),
        ),
      );
      verifyNever(
        () => mockWc.beginRekeyActiveWalletStore(
          oldEncryptionKey: any(named: 'oldEncryptionKey'),
          newEncryptionKey: any(named: 'newEncryptionKey'),
          expectedWalletId: any(named: 'expectedWalletId'),
        ),
      );
      verifyNever(
        () => mockWalletFile.changePassword(
          any(),
          any(),
          newHtlcDbKey: any(named: 'newHtlcDbKey'),
        ),
      );
    });

    test(
      'skips WalletConnect rekey and succeeds when encrypted WalletConnect '
      'store was unavailable at unlock for the active wallet',
      () async {
        final MockWeb3WalletService mockWc = MockWeb3WalletService();
        when(() => mockWc.activeWalletId).thenReturn(null);
        when(() => mockWc.unavailableStoreWalletId).thenReturn(baseAddress);

        final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
          decryptWalletFile: (_, _) async => mockWalletFile,
          walletPathProvider: () => walletPath,
          walletFileProvider: () => mockWalletFile,
          walletBaseAddressProvider: () => baseAddress,
          syncService: mockSyncService,
          storageApi: mockStorageApi,
          legacyMigrator: mockMigrator,
          web3WalletService: mockWc,
          generateHtlcDbKey: () => newKey,
          reportError: (Object error, String title) async {
            reportedErrorTitles.add(title);
          },
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: currentPassword,
            newPassword: newPassword,
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(const <ChangeWalletPasswordState>[
            ChangeWalletPasswordLoading(),
            ChangeWalletPasswordSuccess(),
          ]),
        );

        verifyInOrder(<Object? Function()>[
          () => mockStorageApi.beginRekey(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
          ),
          () => mockWalletFile.changePassword(
            currentPassword,
            newPassword,
            newHtlcDbKey: newKey,
          ),
          () => mockStorageApi.commitRekey(),
        ]);
        verifyNever(
          () => mockWc.beginRekeyActiveWalletStore(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
            expectedWalletId: any(named: 'expectedWalletId'),
          ),
        );
        verifyNever(mockWc.commitRekeyActiveWalletStore);
        verifyNever(() => mockWc.rollbackRekeyActiveWalletStore(any()));
      },
    );

    test(
      'still fails closed when WalletConnect service has no active store '
      'because of a lock race (unavailableStoreWalletId is null)',
      () async {
        final MockWeb3WalletService mockWc = MockWeb3WalletService();
        when(() => mockWc.activeWalletId).thenReturn(null);
        when(() => mockWc.unavailableStoreWalletId).thenReturn(null);
        when(
          () => mockWc.beginRekeyActiveWalletStore(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
            expectedWalletId: any(named: 'expectedWalletId'),
          ),
        ).thenThrow(
          StateError(
            'Cannot rekey WalletConnect store: no active unlocked store',
          ),
        );

        final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
          decryptWalletFile: (_, _) async => mockWalletFile,
          walletPathProvider: () => walletPath,
          walletFileProvider: () => mockWalletFile,
          walletBaseAddressProvider: () => baseAddress,
          syncService: mockSyncService,
          storageApi: mockStorageApi,
          legacyMigrator: mockMigrator,
          web3WalletService: mockWc,
          generateHtlcDbKey: () => newKey,
          reportError: (Object error, String title) async {
            reportedErrorTitles.add(title);
          },
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: currentPassword,
            newPassword: newPassword,
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsThrough(isA<ChangeWalletPasswordFailure>()),
        );

        verify(
          () => mockWc.beginRekeyActiveWalletStore(
            oldEncryptionKey: oldKey,
            newEncryptionKey: newKey,
            expectedWalletId: baseAddress,
          ),
        ).called(1);
        verify(() => mockStorageApi.rollbackRekey(oldKey)).called(1);
        verifyNever(
          () => mockWalletFile.changePassword(
            any(),
            any(),
            newHtlcDbKey: any(named: 'newHtlcDbKey'),
          ),
        );
        verifyNever(() => mockStorageApi.commitRekey());
        verifyNever(mockWc.commitRekeyActiveWalletStore);
      },
    );
  });
}
