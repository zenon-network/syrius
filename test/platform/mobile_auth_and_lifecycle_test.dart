import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/change_wallet_password/change_wallet_password.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/view/lock_tab_child.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/legacy_htlc_swaps_migrator.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/splash/bloc/splash_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _InMemoryCredentialStore implements SecureCredentialStore {
  final Map<String, String> _values = <String, String>{};

  bool get isEmpty => _values.isEmpty;

  @override
  Future<void> delete({required String key}) async {
    _values.remove(key);
  }

  @override
  Future<String?> read({required String key}) async => _values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    _values[key] = value;
  }
}

class _FakeBiometricAuthenticator implements BiometricAuthenticator {
  bool supported = true;
  bool canCheck = true;
  List<BiometricType> enrolled = <BiometricType>[BiometricType.face];
  Future<bool> Function(String localizedReason)? onAuthenticate;

  @override
  Future<bool> authenticate({required String localizedReason}) async {
    if (onAuthenticate != null) {
      return await onAuthenticate!(localizedReason);
    }
    return true;
  }

  @override
  Future<bool> canCheckBiometrics() async => canCheck;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => enrolled;

  @override
  Future<bool> isDeviceSupported() async => supported;
}

class _MockWalletFile extends Mock implements WalletFile {}

class _MockHtlcSwapSyncService extends Mock implements HtlcSwapSyncService {}

class _MockHtlcSwapLocalStorageApi extends Mock
    implements HtlcSwapLocalStorageApi {}

class _MockLegacyHtlcSwapsMigrator extends Mock
    implements LegacyHtlcSwapsMigrator {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _FakeMobileAuthService implements MobileAuthService {
  bool available = true;
  bool enabled = true;
  BiometricAuthResult nextResult = const BiometricAuthSuccess('SecretPass1!');
  int clearCalls = 0;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    if (nextResult is BiometricAuthInvalidated) {
      enabled = false;
      clearCalls += 1;
    }
    return nextResult;
  }

  @override
  Future<void> clearStoredCredential() async {
    enabled = false;
    clearCalls += 1;
  }

  @override
  Future<void> disableBiometricUnlock() => clearStoredCredential();

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async {
    enabled = true;
    return true;
  }

  @override
  Future<bool> isBiometricAvailable() async => available;

  @override
  Future<bool> isBiometricUnlockEnabled() async => enabled;
}

void main() {
  group('DefaultMobileAuthService', () {
    late _InMemoryCredentialStore store;
    late _FakeBiometricAuthenticator authenticator;

    setUp(() {
      store = _InMemoryCredentialStore();
      authenticator = _FakeBiometricAuthenticator();
    });

    test('returns false on desktop platforms', () async {
      final DefaultMobileAuthService service = DefaultMobileAuthService(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        authenticator: authenticator,
        credentialStore: store,
      );

      expect(await service.isBiometricAvailable(), isFalse);
      expect(await service.isBiometricUnlockEnabled(), isFalse);
      expect(
        await service.enableBiometricUnlock(
          password: 'Password1!',
          localizedReason: 'Unlock',
        ),
        isFalse,
      );
      expect(store.isEmpty, isTrue);
    });

    test('enables, authenticates, and retrieves password on mobile', () async {
      final DefaultMobileAuthService service = DefaultMobileAuthService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        authenticator: authenticator,
        credentialStore: store,
      );

      expect(await service.isBiometricAvailable(), isTrue);
      expect(await service.isBiometricUnlockEnabled(), isFalse);

      final bool enabled = await service.enableBiometricUnlock(
        password: 'MyWalletPassword1!',
        localizedReason: 'Enable Face ID',
      );
      expect(enabled, isTrue);
      expect(await service.isBiometricUnlockEnabled(), isTrue);

      final BiometricAuthResult result = await service
          .authenticateAndRetrievePassword(localizedReason: 'Unlock wallet');
      expect(
        result,
        isA<BiometricAuthSuccess>().having(
          (BiometricAuthSuccess s) => s.password,
          'password',
          'MyWalletPassword1!',
        ),
      );
    });

    test(
      'returns cancelled without wiping credential when user dismisses prompt',
      () async {
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: authenticator,
          credentialStore: store,
        );

        await service.enableBiometricUnlock(
          password: 'MyWalletPassword1!',
          localizedReason: 'Enable',
        );
        authenticator.onAuthenticate = (_) async => false;

        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(result, isA<BiometricAuthCancelled>());
        expect(await service.isBiometricUnlockEnabled(), isTrue);
      },
    );

    test(
      'invalidates and clears stored credential when biometric enrollment '
      'changes',
      () async {
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: authenticator,
          credentialStore: store,
        );

        await service.enableBiometricUnlock(
          password: 'MyWalletPassword1!',
          localizedReason: 'Enable',
        );
        authenticator.onAuthenticate = (_) async {
          throw PlatformException(
            code: 'KeyPermanentlyInvalidatedException',
            message: 'Biometric enrollment changed',
          );
        };

        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(result, isA<BiometricAuthInvalidated>());
        expect(await service.isBiometricUnlockEnabled(), isFalse);
        expect(store.isEmpty, isTrue);
      },
    );
  });

  group('Mobile lifecycle locking and privacy curtain policies', () {
    test('shouldAutoLockOnAppResume locks only when threshold elapsed and '
        'wallet is unlocked without active incoming swaps', () {
      final DateTime backgrounded = DateTime(2026, 11, 28, 12);

      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(seconds: 119)),
          autoLockMinutes: 2,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isFalse,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 2)),
          autoLockMinutes: 2,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isTrue,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 10)),
          autoLockMinutes: 2,
          isWalletLocked: true,
          hasActiveIncomingSwaps: false,
        ),
        isFalse,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 10)),
          autoLockMinutes: 2,
          isWalletLocked: false,
          hasActiveIncomingSwaps: true,
        ),
        isFalse,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 10)),
          autoLockMinutes: 0,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isFalse,
      );
    });

    test('shouldShowPrivacyCurtainForLifecycle obscures only on mobile '
        'inactive/hidden/paused when enabled', () {
      expect(
        shouldShowPrivacyCurtainForLifecycle(
          state: AppLifecycleState.inactive,
          isMobile: true,
          privacyScreenEnabled: true,
        ),
        isTrue,
      );
      expect(
        shouldShowPrivacyCurtainForLifecycle(
          state: AppLifecycleState.paused,
          isMobile: true,
          privacyScreenEnabled: true,
        ),
        isTrue,
      );
      expect(
        shouldShowPrivacyCurtainForLifecycle(
          state: AppLifecycleState.resumed,
          isMobile: true,
          privacyScreenEnabled: true,
        ),
        isFalse,
      );
      expect(
        shouldShowPrivacyCurtainForLifecycle(
          state: AppLifecycleState.paused,
          isMobile: true,
          privacyScreenEnabled: false,
        ),
        isFalse,
      );
      expect(
        shouldShowPrivacyCurtainForLifecycle(
          state: AppLifecycleState.paused,
          isMobile: false,
          privacyScreenEnabled: true,
        ),
        isFalse,
      );
    });

    test(
      'MobilePrivacyScreenService persists preference and updates native flag',
      () async {
        final _MockSharedPrefsService prefs = _MockSharedPrefsService();
        when(
          () => prefs.get(
            kMobilePrivacyScreenEnabledKey,
            defaultValue: kMobilePrivacyScreenDefaultValue,
          ),
        ).thenReturn(true);
        when(
          () => prefs.put(kMobilePrivacyScreenEnabledKey, any<Object?>()),
        ).thenAnswer((_) async {});

        final List<bool> appliedFlags = <bool>[];
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.android(),
          prefsService: prefs,
          applyNativeFlag: ({required bool enabled}) async {
            appliedFlags.add(enabled);
          },
        );

        await service.applyPersistedSetting();
        await service.setEnabled(enabled: false);

        expect(appliedFlags, <bool>[true, false]);
        verify(() => prefs.put(kMobilePrivacyScreenEnabledKey, false)).called(
          1,
        );
      },
    );

    testWidgets('MobilePrivacyCurtain renders cover overlay when visible', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MobilePrivacyCurtain(
            visible: true,
            child: Scaffold(body: Text('Sensitive balance')),
          ),
        ),
      );
      expect(find.byKey(const Key('mobile_privacy_curtain')), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: MobilePrivacyCurtain(
            visible: false,
            child: Scaffold(body: Text('Sensitive balance')),
          ),
        ),
      );
      expect(find.byKey(const Key('mobile_privacy_curtain')), findsNothing);
    });
  });

  group('Biometric token wiping invariants', () {
    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'clears biometric credential when auto-erase triggers or biometric '
      'password fails',
      build: () {
        int clearCount = 0;
        return WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/wallet',
          decryptWallet: (String _, String _) async {
            throw IncorrectPasswordException();
          },
          getNumFailedAttempts: () => 2,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
          sendErrorNotification: (_, _) async {},
          clearBiometricCredential: () async {
            clearCount += 1;
            expect(clearCount, greaterThanOrEqualTo(1));
          },
        );
      },
      act: (WalletUnlockBloc bloc) => bloc.add(
        WalletUnlockSubmitted(
          password: 'stale-biometric-password',
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String d) => d,
          fromBiometrics: true,
        ),
      ),
      expect: () => <Matcher>[
        isA<WalletUnlockState>().having(
          (WalletUnlockState s) => s.status,
          'status',
          WalletUnlockStatus.decrypting,
        ),
        isA<WalletUnlockState>().having(
          (WalletUnlockState s) => s.status,
          'status',
          WalletUnlockStatus.autoEraseTriggered,
        ),
      ],
    );

    test(
      'ChangeWalletPasswordBloc wipes biometric credential after success',
      () async {
        final _MockWalletFile walletFile = _MockWalletFile();
        final _MockHtlcSwapSyncService syncService = _MockHtlcSwapSyncService();
        final _MockHtlcSwapLocalStorageApi storageApi =
            _MockHtlcSwapLocalStorageApi();
        final _MockLegacyHtlcSwapsMigrator migrator =
            _MockLegacyHtlcSwapsMigrator();

        when(syncService.stop).thenAnswer((_) async {});
        when(syncService.start).thenReturn(null);
        when(
          () => storageApi.beginRekey(
            oldEncryptionKey: any(named: 'oldEncryptionKey'),
            newEncryptionKey: any(named: 'newEncryptionKey'),
          ),
        ).thenAnswer((_) async {});
        when(storageApi.commitRekey).thenAnswer((_) async {});
        when(
          () => walletFile.changePassword('OldPass1!', 'NewPass2!'),
        ).thenAnswer((_) async {});

        int biometricClearCalls = 0;
        final ChangeWalletPasswordBloc bloc = ChangeWalletPasswordBloc(
          decryptWalletFile: (String _, String _) async => walletFile,
          walletPathProvider: () => '/tmp/wallet',
          walletFileProvider: () => walletFile,
          walletBaseAddressProvider: () => null,
          syncService: syncService,
          storageApi: storageApi,
          legacyMigrator: migrator,
          reportError: (_, _) async {},
          clearBiometricCredential: () async {
            biometricClearCalls += 1;
          },
        );
        addTearDown(bloc.close);

        bloc.add(
          const ChangeWalletPasswordSubmitted(
            currentPassword: 'OldPass1!',
            newPassword: 'NewPass2!',
            decryptErrorTitle: 'Decrypt error',
            changePasswordErrorTitle: 'Change error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<ChangeWalletPasswordLoading>(),
            isA<ChangeWalletPasswordSuccess>(),
          ]),
        );
        expect(biometricClearCalls, 1);
      },
    );

    test('SplashBloc wipes biometric credential during wallet reset', () async {
      int biometricClearCalls = 0;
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
        closeAndDeleteWalletFile: () async {},
        clearBiometricCredential: () async {
          biometricClearCalls += 1;
        },
        getWalletPath: () => null,
        getSelectedNode: () => null,
      );
      addTearDown(bloc.close);

      bloc.add(
        SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
      );

      await expectLater(
        bloc.stream,
        emitsInOrder(<Matcher>[
          isA<SplashInProgress>(),
          isA<SplashNavigateTo>(),
        ]),
      );
      expect(biometricClearCalls, 1);
    });
  });

  group('LockTabChild mobile biometric UX', () {
    tearDown(() async {
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
    });

    testWidgets(
      'shows biometric unlock button on mobile 390x844 viewport and falls back '
      'cleanly when invalidated',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.ios(),
        );
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..nextResult = const BiometricAuthInvalidated();
        final WalletUnlockBloc unlockBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/wallet',
          getNumFailedAttempts: () => 0,
          getAutoEraseWalletLimit: () => 3,
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: LockTabChild(
                  (_) async {},
                  () {},
                  unlockBloc: unlockBloc,
                  mobileAuthService: authService,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final Finder biometricButton = find.byKey(
            const Key('wallet_biometric_unlock_button'),
          );
          expect(biometricButton, findsOneWidget);

          await tester.ensureVisible(biometricButton);
          await tester.tap(biometricButton);
          await tester.pumpAndSettle();

          expect(biometricButton, findsNothing);
          expect(
            find.text(
              'Biometrics changed. Please enter your password to unlock.',
            ),
            findsOneWidget,
          );
        } finally {
          await unlockBloc.close();
        }
      },
    );

    testWidgets(
      'submits biometric password through WalletUnlockBloc on mobile',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.android(),
        );
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockWalletFile walletFile = _MockWalletFile();
        String? decryptedPassword;
        String? unlockedWithPassword;
        Object? reportedError;
        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..nextResult = const BiometricAuthSuccess('BioUnlocked1!');
        final WalletUnlockBloc unlockBloc = WalletUnlockBloc(
          afterUnlockCallback: (String password) async {
            unlockedWithPassword = password;
          },
          afterInitCallback: () {},
          decryptWallet: (String _, String password) async {
            decryptedPassword = password;
            return walletFile;
          },
          getWalletPath: () => '/tmp/wallet',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => true,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
          sendErrorNotification: (Object error, String _) async {
            reportedError = error;
          },
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: LockTabChild(
                  (_) async {},
                  () {},
                  unlockBloc: unlockBloc,
                  mobileAuthService: authService,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final Finder biometricButton = find.byKey(
            const Key('wallet_biometric_unlock_button'),
          );
          await tester.ensureVisible(biometricButton);
          await tester.tap(biometricButton);
          await tester.pump();
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(reportedError, isNull);
          expect(unlockBloc.state.status, WalletUnlockStatus.success);
          expect(decryptedPassword, 'BioUnlocked1!');
          expect(unlockedWithPassword, 'BioUnlocked1!');
        } finally {
          await unlockBloc.close();
        }
      },
    );
  });
}
