import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/change_wallet_password/change_wallet_password.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/view/lock_tab_child.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/legacy_htlc_swaps_migrator.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/splash/bloc/splash_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _InMemoryCredentialStore implements SecureCredentialStore {
  final Map<String, String> _values = <String, String>{};
  int readCalls = 0;
  int deleteCalls = 0;
  Future<bool> Function(String key)? onContainsKey;
  Future<String?> Function(String key)? onRead;
  Future<void> Function(String key)? onDelete;

  bool get isEmpty => _values.isEmpty;

  @override
  Future<bool> containsKey({required String key}) async {
    if (onContainsKey != null) {
      return await onContainsKey!(key);
    }
    return _values.containsKey(key);
  }

  @override
  Future<void> delete({required String key}) async {
    deleteCalls += 1;
    if (onDelete != null) {
      await onDelete!(key);
      return;
    }
    _values.remove(key);
  }

  @override
  Future<String?> read({required String key}) async {
    readCalls += 1;
    if (onRead != null) {
      return await onRead!(key);
    }
    return _values[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    _values[key] = value;
  }
}

class _FakeOsBiometricCredentialStore extends _InMemoryCredentialStore
    implements OsBiometricCredentialStore {
  _FakeOsBiometricCredentialStore({
    required this.isAndroid,
    required this.isIOS,
  });

  final bool isAndroid;
  final bool isIOS;
  bool androidUnlockedInProcess = false;
  int containsKeyCalls = 0;
  int writeCalls = 0;

  @override
  bool get promptsOsBiometricOnRead =>
      isIOS || (isAndroid && !androidUnlockedInProcess);

  @override
  bool get promptsOsBiometricOnWrite => isAndroid && !androidUnlockedInProcess;

  @override
  bool get promptsOsBiometricOnContainsKey =>
      isAndroid && !androidUnlockedInProcess;

  @override
  Future<bool> containsKey({required String key}) async {
    containsKeyCalls += 1;
    final bool exists = await super.containsKey(key: key);
    if (isAndroid) {
      androidUnlockedInProcess = true;
    }
    return exists;
  }

  @override
  Future<void> delete({required String key}) async {
    await super.delete(key: key);
    if (isAndroid) {
      androidUnlockedInProcess = true;
    }
  }

  @override
  Future<String?> read({required String key}) async {
    final String? value = await super.read(key: key);
    if (isAndroid) {
      androidUnlockedInProcess = true;
    }
    return value;
  }

  @override
  Future<void> write({required String key, required String value}) async {
    writeCalls += 1;
    await super.write(key: key, value: value);
    if (isAndroid) {
      androidUnlockedInProcess = true;
    }
  }
}

class _InMemoryPrefs extends Fake implements SharedPrefsService {
  final Map<String, dynamic> data = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    data[key] = value;
  }

  @override
  Future<void> checkIfBoxIsOpen() async {}
}

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe();

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: <Widget>[
          Text('Probe count: $count'),
          TextButton(
            key: const Key('probe_increment'),
            onPressed: () => setState(() => count += 1),
            child: const Text('Increment'),
          ),
        ],
      ),
    );
  }
}

class _FakeBiometricAuthenticator implements BiometricAuthenticator {
  bool supported = true;
  bool canCheck = true;
  List<BiometricType> enrolled = <BiometricType>[BiometricType.face];
  Future<bool> Function()? onIsDeviceSupported;
  Future<bool> Function()? onCanCheckBiometrics;
  Future<List<BiometricType>> Function()? onGetAvailableBiometrics;
  Future<bool> Function(String localizedReason)? onAuthenticate;

  @override
  Future<bool> authenticate({required String localizedReason}) async {
    if (onAuthenticate != null) {
      return await onAuthenticate!(localizedReason);
    }
    return true;
  }

  @override
  Future<bool> canCheckBiometrics() async {
    if (onCanCheckBiometrics != null) {
      return await onCanCheckBiometrics!();
    }
    return canCheck;
  }

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async {
    if (onGetAvailableBiometrics != null) {
      return await onGetAvailableBiometrics!();
    }
    return enrolled;
  }

  @override
  Future<bool> isDeviceSupported() async {
    if (onIsDeviceSupported != null) {
      return await onIsDeviceSupported!();
    }
    return supported;
  }
}

class _MockWalletFile extends Mock implements WalletFile {}

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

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
  Future<void> clearStoredCredential({String? walletPath}) async {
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

    test('invalidates and clears stored credential when biometric enrollment '
        'changes', () async {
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
    });

    test(
      'configures OS biometric-bound Keychain and Android KeyStore options',
      () {
        const IOSOptions ios = FlutterSecureCredentialStore.defaultIOSOptions;
        expect(ios.accessibility, KeychainAccessibility.passcode);
        expect(ios.synchronizable, isFalse);
        expect(ios.accessControlFlags, <AccessControlFlag>[
          AccessControlFlag.biometryCurrentSet,
        ]);

        final Map<String, String> androidMap = FlutterSecureCredentialStore
            .defaultAndroidOptions
            .toMap();
        expect(androidMap['enforceBiometrics'], 'true');
        expect(
          androidMap['biometricType'],
          AndroidBiometricType.strongBiometricOnly.name,
        );
        expect(
          androidMap['keyCipherAlgorithm'],
          KeyCipherAlgorithm.AES_GCM_NoPadding.name,
        );
        expect(
          androidMap['storageCipherAlgorithm'],
          StorageCipherAlgorithm.AES_GCM_NoPadding.name,
        );
      },
    );

    test(
      'scopes credentials per wallet filename and checks containsKey without '
      'reading',
      () async {
        String? activeWalletPath = '/containers/uuid-1/znn/wallet/wallet_a';
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          authenticator: authenticator,
          credentialStore: store,
          walletPathProvider: () => activeWalletPath,
        );

        await service.enableBiometricUnlock(
          password: 'WalletAPassword1!',
          localizedReason: 'Enable',
        );
        expect(await service.isBiometricUnlockEnabled(), isTrue);
        expect(store.readCalls, 0);

        // Switching to a different wallet filename does not expose wallet_a's
        // stored biometric password.
        activeWalletPath = '/containers/uuid-2/znn/wallet/wallet_b';
        expect(await service.isBiometricUnlockEnabled(), isFalse);
        expect(
          await service.authenticateAndRetrievePassword(
            localizedReason: 'Unlock',
          ),
          isA<BiometricAuthInvalidated>(),
        );

        // Container UUID change with same wallet filename still resolves
        // cleanly.
        activeWalletPath = '/containers/uuid-2/znn/wallet/wallet_a';
        expect(await service.isBiometricUnlockEnabled(), isTrue);
      },
    );

    test(
      'propagates errors when disableBiometricUnlock or clearStoredCredential '
      'fails to delete stored credential',
      () async {
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          authenticator: authenticator,
          credentialStore: store,
          walletPathProvider: () => '/wallets/main_wallet',
        );

        await service.enableBiometricUnlock(
          password: 'MyWalletPassword1!',
          localizedReason: 'Enable',
        );

        final List<String> attemptedKeys = <String>[];
        store.onDelete = (String key) async {
          attemptedKeys.add(key);
          throw PlatformException(
            code: 'KeychainError',
            message: 'Unable to remove keychain item',
          );
        };

        await expectLater(
          service.disableBiometricUnlock(),
          throwsA(isA<PlatformException>()),
        );
        expect(attemptedKeys, hasLength(2));
        expect(store.isEmpty, isFalse);
      },
    );

    test('does NOT delete stored credential on transient biometric '
        'availability failure or lockout errors', () async {
      final DefaultMobileAuthService service = DefaultMobileAuthService(
        capabilities: const RuntimePlatformCapabilities.android(),
        authenticator: authenticator,
        credentialStore: store,
      );

      await service.enableBiometricUnlock(
        password: 'MyWalletPassword1!',
        localizedReason: 'Enable',
      );

      // 1. Transient PlatformException from isDeviceSupported/canCheck/enrolled.
      authenticator.onCanCheckBiometrics = () async => throw PlatformException(
        code: 'TemporaryFailure',
        message: 'Biometric service transiently unavailable',
      );
      final BiometricAuthResult availabilityErrorResult = await service
          .authenticateAndRetrievePassword(localizedReason: 'Unlock');
      expect(availabilityErrorResult, isA<BiometricAuthFailure>());
      expect(store.isEmpty, isFalse);

      // 2. Temporary lockout and permanent lockout must NOT wipe credential.
      authenticator.onCanCheckBiometrics = null;
      for (final PlatformException nonInvalidationError in <PlatformException>[
        PlatformException(
          code: 'LockedOut',
          message: 'Too many biometric attempts',
        ),
        PlatformException(
          code: 'PermanentlyLockedOut',
          message: 'Biometric authentication permanently locked out',
        ),
        PlatformException(
          code: 'NotAvailable',
          message: 'Biometric sensor temporarily unavailable',
        ),
        PlatformException(
          code: 'SensorBusy',
          message: 'Generic biometric hardware error',
        ),
        PlatformException(
          code: 'errSecAuthFailed',
          message: 'Biometric match failed',
        ),
      ]) {
        authenticator.onAuthenticate = (_) async => throw nonInvalidationError;
        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(
          result,
          isA<BiometricAuthFailure>(),
          reason:
              'Expected failure without wipe for ${nonInvalidationError.code}',
        );
        expect(
          store.isEmpty,
          isFalse,
          reason:
              'Credential must be preserved for ${nonInvalidationError.code}',
        );
      }

      // 3. Non-PlatformException transient error must NOT wipe credential.
      authenticator.onAuthenticate = (_) async =>
          throw StateError('transient IPC timeout');
      expect(
        await service.authenticateAndRetrievePassword(
          localizedReason: 'Unlock',
        ),
        isA<BiometricAuthFailure>(),
      );
      expect(store.isEmpty, isFalse);

      // 4. Transient containsKey error in isBiometricUnlockEnabled must NOT
      // wipe stored credentials.
      store.onContainsKey = (_) async =>
          throw PlatformException(code: 'IOError', message: 'Keychain busy');
      expect(await service.isBiometricUnlockEnabled(), isFalse);
      store.onContainsKey = null;
      expect(await service.isBiometricUnlockEnabled(), isTrue);
    });

    test('clears stored credential on specific OS invalidation and missing-key '
        'error codes', () async {
      final List<PlatformException> invalidationErrors = <PlatformException>[
        PlatformException(
          code: 'Exception encountered',
          message: 'javax.crypto.AEADBadTagException: tag mismatch',
        ),
        PlatformException(
          code: 'read',
          message: 'javax.crypto.BadPaddingException',
        ),
        PlatformException(
          code: 'errSecItemNotFound',
          message: 'Item not found',
        ),
        PlatformException(code: 'read', message: 'Keychain OSStatus -25300'),
        PlatformException(
          code: 'biometryNotEnrolled',
          message: 'No biometry enrolled',
        ),
      ];

      for (final PlatformException error in invalidationErrors) {
        final _InMemoryCredentialStore localStore = _InMemoryCredentialStore();
        final _FakeBiometricAuthenticator localAuth =
            _FakeBiometricAuthenticator();
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          authenticator: localAuth,
          credentialStore: localStore,
        );

        await service.enableBiometricUnlock(
          password: 'MyWalletPassword1!',
          localizedReason: 'Enable',
        );
        localStore.onRead = (_) async => throw error;

        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(
          result,
          isA<BiometricAuthInvalidated>(),
          reason: 'Expected invalidation for ${error.code} / ${error.message}',
        );
        expect(
          localStore.isEmpty,
          isTrue,
          reason:
              'Expected credential wipe for ${error.code} / ${error.message}',
        );
      }
    });

    test(
      'clearStoredCredential(walletPath: ...) removes deleted wallet scoped '
      'credential even after active walletPath is null without touching '
      'another wallet credential',
      () async {
        final _InMemoryCredentialStore store = _InMemoryCredentialStore();
        final _FakeBiometricAuthenticator authenticator =
            _FakeBiometricAuthenticator();
        String? activeWalletPath = '/app/wallets/wallet_a';

        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          authenticator: authenticator,
          credentialStore: store,
          walletPathProvider: () => activeWalletPath,
        );

        expect(
          await service.enableBiometricUnlock(
            password: 'PasswordA1!',
            localizedReason: 'Enable A',
          ),
          isTrue,
        );
        activeWalletPath = '/app/wallets/wallet_b';
        expect(
          await service.enableBiometricUnlock(
            password: 'PasswordB1!',
            localizedReason: 'Enable B',
          ),
          isTrue,
        );

        // Simulate keystore-first deletion clearing kWalletPath to null.
        activeWalletPath = null;
        await service.clearStoredCredential(
          walletPath: '/app/wallets/wallet_a',
        );

        activeWalletPath = '/app/wallets/wallet_a';
        expect(await service.isBiometricUnlockEnabled(), isFalse);
        activeWalletPath = '/app/wallets/wallet_b';
        expect(await service.isBiometricUnlockEnabled(), isTrue);
      },
    );

    test(
      'avoids double Face ID prompt on iOS and uses non-interactive iOS '
      'Keychain options for containsKey/delete',
      () async {
        const IOSOptions nonInteractive =
            FlutterSecureCredentialStore.nonInteractiveIOSOptions;
        expect(nonInteractive.accessibility, KeychainAccessibility.passcode);
        expect(nonInteractive.accessControlFlags, isEmpty);
        expect(nonInteractive.authenticationUIBehavior, 'u_AuthUIF');

        int localAuthCalls = 0;
        final _FakeBiometricAuthenticator iosAuth =
            _FakeBiometricAuthenticator()..onAuthenticate = (_) async {
              localAuthCalls += 1;
              return true;
            };
        final _FakeOsBiometricCredentialStore iosStore =
            _FakeOsBiometricCredentialStore(isAndroid: false, isIOS: true);
        final _InMemoryPrefs prefs = _InMemoryPrefs();
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          authenticator: iosAuth,
          credentialStore: iosStore,
          walletPathProvider: () => '/app/wallets/main',
          prefsProvider: () => prefs,
        );

        // Enable calls local_auth once (SecItemAdd does not prompt on iOS).
        expect(
          await service.enableBiometricUnlock(
            password: 'IosPassword1!',
            localizedReason: 'Enable Face ID',
          ),
          isTrue,
        );
        expect(localAuthCalls, 1);

        // Unlock reads directly from iOS Keychain (biometryCurrentSet enforces
        // Face ID natively) without triggering a redundant local_auth prompt.
        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(
          result,
          isA<BiometricAuthSuccess>().having(
            (BiometricAuthSuccess s) => s.password,
            'password',
            'IosPassword1!',
          ),
        );
        expect(localAuthCalls, 1);
      },
    );

    test(
      'avoids unsolicited cold Android BiometricPrompt on containsKey/delete, '
      'uses single prompt on cold vs warm unlock, and maps Android cancel '
      'codes [5]/[10]/[13]',
      () async {
        int localAuthCalls = 0;
        final _FakeBiometricAuthenticator androidAuth =
            _FakeBiometricAuthenticator()..onAuthenticate = (_) async {
              localAuthCalls += 1;
              return true;
            };
        final _FakeOsBiometricCredentialStore coldStore =
            _FakeOsBiometricCredentialStore(isAndroid: true, isIOS: false);
        final _InMemoryPrefs prefs = _InMemoryPrefs();
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: androidAuth,
          credentialStore: coldStore,
          walletPathProvider: () => '/app/wallets/main',
          prefsProvider: () => prefs,
        );

        // Cold check & clear before enrollment must not wake Android KeyStore.
        expect(await service.isBiometricUnlockEnabled(), isFalse);
        await service.clearStoredCredential();
        expect(coldStore.containsKeyCalls, 0);
        expect(coldStore.deleteCalls, 0);
        expect(localAuthCalls, 0);

        // Cold enable lets Android KeyStore BiometricPrompt authenticate write
        // directly (1 prompt instead of 2).
        expect(
          await service.enableBiometricUnlock(
            password: 'AndroidPassword1!',
            localizedReason: 'Enable Biometrics',
          ),
          isTrue,
        );
        expect(localAuthCalls, 0);
        expect(coldStore.writeCalls, 1);
        expect(await service.isBiometricUnlockEnabled(), isTrue);

        // Warm unlock in the same process invokes local_auth once because
        // Android FlutterSecureStorage caches its unlocked cipher per process.
        final BiometricAuthResult warmResult = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(
          warmResult,
          isA<BiometricAuthSuccess>().having(
            (BiometricAuthSuccess s) => s.password,
            'password',
            'AndroidPassword1!',
          ),
        );
        expect(localAuthCalls, 1);

        // Simulate a cold restart: store is locked again while enrollment hint
        // remains true. Checking enabled status does not wake KeyStore; unlock
        // triggers only the single OS KeyStore BiometricPrompt.
        coldStore
          ..androidUnlockedInProcess = false
          ..containsKeyCalls = 0;
        expect(await service.isBiometricUnlockEnabled(), isTrue);
        expect(coldStore.containsKeyCalls, 0);
        final BiometricAuthResult coldResult = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock');
        expect(coldResult, isA<BiometricAuthSuccess>());
        expect(localAuthCalls, 1);

        // Localized Android BiometricPrompt error codes [5], [10], [13] must
        // map to BiometricAuthCancelled without wiping credentials.
        for (final String code in <String>['5', '10', '13']) {
          coldStore
            ..androidUnlockedInProcess = false
            ..onRead = (_) async => throw PlatformException(
              code: 'Exception encountered',
              message:
                  'Biometric authentication error [$code]: Passwort nutzen',
            );
          final BiometricAuthResult cancelled = await service
              .authenticateAndRetrievePassword(localizedReason: 'Unlock');
          expect(cancelled, isA<BiometricAuthCancelled>());
          expect(coldStore.isEmpty, isFalse);
        }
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
      // Desktop's `0` ("On close") and negative / null values clamp to the
      // mobile default (2 min) so mobile never silently disables auto-lock.
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(seconds: 119)),
          autoLockMinutes: 0,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isFalse,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(
            const Duration(
              minutes: kMobileAutoLockWalletDefaultIntervalMinutes,
            ),
          ),
          autoLockMinutes: 0,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isTrue,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 10)),
          autoLockMinutes: -5,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isTrue,
      );
      expect(
        shouldAutoLockOnAppResume(
          backgroundedAt: backgrounded,
          resumedAt: backgrounded.add(const Duration(minutes: 10)),
          autoLockMinutes: null,
          isWalletLocked: false,
          hasActiveIncomingSwaps: false,
        ),
        isTrue,
      );
    });

    test('effectiveMobileAutoLockMinutes clamps null, zero, and negative '
        'values to mobile default while preserving positive intervals', () {
      expect(
        effectiveMobileAutoLockMinutes(null),
        kMobileAutoLockWalletDefaultIntervalMinutes,
      );
      expect(
        effectiveMobileAutoLockMinutes(0),
        kMobileAutoLockWalletDefaultIntervalMinutes,
      );
      expect(
        effectiveMobileAutoLockMinutes(-10),
        kMobileAutoLockWalletDefaultIntervalMinutes,
      );
      expect(effectiveMobileAutoLockMinutes(1), 1);
      expect(effectiveMobileAutoLockMinutes(15), 15);
    });

    test('isAllowedIncomingDeepLinkUri restricts mobile to wc: scheme and '
        'preserves desktop syrius:// deep links', () {
      final Uri wcUri = Uri.parse(
        'wc:00e46b692d07958b353272276a61342694093334@2'
        '?relay-protocol=irn&symKey=abcdef',
      );
      final Uri transferUri = Uri.parse(
        'syrius://transfer?address=z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0'
        '&amount=10&zts=znn',
      );
      final Uri stakeUri = Uri.parse('syrius://stake?amount=10&duration=6');
      final Uri delegateUri = Uri.parse('syrius://delegate?pillar=TestPillar');
      final Uri fuseUri = Uri.parse(
        'syrius://fuse?address=z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0'
        '&amount=10',
      );
      final Uri wrappedWcUri = Uri.parse(
        'syrius://wc?uri=${Uri.encodeComponent(wcUri.toString())}',
      );

      for (final PlatformCapabilities mobileCaps
          in const <PlatformCapabilities>[
            RuntimePlatformCapabilities.ios(),
            RuntimePlatformCapabilities.android(),
          ]) {
        expect(
          isAllowedIncomingDeepLinkUri(wcUri, capabilities: mobileCaps),
          isTrue,
        );
        expect(
          isAllowedIncomingDeepLinkUri(transferUri, capabilities: mobileCaps),
          isFalse,
        );
        expect(
          isAllowedIncomingDeepLinkUri(stakeUri, capabilities: mobileCaps),
          isFalse,
        );
        expect(
          isAllowedIncomingDeepLinkUri(delegateUri, capabilities: mobileCaps),
          isFalse,
        );
        expect(
          isAllowedIncomingDeepLinkUri(fuseUri, capabilities: mobileCaps),
          isFalse,
        );
        expect(
          isAllowedIncomingDeepLinkUri(wrappedWcUri, capabilities: mobileCaps),
          isFalse,
        );
      }

      const PlatformCapabilities desktopCaps =
          RuntimePlatformCapabilities.macOS();
      expect(
        isAllowedIncomingDeepLinkUri(wcUri, capabilities: desktopCaps),
        isTrue,
      );
      expect(
        isAllowedIncomingDeepLinkUri(transferUri, capabilities: desktopCaps),
        isTrue,
      );
      expect(
        isAllowedIncomingDeepLinkUri(stakeUri, capabilities: desktopCaps),
        isTrue,
      );
      expect(
        isAllowedIncomingDeepLinkUri(delegateUri, capabilities: desktopCaps),
        isTrue,
      );
      expect(
        isAllowedIncomingDeepLinkUri(fuseUri, capabilities: desktopCaps),
        isTrue,
      );
    });

    test('mobile manifests register only wc URL scheme and disable Flutter '
        'auto deep-linking on Android and iOS', () {
      final String androidManifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(androidManifest, contains('android:scheme="wc"'));
      expect(androidManifest, isNot(contains('android:scheme="syrius"')));
      expect(
        androidManifest,
        contains('android:name="flutter_deeplinking_enabled"'),
      );
      expect(androidManifest, contains('android:value="false"'));

      final String infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      final RegExpMatch? urlSchemesMatch = RegExp(
        r'<key>CFBundleURLSchemes</key>\s*<array>([\s\S]*?)</array>',
      ).firstMatch(infoPlist);
      expect(urlSchemesMatch, isNotNull);
      final String schemesBlock = urlSchemesMatch!.group(1)!;
      expect(schemesBlock, contains('<string>wc</string>'));
      expect(schemesBlock, isNot(contains('<string>syrius</string>')));
      expect(
        infoPlist,
        matches(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<false\s*/>')),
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
          state: AppLifecycleState.resumed,
          isMobile: true,
          privacyScreenEnabled: true,
          resumeEvaluationPending: true,
        ),
        isTrue,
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

        final bool applied = await service.applyPersistedSetting();
        final bool updated = await service.setEnabled(enabled: false);

        expect(applied, isTrue);
        expect(updated, isTrue);
        expect(appliedFlags, <bool>[true, false]);
        verify(
          () => prefs.put(kMobilePrivacyScreenEnabledKey, false),
        ).called(1);
      },
    );

    test('MobilePrivacyScreenService.setEnabled applies native flag first and '
        'does not persist preference when native application fails', () async {
      final _MockSharedPrefsService prefs = _MockSharedPrefsService();
      when(
        () => prefs.put(kMobilePrivacyScreenEnabledKey, any<Object?>()),
      ).thenAnswer((_) async {});

      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.android(),
        prefsService: prefs,
        applyNativeFlag: ({required bool enabled}) async {
          throw PlatformException(code: 'NATIVE_FAIL', message: 'failed');
        },
      );

      final bool result = await service.setEnabled(enabled: false);

      expect(result, isFalse);
      verifyNever(
        () => prefs.put(kMobilePrivacyScreenEnabledKey, any<Object?>()),
      );
    });

    testWidgets(
      'MobilePrivacyCurtain renders cover overlay without remounting child '
      'state and excludes masked child semantics while visible',
      (WidgetTester tester) async {
        List<String> collectSemanticsLabels() {
          final List<String> labels = <String>[];
          final SemanticsNode root = tester.getSemantics(
            find.byType(MobilePrivacyCurtain),
          );
          void visit(SemanticsNode node) {
            if (node.label.isNotEmpty) {
              labels.add(node.label);
            }
            node.visitChildren((SemanticsNode child) {
              visit(child);
              return true;
            });
          }

          visit(root);
          return labels;
        }

        final SemanticsHandle semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            const MaterialApp(
              home: MobilePrivacyCurtain(
                visible: false,
                child: _StatefulProbe(),
              ),
            ),
          );
          expect(find.byKey(const Key('mobile_privacy_curtain')), findsNothing);
          expect(find.text('Probe count: 0'), findsOneWidget);

          await tester.tap(find.byKey(const Key('probe_increment')));
          await tester.pump();
          expect(find.text('Probe count: 1'), findsOneWidget);
          expect(collectSemanticsLabels(), contains('Probe count: 1'));

          await tester.pumpWidget(
            const MaterialApp(
              home: MobilePrivacyCurtain(
                visible: true,
                child: _StatefulProbe(),
              ),
            ),
          );
          expect(
            find.byKey(const Key('mobile_privacy_curtain')),
            findsOneWidget,
          );
          expect(collectSemanticsLabels(), isNot(contains('Probe count: 1')));

          await tester.pumpWidget(
            const MaterialApp(
              home: MobilePrivacyCurtain(
                visible: false,
                child: _StatefulProbe(),
              ),
            ),
          );
          expect(find.byKey(const Key('mobile_privacy_curtain')), findsNothing);
          // Child state survived false -> true -> false without remounting, and
          // semantics are exposed again once the curtain clears.
          expect(find.text('Probe count: 1'), findsOneWidget);
          expect(collectSemanticsLabels(), contains('Probe count: 1'));
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    test(
      'MobilePrivacyScreenService tracks overlapping resume evaluation holds '
      'with an integer counter',
      () {
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.ios(),
        );
        final List<bool> transitions = <bool>[];
        service.resumeEvaluationPending.addListener(
          () => transitions.add(service.isResumeEvaluationPending),
        );

        expect(service.isResumeEvaluationPending, isFalse);
        service
          ..markResumeEvaluationPending()
          ..markResumeEvaluationPending();
        expect(service.isResumeEvaluationPending, isTrue);

        // First completion must not drop the curtain while second hold remains.
        service.completeResumeEvaluation();
        expect(service.isResumeEvaluationPending, isTrue);

        // Final completion releases the curtain.
        service.completeResumeEvaluation();
        expect(service.isResumeEvaluationPending, isFalse);

        // Extra completion must not underflow the hold counter.
        service
          ..completeResumeEvaluation()
          ..markResumeEvaluationPending();
        expect(service.isResumeEvaluationPending, isTrue);
        service.completeResumeEvaluation();
        expect(service.isResumeEvaluationPending, isFalse);

        expect(transitions, <bool>[true, false, true, false]);
      },
    );
  });

  group('Biometric token wiping invariants', () {
    test('stale biometric password clears credential WITHOUT incrementing '
        'auto-erase counter in WalletUnlockBloc', () async {
      int clearCount = 0;
      int saveAttemptCalls = 0;
      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        getWalletPath: () => '/tmp/wallet',
        decryptWallet: (String _, String _) async {
          throw IncorrectPasswordException();
        },
        getNumFailedAttempts: () => 2,
        saveNumFailedAttempts: (_) async {
          saveAttemptCalls += 1;
        },
        getAutoEraseWalletLimit: () => 3,
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {
          clearCount += 1;
        },
      );
      addTearDown(bloc.close);

      bloc.add(
        WalletUnlockSubmitted(
          password: 'stale-biometric-password',
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String d) => d,
          fromBiometrics: true,
        ),
      );

      await expectLater(
        bloc.stream,
        emitsInOrder(<Matcher>[
          isA<WalletUnlockState>().having(
            (WalletUnlockState s) => s.status,
            'status',
            WalletUnlockStatus.decrypting,
          ),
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
              ),
        ]),
      );
      expect(clearCount, 1);
      expect(saveAttemptCalls, 0);
    });

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'clears biometric credential when manual failed attempts trigger '
      'auto-erase',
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
          password: 'wrong-manual-password',
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String d) => d,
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
      'WalletUtils.createKeyStoreWalletFile clears stored biometric credential',
      () async {
        final _MockKeyStoreWalletFile created = _MockKeyStoreWalletFile();
        when(created.close).thenAnswer((_) async {});
        when(() => created.walletPath).thenReturn('/tmp/new_mobile_wallet');

        int biometricClearCalls = 0;
        await WalletUtils.createKeyStoreWalletFile(
          'seed',
          'Pass123!',
          capabilities: const RuntimePlatformCapabilities.ios(),
          createWalletFile: (_, _, {String? name}) async => created,
          storeWalletPath: (_) async {},
          clearBiometricCredential: () async {
            biometricClearCalls += 1;
          },
        );
        await WalletUtils.setWalletFile(null);

        expect(biometricClearCalls, greaterThanOrEqualTo(1));
      },
    );

    test(
      'ExportWalletBloc fails on ShareResultStatus.unavailable and cleans up '
      'only its own temp export file without deleting sibling files',
      () async {
        final Directory tempRoot = Directory.systemTemp.createTempSync(
          'syrius_export_test_',
        );
        addTearDown(() {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        });

        final Directory exportDir = Directory(
          path.join(tempRoot.path, 'syrius_export'),
        )..createSync(recursive: true);
        final File siblingExportFile = File(
          path.join(exportDir.path, 'concurrent-export.json'),
        )..writeAsStringSync('active-sibling');

        String? createdTempFilePath;
        final List<String> reportedErrors = <String>[];
        final ExportWalletBloc bloc = ExportWalletBloc(
          capabilities: const RuntimePlatformCapabilities.android(),
          getTempDirectory: () async => tempRoot,
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {
                createdTempFilePath = filePath;
                File(filePath).writeAsStringSync('{"encrypted":true}');
              },
          shareKeyStore:
              ({
                required String filePath,
                required String suggestedName,
                Rect? sharePositionOrigin,
              }) async => const ShareResult('', ShareResultStatus.unavailable),
          reportError: (_, String title) async {
            reportedErrors.add(title);
          },
          now: () => DateTime(2026, 11, 28, 12),
        );
        addTearDown(bloc.close);

        bloc.add(
          ExportWalletRequested(
            seed: 'seed words',
            password: 'Password1!',
            backupWalletFlow: true,
            successTitle: 'Exported',
            successDetailsBuilder: (String p) => 'Saved $p',
            errorTitle: 'Export failed',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<ExportWalletLoading>(),
            isA<ExportWalletFailure>(),
          ]),
        );
        expect(reportedErrors, <String>['Export failed']);
        expect(createdTempFilePath, isNotNull);
        expect(File(createdTempFilePath!).existsSync(), isFalse);
        expect(siblingExportFile.existsSync(), isTrue);
      },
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
          () => walletFile.changePassword(
            'OldPass1!',
            'NewPass2!',
            newHtlcDbKey: any(named: 'newHtlcDbKey'),
          ),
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

    test(
      'SplashBloc full wallet reset deletes cache, HTLC, and Web3 data before '
      'clearing cold Android biometric credential via carried enrollment hint',
      () async {
        const String walletPath = '/app/wallets/only_wallet';
        final _FakeBiometricAuthenticator androidAuth =
            _FakeBiometricAuthenticator();
        final _FakeOsBiometricCredentialStore coldStore =
            _FakeOsBiometricCredentialStore(isAndroid: true, isIOS: false);
        final _InMemoryPrefs prefs = _InMemoryPrefs();
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = prefs;
        addTearDown(() => sharedPrefsService = previousPrefs);

        String? activeWalletPath = walletPath;
        final DefaultMobileAuthService authService = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: androidAuth,
          credentialStore: coldStore,
          walletPathProvider: () => activeWalletPath,
          prefsProvider: () => prefs,
        );

        expect(
          await authService.enableBiometricUnlock(
            password: 'ColdResetPassword1!',
            localizedReason: 'Enable',
          ),
          isTrue,
        );
        expect(coldStore.isEmpty, isFalse);

        // Simulate a cold Android restart where the keystore is locked and the
        // enrollment hint lives only in kSharedPrefsBox.
        coldStore.androidUnlockedInProcess = false;
        final List<String> order = <String>[];

        final SplashBloc bloc = SplashBloc(
          capabilities: const RuntimePlatformCapabilities.android(),
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          clearSharedWalletState: () async {},
          stopHtlcSwapSync: () async {},
          closeHtlcSwapStorage: () async {},
          closeHive: () async {},
          deleteCacheBox: (String boxName) async {
            if (boxName == kSharedPrefsBox) {
              order.add('deletePrefsBox');
              prefs.data.clear();
            }
          },
          deleteWeb3Cache: () async {
            order.add('deleteWeb3Cache');
          },
          deleteHtlcDatabase: () async {
            order.add('deleteHtlcDatabase');
          },
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            activeWalletPath = null;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          clearBiometricCredentialForWallet: (String? path) async {
            order.add('clearBiometricCredential');
            await authService.clearStoredCredential(walletPath: path);
          },
          getWalletPath: () => activeWalletPath,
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

        expect(order, <String>[
          'deletePrefsBox',
          'deleteHtlcDatabase',
          'deleteWeb3Cache',
          'clearBiometricCredential',
        ]);
        expect(coldStore.isEmpty, isTrue);
        expect(coldStore.deleteCalls, greaterThan(0));
        expect(
          prefs.get(
            DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
              walletPath,
            ),
          ),
          isNull,
        );
      },
    );

    test(
      'SplashBloc full wallet reset continues independent cleanup when '
      'biometric deletion fails and preserves cold Android enrollment hint '
      'for retry',
      () async {
        const String walletPath = '/app/wallets/retry_wallet';
        final _FakeBiometricAuthenticator androidAuth =
            _FakeBiometricAuthenticator();
        final _FakeOsBiometricCredentialStore coldStore =
            _FakeOsBiometricCredentialStore(isAndroid: true, isIOS: false);
        final _InMemoryPrefs prefs = _InMemoryPrefs();
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = prefs;
        addTearDown(() => sharedPrefsService = previousPrefs);

        String? activeWalletPath = walletPath;
        final DefaultMobileAuthService authService = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: androidAuth,
          credentialStore: coldStore,
          walletPathProvider: () => activeWalletPath,
          prefsProvider: () => prefs,
        );

        expect(
          await authService.enableBiometricUnlock(
            password: 'RetryResetPassword1!',
            localizedReason: 'Enable',
          ),
          isTrue,
        );
        expect(coldStore.isEmpty, isFalse);

        // Simulate a cold Android restart where the keystore is locked and
        // deletion throws on the first attempt (e.g. cancelled prompt).
        coldStore.androidUnlockedInProcess = false;
        int biometricAttempts = 0;
        int stopHtlcCalls = 0;
        int closeHtlcCalls = 0;
        int deletePrefsBoxCalls = 0;
        int deleteHtlcDbCalls = 0;
        int deleteWeb3Calls = 0;

        final SplashBloc bloc = SplashBloc(
          capabilities: const RuntimePlatformCapabilities.android(),
          setWalletInitIncomplete: () {},
          clearLastNotification: () async {},
          stopWebSocketClient: () {},
          clearAutoReceivePool: () {},
          clearSharedWalletState: () async {},
          stopHtlcSwapSync: () async {
            stopHtlcCalls += 1;
          },
          closeHtlcSwapStorage: () async {
            closeHtlcCalls += 1;
          },
          closeHive: () async {},
          deleteCacheBox: (String boxName) async {
            if (boxName == kSharedPrefsBox) {
              deletePrefsBoxCalls += 1;
              prefs.data.clear();
            }
          },
          deleteWeb3Cache: () async {
            deleteWeb3Calls += 1;
          },
          deleteHtlcDatabase: () async {
            deleteHtlcDbCalls += 1;
          },
          deleteLegacyHtlcBoxes: () async {},
          deleteKeyStoreBox: () async {},
          closeAndDeleteWalletFile: () async {
            activeWalletPath = null;
          },
          discoverRemainingWallets: (_) async => const <WalletFileMetadata>[],
          clearBiometricCredentialForWallet: (String? path) async {
            biometricAttempts += 1;
            if (biometricAttempts == 1) {
              throw StateError('transient keystore error');
            }
            await authService.clearStoredCredential(walletPath: path);
          },
          getWalletPath: () => activeWalletPath,
          getSelectedNode: () => null,
        );
        addTearDown(bloc.close);

        // Attempt 1: biometric deletion throws, but independent cleanup runs
        // and the pending enrollment hint survives cache deletion.
        bloc.add(
          SplashStarted(flow: SplashFlow.resetWallet, initApp: () async {}),
        );
        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<SplashInProgress>(),
            isA<SplashFailure>().having(
              (SplashFailure s) => s.failedWhileClearing,
              'failedWhileClearing',
              isTrue,
            ),
          ]),
        );

        final String hintKey =
            DefaultMobileAuthService.biometricEnrollmentHintKeyForWallet(
              walletPath,
            );
        expect(stopHtlcCalls, 1);
        expect(closeHtlcCalls, 1);
        expect(deletePrefsBoxCalls, 1);
        expect(deleteHtlcDbCalls, 1);
        expect(deleteWeb3Calls, 1);
        expect(prefs.get(hintKey), isTrue);
        expect(coldStore.isEmpty, isFalse);

        // Attempt 2: retry clears the cold Android credential using the
        // preserved enrollment hint without re-running completed steps.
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

        expect(biometricAttempts, 2);
        expect(coldStore.isEmpty, isTrue);
        expect(prefs.get(hintKey), isNull);
        expect(deletePrefsBoxCalls, 1);
        expect(deleteHtlcDbCalls, 1);
        expect(deleteWeb3Calls, 1);
      },
    );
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

    test(
      'cold Android delete marks storage unlocked so subsequent wallet '
      'retrieval still enforces local_auth prompt',
      () async {
        int localAuthCalls = 0;
        final _FakeBiometricAuthenticator androidAuth =
            _FakeBiometricAuthenticator()..onAuthenticate = (_) async {
              localAuthCalls += 1;
              return true;
            };
        final _FakeOsBiometricCredentialStore store =
            _FakeOsBiometricCredentialStore(isAndroid: true, isIOS: false);
        final _InMemoryPrefs prefs = _InMemoryPrefs();
        String activeWallet = '/app/wallets/walletA';
        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: androidAuth,
          credentialStore: store,
          walletPathProvider: () => activeWallet,
          prefsProvider: () => prefs,
        );

        await service.enableBiometricUnlock(
          password: 'PasswordA1!',
          localizedReason: 'Enable A',
        );
        activeWallet = '/app/wallets/walletB';
        await service.enableBiometricUnlock(
          password: 'PasswordB1!',
          localizedReason: 'Enable B',
        );

        // Simulate cold process restart, delete walletA credential, then
        // retrieve walletB credential: local_auth must still be invoked!
        store.androidUnlockedInProcess = false;
        localAuthCalls = 0;
        await service.clearStoredCredential(walletPath: '/app/wallets/walletA');
        expect(store.androidUnlockedInProcess, isTrue);

        final BiometricAuthResult result = await service
            .authenticateAndRetrievePassword(localizedReason: 'Unlock B');
        expect(
          result,
          isA<BiometricAuthSuccess>().having(
            (BiometricAuthSuccess s) => s.password,
            'password',
            'PasswordB1!',
          ),
        );
        expect(localAuthCalls, 1);
      },
    );

    test(
      'enableBiometricUnlock rolls back credential and returns false if '
      'enrollment hint write fails',
      () async {
        final _InMemoryCredentialStore store = _InMemoryCredentialStore();
        final _FakeBiometricAuthenticator auth = _FakeBiometricAuthenticator();
        final _MockSharedPrefsService failingPrefs = _MockSharedPrefsService();
        when(
          () => failingPrefs.get(
            any(),
            defaultValue: any(named: 'defaultValue'),
          ),
        ).thenReturn(false);
        when(() => failingPrefs.put(any(), any()))
            .thenThrow(StateError('disk full'));

        final DefaultMobileAuthService service = DefaultMobileAuthService(
          capabilities: const RuntimePlatformCapabilities.android(),
          authenticator: auth,
          credentialStore: store,
          walletPathProvider: () => '/app/wallets/main',
          prefsProvider: () => failingPrefs,
        );

        expect(
          await service.enableBiometricUnlock(
            password: 'SecretPassword1!',
            localizedReason: 'Enable',
          ),
          isFalse,
        );
        expect(store.isEmpty, isTrue);
      },
    );

    test(
      'MobilePrivacyScreenService owner-scoped capture protection prevents '
      'stale screen release from clearing replacement screen protection',
      () async {
        final List<bool> calls = <bool>[];
        final Completer<void> firstEnable = Completer<void>();
        int enableCount = 0;
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          applySecureCaptureProtection: ({required bool enabled}) async {
            calls.add(enabled);
            if (enabled && ++enableCount == 1) {
              await firstEnable.future;
            }
          },
        );

        final Object ownerA = Object();
        final Object ownerB = Object();

        // Owner A starts acquiring protection, Owner B acquires protection
        // before Owner A disposes, then Owner A's stale enable completes —
        // must NOT send enabled=false while Owner B holds protection!
        final Future<bool> acquireA = service.acquireSecureCaptureProtection(
          ownerA,
        );
        final bool acquiredB = await service.acquireSecureCaptureProtection(
          ownerB,
        );
        expect(acquiredB, isTrue);
        await service.releaseSecureCaptureProtection(ownerA);

        // Stale enable for Owner A now finishes — must NOT send enabled=false!
        firstEnable.complete();
        expect(await acquireA, isFalse);
        expect(calls, <bool>[true, true]);

        // Releasing Owner B now cleanly sends enabled=false.
        expect(await service.releaseSecureCaptureProtection(ownerB), isTrue);
        expect(calls, <bool>[true, true, false]);
      },
    );

    test(
      'MobilePrivacyScreenService disables native capture protection when a '
      'failed acquisition removes the last remaining owner',
      () async {
        final List<bool> calls = <bool>[];
        final Completer<void> secondEnable = Completer<void>();
        int enableCount = 0;
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          applySecureCaptureProtection: ({required bool enabled}) async {
            calls.add(enabled);
            if (enabled && ++enableCount == 2) {
              await secondEnable.future;
              throw StateError('native channel failed');
            }
          },
        );

        final Object ownerA = Object();
        final Object ownerB = Object();

        expect(await service.acquireSecureCaptureProtection(ownerA), isTrue);
        final Future<bool> acquireB = service.acquireSecureCaptureProtection(
          ownerB,
        );
        // Release ownerA while ownerB's acquisition is still in flight;
        // protection stays on because ownerB is still registered.
        expect(await service.releaseSecureCaptureProtection(ownerA), isTrue);
        expect(calls, <bool>[true, true]);

        // OwnerB's acquisition now fails, removing the last owner — native
        // protection must be reconciled back to disabled.
        secondEnable.complete();
        expect(await acquireB, isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(calls, <bool>[true, true, false]);
      },
    );
  });
}
