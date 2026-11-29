import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

/// Shared `SharedPrefsService` key prefix for per-wallet backup status records.
///
/// Matches `WalletBackupStore` in `rearchitecture/features/wallet_backup/`.
const String kWalletBackupStatusKeyPrefix = 'wallet_backup_status_v1_';

/// Computes the per-wallet backup persistence key for [walletPath] scoped by
/// wallet filename (`path.basename`), or `null` if [walletPath] is empty.
String? walletBackupStatusStorageKey(String? walletPath) {
  if (walletPath == null) {
    return null;
  }
  final String trimmed = walletPath.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final String fileName = path.basename(trimmed);
  if (fileName.isEmpty || fileName == '.' || fileName == '..') {
    return null;
  }
  return '$kWalletBackupStatusKeyPrefix$fileName';
}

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
///
/// Injectable so the integrator can swap directly to `WalletBackupStore` on
/// merge without modifying onboarding screens.
abstract interface class OnboardingBackupStatusWriter {
  /// Records that the newly created wallet at [walletPath] has not yet been
  /// backed up (`isBackedUp: false`).
  Future<void> markCreatedUnbacked({
    required String walletPath,
    DateTime? createdAt,
  });

  /// Records that the imported wallet at [walletPath] is already backed up
  /// (`isBackedUp: true`).
  Future<void> markBackedUp({
    required String walletPath,
    DateTime? timestamp,
  });
}

/// Default [OnboardingBackupStatusWriter] writing the shared JSON contract to
/// [SharedPrefsService].
final class SharedPrefsOnboardingBackupStatusWriter
    implements OnboardingBackupStatusWriter {
  /// Creates a [SharedPrefsOnboardingBackupStatusWriter].
  const SharedPrefsOnboardingBackupStatusWriter({
    SharedPrefsService? Function()? prefsProvider,
    DateTime Function()? clock,
  }) : _prefsProvider = prefsProvider ?? _defaultPrefsProvider,
       _clock = clock ?? DateTime.now;

  final SharedPrefsService? Function() _prefsProvider;
  final DateTime Function() _clock;

  static SharedPrefsService? _defaultPrefsProvider() => sharedPrefsService;

  @override
  Future<void> markCreatedUnbacked({
    required String walletPath,
    DateTime? createdAt,
  }) {
    return _writeRecord(
      walletPath: walletPath,
      isBackedUp: false,
      createdAt: createdAt ?? _clock(),
    );
  }

  @override
  Future<void> markBackedUp({
    required String walletPath,
    DateTime? timestamp,
  }) {
    return _writeRecord(
      walletPath: walletPath,
      isBackedUp: true,
      createdAt: timestamp ?? _clock(),
    );
  }

  Future<void> _writeRecord({
    required String walletPath,
    required bool isBackedUp,
    required DateTime createdAt,
  }) async {
    final String? key = walletBackupStatusStorageKey(walletPath);
    if (key == null) {
      return;
    }
    final SharedPrefsService? prefs = _prefsProvider();
    if (prefs == null) {
      Logger('OnboardingBackupStatusWriter').warning(
        'SharedPrefsService unavailable; skipped writing backup status',
      );
      return;
    }
    final String payload = jsonEncode(<String, Object?>{
      'isBackedUp': isBackedUp,
      'createdAtMs': createdAt.millisecondsSinceEpoch,
      'snoozedUntilMs': null,
      'firstReceivePromptShown': false,
    });
    try {
      await prefs.put(key, payload);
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
