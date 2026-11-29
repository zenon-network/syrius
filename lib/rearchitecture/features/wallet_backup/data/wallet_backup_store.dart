import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';

/// Storage key prefix for per-wallet backup status records in
/// [SharedPrefsService].
const String kWalletBackupStatusStorageKeyPrefix = 'wallet_backup_status_v1_';

/// Computes the per-wallet [SharedPrefsService] key for [walletPath], scoped by
/// wallet filename (`path.basename(walletPath)`) so multiple wallets never
/// collide and iOS sandbox container UUID changes remain transparent.
///
/// Returns `null` when [walletPath] is null or empty.
String? walletBackupStatusStorageKey(String? walletPath) {
  if (walletPath == null) {
    return null;
  }
  final String trimmed = walletPath.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final String fileName = path.basename(trimmed);
  if (fileName.isEmpty ||
      fileName == '.' ||
      fileName == '..' ||
      fileName == path.separator) {
    return null;
  }
  return '$kWalletBackupStatusStorageKeyPrefix$fileName';
}

/// Persisted backup metadata for a single wallet file.
class WalletBackupRecord extends Equatable {
  /// Creates a [WalletBackupRecord].
  const WalletBackupRecord({
    required this.isBackedUp,
    this.createdAtMs,
    this.snoozedUntilMs,
    this.firstReceivePromptShown = false,
  });

  /// Decodes a [WalletBackupRecord] from its stored JSON map.
  factory WalletBackupRecord.fromJson(Map<String, dynamic> json) {
    final Object? rawIsBackedUp = json['isBackedUp'];
    final Object? rawCreatedAtMs = json['createdAtMs'];
    final Object? rawSnoozedUntilMs = json['snoozedUntilMs'];
    final Object? rawFirstReceivePromptShown = json['firstReceivePromptShown'];

    return WalletBackupRecord(
      isBackedUp: rawIsBackedUp is bool && rawIsBackedUp,
      createdAtMs: rawCreatedAtMs is int ? rawCreatedAtMs : null,
      snoozedUntilMs: rawSnoozedUntilMs is int ? rawSnoozedUntilMs : null,
      firstReceivePromptShown:
          rawFirstReceivePromptShown is bool && rawFirstReceivePromptShown,
    );
  }

  /// Whether the user has completed backup verification, Seed Vault export,
  /// or imported an existing wallet.
  final bool isBackedUp;

  /// Epoch milliseconds when the wallet was created as unbacked, if known.
  final int? createdAtMs;

  /// Epoch milliseconds until which critical backup banners are temporarily
  /// snoozed to a gentle reminder. Never permanently suppresses reminders.
  final int? snoozedUntilMs;

  /// Whether the non-blocking first-receive backup tip has already been shown.
  final bool firstReceivePromptShown;

  /// Creation timestamp decoded from [createdAtMs] (UTC).
  DateTime? get createdAt => createdAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(createdAtMs!, isUtc: true);

  /// Snooze expiration timestamp decoded from [snoozedUntilMs] (UTC).
  DateTime? get snoozedUntil => snoozedUntilMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(snoozedUntilMs!, isUtc: true);

  /// Encodes this record into the shared JSON persistence contract.
  Map<String, Object?> toJson() => <String, Object?>{
    'isBackedUp': isBackedUp,
    'createdAtMs': createdAtMs,
    'snoozedUntilMs': snoozedUntilMs,
    'firstReceivePromptShown': firstReceivePromptShown,
  };

  /// Returns a copy with selectively updated fields.
  WalletBackupRecord copyWith({
    bool? isBackedUp,
    int? createdAtMs,
    bool clearCreatedAt = false,
    int? snoozedUntilMs,
    bool clearSnoozedUntil = false,
    bool? firstReceivePromptShown,
  }) {
    return WalletBackupRecord(
      isBackedUp: isBackedUp ?? this.isBackedUp,
      createdAtMs: clearCreatedAt ? null : (createdAtMs ?? this.createdAtMs),
      snoozedUntilMs: clearSnoozedUntil
          ? null
          : (snoozedUntilMs ?? this.snoozedUntilMs),
      firstReceivePromptShown:
          firstReceivePromptShown ?? this.firstReceivePromptShown,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    isBackedUp,
    createdAtMs,
    snoozedUntilMs,
    firstReceivePromptShown,
  ];
}

/// Persists per-wallet backup status records in [SharedPrefsService] keyed by
/// `'wallet_backup_status_v1_${path.basename(walletPath)}'`.
///
/// Legacy / pre-existing wallets (including desktop wallets created before
/// progressive backup existed) have no record (`read()` returns `null`).
/// Consumers such as `WalletBackupStatusCubit` treat a missing record as
/// already backed up (`true`) so pre-existing wallets and tests never surface
/// false backup warnings, while streamlined mobile creation explicitly calls
/// [markCreatedUnbacked] (`isBackedUp: false`) and import / verification /
/// encrypted Seed Vault export calls [markBackedUp] (`isBackedUp: true`).
class WalletBackupStore {
  /// Creates a [WalletBackupStore].
  WalletBackupStore({
    this._prefsService,
    String? Function()? walletPathProvider,
    DateTime Function()? now,
  }) : _walletPathProvider = walletPathProvider ?? _defaultWalletPathProvider,
       _now = now ?? DateTime.now;

  final SharedPrefsService? _prefsService;
  final String? Function() _walletPathProvider;
  final DateTime Function() _now;

  static String? _defaultWalletPathProvider() => kWalletPath;

  SharedPrefsService? get _prefs => _prefsService ?? sharedPrefsService;

  String? _resolveKey(String? walletPath) {
    final String? effectivePath = walletPath ?? _walletPathProvider();
    return walletBackupStatusStorageKey(effectivePath);
  }

  /// Reads the stored [WalletBackupRecord] for [walletPath] (or active
  /// `kWalletPath`), returning `null` if no valid record exists.
  WalletBackupRecord? read({String? walletPath}) {
    final SharedPrefsService? prefs = _prefs;
    final String? key = _resolveKey(walletPath);
    if (prefs == null || key == null) {
      return null;
    }
    final dynamic raw = prefs.get(key);
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      return WalletBackupRecord.fromJson(decoded);
    } on Object {
      return null;
    }
  }

  /// Marks a newly created wallet as unbacked (`isBackedUp: false`).
  Future<void> markCreatedUnbacked({
    String? walletPath,
    DateTime? createdAt,
  }) async {
    final DateTime timestamp = createdAt ?? _now();
    await _write(
      WalletBackupRecord(
        isBackedUp: false,
        createdAtMs: timestamp.millisecondsSinceEpoch,
      ),
      walletPath: walletPath,
    );
  }

  /// Marks a wallet as backed up (`isBackedUp: true`) and clears any active
  /// snooze timestamp.
  Future<void> markBackedUp({String? walletPath, DateTime? createdAt}) async {
    final WalletBackupRecord? existing = read(walletPath: walletPath);
    await _write(
      WalletBackupRecord(
        isBackedUp: true,
        createdAtMs: existing?.createdAtMs ?? createdAt?.millisecondsSinceEpoch,
        firstReceivePromptShown: existing?.firstReceivePromptShown ?? false,
      ),
      walletPath: walletPath,
    );
  }

  /// Temporarily snoozes critical backup escalation for [duration] (defaults
  /// to 24 hours). Never marks a wallet backed up, and is a no-op if the
  /// wallet is already marked backed up.
  Future<void> snooze({
    Duration duration = const Duration(hours: 24),
    String? walletPath,
    DateTime? now,
  }) async {
    final WalletBackupRecord? existing = read(walletPath: walletPath);
    if (existing != null && existing.isBackedUp) {
      return;
    }
    final DateTime snoozeUntil = (now ?? _now()).add(duration);
    await _write(
      WalletBackupRecord(
        isBackedUp: false,
        createdAtMs: existing?.createdAtMs,
        snoozedUntilMs: snoozeUntil.millisecondsSinceEpoch,
        firstReceivePromptShown: existing?.firstReceivePromptShown ?? false,
      ),
      walletPath: walletPath,
    );
  }

  /// Marks the non-blocking first-receive backup tip as shown without altering
  /// whether the wallet is backed up.
  Future<void> markFirstReceivePromptShown({String? walletPath}) async {
    final WalletBackupRecord? existing = read(walletPath: walletPath);
    await _write(
      WalletBackupRecord(
        isBackedUp: existing?.isBackedUp ?? true,
        createdAtMs: existing?.createdAtMs,
        snoozedUntilMs: existing?.snoozedUntilMs,
        firstReceivePromptShown: true,
      ),
      walletPath: walletPath,
    );
  }

  /// Removes any stored backup status record for [walletPath] (used on wallet
  /// reset, auto-erase, and missing-wallet cleanup).
  Future<void> clear({String? walletPath}) async {
    final SharedPrefsService? prefs = _prefs;
    final String? key = _resolveKey(walletPath);
    if (prefs == null || key == null) {
      return;
    }
    await prefs.put(key, null);
  }

  Future<void> _write(WalletBackupRecord record, {String? walletPath}) async {
    final SharedPrefsService? prefs = _prefs;
    final String? key = _resolveKey(walletPath);
    if (prefs == null || key == null) {
      return;
    }
    await prefs.put(key, jsonEncode(record.toJson()));
  }
}
