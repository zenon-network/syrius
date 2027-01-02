// Async dart:io checks are used intentionally to keep startup and unlock
// paths non-blocking on the UI isolate.
// ignore_for_file: avoid_slow_async_io

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/notification_type.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_local_storage_api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/legacy_htlc_swaps_migrator.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/perf_trace.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/widget_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Exception thrown when an in-flight wallet startup or unlock sequence is
/// invalidated by a concurrent lock, wallet switch, or wallet reset.
class WalletSessionCancelledException implements Exception {
  /// Creates a [WalletSessionCancelledException].
  const WalletSessionCancelledException([
    this.message = 'Wallet session was locked or switched during startup',
  ]);

  /// Human-readable reason describing the cancellation.
  final String message;

  @override
  String toString() => 'WalletSessionCancelledException: $message';
}

/// Utilities for bootstrapping application and wallet state at startup.
class InitUtils {
  static int _walletSessionGeneration = 0;

  /// Monotonic counter incremented whenever the active wallet session is
  /// locked, torn down, switched, replaced, or reset.
  static int get walletSessionGeneration => _walletSessionGeneration;

  /// Invalidates any in-flight wallet startup or unlock work bound to an older
  /// session generation and returns the new generation.
  static int invalidateWalletSessionGeneration() => ++_walletSessionGeneration;

  static bool _isWalletFileClosed(WalletFile? walletFile) {
    if (walletFile == null) {
      return false;
    }
    try {
      return walletFile.isClosed;
    } on Object {
      return false;
    }
  }
  /// Shared preferences key recording the single pre-upgrade wallet path that
  /// owns a legacy un-scoped `htlc_swaps.sqlite` database until migrated.
  static const String legacyHtlcSwapOwnerWalletPathKey =
      'legacy_htlc_swap_owner_wallet_path';

  /// Shared preferences key recording the single pre-upgrade wallet path that
  /// owns legacy un-scoped WalletConnect storage (`wc@2:core:*`) until
  /// migrated.
  static const String legacyWalletConnectOwnerWalletPathKey =
      'legacy_wc_owner_wallet_path';

  /// Shared preferences key retaining the normalized base address of a deleted
  /// pre-upgrade legacy WalletConnect owner wallet when another wallet file
  /// sharing the same base address survived deletion, so removing the final
  /// wallet file still purges unscoped legacy macOS login Keychain entries.
  static const String legacyWalletConnectOwnerBaseAddressKey =
      'legacy_wc_owner_base_address';

  /// Shared preferences marker recording that scrubbing legacy unscoped
  /// plaintext WalletConnect `SharedPreferences` entries failed during a
  /// targeted legacy-owner deletion and remains pending retry.
  ///
  /// While `true`, [shouldAllowLegacyWalletConnectMigration] denies legacy
  /// migration for every wallet so no subsequent wallet can hijack the deleted
  /// owner's plaintext data.
  static const String legacyWalletConnectPlaintextScrubPendingKey =
      'legacy_wc_plaintext_scrub_pending';

  /// Shared preferences marker recording that
  /// [recordLegacyWalletConnectOwnerIfNeeded] has inspected pre-upgrade state
  /// at least once on this installation.
  static const String legacyWalletConnectOwnerInitializedKey =
      'legacy_wc_owner_initialized';

  static Future<void>? _pendingSetNodeFuture;

  /// Runs [NodeUtils.setNode] behind a single-flight guard so a background
  /// embedded-node warmup launched during [initApp] can be awaited on unlock
  /// without starting a duplicate `setNode()` call.
  @visibleForTesting
  static Future<void> warmUpEmbeddedNodeSingleFlight({
    Future<void> Function()? startNode,
  }) {
    final Future<void>? existing = _pendingSetNodeFuture;
    if (existing != null) {
      return existing;
    }
    late final Future<void> created;
    created = () async {
      try {
        await (startNode ?? NodeUtils.setNode)();
      } finally {
        if (identical(_pendingSetNodeFuture, created)) {
          _pendingSetNodeFuture = null;
        }
      }
    }();
    _pendingSetNodeFuture = created;
    return created;
  }

  /// Awaits any in-flight background embedded-node warmup started by [initApp],
  /// then ensures the currently selected node is started if it is not already
  /// running or connected.
  @visibleForTesting
  static Future<void> ensureSelectedNodeStarted({
    PlatformCapabilities? capabilities,
    Future<void> Function()? ensureSelectedNode,
    bool Function()? isAlreadyConnectedToCurrentNode,
  }) async {
    final Future<void>? pending = _pendingSetNodeFuture;
    bool pendingSucceeded = false;
    if (pending != null) {
      try {
        await pending;
        pendingSucceeded = true;
      } on Object {
        pendingSucceeded = false;
      }
    }
    final bool isConnected =
        (isAlreadyConnectedToCurrentNode ??
        NodeUtils.isWebSocketConnectedToCurrentNode)();
    if (kCurrentNode == kEmbeddedNode &&
        (pendingSucceeded ||
            sharedPrefsService?.get(kSelectedNodeKey) == kEmbeddedNode) &&
        (kEmbeddedNodeRunning || isConnected)) {
      return;
    }
    await (ensureSelectedNode ??
        () =>
            NodeUtils.ensureSelectedNodeStarted(capabilities: capabilities))();
  }

  /// Initializes display settings, preferences, node configuration, and
  /// critical startup Hive boxes before unlocking the wallet.
  static Future<void> initApp(BuildContext context) async {
    WidgetUtils.setThemeMode(context);
    WidgetUtils.setTextScale(context);
    _setAutoEraseWalletNumAttempts();
    _setChainId();
    if (sl.isRegistered<AppUiPreferencesNotifier>()) {
      sl<AppUiPreferencesNotifier>().loadFromPrefs();
    }

    final Future<void> autoLockFuture = _setAutoLockWalletTimeInterval();
    final Future<void> privacyScreenFuture = resolveMobilePrivacyScreenService()
        .applyPersistedSetting();
    final Future<void> nodesBoxFuture = Hive.isBoxOpen(kNodesBox)
        ? Future<void>.value()
        : Hive.openBox<String>(kNodesBox).then((_) {});
    final Future<void> walletPathFuture = () async {
      final PerfSpan? walletPathSpan = PerfTrace.startAsyncSpan(
        'init_wallet_path',
      );
      try {
        await WalletUtils.setWalletPath();
      } finally {
        walletPathSpan?.finish();
      }
    }();

    await Future.wait<void>(<Future<void>>[
      autoLockFuture,
      privacyScreenFuture,
      nodesBoxFuture,
      walletPathFuture,
    ]);

    await Future.wait<void>(<Future<void>>[
      _setNumUnlockFailedAttempts(),
      recordLegacyHtlcSwapOwnerIfNeeded(),
      recordLegacyWalletConnectOwnerIfNeeded(),
    ]);

    final PerfSpan? setNodeSpan = PerfTrace.startAsyncSpan('init_set_node');
    try {
      final PlatformCapabilities caps = platformCapabilities;
      final Object? rawSavedNode = sharedPrefsService?.get(kSelectedNodeKey);
      if (caps.supportsEmbeddedNode && rawSavedNode == kEmbeddedNode) {
        // Keep Splash -> Lock routing decoupled from embedded-node probe/spawn
        // while warming up the embedded node in the background behind a
        // single-flight future so unlock awaits the in-flight boot instead of
        // starting a duplicate setNode() call.
        NodeUtils.setCurrentNode(kEmbeddedNode);
        unawaited(
          warmUpEmbeddedNodeSingleFlight().catchError((
            Object error,
            StackTrace stackTrace,
          ) {
            Logger('InitUtils').warning(
              'Background embedded-node warmup failed; unlock will retry',
              error,
              stackTrace,
            );
          }),
        );
      } else {
        await NodeUtils.setNode();
      }
    } finally {
      setNodeSpan?.finish();
    }

    final PerfSpan? loadDbNodesSpan = PerfTrace.startAsyncSpan(
      'init_load_db_nodes',
    );
    try {
      await NodeUtils.loadDbNodes();
    } finally {
      loadDbNodesSpan?.finish();
    }

    // kFavoriteTokensBox is lazily opened on unlock / demand,
    // kNotificationsBox is opened lazily by HiveNotificationsRepository,
    // and kRecipientAddressBox is unused and no longer eagerly opened.
  }

  static bool _hasLegacyHtlcSwapFiles({Directory? cacheDirectory}) {
    final File legacyFile = File(
      p.join(
        (cacheDirectory ?? znnDefaultPaths.cache).path,
        kHtlcSwapsDatabase,
      ),
    );
    final File legacyBackup = File('${legacyFile.path}.rekey-backup');
    return legacyFile.existsSync() || legacyBackup.existsSync();
  }

  static Future<bool> _hasLegacyHtlcSwapFilesAsync({
    Directory? cacheDirectory,
  }) async {
    final File legacyFile = File(
      p.join(
        (cacheDirectory ?? znnDefaultPaths.cache).path,
        kHtlcSwapsDatabase,
      ),
    );
    if (await legacyFile.exists()) {
      return true;
    }
    final File legacyBackup = File('${legacyFile.path}.rekey-backup');
    return await legacyBackup.exists();
  }

  /// Records the active pre-upgrade wallet path as the sole owner of a legacy
  /// single-wallet `htlc_swaps.sqlite` file (and its `.rekey-backup` if a
  /// previous migration crashed partway) so newly added wallets that happen to
  /// reuse the same password cannot hijack its swaps before it unlocks.
  static Future<void> recordLegacyHtlcSwapOwnerIfNeeded({
    String? walletPath,
    Directory? cacheDirectory,
  }) async {
    if (sharedPrefsService == null) {
      return;
    }
    if (!await _hasLegacyHtlcSwapFilesAsync(cacheDirectory: cacheDirectory)) {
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
  /// adopt a pre-upgrade `htlc_swaps.sqlite` database (or leftover
  /// `.rekey-backup`) during unlock.
  static bool shouldAllowLegacyHtlcMigration({
    String? walletPath,
    Directory? cacheDirectory,
  }) {
    if (!_hasLegacyHtlcSwapFiles(cacheDirectory: cacheDirectory)) {
      return false;
    }
    return _isLegacyHtlcOwnerMatch(walletPath: walletPath);
  }

  static Future<bool> _shouldAllowLegacyHtlcMigrationAsync({
    String? walletPath,
    Directory? cacheDirectory,
  }) async {
    if (!await _hasLegacyHtlcSwapFilesAsync(cacheDirectory: cacheDirectory)) {
      return false;
    }
    return _isLegacyHtlcOwnerMatch(walletPath: walletPath);
  }

  static bool _isLegacyHtlcOwnerMatch({String? walletPath}) {
    final Object? recordedOwner = sharedPrefsService?.get(
      legacyHtlcSwapOwnerWalletPathKey,
    );
    if (recordedOwner is String && recordedOwner.isNotEmpty) {
      final String? activePath = walletPath ?? kWalletPath;
      if (activePath == null || activePath.isEmpty) {
        return false;
      }
      return WalletUtils.isSameWalletPath(activePath, recordedOwner);
    }
    return true;
  }

  /// Records the active pre-upgrade wallet path as the sole owner of any
  /// legacy unscoped WalletConnect state (`wc@2:core:*` in `SharedPreferences`
  /// or OS keychain) so newly added wallets cannot hijack pre-upgrade sessions
  /// before the original wallet unlocks.
  static Future<void> recordLegacyWalletConnectOwnerIfNeeded({
    String? walletPath,
  }) async {
    if (sharedPrefsService == null) {
      return;
    }
    if (hasPendingLegacyWalletConnectPlaintextScrub) {
      bool scrubbed =
          await EncryptedWalletConnectStore
              .scrubLegacyPlaintextSharedPreferences();
      if (!scrubbed) {
        scrubbed =
            await EncryptedWalletConnectStore
                .scrubLegacyPlaintextSharedPreferences(reloadPrefs: true);
      }
      if (scrubbed) {
        await clearPendingLegacyWalletConnectPlaintextScrub();
      }
    }
    final bool alreadyInitialized =
        sharedPrefsService!.get(legacyWalletConnectOwnerInitializedKey) == true;
    if (alreadyInitialized) {
      return;
    }
    final String? candidatePath = walletPath ?? kWalletPath;
    if (candidatePath != null && candidatePath.isNotEmpty) {
      await sharedPrefsService!.put(
        legacyWalletConnectOwnerWalletPathKey,
        p.normalize(candidatePath),
      );
    }
    await sharedPrefsService!.put(legacyWalletConnectOwnerInitializedKey, true);
  }

  /// Whether a targeted legacy-owner wallet deletion left unscoped plaintext
  /// WalletConnect `SharedPreferences` entries pending scrub retry.
  static bool get hasPendingLegacyWalletConnectPlaintextScrub =>
      sharedPrefsService?.get(legacyWalletConnectPlaintextScrubPendingKey) ==
      true;

  /// Durably records that legacy plaintext WalletConnect `SharedPreferences`
  /// scrub failed for a deleted legacy owner so no other wallet can migrate
  /// those entries until a retry scrub succeeds.
  ///
  /// Reopens [kSharedPrefsBox] if needed (for example after a full reset's
  /// `_deleteCache()` closed and deleted the box) and returns `true` only when
  /// the pending flag is durably readable back.
  static Future<bool> markLegacyWalletConnectPlaintextScrubPending() async {
    final SharedPrefsService? prefs = sharedPrefsService;
    if (prefs == null) {
      return false;
    }
    try {
      await prefs.checkIfBoxIsOpen();
      await prefs.put(legacyWalletConnectPlaintextScrubPendingKey, true);
      return prefs.get(legacyWalletConnectPlaintextScrubPendingKey) == true;
    } on Object {
      return false;
    }
  }

  /// Clears [legacyWalletConnectPlaintextScrubPendingKey] once legacy
  /// plaintext `SharedPreferences` entries have been scrubbed cleanly.
  static Future<bool> clearPendingLegacyWalletConnectPlaintextScrub() async {
    final SharedPrefsService? prefs = sharedPrefsService;
    if (prefs == null) {
      return true;
    }
    try {
      await prefs.checkIfBoxIsOpen();
      if (prefs.get(legacyWalletConnectPlaintextScrubPendingKey) != null) {
        await prefs.put(legacyWalletConnectPlaintextScrubPendingKey, null);
      }
      return prefs.get(legacyWalletConnectPlaintextScrubPendingKey) != true;
    } on Object {
      return false;
    }
  }

  static String? _readRetainedLegacyWalletConnectOwnerBaseAddress() {
    final Object? raw = sharedPrefsService?.get(
      legacyWalletConnectOwnerBaseAddressKey,
    );
    if (raw is! String) {
      return null;
    }
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    return EncryptedWalletConnectStore.normalizeWalletId(trimmed);
  }

  static bool _matchesNormalizedBaseAddress(
    String? candidateBaseAddress,
    String normalizedExpected,
  ) {
    final String? trimmed = candidateBaseAddress?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return false;
    }
    return EncryptedWalletConnectStore.normalizeWalletId(trimmed) ==
        normalizedExpected;
  }

  /// Returns `true` when the active/deleting wallet is the recorded
  /// pre-upgrade legacy WalletConnect owner.
  ///
  /// Once a deferred deletion has persisted
  /// [legacyWalletConnectOwnerBaseAddressKey], that retained base address is
  /// the sole authority (the deleted wallet's old path is no longer trusted so
  /// a newly created wallet reusing that filename cannot hijack legacy cleanup
  /// or migration).
  static bool isRecordedLegacyWalletConnectOwner({
    String? walletPath,
    String? baseAddress,
  }) {
    final String? retainedBase =
        _readRetainedLegacyWalletConnectOwnerBaseAddress();
    if (retainedBase != null) {
      return _matchesNormalizedBaseAddress(baseAddress, retainedBase);
    }
    final Object? recordedOwner = sharedPrefsService?.get(
      legacyWalletConnectOwnerWalletPathKey,
    );
    final String? activePath = walletPath ?? kWalletPath;
    if (recordedOwner is String &&
        recordedOwner.isNotEmpty &&
        activePath != null &&
        activePath.isNotEmpty &&
        WalletUtils.isSameWalletPath(activePath, recordedOwner)) {
      return true;
    }
    return false;
  }

  /// Retains legacy WalletConnect cleanup ownership on [baseAddress] when the
  /// recorded legacy owner wallet file is deleted while another wallet file
  /// sharing [baseAddress] survives on disk, and clears the deleted wallet's
  /// path so a new wallet created with the same filename cannot inherit legacy
  /// migration or purge authority.
  static Future<void> retainLegacyWalletConnectOwnerForBaseAddress(
    String baseAddress,
  ) async {
    final String trimmed = baseAddress.trim();
    if (trimmed.isEmpty || sharedPrefsService == null) {
      return;
    }
    final String normalizedBase = EncryptedWalletConnectStore.normalizeWalletId(
      trimmed,
    );
    await sharedPrefsService!.put(
      legacyWalletConnectOwnerBaseAddressKey,
      normalizedBase,
    );
    if (sharedPrefsService!.get(legacyWalletConnectOwnerWalletPathKey) !=
        null) {
      await sharedPrefsService!.put(
        legacyWalletConnectOwnerWalletPathKey,
        null,
      );
    }
  }

  /// Clears recorded legacy WalletConnect owner markers after the final wallet
  /// file for that owner has completed or durably persisted legacy cleanup.
  static Future<void> clearRecordedLegacyWalletConnectOwner() async {
    if (sharedPrefsService == null) {
      return;
    }
    try {
      if (sharedPrefsService!.get(legacyWalletConnectOwnerWalletPathKey) !=
          null) {
        await sharedPrefsService!.put(
          legacyWalletConnectOwnerWalletPathKey,
          null,
        );
      }
      if (sharedPrefsService!.get(legacyWalletConnectOwnerBaseAddressKey) !=
          null) {
        await sharedPrefsService!.put(
          legacyWalletConnectOwnerBaseAddressKey,
          null,
        );
      }
      // Hive throws HiveError (an Error subclass) if the prefs box is closed.
      // ignore: avoid_catching_errors
    } on HiveError {
      // Cache/box already closed or deleted during full reset.
    }
  }

  /// Returns whether the wallet identified by [walletPath] (defaulting to
  /// [kWalletPath]) and optional [baseAddress] is permitted to adopt
  /// pre-upgrade unscoped WalletConnect entries during unlock.
  static Future<bool> shouldAllowLegacyWalletConnectMigration({
    String? walletPath,
    String? baseAddress,
  }) async {
    if (hasPendingLegacyWalletConnectPlaintextScrub) {
      return false;
    }
    final String? retainedBase =
        _readRetainedLegacyWalletConnectOwnerBaseAddress();
    if (retainedBase != null) {
      return _matchesNormalizedBaseAddress(baseAddress, retainedBase);
    }
    final Object? recordedOwner = sharedPrefsService?.get(
      legacyWalletConnectOwnerWalletPathKey,
    );
    if (recordedOwner is String && recordedOwner.isNotEmpty) {
      final String? activePath = walletPath ?? kWalletPath;
      if (activePath == null || activePath.isEmpty) {
        return false;
      }
      return WalletUtils.isSameWalletPath(activePath, recordedOwner);
    }
    final bool initialized =
        sharedPrefsService?.get(legacyWalletConnectOwnerInitializedKey) == true;
    if (initialized) {
      // Fresh install (no wallet existed when initialized): only allow if
      // legacy plaintext SharedPreferences were explicitly seeded.
      return await _hasLegacyPlaintextWcPrefs();
    }
    return true;
  }

  static Future<bool> _hasLegacyPlaintextWcPrefs() =>
      EncryptedWalletConnectStore.hasLegacyPlaintextSharedPreferences();

  /// Opens the active wallet's encrypted WalletConnect store using
  /// [encryptionKey], registers the unlocked wallet's Zenon accounts, and
  /// starts WalletConnect relay initialization in the background.
  ///
  /// Any WalletConnect setup error is logged and contained so wallet
  /// initialization (including swap sync startup and [kWalletInitCompleted])
  /// can still complete without blocking wallet unlock.
  static Future<void> unlockWeb3WalletForActiveSession(
    List<int> encryptionKey, {
    String? walletBaseAddress,
    String? walletPath,
    bool Function()? isSessionStillValid,
  }) async {
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return;
    }
    if (isSessionStillValid != null && !isSessionStillValid()) {
      return;
    }
    final String? resolvedBaseAddress =
        walletBaseAddress ??
        (kDefaultAddressList.isNotEmpty &&
                kDefaultAddressList.first != null &&
                kDefaultAddressList.first!.isNotEmpty
            ? WalletUtils.baseAddress.toString()
            : null);
    if (resolvedBaseAddress == null || resolvedBaseAddress.isEmpty) {
      return;
    }
    try {
      final bool allowLegacyMigration =
          await shouldAllowLegacyWalletConnectMigration(
            walletPath: walletPath,
            baseAddress: resolvedBaseAddress,
          );
      if (isSessionStillValid != null && !isSessionStillValid()) {
        return;
      }
      final IWeb3WalletService wcService = sl<IWeb3WalletService>();
      await wcService.unlockForWallet(
        walletId: resolvedBaseAddress,
        encryptionKey: encryptionKey,
        allowLegacyPlaintextMigration: allowLegacyMigration,
        isSessionStillValid: isSessionStillValid,
      );
      if (isSessionStillValid != null && !isSessionStillValid()) {
        return;
      }
      if (wcService.activeWalletId != null) {
        wcService.registerAccountsIfNeeded();
      }
    } on WalletSessionCancelledException {
      rethrow;
    } on Object catch (error, stackTrace) {
      Logger('InitUtils').warning(
        'WalletConnect unlock failed; continuing wallet initialization '
        'without blocking unlock',
        error,
        stackTrace,
      );
    }
  }

  static void _setChainId() {
    setChainIdentifier(
      chainIdentifier: sharedPrefsService!.get(
        kChainIdKey,
        defaultValue: kChainIdDefaultValue,
      ),
    );
    NodeUtils.notifyNodeStateChanged();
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
    final Object? storedLimit = sharedPrefsService!.get(
      kAutoEraseNumAttemptsKey,
    );
    final Object? storedEnabled = sharedPrefsService!.get(kAutoEraseEnabledKey);
    kAutoEraseWalletLimit = storedLimit is num
        ? storedLimit.toDouble()
        : kAutoEraseNumAttemptsDefault;
    // Older releases stored only the limit, so a stored limit is also a choice.
    kAutoEraseWalletEnabled = storedEnabled is bool
        ? storedEnabled
        : (storedLimit is num ? storedLimit > 0 : null);
  }

  /// Loads the auto-erase settings without the rest of [initApp].
  @visibleForTesting
  static void setAutoEraseWalletNumAttemptsForTesting() =>
      _setAutoEraseWalletNumAttempts();

  static Future<void> _setAutoLockWalletTimeInterval({
    PlatformCapabilities? capabilities,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final int defaultInterval = caps.isMobile
        ? kMobileAutoLockWalletDefaultIntervalMinutes
        : kAutoLockWalletDefaultIntervalMinutes;
    final Object? rawMinutes = sharedPrefsService!.get(
      kAutoLockWalletMinutesKey,
      defaultValue: defaultInterval,
    );
    final int storedMinutes = rawMinutes is num
        ? rawMinutes.toInt()
        : defaultInterval;
    final Object? rawEnabled = sharedPrefsService!.get(kAutoLockEnabledKey);
    if ((rawEnabled == null || rawEnabled == false) && storedMinutes <= 0) {
      // Downgrade-safety migration for legacy "On close" (`0`) installs (also
      // resumes cleanly if a prior run persisted `kAutoLockEnabledKey = false`
      // before crashing prior to writing the positive fallback interval):
      // persist explicit disabled flag + positive fallback interval so
      // downgrading to v0.2.5 never reads `0` minutes.
      if (rawEnabled != false) {
        await sharedPrefsService!.put(kAutoLockEnabledKey, false);
      }
      await sharedPrefsService!.put(kAutoLockWalletMinutesKey, defaultInterval);
      kAutoLockWalletMinutes = 0;
      return;
    }
    final bool enabled = rawEnabled is bool ? rawEnabled : storedMinutes > 0;
    kAutoLockWalletMinutes = enabled ? storedMinutes : 0;
  }

  /// Exposes auto-lock interval hydration for unit tests.
  @visibleForTesting
  static Future<void> setAutoLockWalletTimeIntervalForTesting({
    PlatformCapabilities? capabilities,
  }) => _setAutoLockWalletTimeInterval(capabilities: capabilities);

  /// Idempotently tears down the active unlocked wallet session: snapshots the
  /// active wallet's addresses/labels, stops [HtlcSwapSyncService], closes the
  /// SQLCipher swap database, clears pending auto-receive hashes, cancels
  /// WebSocket listeners/timers, and optionally closes [kWalletFile].
  static Future<void> teardownWalletSession({
    bool closeWalletFile = true,
    bool preserveAddressesSnapshot = true,
    bool preserveWebSocket = false,
    bool invalidateSessionGeneration = true,
    @visibleForTesting Future<void> Function()? snapshotAddresses,
    Future<void> Function()? stopHtlcSwapSync,
    Future<void> Function()? closeHtlcSwapStorage,
    @visibleForTesting Future<void> Function()? lockWeb3WalletSession,
    @visibleForTesting void Function()? clearAutoReceivePool,
    @visibleForTesting Future<void> Function()? resetWebSocketSession,
    @visibleForTesting Future<void> Function()? closeActiveWalletFile,
  }) async {
    if (invalidateSessionGeneration) {
      invalidateWalletSessionGeneration();
    }
    kWalletInitCompleted = false;

    if (preserveAddressesSnapshot) {
      try {
        await (snapshotAddresses ??
            ZenonAddressUtils.snapshotActiveWalletAddresses)();
      } on Object catch (_) {}
    }

    try {
      if (lockWeb3WalletSession != null) {
        await lockWeb3WalletSession();
      } else if (sl.isRegistered<IWeb3WalletService>()) {
        await sl<IWeb3WalletService>().lockWalletSession();
      }
    } on Object catch (_) {}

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
        await sl<HtlcSwapLocalStorageApi>().close(clearActiveFile: true);
      }
    } on Object catch (_) {}

    try {
      if (clearAutoReceivePool != null) {
        clearAutoReceivePool();
      } else if (sl.isRegistered<AutoReceiveTxWorker>()) {
        final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
        if (!worker.isClosed) {
          worker.clearPool();
        }
      }
    } on Object catch (_) {}

    try {
      if (resetWebSocketSession != null) {
        await resetWebSocketSession();
      } else {
        final bool keepSocketOpen =
            preserveWebSocket ||
            NodeUtils.isWebSocketConnectedToCurrentNode() ||
            NodeUtils.isAutoNodeFailoverInFlight;
        await NodeUtils.resetWebSocketSession(stopClient: !keepSocketOpen);
      }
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
  ///
  /// When unlocking a legacy keystore that does not yet contain a keystore-
  /// wrapped random HTLC database key (`kWalletFile?.htlcDbKey == null`) and
  /// [walletPassword] is supplied, transparently upgrades the SQLCipher swap
  /// database from the legacy `SHA3(password)` key to a fresh random 32-byte
  /// key using the crash-safe 2-phase rekey protocol.
  static Future<void> initWalletAfterDecryption(
    List<int> cipherKey, {
    String? walletPassword,
    List<int>? legacyHiveEncryptionKey,
  }) async {
    final PerfSpan? unlockInitSpan = PerfTrace.startAsyncSpan(
      'unlock_init_wallet',
    );
    final WalletFile? startupWalletFile = kWalletFile;
    final String? startupWalletPath = kWalletPath;
    final int sessionGen = _walletSessionGeneration;

    bool isStartupStillCurrent() =>
        _walletSessionGeneration == sessionGen &&
        identical(kWalletFile, startupWalletFile) &&
        !_isWalletFileClosed(startupWalletFile);

    void throwIfStartupCancelled() {
      if (!isStartupStillCurrent()) {
        throw const WalletSessionCancelledException();
      }
    }

    try {
      final bool canReuseWebSocketBefore =
          NodeUtils.isWebSocketConnectedToCurrentNode();
      final bool hasLoadedAddresses = kDefaultAddressList.any(
        (String? a) => a != null && a.isNotEmpty,
      );
      await teardownWalletSession(
        closeWalletFile: false,
        preserveAddressesSnapshot: hasLoadedAddresses,
        preserveWebSocket: canReuseWebSocketBefore,
        invalidateSessionGeneration: false,
      );
      throwIfStartupCancelled();

      // Open addresses and labels Hive boxes in parallel, then populate
      // addresses/labels/default and emit a single consolidated snapshot.
      await Future.wait<void>(<Future<void>>[
        if (!Hive.isBoxOpen(kAddressesBox))
          Hive.openBox<dynamic>(kAddressesBox).then((_) {}),
        if (!Hive.isBoxOpen(kAddressLabelsBox))
          Hive.openBox<dynamic>(kAddressLabelsBox).then((_) {}),
      ]);
      throwIfStartupCancelled();
      await ZenonAddressUtils.setAddresses(startupWalletFile, snapshot: false);
      throwIfStartupCancelled();
      await ZenonAddressUtils.setAddressLabels(snapshot: false);
      throwIfStartupCancelled();
      await ZenonAddressUtils.setDefaultAddress();
      throwIfStartupCancelled();
      await ZenonAddressUtils.snapshotActiveWalletAddresses();
      throwIfStartupCancelled();

      // Preserve strict security ordering: record legacy HTLC swap and
      // WalletConnect owners BEFORE opening per-wallet stores so another wallet
      // cannot hijack legacy state.
      await Future.wait<void>(<Future<void>>[
        recordLegacyHtlcSwapOwnerIfNeeded(walletPath: startupWalletPath),
        recordLegacyWalletConnectOwnerIfNeeded(walletPath: startupWalletPath),
      ]);
      throwIfStartupCancelled();
      final String walletBaseAddress = WalletUtils.baseAddress.toString();
      final bool allowLegacyMigration =
          await _shouldAllowLegacyHtlcMigrationAsync(
            walletPath: startupWalletPath,
          );
      throwIfStartupCancelled();

      // Overlap network/node startup with local SQLCipher swap DB open,
      // legacy swap migration, and deferred post-unlock box setup.
      final Future<void> networkFuture = () async {
        await ensureSelectedNodeStarted();
        if (!isStartupStillCurrent()) {
          return;
        }
        await initializeWebSocketForActiveWallet();
      }();

      final Future<void> swapStorageFuture = () async {
        if (!isStartupStillCurrent()) {
          return;
        }
        final HtlcSwapLocalStorageApi swapStorage =
            sl<HtlcSwapLocalStorageApi>();
        await swapStorage.open(
          cipherKey,
          walletId: walletBaseAddress,
          allowLegacyMigration: allowLegacyMigration,
          onDatabaseQuarantined: notifySwapDatabaseQuarantined,
        );
        if (!isStartupStillCurrent()) {
          if (kWalletFile == null) {
            try {
              await swapStorage.close(clearActiveFile: true);
            } on Object {
              // Best-effort close of cancelled session DB.
            }
          }
          return;
        }
        if (allowLegacyMigration) {
          await recordLegacyHtlcSwapOwnerIfNeeded(
            walletPath: startupWalletPath,
          );
          if (!isStartupStillCurrent()) {
            return;
          }
        }
        await sl<LegacyHtlcSwapsMigrator>().migrateIfNeeded(
          walletBaseAddress: walletBaseAddress,
          encryptionKey: legacyHiveEncryptionKey ?? cipherKey,
        );
        if (!isStartupStillCurrent()) {
          return;
        }
        if (startupWalletFile != null &&
            startupWalletFile.htlcDbKey == null &&
            walletPassword != null &&
            await File(startupWalletFile.walletPath).exists()) {
          if (!isStartupStillCurrent()) {
            return;
          }
          final List<int> newDbKey = WalletFile.generateRandomHtlcDbKey();
          await swapStorage.beginRekey(
            oldEncryptionKey: cipherKey,
            newEncryptionKey: newDbKey,
          );
          try {
            await startupWalletFile.persistHtlcDbKey(walletPassword, newDbKey);
          } on Object {
            await swapStorage.rollbackRekey(cipherKey);
            rethrow;
          }
          await swapStorage.commitRekey();
        }
      }();

      final Future<void> postUnlockBoxesFuture = () async {
        if (!Hive.isBoxOpen(kFavoriteTokensBox)) {
          await Hive.openBox<dynamic>(kFavoriteTokensBox);
        }
        if (!isStartupStillCurrent()) {
          return;
        }
        await _setWalletVersion();
      }();

      await Future.wait<void>(<Future<void>>[
        networkFuture,
        swapStorageFuture,
        postUnlockBoxesFuture,
      ]);
      throwIfStartupCancelled();

      final List<int> effectiveMasterKey =
          startupWalletFile?.htlcDbKey ?? cipherKey;
      await unlockWeb3WalletForActiveSession(
        effectiveMasterKey,
        walletBaseAddress: walletBaseAddress,
        walletPath: startupWalletPath,
        isSessionStillValid: isStartupStillCurrent,
      );
      throwIfStartupCancelled();

      sl<HtlcSwapSyncService>().start();
      kWalletInitCompleted = true;
    } finally {
      unlockInitSpan?.finish();
    }
  }

  /// Reuses the live WebSocket when already connected to [kCurrentNode],
  /// defers to an active or pending mobile onboarding failover sequence without
  /// launching a competing single-node retry loop, or initializes the
  /// WebSocket client normally.
  @visibleForTesting
  static Future<void> initializeWebSocketForActiveWallet({
    Future<void> Function()? initWebSocketClient,
    Future<void> Function()? reuseConnectedWebSocket,
  }) async {
    if (NodeUtils.isWebSocketConnectedToCurrentNode()) {
      NodeUtils.clearPendingOnboardingFailover();
      await (reuseConnectedWebSocket ??
          NodeUtils.reuseConnectedWebSocketForActiveWallet)();
      return;
    }
    if (NodeUtils.isAutoNodeFailoverInFlight) {
      return;
    }
    final Future<void> Function()? pendingOnboardingFailover =
        NodeUtils.consumePendingOnboardingFailover(forNode: kCurrentNode);
    if (pendingOnboardingFailover != null) {
      unawaited(pendingOnboardingFailover());
      return;
    }
    await (initWebSocketClient ?? NodeUtils.initWebSocketClient)();
  }

  /// Surfaces a visible error notification containing the exact
  /// [quarantinedPath] whenever an unreadable per-wallet P2P swap database is
  /// quarantined, so users know a fresh database was created and where to find
  /// the preserved backup file for active swap preimage recovery.
  static void notifySwapDatabaseQuarantined(String quarantinedPath) {
    if (!sl.isRegistered<NotificationsBloc>()) {
      return;
    }
    unawaited(
      sl<NotificationsBloc>().addNotification(
        WalletNotification(
          title: 'P2P swap history database was quarantined',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details:
              'The previous encrypted P2P swap database could not be opened '
              'and was moved to $quarantinedPath. A fresh swap database was '
              'created. Keep that backup file if you need to recover active '
              'swap preimages.',
          type: NotificationType.error,
        ),
      ),
    );
  }

  static Future<void> _setWalletVersion() =>
      sharedPrefsService!.put(kWalletVersionKey, kWalletVersion);
}
