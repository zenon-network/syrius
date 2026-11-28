import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/legacy_htlc_swaps_migrator.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/widget_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Utilities for bootstrapping application and wallet state at startup.
class InitUtils {
  /// Shared preferences key recording the single pre-upgrade wallet path that
  /// owns a legacy un-scoped `htlc_swaps.sqlite` database until migrated.
  static const String legacyHtlcSwapOwnerWalletPathKey =
      'legacy_htlc_swap_owner_wallet_path';

  /// Initializes display settings, preferences, node configuration, and Hive
  /// boxes before unlocking the wallet.
  static Future<void> initApp(BuildContext context) async {
    WidgetUtils.setThemeMode(context);
    WidgetUtils.setTextScale(context);
    _setAutoEraseWalletNumAttempts();
    _setAutoLockWalletTimeInterval();
    await WalletUtils.setWalletPath();
    await _setNumUnlockFailedAttempts();
    await recordLegacyHtlcSwapOwnerIfNeeded();
    if (sl.isRegistered<AppUiPreferencesNotifier>()) {
      sl<AppUiPreferencesNotifier>().loadFromPrefs();
    }
    await NodeUtils.setNode();
    _setChainId();
    await NodeUtils.loadDbNodes();
    await _openFavoriteTokensBox();
    await _openNotificationsBox();
    await _openRecipientBox();
  }

  /// Records the active pre-upgrade wallet path as the sole owner of a legacy
  /// single-wallet `htlc_swaps.sqlite` file so newly added wallets that happen
  /// to reuse the same password cannot hijack its swaps before it unlocks.
  static Future<void> recordLegacyHtlcSwapOwnerIfNeeded({
    String? walletPath,
    Directory? cacheDirectory,
  }) async {
    if (sharedPrefsService == null) {
      return;
    }
    final File legacyFile = File(
      p.join(
        (cacheDirectory ?? znnDefaultPaths.cache).path,
        kHtlcSwapsDatabase,
      ),
    );
    if (!legacyFile.existsSync()) {
      if (sharedPrefsService!.get(legacyHtlcSwapOwnerWalletPathKey) != null) {
        await sharedPrefsService!.put(legacyHtlcSwapOwnerWalletPathKey, null);
      }
      return;
    }
    if (sharedPrefsService!.get(legacyHtlcSwapOwnerWalletPathKey) != null) {
      return;
    }
    final String? candidatePath = walletPath ?? kWalletPath;
    if (candidatePath != null && candidatePath.isNotEmpty) {
      await sharedPrefsService!.put(
        legacyHtlcSwapOwnerWalletPathKey,
        p.normalize(candidatePath),
      );
    }
  }

  /// Returns whether [walletPath] (defaulting to [kWalletPath]) is permitted to
  /// adopt a pre-upgrade `htlc_swaps.sqlite` database during unlock.
  static bool shouldAllowLegacyHtlcMigration({
    String? walletPath,
    Directory? cacheDirectory,
  }) {
    final File legacyFile = File(
      p.join(
        (cacheDirectory ?? znnDefaultPaths.cache).path,
        kHtlcSwapsDatabase,
      ),
    );
    if (!legacyFile.existsSync()) {
      return false;
    }
    final Object? recordedOwner = sharedPrefsService?.get(
      legacyHtlcSwapOwnerWalletPathKey,
    );
    if (recordedOwner is String && recordedOwner.isNotEmpty) {
      final String? activePath = walletPath ?? kWalletPath;
      if (activePath == null || activePath.isEmpty) {
        return false;
      }
      return p.normalize(activePath) == p.normalize(recordedOwner);
    }
    return true;
  }

  static void _setChainId() {
    setChainIdentifier(
      chainIdentifier: sharedPrefsService!.get(
        kChainIdKey,
        defaultValue: kChainIdDefaultValue,
      ),
    );
  }

  static Future<void> _setNumUnlockFailedAttempts() async {
    if (sharedPrefsService == null) {
      sharedPrefsService = await sl.getAsync<SharedPrefsService>();
    } else {
      await sharedPrefsService!.checkIfBoxIsOpen();
    }

    await WalletUtils.migrateLegacyFailedUnlockAttempts(
      activeWalletPath: kWalletPath,
    );
  }

  static void _setAutoEraseWalletNumAttempts() {
    kAutoEraseWalletLimit = sharedPrefsService!.get(
      kAutoEraseNumAttemptsKey,
      defaultValue: kAutoEraseNumAttemptsDefault,
    );
    kAutoEraseWalletEnabled = sharedPrefsService!.get(
      kAutoEraseEnabledKey,
      defaultValue: (kAutoEraseWalletLimit ?? kAutoEraseNumAttemptsDefault) > 0,
    );
  }

  static void _setAutoLockWalletTimeInterval() =>
      kAutoLockWalletMinutes = sharedPrefsService!.get(
        kAutoLockWalletMinutesKey,
        defaultValue: kAutoLockWalletDefaultIntervalMinutes,
      );

  /// Idempotently tears down the active unlocked wallet session: snapshots the
  /// active wallet's addresses/labels, stops [HtlcSwapSyncService], closes the
  /// SQLCipher swap database, clears pending auto-receive hashes, cancels
  /// WebSocket listeners/timers, and optionally closes [kWalletFile].
  static Future<void> teardownWalletSession({
    bool closeWalletFile = true,
    bool preserveAddressesSnapshot = true,
    @visibleForTesting Future<void> Function()? snapshotAddresses,
    @visibleForTesting Future<void> Function()? stopHtlcSwapSync,
    @visibleForTesting Future<void> Function()? closeHtlcSwapStorage,
    @visibleForTesting void Function()? clearAutoReceivePool,
    @visibleForTesting Future<void> Function()? resetWebSocketSession,
    @visibleForTesting Future<void> Function()? closeActiveWalletFile,
  }) async {
    kWalletInitCompleted = false;

    if (preserveAddressesSnapshot) {
      try {
        await (snapshotAddresses ??
            ZenonAddressUtils.snapshotActiveWalletAddresses)();
      } on Object catch (_) {}
    }

    try {
      if (stopHtlcSwapSync != null) {
        await stopHtlcSwapSync();
      } else if (sl.isRegistered<HtlcSwapSyncService>()) {
        await sl<HtlcSwapSyncService>().stop();
      }
    } on Object catch (_) {}

    try {
      if (closeHtlcSwapStorage != null) {
        await closeHtlcSwapStorage();
      } else if (sl.isRegistered<HtlcSwapLocalStorageApi>()) {
        await sl<HtlcSwapLocalStorageApi>().close();
      }
    } on Object catch (_) {}

    try {
      if (clearAutoReceivePool != null) {
        clearAutoReceivePool();
      } else if (sl.isRegistered<AutoReceiveTxWorker>()) {
        final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
        if (worker.pool.isNotEmpty) {
          worker.clearPool();
        }
      }
    } on Object catch (_) {}

    try {
      await (resetWebSocketSession ?? NodeUtils.resetWebSocketSession)();
    } on Object catch (_) {}

    if (closeWalletFile) {
      try {
        await (closeActiveWalletFile ??
            (() => WalletUtils.setWalletFile(null)))();
      } on Object catch (_) {}
    }
  }

  /// Initializes addresses, WebSocket connectivity, and per-wallet encrypted
  /// swap storage after the wallet has been decrypted with [cipherKey].
  static Future<void> initWalletAfterDecryption(List<int> cipherKey) async {
    await teardownWalletSession(closeWalletFile: false);
    await ZenonAddressUtils.setAddresses(kWalletFile);
    await ZenonAddressUtils.setAddressLabels();
    await ZenonAddressUtils.setDefaultAddress();
    if (sl.isRegistered<IWeb3WalletService>()) {
      sl<IWeb3WalletService>().registerAccountsIfNeeded();
    }
    await NodeUtils.ensureSelectedNodeStarted();
    await NodeUtils.initWebSocketClient();
    final String walletBaseAddress = WalletUtils.baseAddress.toString();
    final bool allowLegacyMigration = shouldAllowLegacyHtlcMigration();
    await sl<HtlcSwapLocalStorageApi>().open(
      cipherKey,
      walletId: walletBaseAddress,
      allowLegacyMigration: allowLegacyMigration,
    );
    if (allowLegacyMigration) {
      await recordLegacyHtlcSwapOwnerIfNeeded();
    }
    await sl<LegacyHtlcSwapsMigrator>().migrateIfNeeded(
      walletBaseAddress: walletBaseAddress,
      encryptionKey: cipherKey,
    );
    await _setWalletVersion();
    sl<HtlcSwapSyncService>().start();
    kWalletInitCompleted = true;
  }

  static Future<void> _openFavoriteTokensBox() =>
      Hive.openBox<dynamic>(kFavoriteTokensBox);

  static Future<void> _openNotificationsBox() =>
      Hive.openBox<dynamic>(kNotificationsBox);

  static Future<void> _openRecipientBox() =>
      Hive.openBox<dynamic>(kRecipientAddressBox);

  static Future<void> _setWalletVersion() =>
      sharedPrefsService!.put(kWalletVersionKey, kWalletVersion);
}
