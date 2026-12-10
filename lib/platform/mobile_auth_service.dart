import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';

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
  /// Returns whether a stored entry exists for [key] without decrypting it
  /// (avoiding unnecessary OS biometric prompts when checking UI toggle state).
  Future<bool> containsKey({required String key});

  /// Reads the stored value for [key], or `null` if absent.
  Future<String?> read({required String key});

  /// Writes [value] for [key] into hardware-backed OS secure storage.
  Future<void> write({required String key, required String value});

  /// Deletes the stored value for [key].
  Future<void> delete({required String key});
}

/// Default [SecureCredentialStore] backed by `flutter_secure_storage` using
/// OS biometric-bound Android KeyStore AES-GCM (`enforceBiometrics: true`) and
/// non-synchronizable iOS Keychain items bound to `biometryCurrentSet`.
final class FlutterSecureCredentialStore implements SecureCredentialStore {
  /// Creates a [FlutterSecureCredentialStore].
  FlutterSecureCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? defaultBiometricSecureStorage;

  /// Default OS biometric-bound [AndroidOptions] for wallet unlock storage.
  static const AndroidOptions defaultAndroidOptions = AndroidOptions.biometric(
    enforceBiometrics: true,
    biometricType: AndroidBiometricType.strongBiometricOnly,
    storageNamespace: 'syrius_biometric_unlock',
    biometricPromptTitle: 'Unlock Syrius Wallet',
    biometricPromptSubtitle: 'Authenticate with biometrics',
    biometricPromptNegativeButton: 'Use password',
  );

  /// Default OS biometric-bound [IOSOptions] for wallet unlock storage.
  static const IOSOptions defaultIOSOptions = IOSOptions(
    accessibility: KeychainAccessibility.passcode,
    accessControlFlags: <AccessControlFlag>[
      AccessControlFlag.biometryCurrentSet,
    ],
  );

  /// Default [FlutterSecureStorage] configured with hardware-backed,
  /// OS biometric-bound options on both iOS and Android.
  static const FlutterSecureStorage defaultBiometricSecureStorage =
      FlutterSecureStorage(
        aOptions: defaultAndroidOptions,
        iOptions: defaultIOSOptions,
      );

  final FlutterSecureStorage _storage;

  @override
  Future<bool> containsKey({required String key}) =>
      _storage.containsKey(key: key);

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
  ///
  /// When [walletPath] is provided, clears the credential scoped to that
  /// specific wallet filename even if the active wallet path has already been
  /// cleared (e.g. after keystore-first deletion during wallet reset).
  Future<void> clearStoredCredential({String? walletPath});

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
    String? Function()? walletPathProvider,
  }) : _authenticator = authenticator ?? LocalAuthBiometricAuthenticator(),
       _credentialStore = credentialStore ?? FlutterSecureCredentialStore(),
       _walletPathProvider = walletPathProvider ?? _defaultWalletPathProvider;

  final PlatformCapabilities? _capabilities;
  final BiometricAuthenticator _authenticator;
  final SecureCredentialStore _credentialStore;
  final String _storageKey;
  final String? Function() _walletPathProvider;
  final Logger _logger = Logger('MobileAuthService');

  static String? _defaultWalletPathProvider() => kWalletPath;

  static const Set<String> _credentialInvalidatedErrorCodes = <String>{
    'KeyPermanentlyInvalidatedException',
    'AEADBadTagException',
    'BadPaddingException',
    'errSecItemNotFound',
    '-25300',
    'biometryNotEnrolled',
    'NotEnrolled',
  };

  static const List<String> _credentialInvalidatedMessageTokens = <String>[
    'keypermanentlyinvalidatedexception',
    'aeadbadtagexception',
    'badpaddingexception',
    'errsecitemnotfound',
    'biometrynotenrolled',
  ];

  static final RegExp _errSecItemNotFoundStatusPattern = RegExp(
    r'(?:^|[^0-9])-25300(?:[^0-9]|$)',
  );

  static const Set<String> _cancellationErrorCodes = <String>{
    'UserCanceled',
    'AuthenticationCanceled',
    'BiometricCanceled',
    'errSecUserCanceled',
    '-128',
  };

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  /// Resolves the storage key scoped to the active wallet filename (when one
  /// is active), so biometric credentials never cross between distinct wallets.
  String _resolvedStorageKey([String? walletPathOverride]) {
    final String? walletPath = walletPathOverride ?? _walletPathProvider();
    if (walletPath == null || walletPath.trim().isEmpty) {
      return _storageKey;
    }
    final String fileName = path.basename(walletPath.trim());
    if (fileName.isEmpty) {
      return _storageKey;
    }
    return '${_storageKey}_$fileName';
  }

  Future<bool> _probeBiometricAvailability() async {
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
  }

  @override
  Future<bool> isBiometricAvailable() async {
    if (!_caps.supportsBiometricUnlock) {
      return false;
    }
    try {
      return await _probeBiometricAvailability();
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
      final String scopedKey = _resolvedStorageKey();
      return await _credentialStore.containsKey(key: scopedKey);
    } on PlatformException catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'isBiometricUnlockEnabled failed',
        error,
        stackTrace,
      );
      if (_isCredentialInvalidatedError(error)) {
        await _clearStoredCredentialBestEffort();
      }
      return false;
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'isBiometricUnlockEnabled failed',
        error,
        stackTrace,
      );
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
      final String scopedKey = _resolvedStorageKey();
      await _credentialStore.write(key: scopedKey, value: password);
      if (scopedKey != _storageKey) {
        // Remove any legacy unscoped credential when migrating to wallet scope.
        try {
          await _credentialStore.delete(key: _storageKey);
        } on Object {
          // Best-effort legacy key cleanup.
        }
      }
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
  Future<void> clearStoredCredential({String? walletPath}) async {
    if (!_caps.supportsBiometricUnlock) {
      return;
    }
    final Set<String> keysToDelete = <String>{
      _resolvedStorageKey(walletPath),
      _storageKey,
    };
    Object? firstError;
    StackTrace? firstStackTrace;
    for (final String key in keysToDelete) {
      try {
        await _credentialStore.delete(key: key);
      } on Object catch (error, stackTrace) {
        _logger.log(
          Level.WARNING,
          'clearStoredCredential failed',
          error,
          stackTrace,
        );
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  Future<void> _clearStoredCredentialBestEffort() async {
    try {
      await clearStoredCredential();
    } on Object {
      // Already logged by clearStoredCredential.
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
      final bool available = await _probeBiometricAvailability();
      if (!available) {
        return const BiometricAuthFailure(
          'Biometric authentication is currently unavailable',
        );
      }

      final String scopedKey = _resolvedStorageKey();
      final bool hasStoredCredential = await _credentialStore.containsKey(
        key: scopedKey,
      );
      if (!hasStoredCredential) {
        return const BiometricAuthInvalidated();
      }

      final bool authenticated = await _authenticator.authenticate(
        localizedReason: localizedReason,
      );
      if (!authenticated) {
        return const BiometricAuthCancelled();
      }

      final String? storedPassword = await _credentialStore.read(
        key: scopedKey,
      );
      if (storedPassword == null || storedPassword.isEmpty) {
        await _clearStoredCredentialBestEffort();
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
      if (_isCancellationError(error)) {
        return const BiometricAuthCancelled();
      }
      if (_isCredentialInvalidatedError(error)) {
        await _clearStoredCredentialBestEffort();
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
      return BiometricAuthFailure(error.toString());
    }
  }

  bool _isCancellationError(PlatformException error) {
    if (_cancellationErrorCodes.contains(error.code)) {
      return true;
    }
    final String lowerMessage = (error.message ?? '').toLowerCase();
    return lowerMessage.contains('cancel');
  }

  bool _isCredentialInvalidatedError(PlatformException error) {
    final String normalizedCode = error.code.trim().toLowerCase();
    for (final String code in _credentialInvalidatedErrorCodes) {
      if (normalizedCode == code.toLowerCase()) {
        return true;
      }
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${error.details ?? ''}'
            .toLowerCase();
    if (_errSecItemNotFoundStatusPattern.hasMatch(combined)) {
      return true;
    }
    for (final String token in _credentialInvalidatedMessageTokens) {
      if (combined.contains(token)) {
        return true;
      }
    }
    return false;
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
