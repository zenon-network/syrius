import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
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

/// Optional capability interface for [SecureCredentialStore] implementations
/// backed by OS biometric-bound hardware storage (Android KeyStore
/// `BiometricPrompt` / iOS Keychain `biometryCurrentSet`).
///
/// Allows [DefaultMobileAuthService] to avoid redundant `local_auth` prompts
/// when the underlying OS storage operation already enforces a native
/// hardware-backed biometric prompt, and to avoid waking cold Android
/// `BiometricPrompt` initialization on non-interactive `containsKey`/`delete`
/// probes.
abstract interface class OsBiometricCredentialStore
    implements SecureCredentialStore {
  /// Whether `read()` already enforces a native OS biometric prompt.
  bool get promptsOsBiometricOnRead;

  /// Whether `write()` already enforces a native OS biometric prompt.
  bool get promptsOsBiometricOnWrite;

  /// Whether `containsKey()` / `delete()` would trigger a native OS biometric
  /// prompt (for example, Android `flutter_secure_storage` v10 cold-start
  /// cipher initialization).
  bool get promptsOsBiometricOnContainsKey;
}

/// Default [SecureCredentialStore] backed by `flutter_secure_storage` using
/// OS biometric-bound Android KeyStore AES-GCM (`enforceBiometrics: true`) and
/// non-synchronizable iOS Keychain items bound to `biometryCurrentSet`.
final class FlutterSecureCredentialStore implements OsBiometricCredentialStore {
  /// Creates a [FlutterSecureCredentialStore].
  FlutterSecureCredentialStore({
    FlutterSecureStorage? storage,
    PlatformCapabilities? capabilities,
  }) : _storage = storage ?? defaultBiometricSecureStorage,
       // ignore: prefer_initializing_formals, public parameter name
       _capabilities = capabilities;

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

  /// Non-interactive [IOSOptions] used for `containsKey` and `delete` queries
  /// so checking toggle state or cleaning up a Keychain entry never pops an
  /// unexpected Face ID / Touch ID sheet (`kSecUseAuthenticationUIFail` =
  /// `"u_AuthUIF"`).
  static const IOSOptions nonInteractiveIOSOptions = IOSOptions(
    accessibility: KeychainAccessibility.passcode,
    authenticationUIBehavior: 'u_AuthUIF',
  );

  /// Default [FlutterSecureStorage] configured with hardware-backed,
  /// OS biometric-bound options on both iOS and Android.
  static const FlutterSecureStorage defaultBiometricSecureStorage =
      FlutterSecureStorage(
        aOptions: defaultAndroidOptions,
        iOptions: defaultIOSOptions,
      );

  final FlutterSecureStorage _storage;
  final PlatformCapabilities? _capabilities;
  bool _androidStorageUnlockedInProcess = false;

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  @override
  bool get promptsOsBiometricOnRead =>
      _caps.isIOS || (_caps.isAndroid && !_androidStorageUnlockedInProcess);

  @override
  bool get promptsOsBiometricOnWrite =>
      _caps.isAndroid && !_androidStorageUnlockedInProcess;

  @override
  bool get promptsOsBiometricOnContainsKey =>
      _caps.isAndroid && !_androidStorageUnlockedInProcess;

  @override
  Future<bool> containsKey({required String key}) async {
    final bool exists = await _storage.containsKey(
      key: key,
      iOptions: _caps.isIOS ? nonInteractiveIOSOptions : null,
    );
    if (_caps.isAndroid) {
      _androidStorageUnlockedInProcess = true;
    }
    return exists;
  }

  @override
  Future<String?> read({required String key}) async {
    final String? value = await _storage.read(key: key);
    if (_caps.isAndroid) {
      _androidStorageUnlockedInProcess = true;
    }
    return value;
  }

  @override
  Future<void> write({required String key, required String value}) async {
    if (_caps.isIOS) {
      // Remove any existing item non-interactively before SecItemAdd so
      // re-enrolling does not trigger an extra Keychain update prompt.
      try {
        await _storage.delete(key: key, iOptions: nonInteractiveIOSOptions);
      } on Object {
        // Best-effort pre-delete; proceed to write.
      }
    }
    await _storage.write(key: key, value: value);
    if (_caps.isAndroid) {
      _androidStorageUnlockedInProcess = true;
    }
  }

  @override
  Future<void> delete({required String key}) async {
    await _storage.delete(
      key: key,
      iOptions: _caps.isIOS ? nonInteractiveIOSOptions : null,
    );
    if (_caps.isAndroid) {
      _androidStorageUnlockedInProcess = true;
    }
  }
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
    SharedPrefsService? Function()? prefsProvider,
  }) : _authenticator = authenticator ?? LocalAuthBiometricAuthenticator(),
       _credentialStore =
           credentialStore ??
           FlutterSecureCredentialStore(capabilities: _capabilities),
       _walletPathProvider = walletPathProvider ?? _defaultWalletPathProvider,
       _prefsProvider = prefsProvider ?? _defaultPrefsProvider,
       _hasExplicitPrefsProvider = prefsProvider != null;

  final PlatformCapabilities? _capabilities;
  final BiometricAuthenticator _authenticator;
  final SecureCredentialStore _credentialStore;
  final String _storageKey;
  final String? Function() _walletPathProvider;
  final SharedPrefsService? Function() _prefsProvider;
  final bool _hasExplicitPrefsProvider;
  final Logger _logger = Logger('MobileAuthService');

  static String? _defaultWalletPathProvider() => kWalletPath;

  static SharedPrefsService? _defaultPrefsProvider() => sharedPrefsService;

  OsBiometricCredentialStore? get _osBiometricStore {
    final SecureCredentialStore store = _credentialStore;
    return store is OsBiometricCredentialStore ? store : null;
  }

  SharedPrefsService? _activePrefs() {
    if (!_hasExplicitPrefsProvider && _osBiometricStore == null) {
      return null;
    }
    try {
      return _prefsProvider();
    } on Object {
      return null;
    }
  }

  /// Returns the shared-preferences key storing the biometric enrollment hint
  /// for [walletPath] (or the legacy unscoped hint key when [walletPath] is
  /// null or empty).
  static String biometricEnrollmentHintKeyForWallet(
    String? walletPath, {
    String storageKey = kMobileBiometricCredentialStorageKey,
  }) {
    final String trimmed = walletPath?.trim() ?? '';
    if (trimmed.isEmpty) {
      return '${storageKey}_enrolled';
    }
    final String fileName = path.basename(trimmed);
    if (fileName.isEmpty) {
      return '${storageKey}_enrolled';
    }
    return '${storageKey}_${fileName}_enrolled';
  }

  /// Whether [key] is a wallet-scoped biometric enrollment hint preference key
  /// (excluding the legacy unscoped hint key).
  static bool isPerWalletBiometricEnrollmentHintKey(
    String key, {
    String storageKey = kMobileBiometricCredentialStorageKey,
  }) {
    final String legacyKey = '${storageKey}_enrolled';
    return key != legacyKey &&
        key.startsWith('${storageKey}_') &&
        key.endsWith('_enrolled');
  }

  String _enrollmentHintKey([String? walletPathOverride]) =>
      biometricEnrollmentHintKeyForWallet(
        walletPathOverride ?? _walletPathProvider(),
        storageKey: _storageKey,
      );

  bool? _readEnrollmentHint([String? walletPathOverride]) {
    final SharedPrefsService? prefs = _activePrefs();
    if (prefs == null) {
      return null;
    }
    try {
      final dynamic raw = prefs.get(_enrollmentHintKey(walletPathOverride));
      return raw is bool ? raw : null;
    } on Object {
      return null;
    }
  }

  Future<bool> _writeEnrollmentHint(
    bool enrolled, [
    String? walletPathOverride,
  ]) async {
    final SharedPrefsService? prefs = _activePrefs();
    if (prefs == null) {
      return true;
    }
    try {
      await prefs.put(_enrollmentHintKey(walletPathOverride), enrolled);
      return true;
    } on Object catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'Failed to persist biometric enrollment hint',
        error,
        stackTrace,
      );
      return false;
    }
  }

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

  /// Matches Android `BiometricPrompt` cancellation error codes surfaced by
  /// `flutter_secure_storage` (`ERROR_CANCELED = 5`,
  /// `ERROR_USER_CANCELED = 10`, `ERROR_NEGATIVE_BUTTON = 13`) across all OS
  /// locales.
  static final RegExp _androidBiometricPromptCancelPattern = RegExp(
    r'biometric authentication error \[(?:5|10|13)\]',
    caseSensitive: false,
  );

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
    final String targetWalletPath = _walletPathProvider() ?? '';
    final bool? enrollmentHint = _readEnrollmentHint(targetWalletPath);
    if (enrollmentHint == false) {
      return false;
    }
    final OsBiometricCredentialStore? osStore = _osBiometricStore;
    if (osStore != null &&
        osStore.promptsOsBiometricOnContainsKey &&
        _activePrefs() != null) {
      // Avoid waking cold Android KeyStore BiometricPrompt merely to read a
      // UI toggle or lock-screen button state. `enableBiometricUnlock` rolls
      // back storage if the hint write fails, so enrolled Android wallets
      // always carry `enrollmentHint == true`.
      return enrollmentHint == true;
    }
    try {
      final String scopedKey = _resolvedStorageKey(targetWalletPath);
      final bool exists = await _credentialStore.containsKey(key: scopedKey);
      if (!exists && enrollmentHint == true) {
        await _writeEnrollmentHint(false, targetWalletPath);
      }
      return exists;
    } on PlatformException catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'isBiometricUnlockEnabled failed',
        error,
        stackTrace,
      );
      if (_isCredentialInvalidatedError(error)) {
        await _clearStoredCredentialBestEffort(walletPath: targetWalletPath);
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
    final String targetWalletPath = _walletPathProvider() ?? '';
    if (password.isEmpty || !await isBiometricAvailable()) {
      return false;
    }
    try {
      final bool storePromptsOnWrite =
          _osBiometricStore?.promptsOsBiometricOnWrite ?? false;
      if (!storePromptsOnWrite) {
        final bool authenticated = await _authenticator.authenticate(
          localizedReason: localizedReason,
        );
        if (!authenticated) {
          return false;
        }
      }
      final String scopedKey = _resolvedStorageKey(targetWalletPath);
      final bool? previousHint = _readEnrollmentHint(targetWalletPath);
      // Persist the enrollment hint before writing to secure storage so no
      // crash or prefs write failure can ever leave an un-hinted Android
      // KeyStore credential behind.
      final bool hintSaved = await _writeEnrollmentHint(true, targetWalletPath);
      if (!hintSaved) {
        return false;
      }
      try {
        await _credentialStore.write(key: scopedKey, value: password);
      } on Object {
        if (previousHint != true) {
          await _writeEnrollmentHint(false, targetWalletPath);
        }
        rethrow;
      }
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
    final String targetWalletPath = walletPath ?? (_walletPathProvider() ?? '');
    final OsBiometricCredentialStore? osStore = _osBiometricStore;
    if (osStore != null &&
        osStore.promptsOsBiometricOnContainsKey &&
        _activePrefs() != null) {
      final bool? scopedHint = _readEnrollmentHint(targetWalletPath);
      final bool? legacyHint = _readEnrollmentHint('');
      // Avoid waking cold Android KeyStore BiometricPrompt when no enrollment
      // has ever been persisted (`enableBiometricUnlock` enforces writing
      // `true` before returning success, rolling back storage if persistence
      // fails).
      if (scopedHint != true && legacyHint != true) {
        await _writeEnrollmentHint(false, targetWalletPath);
        return;
      }
    }
    final String scopedKey = _resolvedStorageKey(targetWalletPath);
    final Set<String> keysToDelete = <String>{scopedKey, _storageKey};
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
    await _writeEnrollmentHint(false, targetWalletPath);
    if (scopedKey != _storageKey) {
      await _writeEnrollmentHint(false, '');
    }
  }

  Future<void> _clearStoredCredentialBestEffort({String? walletPath}) async {
    try {
      await clearStoredCredential(walletPath: walletPath);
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
    final String targetWalletPath = _walletPathProvider() ?? '';

    try {
      final bool available = await _probeBiometricAvailability();
      if (!available) {
        return const BiometricAuthFailure(
          'Biometric authentication is currently unavailable',
        );
      }

      final String scopedKey = _resolvedStorageKey(targetWalletPath);
      final OsBiometricCredentialStore? osStore = _osBiometricStore;
      final bool? enrollmentHint = _readEnrollmentHint(targetWalletPath);
      if (osStore != null &&
          osStore.promptsOsBiometricOnContainsKey &&
          _activePrefs() != null) {
        if (enrollmentHint != true) {
          return const BiometricAuthInvalidated();
        }
      } else {
        final bool hasStoredCredential = await _credentialStore.containsKey(
          key: scopedKey,
        );
        if (!hasStoredCredential) {
          await _writeEnrollmentHint(false, targetWalletPath);
          return const BiometricAuthInvalidated();
        }
      }

      final bool storePromptsOnRead =
          osStore?.promptsOsBiometricOnRead ?? false;
      if (!storePromptsOnRead) {
        final bool authenticated = await _authenticator.authenticate(
          localizedReason: localizedReason,
        );
        if (!authenticated) {
          return const BiometricAuthCancelled();
        }
      }

      final String? storedPassword = await _credentialStore.read(
        key: scopedKey,
      );
      if (storedPassword == null || storedPassword.isEmpty) {
        await _clearStoredCredentialBestEffort(walletPath: targetWalletPath);
        return const BiometricAuthInvalidated();
      }
      if (enrollmentHint == null) {
        await _writeEnrollmentHint(true, targetWalletPath);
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
        await _clearStoredCredentialBestEffort(walletPath: targetWalletPath);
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
    return lowerMessage.contains('cancel') ||
        _androidBiometricPromptCancelPattern.hasMatch(lowerMessage);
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
