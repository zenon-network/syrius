import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

/// Result of attempting biometric wallet unlock.
sealed class BiometricAuthResult {
  /// Creates a [BiometricAuthResult].
  const BiometricAuthResult();
}

/// Biometric verification succeeded and retrieved the stored wallet [password].
final class BiometricAuthSuccess extends BiometricAuthResult {
  /// Creates a [BiometricAuthSuccess].
  const BiometricAuthSuccess(this.password);

  /// The retrieved wallet password to submit to `WalletUnlockBloc`.
  final String password;
}

/// The user dismissed or cancelled the OS biometric prompt.
final class BiometricAuthCancelled extends BiometricAuthResult {
  /// Creates a [BiometricAuthCancelled].
  const BiometricAuthCancelled();
}

/// Biometric enrollment changed or the stored credential is missing/invalid;
/// any stored token has been cleared so the user can fall back to password.
final class BiometricAuthInvalidated extends BiometricAuthResult {
  /// Creates a [BiometricAuthInvalidated].
  const BiometricAuthInvalidated();
}

/// Biometric verification failed due to an OS or platform error.
final class BiometricAuthFailure extends BiometricAuthResult {
  /// Creates a [BiometricAuthFailure].
  const BiometricAuthFailure(this.message);

  /// Diagnostic error message.
  final String message;
}

/// Thin abstraction over `local_auth`'s [LocalAuthentication] for testability.
abstract interface class BiometricAuthenticator {
  /// Whether the device hardware can check biometrics.
  Future<bool> canCheckBiometrics();

  /// Whether the device supports local authentication.
  Future<bool> isDeviceSupported();

  /// Lists currently enrolled biometric modalities.
  Future<List<BiometricType>> getAvailableBiometrics();

  /// Prompts the user for biometric authentication with [localizedReason].
  Future<bool> authenticate({required String localizedReason});
}

/// Default [BiometricAuthenticator] backed by `local_auth`.
final class LocalAuthBiometricAuthenticator implements BiometricAuthenticator {
  /// Creates a [LocalAuthBiometricAuthenticator].
  LocalAuthBiometricAuthenticator({LocalAuthentication? localAuth})
    : _localAuth = localAuth ?? LocalAuthentication();

  final LocalAuthentication _localAuth;

  @override
  Future<bool> canCheckBiometrics() => _localAuth.canCheckBiometrics;

  @override
  Future<bool> isDeviceSupported() => _localAuth.isDeviceSupported();

  @override
  Future<List<BiometricType>> getAvailableBiometrics() =>
      _localAuth.getAvailableBiometrics();

  @override
  Future<bool> authenticate({required String localizedReason}) =>
      _localAuth.authenticate(
        localizedReason: localizedReason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
}

/// Thin abstraction over OS hardware-backed secure credential storage.
abstract interface class SecureCredentialStore {
  /// Reads the stored value for [key], or `null` if absent.
  Future<String?> read({required String key});

  /// Writes [value] for [key] into hardware-backed OS secure storage.
  Future<void> write({required String key, required String value});

  /// Deletes the stored value for [key].
  Future<void> delete({required String key});
}

/// Default [SecureCredentialStore] backed by `flutter_secure_storage` using
/// Android KeyStore AES-GCM / RSA-OAEP and non-synchronizable iOS Keychain.
final class FlutterSecureCredentialStore implements SecureCredentialStore {
  /// Creates a [FlutterSecureCredentialStore].
  FlutterSecureCredentialStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.unlocked_this_device,
            ),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

/// Manages optional biometric wallet unlock backed by OS secure storage.
///
/// All unlock attempts still flow through `WalletUnlockBloc` so failed-attempt
/// counters, auto-erase thresholds, and Bend `wallet_lifecycle` invariants
/// remain identical across desktop and mobile.
abstract interface class MobileAuthService {
  /// Whether biometric hardware is supported and enrolled on this device.
  Future<bool> isBiometricAvailable();

  /// Whether biometric unlock is currently enabled with a stored credential.
  Future<bool> isBiometricUnlockEnabled();

  /// Authenticates with OS biometrics and stores [password] in secure storage.
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  });

  /// Disables biometric unlock and removes any stored credential.
  Future<void> disableBiometricUnlock();

  /// Wipes any stored biometric credential (e.g. on password change, wallet
  /// reset, auto-erase trigger, or enrollment invalidation).
  Future<void> clearStoredCredential();

  /// Prompts OS biometrics and retrieves the wrapped wallet password.
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  });
}

/// Default implementation of [MobileAuthService].
final class DefaultMobileAuthService implements MobileAuthService {
  /// Creates a [DefaultMobileAuthService].
  DefaultMobileAuthService({
    this._capabilities,
    BiometricAuthenticator? authenticator,
    SecureCredentialStore? credentialStore,
    this._storageKey = kMobileBiometricCredentialStorageKey,
  }) : _authenticator = authenticator ?? LocalAuthBiometricAuthenticator(),
       _credentialStore = credentialStore ?? FlutterSecureCredentialStore();

  final PlatformCapabilities? _capabilities;
  final BiometricAuthenticator _authenticator;
  final SecureCredentialStore _credentialStore;
  final String _storageKey;
  final Logger _logger = Logger('MobileAuthService');

  static const Set<String> _invalidationErrorCodes = <String>{
    'NotEnrolled',
    'PasscodeNotSet',
    'PermanentlyLockedOut',
    'NotAvailable',
    'KeyPermanentlyInvalidatedException',
    'InvalidKeyException',
  };

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  @override
  Future<bool> isBiometricAvailable() async {
    if (!_caps.supportsBiometricUnlock) {
      return false;
    }
    try {
      final bool isSupported = await _authenticator.isDeviceSupported();
      if (!isSupported) {
        return false;
      }
      final bool canCheck = await _authenticator.canCheckBiometrics();
      if (!canCheck) {
        return false;
      }
      final List<BiometricType> enrolled = await _authenticator
          .getAvailableBiometrics();
      return enrolled.isNotEmpty;
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'isBiometricAvailable failed',
        error,
        stackTrace,
      );
      return false;
    }
  }

  @override
  Future<bool> isBiometricUnlockEnabled() async {
    if (!_caps.supportsBiometricUnlock) {
      return false;
    }
    try {
      final String? stored = await _credentialStore.read(key: _storageKey);
      return stored != null && stored.isNotEmpty;
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'isBiometricUnlockEnabled failed; clearing stale token',
        error,
        stackTrace,
      );
      await clearStoredCredential();
      return false;
    }
  }

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async {
    if (password.isEmpty || !await isBiometricAvailable()) {
      return false;
    }
    try {
      final bool authenticated = await _authenticator.authenticate(
        localizedReason: localizedReason,
      );
      if (!authenticated) {
        return false;
      }
      await _credentialStore.write(key: _storageKey, value: password);
      return true;
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'enableBiometricUnlock failed',
        error,
        stackTrace,
      );
      return false;
    }
  }

  @override
  Future<void> disableBiometricUnlock() => clearStoredCredential();

  @override
  Future<void> clearStoredCredential() async {
    if (!_caps.supportsBiometricUnlock) {
      return;
    }
    try {
      await _credentialStore.delete(key: _storageKey);
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'clearStoredCredential failed',
        error,
        stackTrace,
      );
    }
  }

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    if (!_caps.supportsBiometricUnlock) {
      return const BiometricAuthInvalidated();
    }

    try {
      final bool available = await isBiometricAvailable();
      if (!available) {
        await clearStoredCredential();
        return const BiometricAuthInvalidated();
      }

      final bool authenticated = await _authenticator.authenticate(
        localizedReason: localizedReason,
      );
      if (!authenticated) {
        return const BiometricAuthCancelled();
      }

      final String? storedPassword = await _credentialStore.read(
        key: _storageKey,
      );
      if (storedPassword == null || storedPassword.isEmpty) {
        await clearStoredCredential();
        return const BiometricAuthInvalidated();
      }

      return BiometricAuthSuccess(storedPassword);
    } on PlatformException catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'Biometric authentication PlatformException: ${error.code}',
        error,
        stackTrace,
      );
      if (_isInvalidationError(error)) {
        await clearStoredCredential();
        return const BiometricAuthInvalidated();
      }
      return BiometricAuthFailure(error.message ?? error.code);
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'Biometric authentication unexpected failure',
        error,
        stackTrace,
      );
      await clearStoredCredential();
      return const BiometricAuthInvalidated();
    }
  }

  bool _isInvalidationError(PlatformException error) {
    if (_invalidationErrorCodes.contains(error.code)) {
      return true;
    }
    final String lowerMessage = (error.message ?? '').toLowerCase();
    return lowerMessage.contains('invalidated') ||
        lowerMessage.contains('not enrolled') ||
        lowerMessage.contains('biometric');
  }
}

/// Resolves [MobileAuthService] from [sl] or returns a default instance.
MobileAuthService resolveMobileAuthService({
  PlatformCapabilities? capabilities,
}) {
  if (sl.isRegistered<MobileAuthService>()) {
    return sl<MobileAuthService>();
  }
  return DefaultMobileAuthService(capabilities: capabilities);
}
