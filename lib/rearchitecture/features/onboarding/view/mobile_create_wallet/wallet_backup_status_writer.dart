import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

export 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart'
    show walletBackupStatusStorageKey;

/// Shared `SharedPrefsService` key prefix for per-wallet backup status records.
///
/// Re-exported from [WalletBackupStore] as the single source of truth.
const String kWalletBackupStatusKeyPrefix = kWalletBackupStatusStorageKeyPrefix;

/// Safely extracts the filesystem path of [walletFile], falling back to
/// [kWalletPath] if the handle does not expose a non-empty path.
String? resolveWalletFilePath(WalletFile walletFile) {
  try {
    final String candidate = walletFile.walletPath.trim();
    if (candidate.isNotEmpty) {
      return candidate;
    }
  } on Object {
    // Allow unstubbed mock WalletFile handles in tests to fall back cleanly.
  }
  final String? fallback = kWalletPath?.trim();
  return (fallback != null && fallback.isNotEmpty) ? fallback : null;
}

/// Persists per-wallet backup status during onboarding creation and import.
abstract interface class OnboardingBackupStatusWriter {
  /// Records that the newly created wallet at [walletPath] has not yet been
  /// backed up (`isBackedUp: false`).
  Future<void> markCreatedUnbacked({
    required String walletPath,
    DateTime? createdAt,
  });

  /// Records that the imported wallet at [walletPath] is already backed up
  /// (`isBackedUp: true`).
  Future<void> markBackedUp({required String walletPath, DateTime? timestamp});
}

/// Default [OnboardingBackupStatusWriter] delegating persistence to
/// [WalletBackupStore] as the single source of truth for per-wallet backup
/// status records.
final class SharedPrefsOnboardingBackupStatusWriter
    implements OnboardingBackupStatusWriter {
  /// Creates a [SharedPrefsOnboardingBackupStatusWriter].
  const SharedPrefsOnboardingBackupStatusWriter({
    SharedPrefsService? Function()? prefsProvider,
    DateTime Function()? clock,
    this._store,
  }) : _prefsProvider = prefsProvider ?? _defaultPrefsProvider,
       _clock = clock ?? DateTime.now;

  final SharedPrefsService? Function() _prefsProvider;
  final DateTime Function() _clock;
  final WalletBackupStore? _store;

  static SharedPrefsService? _defaultPrefsProvider() => sharedPrefsService;

  WalletBackupStore? _resolveStore() {
    final WalletBackupStore? injected = _store;
    if (injected != null) {
      return injected;
    }
    final SharedPrefsService? prefs = _prefsProvider();
    if (prefs == null) {
      Logger('OnboardingBackupStatusWriter').warning(
        'SharedPrefsService unavailable; skipped writing backup status',
      );
      return null;
    }
    return WalletBackupStore(prefsService: prefs, now: _clock);
  }

  @override
  Future<void> markCreatedUnbacked({
    required String walletPath,
    DateTime? createdAt,
  }) async {
    final WalletBackupStore? store = _resolveStore();
    if (store == null) {
      return;
    }
    try {
      await store.markCreatedUnbacked(
        walletPath: walletPath,
        createdAt: createdAt ?? _clock(),
      );
    } on Object catch (error, stackTrace) {
      Logger('OnboardingBackupStatusWriter').log(
        Level.WARNING,
        'Failed to persist wallet backup status',
        error,
        stackTrace,
      );
    }
  }

  @override
  Future<void> markBackedUp({
    required String walletPath,
    DateTime? timestamp,
  }) async {
    final WalletBackupStore? store = _resolveStore();
    if (store == null) {
      return;
    }
    try {
      await store.markBackedUp(
        walletPath: walletPath,
        createdAt: timestamp ?? _clock(),
      );
    } on Object catch (error, stackTrace) {
      Logger('OnboardingBackupStatusWriter').log(
        Level.WARNING,
        'Failed to persist wallet backup status',
        error,
        stackTrace,
      );
    }
  }
}
