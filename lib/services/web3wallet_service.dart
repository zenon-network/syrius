import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:reown_core/relay_client/i_relay_client.dart';
import 'package:reown_core/store/generic_store.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:retry/retry.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/notification_type.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/wallet_connect_metadata_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/wallet_connect_dapp_badge.dart';
import 'package:zenon_syrius_wallet_flutter/services/desktop_signing_wallet_kit.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_chain.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/dialogs.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/icons/link_icon.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Desktop WalletConnect v2 service backed by [DesktopSigningWalletKit] and
/// [StickyFallbackSecureStore].
class Web3WalletService extends IWeb3WalletService {
  /// Creates a [Web3WalletService].
  ///
  /// Optional [walletKit], [_chainResolver], [inFlightPairWaitTimeout],
  /// [startupRecoveryNotificationGrace], [osPurgeIoTimeout], [timerFactory],
  /// and [pendingOsPurgeMarkerWriterOverride] overrides exist solely for
  /// deterministic unit testing without a live relay or global service locator.
  Web3WalletService({
    @visibleForTesting ReownWalletKit? walletKit,
    @visibleForTesting this._chainResolver,
    @visibleForTesting Duration? inFlightPairWaitTimeout,
    @visibleForTesting Duration? startupRecoveryNotificationGrace,
    @visibleForTesting Duration? osPurgeIoTimeout,
    @visibleForTesting
    Timer Function(Duration duration, void Function() callback)? timerFactory,
    @visibleForTesting
    Future<bool> Function({
      required bool fullPurge,
      required bool legacyLoginPurge,
      required Set<String> wallets,
      Directory? cacheDirectory,
    })?
    pendingOsPurgeMarkerWriterOverride,
    @visibleForTesting
    Future<bool> Function({
      required Set<String> pendingImportOwners,
      required Set<String> declinedLegacyOwners,
      required Set<String> pausedImportOwners,
      required Map<String, Set<String>> stagedSourceCleanup,
      required Map<String, Set<String>> pendingSourceCleanup,
      Directory? cacheDirectory,
    })?
    pendingLegacyLoginStateWriterOverride,
  }) : _wcClient = walletKit,
       _inFlightPairWaitTimeout =
           inFlightPairWaitTimeout ?? _defaultInFlightPairWaitTimeout,
       _startupRecoveryNotificationGrace =
           startupRecoveryNotificationGrace ??
           _defaultStartupRecoveryNotificationGrace,
       _osPurgeIoTimeout = osPurgeIoTimeout ?? _defaultOsPurgeIoTimeout,
       // ignore: prefer_initializing_formals, public test-only parameter name.
       _timerFactory = timerFactory,
       // ignore: prefer_initializing_formals, public test-only parameter name.
       _pendingOsPurgeMarkerWriterOverride =
           pendingOsPurgeMarkerWriterOverride,
       // ignore: prefer_initializing_formals, public test-only parameter name.
       _pendingLegacyLoginStateWriterOverride =
           pendingLegacyLoginStateWriterOverride;

  static const Duration _defaultInFlightPairWaitTimeout = Duration(seconds: 5);
  static const Duration _defaultStartupRecoveryNotificationGrace = Duration(
    seconds: 2,
  );
  static const Duration _defaultOsPurgeIoTimeout = Duration(seconds: 5);

  static const List<String> _supportedNoMMethods = <String>[
    'znn_sign',
    'znn_info',
    'znn_send',
  ];
  static const List<String> _supportedNoMEvents = <String>[
    'chainIdChange',
    'addressChange',
  ];

  static const int _maxCompletedRequestIds = 512;
  static const int _maxTrackedPairingEpochs = 256;
  static const int _maxPersistedPendingRelayUnsubscriptions = 512;

  /// Storage key persisted in `core.storage` when [disconnectEverything] is
  /// invoked before initialization completes (or while offline), ensuring a
  /// wallet reset survives an immediate process exit.
  @visibleForTesting
  static const String pendingResetStorageKey = 'syrius_pending_wc_reset';

  /// Storage key persisted in `core.storage` for deferred relay unsubscription
  /// topics so they survive a cold restart after a budget-exhausted or offline
  /// reset, kept separate from [pendingResetStorageKey] so pending relay
  /// cleanup never blocks pairing or triggers a destructive reset.
  @visibleForTesting
  static const String pendingRelayUnsubscriptionsStorageKey =
      'syrius_pending_wc_relay_unsubscribes';

  final Logger _logger = Logger('WalletConnectService');
  final IChain Function(String chainId)? _chainResolver;
  final Duration _inFlightPairWaitTimeout;
  final Duration _startupRecoveryNotificationGrace;
  final Duration _osPurgeIoTimeout;
  final Timer Function(Duration duration, void Function() callback)?
  _timerFactory;
  final Future<bool> Function({
    required bool fullPurge,
    required bool legacyLoginPurge,
    required Set<String> wallets,
    Directory? cacheDirectory,
  })?
  _pendingOsPurgeMarkerWriterOverride;
  final Future<bool> Function({
    required Set<String> pendingImportOwners,
    required Set<String> declinedLegacyOwners,
    required Set<String> pausedImportOwners,
    required Map<String, Set<String>> stagedSourceCleanup,
    required Map<String, Set<String>> pendingSourceCleanup,
    Directory? cacheDirectory,
  })?
  _pendingLegacyLoginStateWriterOverride;
  Future<bool> Function({required bool reloadPrefs})?
  _pendingResetLegacyScrubberOverride;

  Timer _createTimer(Duration duration, void Function() callback) =>
      (_timerFactory ?? Timer.new)(duration, callback);

  ReownWalletKit? _wcClient;
  Future<void>? _initFuture;
  Future<void>? _pendingResetMarkerPersist;
  Future<void>? _resetInFlight;
  Future<void>? _pendingRecoveryRelayDisconnect;
  Future<void>? _pendingRecoveryRelayReconnect;
  Future<void> _markerOpQueue = Future<void>.value();
  Future<void> _relayUnsubPersistQueue = Future<void>.value();
  int _activeResetDepth = 0;
  int _resetRequestEpoch = 0;
  int _resetGeneration = 0;
  int _pairingCreateCounter = 0;
  int _topicSubscriptionEpochCounter = 0;
  int _recoveryReconnectToken = 0;
  bool _isInitialized = false;
  bool _isDisposed = false;
  bool _listenersSubscribed = false;
  bool _pendingDisconnectEverything = false;
  bool _hasUnresolvedReset = false;
  bool _hasUnresolvedFullReset = false;
  bool _hasUnconfirmedResetMarkerWrite = false;
  bool _hasUnconfirmedResetMarkerClear = false;
  bool _hasUnconfirmedTombstoneOnlyMarkerClear = false;
  bool _hasLoadedPersistedRelayUnsubscriptions = false;
  bool _hasUnconfirmedRelayUnsubPersist = false;
  bool _needsRelayReconnectAfterRecovery = false;
  bool _needsKeyChainPersist = false;
  bool _needsExpirerPersist = false;
  bool _isReconcilingRelayUnsubscriptions = false;
  bool _reconcileRelayUnsubscriptionsAgain = false;
  final Set<Completer<void>> _resetWaiters = <Completer<void>>{};

  /// Monotonic counter incremented whenever a full wallet reset begins.
  @visibleForTesting
  int get resetGeneration => _resetGeneration;

  /// Topics whose relay unsubscription was skipped or deferred (for example,
  /// after exhausting the shared reset timeout budget) and will be reconciled
  /// on the next relay connect unless replaced by a newer subscription epoch.
  @visibleForTesting
  Set<String> get pendingRelayUnsubscriptionTopics =>
      Set<String>.unmodifiable(_pendingRelayUnsubscriptions.keys);

  bool get _isResetting => _activeResetDepth > 0;
  bool get _hasActiveOrPendingReset =>
      _isResetting ||
      _hasUnresolvedReset ||
      (_hasUnconfirmedResetMarkerClear &&
          !_hasUnconfirmedTombstoneOnlyMarkerClear) ||
      _pendingDisconnectEverything ||
      _hasBlockingPendingResetMarker;

  final Set<Future<void>> _inFlightPairCalls = <Future<void>>{};
  final Set<Future<void>> _timedOutInFlightPairCalls = <Future<void>>{};
  final Map<String, int> _inFlightPairTopics = <String, int>{};
  final Set<Set<String>> _inFlightPairSweptTopics = <Set<String>>{};
  final Map<String, int> _activePairingSweepTopics = <String, int>{};
  final Map<String, int> _pairingDeactivationEpoch = <String, int>{};
  int _allPairingsDeactivationEpoch = 0;
  final Map<String, Set<Future<void>>> _inFlightStaleCleanupDisconnects =
      <String, Set<Future<void>>>{};
  final Map<String, int> _pairingCreateEpoch = <String, int>{};
  final Map<String, int> _topicSubscriptionEpoch = <String, int>{};
  final Map<String, int> _pendingRelayUnsubscriptions = <String, int>{};
  final Map<String, String> _persistedRelayUnsubscriptionIds =
      <String, String>{};
  final Set<String> _removedPendingRelayUnsubTopics = <String>{};
  final Map<String, int> _inFlightUnsubscribeTopics = <String, int>{};
  final Set<String> _provisionalPairingTopics = <String>{};
  final Map<String, Set<Future<void>>> _inFlightReconcileUnsubscribes =
      <String, Set<Future<void>>>{};
  final Set<Future<void>> _inFlightApproveCalls = <Future<void>>{};
  final Set<Future<void>> _timedOutInFlightApproveCalls = <Future<void>>{};
  final Set<Future<void>> _inFlightDisconnectCalls = <Future<void>>{};
  final Map<String, Set<Future<Object?>>> _pendingTimedOutTopicOps =
      <String, Set<Future<Object?>>>{};

  final Map<String, String> _pendingSessionCleanups = <String, String>{};
  final Set<String> _abortedApprovalSessionCleanupTopics = <String>{};

  /// Session topics whose aborted-approval cleanup is still pending.
  @visibleForTesting
  Set<String> get pendingAbortedApprovalCleanupTopics =>
      Set<String>.unmodifiable(_abortedApprovalSessionCleanupTopics);
  Future<bool>? _abortedApprovalCleanupInFlight;
  final Map<String, String> _pendingTransientSessionKeyDeletions =
      <String, String>{};
  final Map<String, String> _pendingRollbackMarkerSessions = <String, String>{};
  final Set<String> _pendingPairingCleanups = <String>{};
  final Set<String> _pendingTransientPairingKeyDeletions = <String>{};
  final Set<String> _pendingRollbackMarkerPairings = <String>{};
  final Map<String, Map<String, String>> _activeUnconfirmedDeactivations =
      <String, Map<String, String>>{};
  final List<Map<String, Map<String, String>>>
  _stagingUnconfirmedDeactivations = <Map<String, Map<String, String>>>[];
  final Map<String, int> _activeSessionStagingCounts = <String, int>{};
  final Map<String, int> _activePairingStagingCounts = <String, int>{};
  final Map<String, String?> _sessionStagingBaselines = <String, String?>{};
  final Map<String, String> _sessionStagingRollbackBaselines =
      <String, String>{};
  final Set<String> _sessionStagingCommitted = <String>{};
  final Set<String> _pairingStagingAdded = <String>{};
  final Set<String> _pairingStagingRollbackBaselines = <String>{};
  final Set<String> _pairingStagingCommitted = <String>{};
  final Map<String, String> _knownSessionPublicKeys = <String, String>{};
  final Map<String, String> _knownSessionPairingTopics = <String, String>{};
  static const int _maxKnownSessionMetadataEntries = 512;
  final Set<String> _topicsNeedingSessionStorePersist = <String>{};
  final Set<String> _topicsNeedingPairingStorePersist = <String>{};

  final Set<int> _approvedProposalIds = <int>{};
  final Set<int> _proposalIdsInFlight = <int>{};
  final Map<int, String> _proposalPairingTopicsInFlight = <int, String>{};
  final Set<int> _inFlightRequestIds = <int>{};
  final Set<int> _completedRequestIds = <int>{};
  final Map<int, JsonRpcResponse<dynamic>> _pendingUnsentResponses =
      <int, JsonRpcResponse<dynamic>>{};
  final Set<String> _stalePendingTopics = <String>{};
  final Set<String> _registeredAccounts = <String>{};

  @override
  ValueNotifier<List<PairingInfo>> pairings = ValueNotifier<List<PairingInfo>>(
    <PairingInfo>[],
  );

  @override
  ValueNotifier<List<SessionData>> sessions = ValueNotifier<List<SessionData>>(
    <SessionData>[],
  );

  final ValueNotifier<bool> _isUsingInsecureFallbackStorage =
      ValueNotifier<bool>(false);
  final ValueNotifier<bool> _hasPendingKeychainKeyDeletion =
      ValueNotifier<bool>(false);
  final ValueNotifier<bool> _hasPausedLegacyKeychainImport =
      ValueNotifier<bool>(false);
  final Mutex _walletSessionMutex = Mutex();
  final Mutex _pendingOsPurgeMarkerMutex = Mutex();
  StickyFallbackSecureStore? _attachedSecureStore;
  EncryptedWalletConnectStore? _activeEncryptedStore;
  EncryptedWalletConnectStore? _rekeyingStore;
  Completer<void>? _activeRekeyDone;
  String? _activeWalletId;
  String? _unavailableStoreWalletId;
  Directory? _activeCacheDirectory;
  FlutterSecureStorage? _activeOsStorageOverride;
  int _walletSessionEpoch = 0;
  bool _hasPendingOsKeychainPurges = false;
  bool _pendingFullOsPurge = false;
  bool _pendingLegacyLoginOsPurge = false;
  final Set<String> _pendingWalletOsPurges = <String>{};
  int _pendingFullOsPurgeEpoch = 0;
  int _pendingLegacyLoginOsPurgeEpoch = 0;
  final Map<String, int> _pendingWalletOsPurgeEpochs = <String, int>{};
  int _pendingOsPurgeEpochCounter = 0;
  bool _hasPendingLegacyPlaintextCleanupOnReset = false;
  Future<void>? _startupSecureStorageRecoveryInFlight;
  Future<void>? _legacyLoginKeychainMigrationInFlight;
  Future<void>? _pendingOsPurgeDrainInFlight;
  Future<void>? _inFlightFullOsPurgeOp;
  Future<void>? _inFlightLegacyLoginOsPurgeOp;
  final Map<String, Future<void>> _inFlightWalletOsPurgeOps =
      <String, Future<void>>{};
  final Mutex _pendingLegacyLoginOwnersMutex = Mutex();
  Timer? _startupRecoveryGraceTimer;
  bool _hasNotifiedFallbackWarning = false;
  bool _suppressFallbackWarningNotification = false;
  bool _hasAttemptedStartupSecureStorageRecovery = false;

  static const PairingMetadata _defaultPairingMetadata = PairingMetadata(
    name: 's y r i u s',
    description: 'A wallet for interacting with Zenon Network',
    url: 'https://zenon.network',
    icons: <String>[
      'https://raw.githubusercontent.com/zenon-network/syrius/master/macos/Runner/Assets.xcassets/AppIcon.appiconset/Icon-MacOS-512x512%402x.png',
    ],
  );

  /// In-flight background startup OS keychain recovery task, if any.
  @visibleForTesting
  Future<void>? get startupSecureStorageRecoveryInFlight =>
      _startupSecureStorageRecoveryInFlight;

  /// Whether the startup OS keychain recovery notification grace timer is
  /// currently active for the current wallet session.
  @visibleForTesting
  bool get isStartupRecoveryGraceTimerActive =>
      _startupRecoveryGraceTimer?.isActive ?? false;

  /// In-flight one-time unsigned macOS legacy login-Keychain transport key
  /// migration task, if any.
  @visibleForTesting
  Future<void>? get legacyLoginKeychainMigrationInFlight =>
      _legacyLoginKeychainMigrationInFlight;

  /// In-flight background OS keychain purge drain scheduled after wallet
  /// unlock, if any.
  @visibleForTesting
  Future<void>? get pendingOsPurgeDrainInFlight => _pendingOsPurgeDrainInFlight;

  /// Currently active per-wallet [EncryptedWalletConnectStore], or `null` when
  /// locked or initialized via unencrypted legacy test wiring.
  @visibleForTesting
  EncryptedWalletConnectStore? get activeEncryptedStore =>
      _activeEncryptedStore;

  @override
  String? get activeWalletId => _activeWalletId;

  @override
  String? get unavailableStoreWalletId =>
      _isDisposed ? null : _unavailableStoreWalletId;

  @override
  ValueListenable<bool> get isUsingInsecureFallbackStorage =>
      _isUsingInsecureFallbackStorage;

  @override
  ValueListenable<bool> get hasPendingKeychainKeyDeletion =>
      _hasPendingKeychainKeyDeletion;

  @override
  ValueListenable<bool> get hasPausedLegacyKeychainImport =>
      _hasPausedLegacyKeychainImport;

  /// Returns `true` when [marker] is a non-`fullReset` partial cleanup marker
  /// created in this process whose every entry is still tracked in memory (in
  /// either `_pending*Cleanups` or `_pendingTransient*KeyDeletions`). Such
  /// markers must not wedge normal disconnect/pairing admission or cause a
  /// disconnect call to self-interrupt, while still protecting crash recovery
  /// across cold restarts (where in-memory sets are empty).
  bool _isInProcessOwnedPartialResetMarker(_PendingResetState marker) {
    if (marker.fullReset) {
      return false;
    }
    if (marker.pendingSessions.isEmpty &&
        marker.pendingPairings.isEmpty &&
        marker.unconfirmedDeactivations.isEmpty) {
      return _hasUnconfirmedTombstoneOnlyMarkerClear;
    }
    final bool hasUnownedSession = marker.pendingSessions.entries.any(
      (MapEntry<String, String> entry) =>
          _pendingSessionCleanups[entry.key] != entry.value &&
          _pendingTransientSessionKeyDeletions[entry.key] != entry.value &&
          _pendingRollbackMarkerSessions[entry.key] != entry.value,
    );
    if (hasUnownedSession) {
      return false;
    }
    final bool hasUnownedPairing = marker.pendingPairings.any(
      (String topic) =>
          !_pendingPairingCleanups.contains(topic) &&
          !_pendingTransientPairingKeyDeletions.contains(topic) &&
          !_pendingRollbackMarkerPairings.contains(topic),
    );
    if (hasUnownedPairing) {
      return false;
    }
    for (final MapEntry<String, Map<String, String>> entry
        in marker.unconfirmedDeactivations.entries) {
      final String pairingTopic = entry.key;
      final bool ownsPairing =
          _pendingPairingCleanups.contains(pairingTopic) ||
          _pendingTransientPairingKeyDeletions.contains(pairingTopic) ||
          _pendingRollbackMarkerPairings.contains(pairingTopic);
      if (!ownsPairing) {
        return false;
      }
      final bool hasUnownedCascadedSession = entry.value.entries.any(
        (MapEntry<String, String> s) =>
            _pendingSessionCleanups[s.key] != s.value &&
            _pendingTransientSessionKeyDeletions[s.key] != s.value &&
            _pendingRollbackMarkerSessions[s.key] != s.value,
      );
      if (hasUnownedCascadedSession) {
        return false;
      }
    }
    return true;
  }

  /// Returns `true` only when [marker] contains exclusively tombstone-only
  /// transient key deletions or rollback-only marker entries (no `fullReset`
  /// and no unfinished full local purges in `_pendingSessionCleanups` /
  /// `_pendingPairingCleanups`), so `_flushPendingTransientKeyDeletions` can
  /// safely flush/clear it before OS Keychain recovery cutover.
  bool _isTombstoneOnlyPendingResetMarker(_PendingResetState marker) {
    if (marker.fullReset) {
      return false;
    }
    if (marker.pendingSessions.isEmpty &&
        marker.pendingPairings.isEmpty &&
        marker.unconfirmedDeactivations.isEmpty) {
      return _hasUnconfirmedTombstoneOnlyMarkerClear;
    }
    final bool hasNonTombstoneSession = marker.pendingSessions.entries.any(
      (MapEntry<String, String> entry) =>
          _pendingSessionCleanups.containsKey(entry.key) ||
          (_pendingTransientSessionKeyDeletions[entry.key] != entry.value &&
              _pendingRollbackMarkerSessions[entry.key] != entry.value),
    );
    if (hasNonTombstoneSession) {
      return false;
    }
    final bool hasNonTombstonePairing = marker.pendingPairings.any(
      (String topic) =>
          _pendingPairingCleanups.contains(topic) ||
          (!_pendingTransientPairingKeyDeletions.contains(topic) &&
              !_pendingRollbackMarkerPairings.contains(topic)),
    );
    if (hasNonTombstonePairing) {
      return false;
    }
    for (final MapEntry<String, Map<String, String>> entry
        in marker.unconfirmedDeactivations.entries) {
      final String pairingTopic = entry.key;
      if (_pendingPairingCleanups.contains(pairingTopic) ||
          (!_pendingTransientPairingKeyDeletions.contains(pairingTopic) &&
              !_pendingRollbackMarkerPairings.contains(pairingTopic))) {
        return false;
      }
      final bool hasNonTombstoneCascadedSession = entry.value.entries.any(
        (MapEntry<String, String> s) =>
            _pendingSessionCleanups.containsKey(s.key) ||
            (_pendingTransientSessionKeyDeletions[s.key] != s.value &&
                _pendingRollbackMarkerSessions[s.key] != s.value),
      );
      if (hasNonTombstoneCascadedSession) {
        return false;
      }
    }
    return true;
  }

  bool get _hasBlockingPendingResetMarker {
    if (!_hasPendingResetMarker()) {
      return false;
    }
    return !_isInProcessOwnedPartialResetMarker(_readPendingResetMarker());
  }

  bool get _hasBlockingResetForSecureStorageRecovery {
    if (_hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _abortedApprovalSessionCleanupTopics.isNotEmpty) {
      return true;
    }
    if (!_hasPendingResetMarker()) {
      return false;
    }
    return !_isTombstoneOnlyPendingResetMarker(_readPendingResetMarker());
  }

  bool get _hasPendingTombstoneDeletions =>
      _pendingTransientSessionKeyDeletions.isNotEmpty ||
      _pendingTransientPairingKeyDeletions.isNotEmpty;

  bool get _hasPendingTransientKeyDeletions =>
      _hasPendingTombstoneDeletions ||
      _pendingRollbackMarkerSessions.isNotEmpty ||
      _pendingRollbackMarkerPairings.isNotEmpty ||
      _hasUnconfirmedTombstoneOnlyMarkerClear;

  bool _isTrackedOnlyByUnconfirmedDeactivations({
    required Map<String, Map<String, String>> unconfirmedDeactivations,
    String? sessionTopic,
    String? pairingTopic,
  }) {
    if (unconfirmedDeactivations.isEmpty) {
      return false;
    }
    if (pairingTopic != null) {
      return unconfirmedDeactivations.containsKey(pairingTopic);
    }
    if (sessionTopic != null) {
      return unconfirmedDeactivations.values.any(
        (Map<String, String> sessions) => sessions.containsKey(sessionTopic),
      );
    }
    return false;
  }

  bool _hasStagedUnconfirmedDeactivationForPairing(String pairingTopic) =>
      _stagingUnconfirmedDeactivations.any(
        (Map<String, Map<String, String>> entry) =>
            entry.containsKey(pairingTopic),
      );

  Map<String, Map<String, String>> _collectUnconfirmedDeactivationsWithStaging(
    Map<String, Map<String, String>> base,
  ) {
    if (_stagingUnconfirmedDeactivations.isEmpty) {
      return base;
    }
    final Map<String, Map<String, String>> combined =
        <String, Map<String, String>>{
          for (final MapEntry<String, Map<String, String>> entry
              in base.entries)
            entry.key: Map<String, String>.from(entry.value),
        };
    for (final Map<String, Map<String, String>> staged
        in _stagingUnconfirmedDeactivations) {
      for (final MapEntry<String, Map<String, String>> entry
          in staged.entries) {
        combined
            .putIfAbsent(entry.key, () => <String, String>{})
            .addAll(entry.value);
      }
    }
    return combined;
  }

  Future<({Map<String, String?> priorSessions, Set<String> addedPairings})>
  _stagePartialPendingCleanups({
    Map<String, String> sessions = const <String, String>{},
    Set<String> pairings = const <String>{},
    Map<String, Map<String, String>> unconfirmedDeactivations =
        const <String, Map<String, String>>{},
  }) async {
    final Map<String, String> allStagedSessions = <String, String>{
      for (final MapEntry<String, String> entry in sessions.entries)
        if (entry.key.isNotEmpty) entry.key: entry.value,
      for (final Map<String, String> cascaded
          in unconfirmedDeactivations.values)
        for (final MapEntry<String, String> entry in cascaded.entries)
          if (entry.key.isNotEmpty) entry.key: entry.value,
    };
    final Set<String> allStagedPairings = <String>{
      for (final String topic in pairings)
        if (topic.isNotEmpty) topic,
      for (final String topic in unconfirmedDeactivations.keys)
        if (topic.isNotEmpty) topic,
    };

    final Map<String, String?> priorSessions = <String, String?>{};
    for (final MapEntry<String, String> entry in allStagedSessions.entries) {
      final int prevCount = _activeSessionStagingCounts[entry.key] ?? 0;
      _activeSessionStagingCounts[entry.key] = prevCount + 1;
      final String? existingTransient =
          _pendingTransientSessionKeyDeletions[entry.key];
      final String? existingRollback = _pendingRollbackMarkerSessions.remove(
        entry.key,
      );
      if (prevCount == 0 || existingRollback != null) {
        _sessionStagingCommitted.remove(entry.key);
        _sessionStagingBaselines[entry.key] = existingTransient;
        if (existingRollback != null) {
          _sessionStagingRollbackBaselines[entry.key] = existingRollback;
        } else {
          _sessionStagingRollbackBaselines.remove(entry.key);
        }
      }
      final String resolvedValue = entry.value.isNotEmpty
          ? entry.value
          : (existingTransient != null && existingTransient.isNotEmpty)
          ? existingTransient
          : (existingRollback ?? '');
      if (existingTransient == null) {
        priorSessions[entry.key] = null;
      } else if (existingTransient != resolvedValue) {
        priorSessions[entry.key] = existingTransient;
      }
      _pendingTransientSessionKeyDeletions[entry.key] = resolvedValue;
    }

    final Set<String> addedPairings = <String>{};
    for (final String topic in allStagedPairings) {
      final int prevCount = _activePairingStagingCounts[topic] ?? 0;
      _activePairingStagingCounts[topic] = prevCount + 1;
      final bool added = _pendingTransientPairingKeyDeletions.add(topic);
      final bool removedRollback = _pendingRollbackMarkerPairings.remove(topic);
      if (prevCount == 0 || removedRollback) {
        _pairingStagingCommitted.remove(topic);
        if (added) {
          _pairingStagingAdded.add(topic);
        } else {
          _pairingStagingAdded.remove(topic);
        }
        if (removedRollback) {
          _pairingStagingRollbackBaselines.add(topic);
        } else {
          _pairingStagingRollbackBaselines.remove(topic);
        }
      }
      if (added) {
        addedPairings.add(topic);
      }
    }

    final Map<String, Map<String, String>>? stagedUnconfirmedEntry =
        unconfirmedDeactivations.isEmpty
        ? null
        : <String, Map<String, String>>{
            for (final MapEntry<String, Map<String, String>> entry
                in unconfirmedDeactivations.entries)
              if (entry.key.isNotEmpty)
                entry.key: Map<String, String>.from(entry.value),
          };
    if (stagedUnconfirmedEntry != null && stagedUnconfirmedEntry.isNotEmpty) {
      _stagingUnconfirmedDeactivations.add(stagedUnconfirmedEntry);
    }

    bool decrementedCounts = false;
    void decrementStagingCounts({required bool clearCohortBaselines}) {
      if (decrementedCounts) {
        return;
      }
      decrementedCounts = true;
      if (stagedUnconfirmedEntry != null) {
        _stagingUnconfirmedDeactivations.remove(stagedUnconfirmedEntry);
      }
      for (final String topic in allStagedSessions.keys) {
        final int remaining = (_activeSessionStagingCounts[topic] ?? 1) - 1;
        if (remaining <= 0) {
          _activeSessionStagingCounts.remove(topic);
          if (clearCohortBaselines) {
            _sessionStagingBaselines.remove(topic);
            _sessionStagingRollbackBaselines.remove(topic);
            _sessionStagingCommitted.remove(topic);
          }
        } else {
          _activeSessionStagingCounts[topic] = remaining;
        }
      }
      for (final String topic in allStagedPairings) {
        final int remaining = (_activePairingStagingCounts[topic] ?? 1) - 1;
        if (remaining <= 0) {
          _activePairingStagingCounts.remove(topic);
          if (clearCohortBaselines) {
            _pairingStagingAdded.remove(topic);
            _pairingStagingRollbackBaselines.remove(topic);
            _pairingStagingCommitted.remove(topic);
          }
        } else {
          _activePairingStagingCounts[topic] = remaining;
        }
      }
    }

    try {
      await _synchronizedMarkerOp<void>(() async {
        if (_isDisposed || _wcClient == null) {
          throw StateError('WalletConnect client not initialized');
        }
        final _PendingResetState existingMarker = _readPendingResetMarker();
        final Map<String, Map<String, String>> mergedUnconfirmed =
            <String, Map<String, String>>{
              for (final MapEntry<String, Map<String, String>> entry
                  in existingMarker.unconfirmedDeactivations.entries)
                entry.key: Map<String, String>.from(entry.value),
              for (final MapEntry<String, Map<String, String>> entry
                  in _activeUnconfirmedDeactivations.entries)
                entry.key: Map<String, String>.from(entry.value),
              for (final MapEntry<String, Map<String, String>> entry
                  in unconfirmedDeactivations.entries)
                if (entry.key.isNotEmpty)
                  entry.key: Map<String, String>.from(entry.value),
            };
        // Include overlapping in-flight unconfirmed deactivations when
        // excluding unconfirmed targets from confirmed pendingPairings and
        // pendingSessions, without prematurely persisting another call's
        // uncommitted unconfirmed deactivation to disk.
        final Map<String, Map<String, String>> knownUnconfirmed =
            _collectUnconfirmedDeactivationsWithStaging(mergedUnconfirmed);
        // Ensure this call's own targets are present in the in-memory transient
        // maps even if an overlapping concurrent staging call failed and rolled
        // back before this queued marker write ran.
        for (final MapEntry<String, String> entry
            in allStagedSessions.entries) {
          final String current =
              _pendingTransientSessionKeyDeletions[entry.key] ?? '';
          final String resolved = entry.value.isNotEmpty
              ? entry.value
              : current;
          _pendingTransientSessionKeyDeletions[entry.key] = resolved;
        }
        _pendingTransientPairingKeyDeletions.addAll(allStagedPairings);

        final Map<String, String> mergedSessions = <String, String>{
          ...existingMarker.pendingSessions,
          for (final MapEntry<String, String> entry
              in _pendingRollbackMarkerSessions.entries)
            if (existingMarker.pendingSessions.containsKey(entry.key) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  sessionTopic: entry.key,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              entry.key: entry.value,
          ..._pendingSessionCleanups,
        };
        for (final MapEntry<String, String> entry
            in _pendingTransientSessionKeyDeletions.entries.toList()) {
          final bool explicitConfirmedSession = sessions.containsKey(entry.key);
          final bool alreadyConfirmedOnDisk = existingMarker.pendingSessions
              .containsKey(entry.key);
          if (!explicitConfirmedSession &&
              !alreadyConfirmedOnDisk &&
              !_pendingSessionCleanups.containsKey(entry.key) &&
              _isTrackedOnlyByUnconfirmedDeactivations(
                sessionTopic: entry.key,
                unconfirmedDeactivations: knownUnconfirmed,
              )) {
            continue;
          }
          final String existingVal = mergedSessions[entry.key] ?? '';
          final String finalVal = entry.value.isNotEmpty
              ? entry.value
              : existingVal;
          mergedSessions[entry.key] = finalVal;
          if (finalVal.isNotEmpty && entry.value.isEmpty) {
            _pendingTransientSessionKeyDeletions[entry.key] = finalVal;
          }
        }
        for (final MapEntry<String, String> entry in sessions.entries) {
          if (entry.key.isEmpty) {
            continue;
          }
          final String existingVal = mergedSessions[entry.key] ?? '';
          final String finalVal = entry.value.isNotEmpty
              ? entry.value
              : existingVal;
          mergedSessions[entry.key] = finalVal;
          if (finalVal.isNotEmpty &&
              (_pendingTransientSessionKeyDeletions[entry.key] ?? '').isEmpty) {
            _pendingTransientSessionKeyDeletions[entry.key] = finalVal;
          }
        }

        final Set<String> mergedPairings = <String>{
          ...existingMarker.pendingPairings,
          for (final String topic in _pendingRollbackMarkerPairings)
            if (existingMarker.pendingPairings.contains(topic) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  pairingTopic: topic,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              topic,
          ..._pendingPairingCleanups,
          for (final String topic in _pendingTransientPairingKeyDeletions)
            if (pairings.contains(topic) ||
                existingMarker.pendingPairings.contains(topic) ||
                _pendingPairingCleanups.contains(topic) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  pairingTopic: topic,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              topic,
          for (final String topic in pairings)
            if (topic.isNotEmpty) topic,
        };
        await _persistPendingResetMarkerLocked(
          fullReset: existingMarker.fullReset,
          pendingSessions: mergedSessions,
          pendingPairings: mergedPairings,
          unconfirmedDeactivations: mergedUnconfirmed,
        );
        // Only record _activeUnconfirmedDeactivations after the marker write
        // commits so an overlapping marker op cannot persist a failing call's
        // unconfirmed entry before this write settles.
        for (final MapEntry<String, Map<String, String>> entry
            in unconfirmedDeactivations.entries) {
          if (entry.key.isNotEmpty) {
            _activeUnconfirmedDeactivations[entry.key] =
                Map<String, String>.from(entry.value);
          }
        }
        _sessionStagingCommitted.addAll(allStagedSessions.keys);
        _pairingStagingCommitted.addAll(allStagedPairings);
      });
      return (priorSessions: priorSessions, addedPairings: addedPairings);
    } on Object {
      decrementStagingCounts(clearCohortBaselines: false);
      final _PendingResetState persistedMarker = _readPendingResetMarker();
      for (final String topic in allStagedSessions.keys) {
        if ((_activeSessionStagingCounts[topic] ?? 0) > 0) {
          continue;
        }
        final bool committedByAnyCall = _sessionStagingCommitted.remove(topic);
        final bool hasBaseline = _sessionStagingBaselines.containsKey(topic);
        final String? baseline = _sessionStagingBaselines.remove(topic);
        final String? rollbackBaseline = _sessionStagingRollbackBaselines
            .remove(topic);
        if (committedByAnyCall) {
          continue;
        }
        final bool wasRollback = rollbackBaseline != null;
        if (!wasRollback &&
            persistedMarker.pendingSessions.containsKey(topic)) {
          continue;
        }
        if (hasBaseline) {
          if (baseline == null) {
            _pendingTransientSessionKeyDeletions.remove(topic);
          } else {
            _pendingTransientSessionKeyDeletions[topic] = baseline;
          }
        }
        if (wasRollback &&
            !_pendingTransientSessionKeyDeletions.containsKey(topic)) {
          _pendingRollbackMarkerSessions[topic] = rollbackBaseline;
        }
      }
      for (final String topic in allStagedPairings) {
        if ((_activePairingStagingCounts[topic] ?? 0) > 0) {
          continue;
        }
        final bool committedByAnyCall = _pairingStagingCommitted.remove(topic);
        final bool wasAdded = _pairingStagingAdded.remove(topic);
        final bool wasRollback = _pairingStagingRollbackBaselines.remove(topic);
        if (committedByAnyCall) {
          continue;
        }
        if (wasAdded &&
            (wasRollback || !persistedMarker.pendingPairings.contains(topic))) {
          _pendingTransientPairingKeyDeletions.remove(topic);
        }
        if (wasRollback &&
            !_pendingTransientPairingKeyDeletions.contains(topic)) {
          _pendingRollbackMarkerPairings.add(topic);
        }
      }
      rethrow;
    } finally {
      decrementStagingCounts(clearCohortBaselines: true);
    }
  }

  Future<bool> _reconcilePartialPendingCleanups({
    Map<String, String> confirmedSessions = const <String, String>{},
    Set<String> confirmedPairings = const <String>{},
    Map<String, String> rolledBackSessions = const <String, String>{},
    Set<String> rolledBackPairings = const <String>{},
    Set<String> retiredUnconfirmedDeactivations = const <String>{},
    bool allowClearMarker = true,
  }) async {
    if (_isDisposed || _wcClient == null) {
      return false;
    }
    final int capturedSessionEpoch = _walletSessionEpoch;
    final int capturedResetGeneration = _resetGeneration;
    bool synced = true;
    try {
      await _synchronizedMarkerOp<void>(() async {
        if (_isDisposed ||
            _wcClient == null ||
            _walletSessionEpoch != capturedSessionEpoch ||
            _resetGeneration != capturedResetGeneration) {
          synced = false;
          return;
        }
        if (_isResetting ||
            _hasUnresolvedReset ||
            _pendingDisconnectEverything ||
            _resetInFlight != null) {
          synced = false;
          return;
        }
        final bool hasMarker =
            _hasPendingResetMarker() || _hasUnconfirmedTombstoneOnlyMarkerClear;
        final _PendingResetState existingMarker = _readPendingResetMarker();

        final Map<String, String> projectedTransientSessions =
            Map<String, String>.from(_pendingTransientSessionKeyDeletions);
        for (final MapEntry<String, String> entry
            in confirmedSessions.entries) {
          if (projectedTransientSessions[entry.key] == entry.value) {
            projectedTransientSessions.remove(entry.key);
          }
        }
        final Set<String> projectedTransientPairings = Set<String>.from(
          _pendingTransientPairingKeyDeletions,
        )..removeAll(confirmedPairings);

        final Map<String, String> projectedRollbackSessions =
            Map<String, String>.from(_pendingRollbackMarkerSessions);
        for (final MapEntry<String, String> entry
            in rolledBackSessions.entries) {
          if (projectedRollbackSessions[entry.key] == entry.value) {
            projectedRollbackSessions.remove(entry.key);
          }
        }
        final Set<String> projectedRollbackPairings = Set<String>.from(
          _pendingRollbackMarkerPairings,
        )..removeAll(rolledBackPairings);

        bool isRetiredSession(String topic, String value) =>
            (confirmedSessions.containsKey(topic) &&
                confirmedSessions[topic] == value) ||
            (rolledBackSessions.containsKey(topic) &&
                rolledBackSessions[topic] == value);

        bool isRetiredPairing(String topic) =>
            confirmedPairings.contains(topic) ||
            rolledBackPairings.contains(topic);

        Map<String, String> pruneRetiredUnconfirmedSessions(
          Map<String, String> cascaded,
        ) => <String, String>{
          for (final MapEntry<String, String> s in cascaded.entries)
            if (!isRetiredSession(s.key, s.value) ||
                _pendingSessionCleanups.containsKey(s.key) ||
                projectedTransientSessions.containsKey(s.key) ||
                projectedRollbackSessions.containsKey(s.key))
              s.key: s.value,
        };

        final Map<String, Map<String, String>> remainingUnconfirmed =
            <String, Map<String, String>>{
              for (final MapEntry<String, Map<String, String>> entry
                  in existingMarker.unconfirmedDeactivations.entries)
                if (!retiredUnconfirmedDeactivations.contains(entry.key) &&
                    !isRetiredPairing(entry.key))
                  entry.key: pruneRetiredUnconfirmedSessions(entry.value),
              for (final MapEntry<String, Map<String, String>> entry
                  in _activeUnconfirmedDeactivations.entries)
                if (!retiredUnconfirmedDeactivations.contains(entry.key) &&
                    !isRetiredPairing(entry.key))
                  entry.key: pruneRetiredUnconfirmedSessions(entry.value),
            };

        final Map<String, Map<String, String>> knownUnconfirmed =
            _collectUnconfirmedDeactivationsWithStaging(remainingUnconfirmed);

        final Map<String, String> remainingSessions = <String, String>{
          for (final MapEntry<String, String> entry
              in existingMarker.pendingSessions.entries)
            if (!isRetiredSession(entry.key, entry.value) ||
                _pendingSessionCleanups.containsKey(entry.key) ||
                projectedTransientSessions.containsKey(entry.key) ||
                projectedRollbackSessions.containsKey(entry.key))
              entry.key: entry.value,
          ..._pendingSessionCleanups,
          for (final MapEntry<String, String> entry
              in projectedTransientSessions.entries)
            if (existingMarker.pendingSessions.containsKey(entry.key) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  sessionTopic: entry.key,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              entry.key: entry.value,
          for (final MapEntry<String, String> entry
              in projectedRollbackSessions.entries)
            if (existingMarker.pendingSessions.containsKey(entry.key) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  sessionTopic: entry.key,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              entry.key: entry.value,
        };
        final Set<String> remainingPairings = <String>{
          for (final String topic in existingMarker.pendingPairings)
            if (!isRetiredPairing(topic) ||
                _pendingPairingCleanups.contains(topic) ||
                projectedTransientPairings.contains(topic) ||
                projectedRollbackPairings.contains(topic))
              topic,
          ..._pendingPairingCleanups,
          for (final String topic in projectedTransientPairings)
            if (existingMarker.pendingPairings.contains(topic) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  pairingTopic: topic,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              topic,
          for (final String topic in projectedRollbackPairings)
            if (existingMarker.pendingPairings.contains(topic) ||
                !_isTrackedOnlyByUnconfirmedDeactivations(
                  pairingTopic: topic,
                  unconfirmedDeactivations: knownUnconfirmed,
                ))
              topic,
        };

        final bool hasAnyRemaining =
            remainingSessions.isNotEmpty ||
            remainingPairings.isNotEmpty ||
            remainingUnconfirmed.isNotEmpty;

        if (hasMarker) {
          if (allowClearMarker &&
              !existingMarker.fullReset &&
              !_hasUnresolvedFullReset &&
              !hasAnyRemaining) {
            synced = await _clearPendingResetMarkerLocked(tombstoneOnly: true);
            if (!synced) {
              return;
            }
          } else if (hasAnyRemaining || existingMarker.fullReset) {
            await _persistPendingResetMarkerLocked(
              fullReset: existingMarker.fullReset,
              pendingSessions: remainingSessions,
              pendingPairings: remainingPairings,
              unconfirmedDeactivations: remainingUnconfirmed,
            );
          } else if (!allowClearMarker &&
              !existingMarker.fullReset &&
              !_hasUnresolvedFullReset) {
            // Never drop in-memory ownership while leaving a stale marker on
            // disk when clearing was explicitly disallowed.
            synced = false;
            return;
          }
        } else if (hasAnyRemaining) {
          await _persistPendingResetMarkerLocked(
            fullReset: existingMarker.fullReset,
            pendingSessions: remainingSessions,
            pendingPairings: remainingPairings,
            unconfirmedDeactivations: remainingUnconfirmed,
          );
        }

        // Remove ONLY the entries confirmed/rolled back by this operation so
        // concurrent deletions that arrived while marker I/O was pending are
        // never overwritten.
        if (_isDisposed ||
            _walletSessionEpoch != capturedSessionEpoch ||
            _resetGeneration != capturedResetGeneration) {
          synced = false;
          return;
        }
        for (final MapEntry<String, String> entry
            in confirmedSessions.entries) {
          if (_pendingTransientSessionKeyDeletions[entry.key] == entry.value) {
            _pendingTransientSessionKeyDeletions.remove(entry.key);
          }
        }
        _pendingTransientPairingKeyDeletions.removeAll(confirmedPairings);
        for (final MapEntry<String, String> entry
            in rolledBackSessions.entries) {
          if (_pendingRollbackMarkerSessions[entry.key] == entry.value) {
            _pendingRollbackMarkerSessions.remove(entry.key);
          }
        }
        _pendingRollbackMarkerPairings.removeAll(rolledBackPairings);
        retiredUnconfirmedDeactivations.forEach(
          _activeUnconfirmedDeactivations.remove,
        );
        confirmedPairings.forEach(_activeUnconfirmedDeactivations.remove);
        rolledBackPairings.forEach(_activeUnconfirmedDeactivations.remove);
        for (final Map<String, String> cascaded
            in _activeUnconfirmedDeactivations.values) {
          for (final MapEntry<String, String> entry
              in confirmedSessions.entries) {
            if (cascaded[entry.key] == entry.value &&
                !_pendingSessionCleanups.containsKey(entry.key) &&
                !_pendingTransientSessionKeyDeletions.containsKey(entry.key) &&
                !_pendingRollbackMarkerSessions.containsKey(entry.key)) {
              cascaded.remove(entry.key);
            }
          }
          for (final MapEntry<String, String> entry
              in rolledBackSessions.entries) {
            if (cascaded[entry.key] == entry.value &&
                !_pendingSessionCleanups.containsKey(entry.key) &&
                !_pendingTransientSessionKeyDeletions.containsKey(entry.key) &&
                !_pendingRollbackMarkerSessions.containsKey(entry.key)) {
              cascaded.remove(entry.key);
            }
          }
        }
      });
    } on Object catch (e, s) {
      synced = false;
      _logger.warning(
        'Failed reconciling pending cleanup marker after transient key '
        'deletion',
        e,
        s,
      );
    }
    return synced;
  }

  Future<bool> _flushPendingTransientKeyDeletions() async {
    if (!_hasPendingTransientKeyDeletions) {
      return true;
    }
    final int capturedSessionEpoch = _walletSessionEpoch;
    final int capturedResetGeneration = _resetGeneration;
    bool isStaleOrBlocked() =>
        _isDisposed ||
        _wcClient == null ||
        _walletSessionEpoch != capturedSessionEpoch ||
        _resetGeneration != capturedResetGeneration ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery;

    if (isStaleOrBlocked()) {
      return false;
    }

    final Map<String, String> sessionSnapshot = Map<String, String>.from(
      _pendingTransientSessionKeyDeletions,
    );
    final Set<String> pairingSnapshot = Set<String>.from(
      _pendingTransientPairingKeyDeletions,
    );
    final Map<String, String> rollbackSessionsSnapshot =
        Map<String, String>.from(_pendingRollbackMarkerSessions);
    final Set<String> rollbackPairingsSnapshot = Set<String>.from(
      _pendingRollbackMarkerPairings,
    );
    final Map<String, String> flushedSessions = <String, String>{};
    final Set<String> flushedPairings = <String>{};
    bool allFlushed = true;
    for (final MapEntry<String, String> entry in sessionSnapshot.entries) {
      if (isStaleOrBlocked()) {
        return false;
      }
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          entry.key,
          if (entry.value.isNotEmpty) entry.value,
        ], forceIfCutOver: true);
        if (isStaleOrBlocked()) {
          return false;
        }
        flushedSessions[entry.key] = entry.value;
      } on Object catch (e, s) {
        if (isStaleOrBlocked()) {
          return false;
        }
        allFlushed = false;
        _logger.warning(
          'Retry recording transient key deletion for session '
          '${entry.key} failed',
          e,
          s,
        );
      }
    }

    for (final String topic in pairingSnapshot) {
      if (isStaleOrBlocked()) {
        return false;
      }
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
        ], forceIfCutOver: true);
        if (isStaleOrBlocked()) {
          return false;
        }
        flushedPairings.add(topic);
      } on Object catch (e, s) {
        if (isStaleOrBlocked()) {
          return false;
        }
        allFlushed = false;
        _logger.warning(
          'Retry recording transient key deletion for pairing $topic failed',
          e,
          s,
        );
      }
    }

    if (isStaleOrBlocked()) {
      return false;
    }

    final Set<String> retiredUnconfirmed = <String>{};
    for (final MapEntry<String, Map<String, String>> entry
        in _activeUnconfirmedDeactivations.entries) {
      final String pairingTopic = entry.key;
      final bool pairingDone =
          flushedPairings.contains(pairingTopic) ||
          rollbackPairingsSnapshot.contains(pairingTopic);
      if (!pairingDone) {
        continue;
      }
      final bool sessionsDone = entry.value.entries.every(
        (MapEntry<String, String> s) =>
            flushedSessions[s.key] == s.value ||
            rollbackSessionsSnapshot[s.key] == s.value,
      );
      if (sessionsDone) {
        retiredUnconfirmed.add(pairingTopic);
      }
    }

    final bool markerSyncSucceeded = await _reconcilePartialPendingCleanups(
      confirmedSessions: flushedSessions,
      confirmedPairings: flushedPairings,
      rolledBackSessions: rollbackSessionsSnapshot,
      rolledBackPairings: rollbackPairingsSnapshot,
      retiredUnconfirmedDeactivations: retiredUnconfirmed,
      allowClearMarker: allFlushed,
    );

    if (isStaleOrBlocked()) {
      return false;
    }

    return allFlushed &&
        markerSyncSucceeded &&
        !_hasPendingTransientKeyDeletions &&
        _inFlightDisconnectCalls.isEmpty &&
        !_hasBlockingResetForSecureStorageRecovery;
  }

  void _enqueueUnownedTransientKeyDeletion({
    Map<String, String> sessions = const <String, String>{},
    Set<String> pairings = const <String>{},
  }) {
    if (_isDisposed ||
        _wcClient == null ||
        _isResetting ||
        !_isUsingNonAuthoritativeFallbackSecureStore()) {
      return;
    }
    final Map<String, String> unownedSessions = <String, String>{};
    for (final MapEntry<String, String> entry in sessions.entries) {
      if (entry.key.isEmpty) {
        continue;
      }
      final String? existing = _pendingTransientSessionKeyDeletions[entry.key];
      if (existing == null) {
        // Deletion is now confirmed by the SDK event; release any pending full
        // cleanup ownership so a transient tombstone write failure leaves the
        // marker tombstone-only and flushable by Retry OS Keychain.
        final String? existingPending = _pendingSessionCleanups.remove(
          entry.key,
        );
        final String? existingRollback = _pendingRollbackMarkerSessions.remove(
          entry.key,
        );
        final String resolvedValue = entry.value.isNotEmpty
            ? entry.value
            : (existingPending != null && existingPending.isNotEmpty)
            ? existingPending
            : (existingRollback ?? '');
        _pendingTransientSessionKeyDeletions[entry.key] = resolvedValue;
        unownedSessions[entry.key] = resolvedValue;
      } else if (existing.isEmpty && entry.value.isNotEmpty) {
        final _PendingResetState currentMarker = _readPendingResetMarker();
        if (!currentMarker.pendingSessions.containsKey(entry.key)) {
          _pendingSessionCleanups.remove(entry.key);
          _pendingRollbackMarkerSessions.remove(entry.key);
          _pendingTransientSessionKeyDeletions[entry.key] = entry.value;
          unownedSessions[entry.key] = entry.value;
        }
      }
    }
    final Set<String> unownedPairings = <String>{};
    for (final String topic in pairings) {
      if (topic.isEmpty) {
        continue;
      }
      if (_pendingTransientPairingKeyDeletions.add(topic)) {
        _pendingPairingCleanups.remove(topic);
        _pendingRollbackMarkerPairings.remove(topic);
        unownedPairings.add(topic);
      }
    }
    if (unownedSessions.isEmpty && unownedPairings.isEmpty) {
      return;
    }
    unawaited(
      _finishUnownedTransientKeyDeletion(
        sessions: unownedSessions,
        pairings: unownedPairings,
      ),
    );
  }

  Future<void> _finishUnownedTransientKeyDeletion({
    required Map<String, String> sessions,
    required Set<String> pairings,
  }) async {
    final Map<String, String> succeededSessions = <String, String>{};
    final Map<String, String> failedSessions = <String, String>{};
    for (final MapEntry<String, String> entry in sessions.entries) {
      if (_isDisposed || _wcClient == null) {
        return;
      }
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          entry.key,
          if (entry.value.isNotEmpty) entry.value,
        ], forceIfCutOver: true);
        succeededSessions[entry.key] = entry.value;
      } on Object catch (e, s) {
        failedSessions[entry.key] = entry.value;
        _logger.warning(
          'Failed recording transient key deletion for external session '
          'delete ${entry.key}',
          e,
          s,
        );
      }
    }
    final Set<String> succeededPairings = <String>{};
    final Set<String> failedPairings = <String>{};
    for (final String topic in pairings) {
      if (_isDisposed || _wcClient == null) {
        return;
      }
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
        ], forceIfCutOver: true);
        succeededPairings.add(topic);
      } on Object catch (e, s) {
        failedPairings.add(topic);
        _logger.warning(
          'Failed recording transient key deletion for external pairing '
          'delete $topic',
          e,
          s,
        );
      }
    }
    if (_isDisposed || _wcClient == null) {
      return;
    }
    if (failedSessions.isNotEmpty || failedPairings.isNotEmpty) {
      try {
        await _synchronizedMarkerOp<void>(() async {
          if (_isDisposed || _wcClient == null) {
            return;
          }
          // Only persist entries still pending in memory so a concurrent retry
          // flush that already succeeded cannot be overwritten with a stale
          // unowned marker entry.
          final Map<String, String> stillFailedSessions = <String, String>{
            for (final MapEntry<String, String> entry in failedSessions.entries)
              if (_pendingTransientSessionKeyDeletions[entry.key] ==
                  entry.value)
                entry.key: entry.value,
          };
          final Set<String> stillFailedPairings = <String>{
            for (final String topic in failedPairings)
              if (_pendingTransientPairingKeyDeletions.contains(topic)) topic,
          };
          if (stillFailedSessions.isEmpty && stillFailedPairings.isEmpty) {
            return;
          }
          final _PendingResetState existingMarker = _readPendingResetMarker();
          await _persistPendingResetMarkerLocked(
            fullReset: existingMarker.fullReset,
            pendingSessions: <String, String>{
              ...existingMarker.pendingSessions,
              ..._pendingSessionCleanups,
              ...stillFailedSessions,
            },
            pendingPairings: <String>{
              ...existingMarker.pendingPairings,
              ..._pendingPairingCleanups,
              ...stillFailedPairings,
            },
            unconfirmedDeactivations: existingMarker.unconfirmedDeactivations,
          );
        });
      } on Object catch (e, s) {
        _logger.warning(
          'Failed persisting partial cleanup marker for external key deletion',
          e,
          s,
        );
      }
    }
    if (succeededSessions.isNotEmpty || succeededPairings.isNotEmpty) {
      bool needsMarkerReconcile = false;
      for (final String topic in succeededSessions.keys) {
        if (_pendingSessionCleanups.remove(topic) != null) {
          needsMarkerReconcile = true;
        }
      }
      for (final String topic in succeededPairings) {
        if (_pendingPairingCleanups.remove(topic)) {
          needsMarkerReconcile = true;
        }
      }
      final Set<String> retiredUnconfirmed = <String>{};
      if (_hasPendingResetMarker()) {
        final _PendingResetState currentMarker = _readPendingResetMarker();
        for (final String topic in succeededPairings) {
          if (currentMarker.unconfirmedDeactivations.containsKey(topic)) {
            retiredUnconfirmed.add(topic);
            needsMarkerReconcile = true;
          }
        }
        if (!needsMarkerReconcile) {
          needsMarkerReconcile =
              succeededSessions.keys.any(
                (String topic) =>
                    currentMarker.pendingSessions.containsKey(topic) ||
                    currentMarker.unconfirmedDeactivations.values.any(
                      (Map<String, String> c) => c.containsKey(topic),
                    ),
              ) ||
              succeededPairings.any(currentMarker.pendingPairings.contains);
        }
      }
      if (needsMarkerReconcile && _hasPendingResetMarker()) {
        await _reconcilePartialPendingCleanups(
          confirmedSessions: succeededSessions,
          confirmedPairings: succeededPairings,
          retiredUnconfirmedDeactivations: retiredUnconfirmed,
          allowClearMarker: failedSessions.isEmpty && failedPairings.isEmpty,
        );
      } else {
        await _synchronizedMarkerOp<void>(() async {
          if (_isDisposed || _wcClient == null) {
            return;
          }
          final _PendingResetState currentMarker = _readPendingResetMarker();
          for (final MapEntry<String, String> entry
              in succeededSessions.entries) {
            final bool referencedInUnconfirmed = currentMarker
                .unconfirmedDeactivations
                .values
                .any((Map<String, String> s) => s.containsKey(entry.key));
            if (!currentMarker.pendingSessions.containsKey(entry.key) &&
                !referencedInUnconfirmed &&
                _pendingTransientSessionKeyDeletions[entry.key] ==
                    entry.value) {
              _pendingTransientSessionKeyDeletions.remove(entry.key);
            }
          }
          for (final String topic in succeededPairings) {
            if (!currentMarker.pendingPairings.contains(topic) &&
                !currentMarker.unconfirmedDeactivations.containsKey(topic)) {
              _pendingTransientPairingKeyDeletions.remove(topic);
            }
          }
        });
      }
    }
    _syncFallbackWarningState();
  }

  Future<bool> _retryPendingAbortedApprovalSessionCleanups({
    Duration? joinTimeout,
  }) async {
    Timer? budgetTimer;
    bool budgetExpired = false;
    final Completer<void>? budgetDeadline = joinTimeout == null
        ? null
        : Completer<void>();
    if (joinTimeout != null) {
      if (joinTimeout <= Duration.zero) {
        budgetExpired = true;
        budgetDeadline!.complete();
      } else {
        budgetTimer = Timer(joinTimeout, () {
          budgetExpired = true;
          if (budgetDeadline != null && !budgetDeadline.isCompleted) {
            budgetDeadline.complete();
          }
        });
      }
    }

    Future<bool> awaitWithinBudget(Future<bool> target) async {
      if (budgetDeadline == null) {
        return await target;
      }
      if (budgetExpired) {
        return false;
      }
      final bool? outcome = await Future.any<bool?>(<Future<bool?>>[
        target,
        budgetDeadline.future.then<bool?>((_) => null),
      ]);
      return outcome ?? false;
    }

    try {
      final Future<bool>? existing = _abortedApprovalCleanupInFlight;
      if (existing != null) {
        await awaitWithinBudget(existing);
        if (budgetExpired) {
          return false;
        }
        if (_abortedApprovalSessionCleanupTopics.isEmpty) {
          return true;
        }
        final Future<bool>? followUp = _abortedApprovalCleanupInFlight;
        if (followUp != null) {
          await awaitWithinBudget(followUp);
          if (budgetExpired) {
            return false;
          }
          return _abortedApprovalSessionCleanupTopics.isEmpty;
        }
      }
      if (_abortedApprovalSessionCleanupTopics.isEmpty) {
        return true;
      }
      if (budgetExpired ||
          _isDisposed ||
          _wcClient == null ||
          _inFlightDisconnectCalls.isNotEmpty ||
          _hasActiveOrPendingReset ||
          _resetInFlight != null) {
        return false;
      }
      final Completer<bool> completer = Completer<bool>();
      final Future<bool> run = completer.future;
      _abortedApprovalCleanupInFlight = run;
      unawaited(() async {
        bool result = false;
        try {
          bool allCleaned = true;
          for (final String topic in List<String>.from(
            _abortedApprovalSessionCleanupTopics,
          )) {
            if (_isDisposed ||
                _wcClient == null ||
                _inFlightDisconnectCalls.isNotEmpty ||
                _hasActiveOrPendingReset ||
                _resetInFlight != null) {
              allCleaned = false;
              break;
            }
            if (!_pendingSessionCleanups.containsKey(topic) &&
                !_sessionMayStillExist(topic)) {
              _abortedApprovalSessionCleanupTopics.remove(topic);
              continue;
            }
            try {
              await disconnectSession(topic: topic);
              if (!_pendingSessionCleanups.containsKey(topic) &&
                  !_sessionMayStillExist(topic)) {
                _abortedApprovalSessionCleanupTopics.remove(topic);
              } else {
                allCleaned = false;
              }
            } on Object catch (e, s) {
              allCleaned = false;
              _logger.warning(
                'Retry disconnecting aborted-approval session $topic failed',
                e,
                s,
              );
            }
          }
          result = allCleaned && _abortedApprovalSessionCleanupTopics.isEmpty;
        } finally {
          if (identical(_abortedApprovalCleanupInFlight, run)) {
            _abortedApprovalCleanupInFlight = null;
          }
          try {
            _syncFallbackWarningState();
          } finally {
            if (!completer.isCompleted) {
              completer.complete(result);
            }
          }
        }
      }());
      return await awaitWithinBudget(run);
    } finally {
      budgetTimer?.cancel();
    }
  }

  /// Revalidates orphaned `unconfirmedDeactivations` left on disk after a
  /// failed `deactivatePairing()` whose SDK pairings store was temporarily
  /// unreadable, without touching active/in-flight deactivations or full
  /// resets.
  Future<void> _reconcileOrphanedUnconfirmedDeactivationsForRetry() async {
    if (_isDisposed ||
        _wcClient == null ||
        _isResetting ||
        _hasUnresolvedReset ||
        _pendingDisconnectEverything ||
        _resetInFlight != null ||
        (_hasUnconfirmedResetMarkerClear &&
            !_hasUnconfirmedTombstoneOnlyMarkerClear) ||
        _inFlightDisconnectCalls.isNotEmpty ||
        !_hasBlockingPendingResetMarker) {
      return;
    }
    final _PendingResetState marker = _readPendingResetMarker();
    if (marker.fullReset || marker.unconfirmedDeactivations.isEmpty) {
      return;
    }
    final Map<String, Map<String, String>> orphanedUnconfirmed =
        <String, Map<String, String>>{};
    for (final MapEntry<String, Map<String, String>> entry
        in marker.unconfirmedDeactivations.entries) {
      final String pairingTopic = entry.key;
      if (_activePairingSweepTopics.containsKey(pairingTopic) ||
          _hasStagedUnconfirmedDeactivationForPairing(pairingTopic) ||
          _pendingPairingCleanups.contains(pairingTopic) ||
          _pendingRollbackMarkerPairings.contains(pairingTopic) ||
          _pendingTransientPairingKeyDeletions.contains(pairingTopic)) {
        continue;
      }
      orphanedUnconfirmed[pairingTopic] = Map<String, String>.from(entry.value);
    }
    if (orphanedUnconfirmed.isEmpty) {
      return;
    }

    final Set<String> retiredPairings = <String>{};
    final Set<String> confirmedPairings = <String>{};
    final Map<String, String> confirmedSessions = <String, String>{};
    final Set<String> rolledBackPairings = <String>{};
    final Map<String, String> rolledBackSessions = <String, String>{};
    bool needsDeletedPairingSweep = false;

    for (final MapEntry<String, Map<String, String>> entry
        in orphanedUnconfirmed.entries) {
      final String pairingTopic = entry.key;
      final bool? pairingExists = _tryCheckPairingExists(pairingTopic);
      if (pairingExists == null) {
        // Store is still unreadable for this pairing: fail closed and keep the
        // unconfirmed deactivation on disk so cutover stays blocked.
        continue;
      }
      if (pairingExists) {
        // Pairing is still live: preserve it, and only tombstone cascaded
        // sessions that are already gone from SDK storage.
        for (final MapEntry<String, String> s in entry.value.entries) {
          if (_sessionMayStillExist(s.key)) {
            if (_pendingRollbackMarkerSessions[s.key] == s.value) {
              rolledBackSessions[s.key] = s.value;
            }
            continue;
          }
          final List<String> subKeys = <String>[
            s.key,
            if (s.value.isNotEmpty) s.value,
          ];
          try {
            await _recordTransientKeyChainSubKeyDeletions(
              subKeys,
              forceIfCutOver: true,
            );
            confirmedSessions[s.key] = s.value;
          } on Object {
            _pendingTransientSessionKeyDeletions[s.key] = s.value;
          }
        }
        if (_pendingRollbackMarkerPairings.contains(pairingTopic)) {
          rolledBackPairings.add(pairingTopic);
        }
        retiredPairings.add(pairingTopic);
      } else {
        // Pairing is confirmed gone from SDK storage. If any cascaded session
        // still exists in SDK storage, run the targeted reset sweep to purge
        // it cleanly; otherwise record tombstones and retire the marker entry.
        final bool anyLiveCascadedSession = entry.value.keys.any(
          _sessionMayStillExist,
        );
        if (anyLiveCascadedSession) {
          needsDeletedPairingSweep = true;
          continue;
        }
        try {
          await _recordTransientKeyChainSubKeyDeletions(<String>[
            pairingTopic,
          ], forceIfCutOver: true);
          confirmedPairings.add(pairingTopic);
        } on Object {
          _pendingTransientPairingKeyDeletions.add(pairingTopic);
        }
        for (final MapEntry<String, String> s in entry.value.entries) {
          final List<String> subKeys = <String>[
            s.key,
            if (s.value.isNotEmpty) s.value,
          ];
          try {
            await _recordTransientKeyChainSubKeyDeletions(
              subKeys,
              forceIfCutOver: true,
            );
            confirmedSessions[s.key] = s.value;
          } on Object {
            _pendingTransientSessionKeyDeletions[s.key] = s.value;
          }
        }
        retiredPairings.add(pairingTopic);
      }
    }

    if (retiredPairings.isNotEmpty ||
        confirmedPairings.isNotEmpty ||
        confirmedSessions.isNotEmpty ||
        rolledBackPairings.isNotEmpty ||
        rolledBackSessions.isNotEmpty) {
      await _reconcilePartialPendingCleanups(
        confirmedSessions: confirmedSessions,
        confirmedPairings: confirmedPairings,
        rolledBackSessions: rolledBackSessions,
        rolledBackPairings: rolledBackPairings,
        retiredUnconfirmedDeactivations: retiredPairings,
      );
    }

    if (needsDeletedPairingSweep) {
      await _runInitializedReset(
        forceFullReset: false,
        rethrowMarkerWriteError: false,
      );
    }
  }

  @override
  Future<bool> retrySecureStorage() async {
    _attachSecureStoreFallbackListener();
    final StickyFallbackSecureStore? store = _attachedSecureStore;
    if (_isDisposed) {
      return false;
    }
    final int capturedResetGeneration = _resetGeneration;
    final int capturedSessionEpoch = _walletSessionEpoch;
    final Future<void>? activeDrain = _pendingOsPurgeDrainInFlight;
    if (activeDrain != null) {
      try {
        await activeDrain;
      } on Object {
        // Proceed to fresh drain check below.
      }
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
    }
    if (_wcClient == null) {
      final ({
        bool fullPurge,
        bool legacyLoginPurge,
        Set<String> wallets,
        int fullPurgeEpoch,
        int legacyLoginPurgeEpoch,
        Map<String, int> walletEpochs,
      })
      pendingMarker = await _snapshotPendingOsPurges(
        cacheDirectory: _activeCacheDirectory,
      );
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      final bool hasPendingMarker =
          pendingMarker.fullPurge ||
          pendingMarker.legacyLoginPurge ||
          pendingMarker.wallets.isNotEmpty;
      final bool hasPendingActiveLegacyScrub =
          _activeEncryptedStore?.hasPendingLegacyPlaintextCleanup ?? false;
      final bool hasPendingResetLegacyScrub =
          _hasPendingLegacyPlaintextCleanupOnReset ||
          InitUtils.hasPendingLegacyWalletConnectPlaintextScrub;
      if (!_hasPendingOsKeychainPurges &&
          !hasPendingMarker &&
          !hasPendingActiveLegacyScrub &&
          !hasPendingResetLegacyScrub) {
        return false;
      }
      bool ok = true;
      if (hasPendingActiveLegacyScrub && _activeEncryptedStore != null) {
        final bool scrubbed = await _activeEncryptedStore!
            .retryLegacyPlaintextCleanup();
        if (!scrubbed) {
          ok = false;
        }
      }
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      if (hasPendingResetLegacyScrub) {
        final bool scrubbed = await _retryResetLegacyPrefsScrub();
        _hasPendingLegacyPlaintextCleanupOnReset = !scrubbed;
        if (scrubbed) {
          _pendingResetLegacyScrubberOverride = null;
          await InitUtils.clearPendingLegacyWalletConnectPlaintextScrub();
        } else {
          ok = false;
        }
      }
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      if (_hasPendingOsKeychainPurges || hasPendingMarker) {
        final ({
          bool allDrained,
          bool allActionableDrained,
          bool pendingFullPurge,
          bool pendingLegacyLoginPurge,
          Set<String> pendingWallets,
        })
        drainResult = await _drainPendingOsKeychainPurges(
          cacheDirectory: _activeCacheDirectory,
          secureStorageOverride: _activeOsStorageOverride,
        );
        if (!drainResult.allActionableDrained) {
          ok = false;
        }
      }
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      _syncFallbackWarningState();
      return ok;
    }
    await _reconcileOrphanedUnconfirmedDeactivationsForRetry();
    if (_isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    final Duration cleanupJoinTimeout =
        store?.secureStorageIoTimeout ?? _inFlightPairWaitTimeout;
    if (_abortedApprovalCleanupInFlight != null ||
        _abortedApprovalSessionCleanupTopics.isNotEmpty) {
      final bool cleaned = await _retryPendingAbortedApprovalSessionCleanups(
        joinTimeout: cleanupJoinTimeout,
      );
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      if (!cleaned ||
          _abortedApprovalCleanupInFlight != null ||
          _abortedApprovalSessionCleanupTopics.isNotEmpty) {
        _startupRecoveryGraceTimer?.cancel();
        _startupRecoveryGraceTimer = null;
        _suppressFallbackWarningNotification = false;
        _syncFallbackWarningState();
        return false;
      }
    }
    if (store == null) {
      _syncFallbackWarningState();
      return _abortedApprovalSessionCleanupTopics.isEmpty;
    }
    if (_isDisposed ||
        _wcClient == null ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery) {
      return false;
    }
    final ({
      bool allDrained,
      bool allActionableDrained,
      bool pendingFullPurge,
      bool pendingLegacyLoginPurge,
      Set<String> pendingWallets,
    })
    drainResult = await _drainPendingOsKeychainPurges(
      cacheDirectory: _activeCacheDirectory,
      secureStorageOverride: _activeOsStorageOverride,
    );
    if (_isDisposed ||
        _wcClient == null ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    final String? activeId = _activeWalletId;
    final bool activeWalletBlockedByPurge =
        drainResult.pendingFullPurge ||
        (activeId != null && drainResult.pendingWallets.contains(activeId));
    if (activeWalletBlockedByPurge) {
      // Retry reset-level and active-store plaintext SharedPreferences cleanup
      // independently even while OS Keychain purges remain pending (for example
      // on unsigned macOS builds that cannot clear DPK purges), while keeping
      // the OS Keychain namespace gated and still reporting unfinished OS
      // cleanup.
      if (_activeEncryptedStore != null &&
          _activeEncryptedStore!.hasPendingLegacyPlaintextCleanup) {
        await _activeEncryptedStore!.retryLegacyPlaintextCleanup();
      }
      if (_hasPendingLegacyPlaintextCleanupOnReset ||
          InitUtils.hasPendingLegacyWalletConnectPlaintextScrub) {
        final bool scrubbed = await _retryResetLegacyPrefsScrub();
        _hasPendingLegacyPlaintextCleanupOnReset = !scrubbed;
        if (scrubbed) {
          _pendingResetLegacyScrubberOverride = null;
          await InitUtils.clearPendingLegacyWalletConnectPlaintextScrub();
        }
      }
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      _startupRecoveryGraceTimer?.cancel();
      _startupRecoveryGraceTimer = null;
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
      return false;
    }
    if (!await _flushPendingTransientKeyDeletions()) {
      if (_isDisposed ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch) {
        return false;
      }
      _startupRecoveryGraceTimer?.cancel();
      _startupRecoveryGraceTimer = null;
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
      return false;
    }
    if (_isDisposed ||
        _wcClient == null ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    bool restored = await store.retrySecureStorage(
      preflightOutsideQueue: store.isInitialized,
      preflightTimeout: store.retryPreflightTimeout,
      shouldAbort: () =>
          _isDisposed ||
          _wcClient == null ||
          _inFlightDisconnectCalls.isNotEmpty ||
          _hasBlockingResetForSecureStorageRecovery ||
          _hasPendingTransientKeyDeletions ||
          _resetGeneration != capturedResetGeneration ||
          _walletSessionEpoch != capturedSessionEpoch,
    );
    if (_isDisposed ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    if (restored &&
        (_abortedApprovalCleanupInFlight != null ||
            _abortedApprovalSessionCleanupTopics.isNotEmpty)) {
      restored =
          await _retryPendingAbortedApprovalSessionCleanups(
            joinTimeout: cleanupJoinTimeout,
          ) &&
          _abortedApprovalSessionCleanupTopics.isEmpty;
    }
    if (restored && _hasPendingTransientKeyDeletions) {
      // A peer deletion arrived while fallbackFlagKey retirement was awaiting:
      // flush it directly against the newly authoritative OS store before
      // reporting success or clearing the warning banner.
      restored =
          await _flushPendingTransientKeyDeletions() &&
          !_hasPendingTransientKeyDeletions;
    }
    if (_isDisposed ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    if (_activeEncryptedStore != null &&
        _activeEncryptedStore!.hasPendingLegacyPlaintextCleanup) {
      final bool scrubbed = await _activeEncryptedStore!
          .retryLegacyPlaintextCleanup();
      if (!scrubbed) {
        restored = false;
      }
    }
    if (_hasPendingLegacyPlaintextCleanupOnReset ||
        InitUtils.hasPendingLegacyWalletConnectPlaintextScrub) {
      final bool scrubbed = await _retryResetLegacyPrefsScrub();
      _hasPendingLegacyPlaintextCleanupOnReset = !scrubbed;
      if (scrubbed) {
        _pendingResetLegacyScrubberOverride = null;
        await InitUtils.clearPendingLegacyWalletConnectPlaintextScrub();
      } else {
        restored = false;
      }
    }
    if (_isDisposed ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return false;
    }
    final bool hasPendingActiveLegacyScrub =
        _activeEncryptedStore?.hasPendingLegacyPlaintextCleanup ?? false;
    if (restored &&
        (store.isUsingFallback ||
            _abortedApprovalCleanupInFlight != null ||
            _abortedApprovalSessionCleanupTopics.isNotEmpty ||
            _hasPendingTransientKeyDeletions ||
            hasPendingActiveLegacyScrub ||
            _hasPendingLegacyPlaintextCleanupOnReset ||
            InitUtils.hasPendingLegacyWalletConnectPlaintextScrub ||
            _hasPendingOsKeychainPurges ||
            _pendingLegacyLoginOsPurge)) {
      restored = false;
    }
    _startupRecoveryGraceTimer?.cancel();
    _startupRecoveryGraceTimer = null;
    _suppressFallbackWarningNotification = false;
    _syncFallbackWarningState();
    return restored;
  }

  bool _scheduleStartupSecureStorageRecovery() {
    if (_isDisposed ||
        _wcClient == null ||
        _hasAttemptedStartupSecureStorageRecovery ||
        _hasBlockingResetForSecureStorageRecovery) {
      return false;
    }
    _attachSecureStoreFallbackListener();
    final StickyFallbackSecureStore? store = _attachedSecureStore;
    if (store == null ||
        !store.isInitialized ||
        !store.isUsingFallback ||
        store.shouldSkipImmediateStartupRecovery) {
      return false;
    }
    _hasAttemptedStartupSecureStorageRecovery = true;
    final int capturedResetGeneration = _resetGeneration;
    final int capturedSessionEpoch = _walletSessionEpoch;
    _startupRecoveryGraceTimer?.cancel();
    late final Timer graceTimer;
    graceTimer = _createTimer(_startupRecoveryNotificationGrace, () {
      if (identical(_startupRecoveryGraceTimer, graceTimer)) {
        _startupRecoveryGraceTimer = null;
      }
      if (_isDisposed || _walletSessionEpoch != capturedSessionEpoch) {
        return;
      }
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
    });
    _startupRecoveryGraceTimer = graceTimer;
    late final Future<void> recoveryFuture;
    recoveryFuture =
        _runStartupSecureStorageRecovery(
          store: store,
          capturedResetGeneration: capturedResetGeneration,
          capturedSessionEpoch: capturedSessionEpoch,
        ).whenComplete(() {
          if (identical(
            _startupSecureStorageRecoveryInFlight,
            recoveryFuture,
          )) {
            _startupSecureStorageRecoveryInFlight = null;
          }
          if (_isDisposed || _walletSessionEpoch != capturedSessionEpoch) {
            return;
          }
          if (identical(_startupRecoveryGraceTimer, graceTimer)) {
            _startupRecoveryGraceTimer?.cancel();
            _startupRecoveryGraceTimer = null;
          }
          _suppressFallbackWarningNotification = false;
          _syncFallbackWarningState();
        });
    _startupSecureStorageRecoveryInFlight = recoveryFuture;
    unawaited(recoveryFuture);
    return true;
  }

  Future<void> _runStartupSecureStorageRecovery({
    required StickyFallbackSecureStore store,
    required int capturedResetGeneration,
    required int capturedSessionEpoch,
  }) async {
    bool shouldAbort() =>
        _isDisposed ||
        _wcClient == null ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery ||
        _hasPendingTransientKeyDeletions ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch;

    if (_isDisposed ||
        _wcClient == null ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return;
    }
    final Future<void>? activeDrain = _pendingOsPurgeDrainInFlight;
    if (activeDrain != null) {
      try {
        await activeDrain;
      } on Object {
        // Proceed to fresh drain attempt below.
      }
    }
    if (_isDisposed ||
        _wcClient == null ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return;
    }
    final ({
      bool allDrained,
      bool allActionableDrained,
      bool pendingFullPurge,
      bool pendingLegacyLoginPurge,
      Set<String> pendingWallets,
    })
    drainResult = await _drainPendingOsKeychainPurges(
      cacheDirectory: _activeCacheDirectory,
      secureStorageOverride: _activeOsStorageOverride,
    );
    if (_isDisposed ||
        _wcClient == null ||
        _inFlightDisconnectCalls.isNotEmpty ||
        _hasBlockingResetForSecureStorageRecovery ||
        _resetGeneration != capturedResetGeneration ||
        _walletSessionEpoch != capturedSessionEpoch) {
      return;
    }
    final String? activeId = _activeWalletId;
    if (drainResult.pendingFullPurge ||
        (activeId != null && drainResult.pendingWallets.contains(activeId))) {
      return;
    }
    if (!await _flushPendingTransientKeyDeletions()) {
      return;
    }
    if (shouldAbort()) {
      return;
    }
    try {
      bool restored = await store.retrySecureStorage(
        preflightOutsideQueue: true,
        shouldAbort: shouldAbort,
      );
      if (restored &&
          (_abortedApprovalCleanupInFlight != null ||
              _abortedApprovalSessionCleanupTopics.isNotEmpty)) {
        restored =
            await _retryPendingAbortedApprovalSessionCleanups(
              joinTimeout: store.secureStorageIoTimeout,
            ) &&
            _abortedApprovalSessionCleanupTopics.isEmpty;
      }
      if (restored && _hasPendingTransientKeyDeletions) {
        restored =
            await _flushPendingTransientKeyDeletions() &&
            !_hasPendingTransientKeyDeletions;
      }
      if (restored &&
          (store.isUsingFallback ||
              _abortedApprovalCleanupInFlight != null ||
              _abortedApprovalSessionCleanupTopics.isNotEmpty ||
              _hasPendingTransientKeyDeletions)) {
        restored = false;
      }
      if (restored && !_isDisposed) {
        _logger.info(
          'Recovered WalletConnect secure store to OS keychain during startup',
        );
      }
    } on Object catch (e) {
      _logger.warning(
        'Startup OS keychain recovery attempt failed (${e.runtimeType})',
      );
    }
  }

  bool _isUsingNonAuthoritativeFallbackSecureStore() {
    _attachSecureStoreFallbackListener();
    final StickyFallbackSecureStore? store = _attachedSecureStore;
    return store != null &&
        store.isInitialized &&
        store.isUsingNonAuthoritativeFallback;
  }

  Future<void> _recordTransientKeyChainSubKeyDeletions(
    Iterable<String> subKeys, {
    bool forceIfCutOver = false,
  }) async {
    _attachSecureStoreFallbackListener();
    final StickyFallbackSecureStore? store = _attachedSecureStore;
    if (store == null ||
        !store.isInitialized ||
        (!forceIfCutOver && !store.isUsingNonAuthoritativeFallback)) {
      return;
    }
    final Set<String> keys = subKeys
        .where((String key) => key.isNotEmpty)
        .toSet();
    if (keys.isEmpty) {
      return;
    }
    final String bucketKey =
        store.attachedKeyChain?.storageKey ??
        '${StoreVersions.VERSION_KEYCHAIN}//'
            '${StoreVersions.CONTEXT_KEYCHAIN}';
    await store.recordTransientSubKeyDeletions(bucketKey, keys);
  }

  void _attachSecureStoreFallbackListener() {
    Object? secureStorage;
    try {
      secureStorage = _wcClient?.core.secureStorage;
    } on Object {
      return;
    }
    if (secureStorage is! StickyFallbackSecureStore) {
      return;
    }
    if (identical(_attachedSecureStore, secureStorage)) {
      _syncFallbackWarningState();
      return;
    }
    _attachedSecureStore?.isUsingFallbackListenable.removeListener(
      _syncFallbackWarningState,
    );
    _attachedSecureStore = secureStorage;
    secureStorage.isUsingFallbackListenable.addListener(
      _syncFallbackWarningState,
    );
    _syncFallbackWarningState();
  }

  void _detachSecureStoreFallbackListener() {
    _attachedSecureStore?.isUsingFallbackListenable.removeListener(
      _syncFallbackWarningState,
    );
    _attachedSecureStore = null;
    _activeEncryptedStore?.hasPendingLegacyPlaintextCleanupListenable
        .removeListener(_syncFallbackWarningState);
  }

  void _syncFallbackWarningState() {
    if (_isDisposed) {
      return;
    }
    final bool storeUsingAnyFallback =
        _attachedSecureStore?.isUsingFallback ?? false;
    final bool storeUsingInsecureFallback =
        _attachedSecureStore?.isUsingUnencryptedFallback ?? false;
    final bool hasPendingLegacyPlaintextCleanup =
        (_activeEncryptedStore?.hasPendingLegacyPlaintextCleanup ?? false) ||
        _hasPendingLegacyPlaintextCleanupOnReset ||
        InitUtils.hasPendingLegacyWalletConnectPlaintextScrub;
    final bool hasUnsettledPostCutoverDeletions =
        (!storeUsingAnyFallback &&
            ((_attachedSecureStore != null &&
                    _hasPendingTransientKeyDeletions) ||
                _abortedApprovalSessionCleanupTopics.isNotEmpty)) ||
        hasPendingLegacyPlaintextCleanup ||
        _hasPendingOsKeychainPurges;
    if (_isUsingInsecureFallbackStorage.value != storeUsingInsecureFallback) {
      _isUsingInsecureFallbackStorage.value = storeUsingInsecureFallback;
    }
    if (_hasPendingKeychainKeyDeletion.value !=
        hasUnsettledPostCutoverDeletions) {
      _hasPendingKeychainKeyDeletion.value = hasUnsettledPostCutoverDeletions;
    }
    if (storeUsingInsecureFallback &&
        !_suppressFallbackWarningNotification &&
        !_hasNotifiedFallbackWarning) {
      _hasNotifiedFallbackWarning = true;
      _notifyInsecureFallbackActive();
    } else if (!storeUsingInsecureFallback) {
      _hasNotifiedFallbackWarning = false;
    }
  }

  void _notifyEncryptedStoreUnavailable() {
    if (!sl.isRegistered<NotificationsBloc>()) {
      return;
    }
    unawaited(
      sl<NotificationsBloc>().addNotification(
        WalletNotification(
          title: 'WalletConnect unavailable',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details:
              'Encrypted WalletConnect local storage could not be opened for '
              'this wallet. Your wallet remains accessible, and WalletConnect '
              'has been disabled for this session without falling back to '
              'plaintext storage.',
          type: NotificationType.error,
        ),
      ),
    );
  }

  void _notifyLegacyKeychainImportDeclined() {
    if (!sl.isRegistered<NotificationsBloc>()) {
      return;
    }
    unawaited(
      sl<NotificationsBloc>().addNotification(
        WalletNotification(
          title: 'WalletConnect sessions need re-pairing',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details:
              'Legacy macOS Keychain import was declined. Previously paired '
              'WalletConnect dApps were cleared and will need to be re-paired.',
          type: NotificationType.error,
        ),
      ),
    );
  }

  void _notifyInsecureFallbackActive() {
    if (!sl.isRegistered<NotificationsBloc>()) {
      return;
    }
    unawaited(
      sl<NotificationsBloc>().addNotification(
        WalletNotification(
          title: 'WalletConnect OS keychain unavailable',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details:
              'WalletConnect session keys fell back to unencrypted local '
              'storage because OS secure storage failed. You can retry OS '
              'keychain access from WalletConnect settings.',
          type: NotificationType.error,
        ),
      ),
    );
  }

  bool get _isCreated => _wcClient != null;
  String get _namespaceChainId => 'zenon:${getChainIdentifier()}';
  List<String> get _supportedNoMChainIds =>
      NoMChainId.values.map((NoMChainId chainId) => chainId.chain()).toList();
  bool _isSupportedChainId(String chainId) =>
      _supportedNoMChainIds.contains(chainId);

  @override
  void create() {
    if (_wcClient == null) {
      if (kWcProjectId.isEmpty) {
        _logger.warning('WalletConnect project id missing');
        return;
      }

      _wcClient = DesktopSigningWalletKit(
        core: createDesktopReownCore(projectId: kWcProjectId),
        metadata: _defaultPairingMetadata,
      );
    }

    if (!_listenersSubscribed) {
      _subscribeListeners();
    }
    _attachSecureStoreFallbackListener();
  }

  Future<bool> _retryResetLegacyPrefsScrub() {
    final Future<bool> Function({required bool reloadPrefs})? override =
        _pendingResetLegacyScrubberOverride;
    if (override != null) {
      return override(reloadPrefs: true);
    }
    return EncryptedWalletConnectStore.scrubLegacyPlaintextSharedPreferences(
      reloadPrefs: true,
    );
  }

  static File? _pendingOsPurgeMarkerFile({Directory? cacheDirectory}) {
    final Directory? dir;
    if (cacheDirectory != null) {
      dir = cacheDirectory;
    } else {
      try {
        dir = znnDefaultPaths.cache;
      } on Object {
        return null;
      }
    }
    final String sep = Platform.pathSeparator;
    return File('${dir.path}${sep}wc_pending_os_purges.json');
  }

  Future<T> _awaitWithPurgeDeadline<T>(Future<T> future) {
    final Completer<T> completer = Completer<T>();
    final Timer timer = _createTimer(_osPurgeIoTimeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('OS keychain purge timed out', _osPurgeIoTimeout),
        );
      }
    });
    unawaited(
      future.then<void>(
        (T value) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.complete(value);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        },
      ),
    );
    return completer.future;
  }

  Future<void> _awaitExistingPurgeOps(List<Future<void>> ops) async {
    if (ops.isEmpty) {
      return;
    }
    await _awaitWithPurgeDeadline(
      Future.wait<void>(
        ops.map((Future<void> f) => f.catchError((Object _) {})),
      ),
    );
  }

  Future<bool> _runTrackedFullOsPurgeIfPending(
    Future<void> Function() action, {
    int? expectedEpoch,
  }) async {
    late Completer<void> opDone;
    late Future<void> opFuture;
    while (true) {
      late List<Future<void>> conflictingOps;
      late bool shouldSkip;
      await _pendingOsPurgeMarkerMutex.protect(() async {
        if (expectedEpoch != null &&
            (!_pendingFullOsPurge ||
                _pendingFullOsPurgeEpoch != expectedEpoch)) {
          shouldSkip = true;
          conflictingOps = const <Future<void>>[];
          return;
        }
        shouldSkip = false;
        if (_inFlightFullOsPurgeOp != null ||
            _inFlightWalletOsPurgeOps.isNotEmpty) {
          conflictingOps = <Future<void>>[
            ?_inFlightFullOsPurgeOp,
            ..._inFlightWalletOsPurgeOps.values,
          ];
          return;
        }
        conflictingOps = const <Future<void>>[];
        opDone = Completer<void>();
        opFuture = opDone.future;
        unawaited(opFuture.catchError((Object _) {}));
        _inFlightFullOsPurgeOp = opFuture;
      });
      if (shouldSkip) {
        return false;
      }
      if (conflictingOps.isEmpty) {
        break;
      }
      await _awaitExistingPurgeOps(conflictingOps);
    }
    unawaited(
      Future<void>.sync(action).then<void>(
        (_) {
          if (identical(_inFlightFullOsPurgeOp, opFuture)) {
            _inFlightFullOsPurgeOp = null;
          }
          if (!opDone.isCompleted) {
            opDone.complete();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_inFlightFullOsPurgeOp, opFuture)) {
            _inFlightFullOsPurgeOp = null;
          }
          if (!opDone.isCompleted) {
            opDone.completeError(error, stackTrace);
          }
        },
      ),
    );
    await _awaitWithPurgeDeadline(opFuture);
    return true;
  }

  Future<bool> _runTrackedWalletOsPurgeIfPending(
    String walletId,
    Future<void> Function() action, {
    int? expectedEpoch,
  }) async {
    late Completer<void> opDone;
    late Future<void> opFuture;
    while (true) {
      late List<Future<void>> conflictingOps;
      late bool shouldSkip;
      await _pendingOsPurgeMarkerMutex.protect(() async {
        if (expectedEpoch != null &&
            (!_pendingWalletOsPurges.contains(walletId) ||
                _pendingWalletOsPurgeEpochs[walletId] != expectedEpoch)) {
          shouldSkip = true;
          conflictingOps = const <Future<void>>[];
          return;
        }
        shouldSkip = false;
        if (_inFlightFullOsPurgeOp != null ||
            _inFlightWalletOsPurgeOps.containsKey(walletId)) {
          conflictingOps = <Future<void>>[
            ?_inFlightFullOsPurgeOp,
            ?_inFlightWalletOsPurgeOps[walletId],
          ];
          return;
        }
        conflictingOps = const <Future<void>>[];
        opDone = Completer<void>();
        opFuture = opDone.future;
        unawaited(opFuture.catchError((Object _) {}));
        _inFlightWalletOsPurgeOps[walletId] = opFuture;
      });
      if (shouldSkip) {
        return false;
      }
      if (conflictingOps.isEmpty) {
        break;
      }
      await _awaitExistingPurgeOps(conflictingOps);
    }
    unawaited(
      Future<void>.sync(action).then<void>(
        (_) {
          if (identical(_inFlightWalletOsPurgeOps[walletId], opFuture)) {
            unawaited(_inFlightWalletOsPurgeOps.remove(walletId));
          }
          if (!opDone.isCompleted) {
            opDone.complete();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_inFlightWalletOsPurgeOps[walletId], opFuture)) {
            unawaited(_inFlightWalletOsPurgeOps.remove(walletId));
          }
          if (!opDone.isCompleted) {
            opDone.completeError(error, stackTrace);
          }
        },
      ),
    );
    await _awaitWithPurgeDeadline(opFuture);
    return true;
  }

  Future<bool> _runTrackedLegacyLoginOsPurgeIfPending(
    Future<void> Function() action, {
    int? expectedEpoch,
  }) async {
    late Completer<void> opDone;
    late Future<void> opFuture;
    while (true) {
      late List<Future<void>> conflictingOps;
      late bool shouldSkip;
      await _pendingOsPurgeMarkerMutex.protect(() async {
        if (expectedEpoch != null &&
            (!_pendingLegacyLoginOsPurge ||
                _pendingLegacyLoginOsPurgeEpoch != expectedEpoch)) {
          shouldSkip = true;
          conflictingOps = const <Future<void>>[];
          return;
        }
        shouldSkip = false;
        if (_inFlightLegacyLoginOsPurgeOp != null) {
          conflictingOps = <Future<void>>[?_inFlightLegacyLoginOsPurgeOp];
          return;
        }
        conflictingOps = const <Future<void>>[];
        opDone = Completer<void>();
        opFuture = opDone.future;
        unawaited(opFuture.catchError((Object _) {}));
        _inFlightLegacyLoginOsPurgeOp = opFuture;
      });
      if (shouldSkip) {
        return false;
      }
      if (conflictingOps.isEmpty) {
        break;
      }
      await _awaitExistingPurgeOps(conflictingOps);
    }
    unawaited(
      Future<void>.sync(action).then<void>(
        (_) {
          if (identical(_inFlightLegacyLoginOsPurgeOp, opFuture)) {
            _inFlightLegacyLoginOsPurgeOp = null;
          }
          if (!opDone.isCompleted) {
            opDone.complete();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_inFlightLegacyLoginOsPurgeOp, opFuture)) {
            _inFlightLegacyLoginOsPurgeOp = null;
          }
          if (!opDone.isCompleted) {
            opDone.completeError(error, stackTrace);
          }
        },
      ),
    );
    await _awaitWithPurgeDeadline(opFuture);
    return true;
  }

  static File? _pendingLegacyLoginOwnersFile({Directory? cacheDirectory}) {
    final Directory? dir;
    if (cacheDirectory != null) {
      dir = cacheDirectory;
    } else {
      try {
        dir = znnDefaultPaths.cache;
      } on Object {
        return null;
      }
    }
    final String sep = Platform.pathSeparator;
    return File('${dir.path}${sep}wc_pending_legacy_login_owners.json');
  }

  static Future<
    ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
  >
  _readPendingLegacyLoginState({Directory? cacheDirectory}) async {
    final File? file = _pendingLegacyLoginOwnersFile(
      cacheDirectory: cacheDirectory,
    );
    if (file == null || !file.existsSync()) {
      return (
        pendingImportOwners: <String>{},
        declinedLegacyOwners: <String>{},
        pausedImportOwners: <String>{},
        stagedSourceCleanup: <String, Set<String>>{},
        pendingSourceCleanup: <String, Set<String>>{},
      );
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is List<dynamic>) {
        // Backward compatibility with legacy list-only format.
        final Set<String> owners = <String>{};
        for (final Object? entry in decoded) {
          if (entry is String && entry.isNotEmpty) {
            owners.add(entry);
          }
        }
        return (
          pendingImportOwners: owners,
          declinedLegacyOwners: <String>{},
          pausedImportOwners: <String>{},
          stagedSourceCleanup: <String, Set<String>>{},
          pendingSourceCleanup: <String, Set<String>>{},
        );
      }
      if (decoded is! Map<String, dynamic>) {
        return (
          pendingImportOwners: <String>{},
          declinedLegacyOwners: <String>{},
          pausedImportOwners: <String>{},
          stagedSourceCleanup: <String, Set<String>>{},
          pendingSourceCleanup: <String, Set<String>>{},
        );
      }
      Set<String> parseStringSet(Object? rawList) {
        final Set<String> parsed = <String>{};
        if (rawList is List<dynamic>) {
          for (final Object? entry in rawList) {
            if (entry is String && entry.isNotEmpty) {
              parsed.add(entry);
            }
          }
        }
        return parsed;
      }

      Map<String, Set<String>> parseKeyMap(Object? rawMap) {
        final Map<String, Set<String>> parsed = <String, Set<String>>{};
        if (rawMap is! Map<dynamic, dynamic>) {
          return parsed;
        }
        for (final MapEntry<dynamic, dynamic> entry in rawMap.entries) {
          final Object? walletKey = entry.key;
          final Object? rawKeys = entry.value;
          if (walletKey is! String ||
              walletKey.isEmpty ||
              rawKeys is! List<dynamic>) {
            continue;
          }
          final Set<String> keys = <String>{};
          for (final Object? item in rawKeys) {
            if (item is String && item.isNotEmpty) {
              keys.add(item);
            }
          }
          if (keys.isNotEmpty) {
            parsed[walletKey] = keys;
          }
        }
        return parsed;
      }

      return (
        pendingImportOwners: parseStringSet(decoded['pendingImportOwners']),
        declinedLegacyOwners: parseStringSet(decoded['declinedLegacyOwners']),
        pausedImportOwners: parseStringSet(decoded['pausedImportOwners']),
        stagedSourceCleanup: parseKeyMap(decoded['stagedSourceCleanup']),
        pendingSourceCleanup: parseKeyMap(decoded['pendingSourceCleanup']),
      );
    } on Object {
      return (
        pendingImportOwners: <String>{},
        declinedLegacyOwners: <String>{},
        pausedImportOwners: <String>{},
        stagedSourceCleanup: <String, Set<String>>{},
        pendingSourceCleanup: <String, Set<String>>{},
      );
    }
  }

  Future<bool> _persistPendingLegacyLoginState({
    required Set<String> pendingImportOwners,
    required Map<String, Set<String>> stagedSourceCleanup,
    required Map<String, Set<String>> pendingSourceCleanup,
    Set<String> declinedLegacyOwners = const <String>{},
    Set<String> pausedImportOwners = const <String>{},
    Directory? cacheDirectory,
  }) async {
    final Future<bool> Function({
      required Set<String> pendingImportOwners,
      required Set<String> declinedLegacyOwners,
      required Set<String> pausedImportOwners,
      required Map<String, Set<String>> stagedSourceCleanup,
      required Map<String, Set<String>> pendingSourceCleanup,
      Directory? cacheDirectory,
    })?
    override = _pendingLegacyLoginStateWriterOverride;
    if (override != null) {
      return await override(
        pendingImportOwners: pendingImportOwners,
        declinedLegacyOwners: declinedLegacyOwners,
        pausedImportOwners: pausedImportOwners,
        stagedSourceCleanup: stagedSourceCleanup,
        pendingSourceCleanup: pendingSourceCleanup,
        cacheDirectory: cacheDirectory,
      );
    }
    return await _writePendingLegacyLoginState(
      pendingImportOwners: pendingImportOwners,
      declinedLegacyOwners: declinedLegacyOwners,
      pausedImportOwners: pausedImportOwners,
      stagedSourceCleanup: stagedSourceCleanup,
      pendingSourceCleanup: pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  }

  static Future<bool> _writePendingLegacyLoginState({
    required Set<String> pendingImportOwners,
    required Map<String, Set<String>> stagedSourceCleanup,
    required Map<String, Set<String>> pendingSourceCleanup,
    Set<String> declinedLegacyOwners = const <String>{},
    Set<String> pausedImportOwners = const <String>{},
    Directory? cacheDirectory,
  }) async {
    final File? file = _pendingLegacyLoginOwnersFile(
      cacheDirectory: cacheDirectory,
    );
    if (file == null) {
      return false;
    }
    Map<String, List<String>> encodeKeyMap(Map<String, Set<String>> source) {
      final Map<String, List<String>> encoded = <String, List<String>>{};
      final List<String> walletIds = source.keys.toList()..sort();
      for (final String walletId in walletIds) {
        final Set<String>? keys = source[walletId];
        if (keys == null || keys.isEmpty) {
          continue;
        }
        final List<String> sortedKeys = keys.toList()..sort();
        encoded[walletId] = sortedKeys;
      }
      return encoded;
    }

    final Map<String, List<String>> encodedStaged = encodeKeyMap(
      stagedSourceCleanup,
    );
    final Map<String, List<String>> encodedCleanup = encodeKeyMap(
      pendingSourceCleanup,
    );
    if (pendingImportOwners.isEmpty &&
        declinedLegacyOwners.isEmpty &&
        pausedImportOwners.isEmpty &&
        encodedStaged.isEmpty &&
        encodedCleanup.isEmpty) {
      try {
        if (file.existsSync()) {
          await file.delete();
          EncryptedWalletConnectStore.syncContainingDirectory(
            file.parent,
            throwOnError: true,
          );
        }
        return true;
      } on Object {
        return false;
      }
    }
    File? tmp;
    try {
      await file.parent.create(recursive: true);
      tmp = File(
        '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
      );
      final List<String> sortedOwners = pendingImportOwners.toList()..sort();
      final List<String> sortedDeclined = declinedLegacyOwners.toList()..sort();
      final List<String> sortedPaused = pausedImportOwners.toList()..sort();
      await tmp.writeAsString(
        jsonEncode(<String, dynamic>{
          'pendingImportOwners': sortedOwners,
          if (sortedDeclined.isNotEmpty) 'declinedLegacyOwners': sortedDeclined,
          if (sortedPaused.isNotEmpty) 'pausedImportOwners': sortedPaused,
          if (encodedStaged.isNotEmpty) 'stagedSourceCleanup': encodedStaged,
          'pendingSourceCleanup': encodedCleanup,
        }),
        flush: true,
      );
      await tmp.rename(file.path);
      tmp = null;
      EncryptedWalletConnectStore.syncContainingDirectory(
        file.parent,
        throwOnError: true,
      );
      return true;
    } on Object {
      if (tmp != null) {
        try {
          if (tmp.existsSync()) {
            await tmp.delete();
          }
        } on Object {
          // Best-effort temp cleanup.
        }
      }
      return false;
    }
  }

  Future<bool> _setPendingLegacyLoginImportOwner({
    required String normalizedWalletId,
    required bool pending,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    if (pending &&
        (state.declinedLegacyOwners.contains(normalizedWalletId) ||
            state.pausedImportOwners.contains(normalizedWalletId))) {
      return true;
    }
    final bool changed = pending
        ? state.pendingImportOwners.add(normalizedWalletId)
        : state.pendingImportOwners.remove(normalizedWalletId);
    if (!changed) {
      return true;
    }
    return await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  });

  /// Records that the user explicitly canceled (`errSecUserCanceled` / `-128`)
  /// the one-time legacy macOS login Keychain import for [normalizedWalletId]:
  /// stops future unlock prompts while keeping the wallet marked so a later
  /// cold `deleteWalletStore` still purges the un-imported legacy login
  /// Keychain entries.
  Future<bool> _markLegacyLoginImportDeclined({
    required String normalizedWalletId,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    state.pendingImportOwners.remove(normalizedWalletId);
    state.pausedImportOwners.remove(normalizedWalletId);
    state.stagedSourceCleanup.remove(normalizedWalletId);
    state.declinedLegacyOwners.add(normalizedWalletId);
    return await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  });

  /// Records that the one-time legacy macOS login Keychain import hit an
  /// ambiguous authorization/authentication failure (`errSecAuthFailed` /
  /// `-25293`) for [normalizedWalletId]: pauses automatic unlock prompts while
  /// preserving all sessions, pairings, `pendingLegacyLoginKeychainMigration`,
  /// and cold-delete legacy Keychain purge eligibility until the user retries
  /// explicitly.
  Future<bool> _markLegacyLoginImportPaused({
    required String normalizedWalletId,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    state.pendingImportOwners.remove(normalizedWalletId);
    state.stagedSourceCleanup.remove(normalizedWalletId);
    state.pausedImportOwners.add(normalizedWalletId);
    return await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  });

  Future<bool> _clearLegacyLoginImportPaused({
    required String normalizedWalletId,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    final bool removedPaused = state.pausedImportOwners.remove(
      normalizedWalletId,
    );
    final bool removedPending = state.pendingImportOwners.remove(
      normalizedWalletId,
    );
    if (!removedPaused && !removedPending) {
      return true;
    }
    return await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  });

  /// Phase 1 of durable legacy login-Keychain cleanup: records exact source
  /// bucket keys under `stagedSourceCleanup` BEFORE importing into
  /// [EncryptedWalletConnectStore]. Staged entries are never eligible for
  /// source-only deletion until promoted after verified import and live sync.
  Future<bool> _stagePendingLegacyLoginSourceCleanup({
    required String normalizedWalletId,
    required Iterable<String> legacyKeys,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    state.pendingImportOwners.add(normalizedWalletId);
    final Set<String> staged = state.stagedSourceCleanup.putIfAbsent(
      normalizedWalletId,
      () => <String>{},
    );
    for (final String key in legacyKeys) {
      if (key.isNotEmpty) {
        staged.add(key);
      }
    }
    if (staged.isEmpty) {
      state.stagedSourceCleanup.remove(normalizedWalletId);
    }
    return await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
  });

  /// Phase 2 of durable legacy login-Keychain cleanup: promotes staged keys to
  /// `pendingSourceCleanup` AFTER verified encrypted import and live keyChain
  /// sync succeed, and BEFORE clearing `pendingLegacyLoginKeychainMigration`.
  Future<({bool persisted, Set<String> keys})>
  _promoteStagedLegacyLoginToSourceCleanup({
    required String normalizedWalletId,
    required Iterable<String> legacyKeys,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    state.pendingImportOwners.remove(normalizedWalletId);
    state.declinedLegacyOwners.remove(normalizedWalletId);
    state.pausedImportOwners.remove(normalizedWalletId);
    final Set<String>? previouslyStaged = state.stagedSourceCleanup.remove(
      normalizedWalletId,
    );
    final Set<String> mergedKeys = state.pendingSourceCleanup.putIfAbsent(
      normalizedWalletId,
      () => <String>{},
    );
    if (previouslyStaged != null) {
      mergedKeys.addAll(previouslyStaged);
    }
    for (final String key in legacyKeys) {
      if (key.isNotEmpty) {
        mergedKeys.add(key);
      }
    }
    if (mergedKeys.isEmpty) {
      state.pendingSourceCleanup.remove(normalizedWalletId);
    }
    final bool persisted = await _persistPendingLegacyLoginState(
      pendingImportOwners: state.pendingImportOwners,
      declinedLegacyOwners: state.declinedLegacyOwners,
      pausedImportOwners: state.pausedImportOwners,
      stagedSourceCleanup: state.stagedSourceCleanup,
      pendingSourceCleanup: state.pendingSourceCleanup,
      cacheDirectory: cacheDirectory,
    );
    return (persisted: persisted, keys: Set<String>.from(mergedKeys));
  });

  Future<void> _clearPendingLegacyLoginSourceCleanup({
    required String normalizedWalletId,
    required Iterable<String> deletedKeys,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    final Set<String>? existing =
        state.pendingSourceCleanup[normalizedWalletId];
    if (existing == null) {
      return;
    }
    bool changed = false;
    for (final String key in deletedKeys) {
      if (existing.remove(key)) {
        changed = true;
      }
    }
    if (existing.isEmpty) {
      state.pendingSourceCleanup.remove(normalizedWalletId);
      changed = true;
    }
    if (changed) {
      await _persistPendingLegacyLoginState(
        pendingImportOwners: state.pendingImportOwners,
        declinedLegacyOwners: state.declinedLegacyOwners,
        pausedImportOwners: state.pausedImportOwners,
        stagedSourceCleanup: state.stagedSourceCleanup,
        pendingSourceCleanup: state.pendingSourceCleanup,
        cacheDirectory: cacheDirectory,
      );
    }
  });

  Future<void> _clearPendingLegacyLoginWalletState({
    required String normalizedWalletId,
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    state = await _readPendingLegacyLoginState(cacheDirectory: cacheDirectory);
    final bool removedOwner = state.pendingImportOwners.remove(
      normalizedWalletId,
    );
    final bool removedDeclined = state.declinedLegacyOwners.remove(
      normalizedWalletId,
    );
    final bool removedPaused = state.pausedImportOwners.remove(
      normalizedWalletId,
    );
    final bool removedStaged =
        state.stagedSourceCleanup.remove(normalizedWalletId) != null;
    final bool removedCleanup =
        state.pendingSourceCleanup.remove(normalizedWalletId) != null;
    if (removedOwner ||
        removedDeclined ||
        removedPaused ||
        removedStaged ||
        removedCleanup) {
      await _persistPendingLegacyLoginState(
        pendingImportOwners: state.pendingImportOwners,
        declinedLegacyOwners: state.declinedLegacyOwners,
        pausedImportOwners: state.pausedImportOwners,
        stagedSourceCleanup: state.stagedSourceCleanup,
        pendingSourceCleanup: state.pendingSourceCleanup,
        cacheDirectory: cacheDirectory,
      );
    }
  });

  Future<void> _clearAllPendingLegacyLoginOwners({
    Directory? cacheDirectory,
  }) => _pendingLegacyLoginOwnersMutex.protect(() async {
    await _persistPendingLegacyLoginState(
      pendingImportOwners: const <String>{},
      stagedSourceCleanup: const <String, Set<String>>{},
      pendingSourceCleanup: const <String, Set<String>>{},
      cacheDirectory: cacheDirectory,
    );
  });

  Future<bool> _persistPendingOsPurgeMarker({
    required bool fullPurge,
    required bool legacyLoginPurge,
    required Set<String> wallets,
    Directory? cacheDirectory,
  }) async {
    final Future<bool> Function({
      required bool fullPurge,
      required bool legacyLoginPurge,
      required Set<String> wallets,
      Directory? cacheDirectory,
    })?
    override = _pendingOsPurgeMarkerWriterOverride;
    if (override != null) {
      return await override(
        fullPurge: fullPurge,
        legacyLoginPurge: legacyLoginPurge,
        wallets: wallets,
        cacheDirectory: cacheDirectory,
      );
    }
    return await _writePendingOsPurgeMarker(
      fullPurge: fullPurge,
      legacyLoginPurge: legacyLoginPurge,
      wallets: wallets,
      cacheDirectory: cacheDirectory,
    );
  }

  static Future<({bool fullPurge, bool legacyLoginPurge, Set<String> wallets})>
  _readPendingOsPurgeMarker({Directory? cacheDirectory}) async {
    final File? file = _pendingOsPurgeMarkerFile(
      cacheDirectory: cacheDirectory,
    );
    if (file == null || !file.existsSync()) {
      return (fullPurge: false, legacyLoginPurge: false, wallets: <String>{});
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return (fullPurge: false, legacyLoginPurge: false, wallets: <String>{});
      }
      final bool fullPurge = decoded['fullPurge'] == true;
      final bool legacyLoginPurge = decoded['legacyLoginPurge'] == true;
      final Set<String> wallets = <String>{};
      final Object? rawWallets = decoded['wallets'];
      if (rawWallets is List<dynamic>) {
        for (final Object? entry in rawWallets) {
          if (entry is String && entry.isNotEmpty) {
            wallets.add(entry);
          }
        }
      }
      return (
        fullPurge: fullPurge,
        legacyLoginPurge: legacyLoginPurge,
        wallets: wallets,
      );
    } on Object {
      return (fullPurge: false, legacyLoginPurge: false, wallets: <String>{});
    }
  }

  static Future<bool> _writePendingOsPurgeMarker({
    required bool fullPurge,
    required bool legacyLoginPurge,
    required Set<String> wallets,
    Directory? cacheDirectory,
  }) async {
    final File? file = _pendingOsPurgeMarkerFile(
      cacheDirectory: cacheDirectory,
    );
    if (file == null) {
      return false;
    }
    if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
      try {
        if (file.existsSync()) {
          await file.delete();
          EncryptedWalletConnectStore.syncContainingDirectory(
            file.parent,
            throwOnError: true,
          );
        }
        return true;
      } on Object {
        return false;
      }
    }
    File? tmp;
    try {
      await file.parent.create(recursive: true);
      tmp = File(
        '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
      );
      final List<String> sortedWallets = wallets.toList()..sort();
      await tmp.writeAsString(
        jsonEncode(<String, dynamic>{
          'fullPurge': fullPurge,
          'legacyLoginPurge': legacyLoginPurge,
          'wallets': sortedWallets,
        }),
        flush: true,
      );
      await tmp.rename(file.path);
      tmp = null;
      EncryptedWalletConnectStore.syncContainingDirectory(
        file.parent,
        throwOnError: true,
      );
      return true;
    } on Object {
      if (tmp != null) {
        try {
          if (tmp.existsSync()) {
            await tmp.delete();
          }
        } on Object {
          // Best-effort temp cleanup.
        }
      }
      return false;
    }
  }

  Future<void> _mergeDiskPendingOsPurgesLocked({
    Directory? cacheDirectory,
  }) async {
    final ({bool fullPurge, bool legacyLoginPurge, Set<String> wallets}) disk =
        await _readPendingOsPurgeMarker(cacheDirectory: cacheDirectory);
    if (disk.fullPurge && !_pendingFullOsPurge) {
      _pendingFullOsPurge = true;
      _pendingFullOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
    }
    if (disk.legacyLoginPurge && !_pendingLegacyLoginOsPurge) {
      _pendingLegacyLoginOsPurge = true;
      _pendingLegacyLoginOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
    }
    for (final String walletId in disk.wallets) {
      if (_pendingWalletOsPurges.add(walletId)) {
        _pendingWalletOsPurgeEpochs[walletId] = ++_pendingOsPurgeEpochCounter;
      }
    }
  }

  Future<
    ({
      bool fullPurge,
      bool legacyLoginPurge,
      Set<String> wallets,
      int fullPurgeEpoch,
      int legacyLoginPurgeEpoch,
      Map<String, int> walletEpochs,
    })
  >
  _snapshotPendingOsPurges({Directory? cacheDirectory}) =>
      _pendingOsPurgeMarkerMutex.protect(() async {
        await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
        return (
          fullPurge: _pendingFullOsPurge,
          legacyLoginPurge: _pendingLegacyLoginOsPurge,
          wallets: Set<String>.from(_pendingWalletOsPurges),
          fullPurgeEpoch: _pendingFullOsPurgeEpoch,
          legacyLoginPurgeEpoch: _pendingLegacyLoginOsPurgeEpoch,
          walletEpochs: Map<String, int>.from(_pendingWalletOsPurgeEpochs),
        );
      });

  bool _isWalletBlockedByPendingOsPurge(String normalizedWalletId) =>
      _pendingFullOsPurge ||
      _pendingWalletOsPurges.contains(normalizedWalletId) ||
      _inFlightFullOsPurgeOp != null ||
      _inFlightWalletOsPurgeOps.containsKey(normalizedWalletId);

  Future<bool> _recordPendingOsKeychainPurge({
    String? walletId,
    bool fullPurge = false,
    bool legacyLoginPurge = false,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    if (fullPurge) {
      _pendingFullOsPurge = true;
      _pendingFullOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
    }
    if (legacyLoginPurge) {
      _pendingLegacyLoginOsPurge = true;
      _pendingLegacyLoginOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
    }
    if (walletId != null && walletId.isNotEmpty) {
      _pendingWalletOsPurges.add(walletId);
      _pendingWalletOsPurgeEpochs[walletId] = ++_pendingOsPurgeEpochCounter;
    }
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: _pendingFullOsPurge,
      legacyLoginPurge: _pendingLegacyLoginOsPurge,
      wallets: _pendingWalletOsPurges,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted) {
      _logger.warning(
        'Failed persisting wc_pending_os_purges.json marker; retaining exact '
        'OS keychain purge target in memory for retry',
      );
    }
    return persisted;
  });

  Future<
    ({
      bool persisted,
      int walletEpoch,
      int? legacyLoginPurgeEpoch,
    })
  >
  _recordPendingWalletPurgeBeforeDelete({
    required String walletId,
    required bool includeLegacyLoginPurge,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    _pendingWalletOsPurges.add(walletId);
    final int walletEpoch = ++_pendingOsPurgeEpochCounter;
    _pendingWalletOsPurgeEpochs[walletId] = walletEpoch;
    int? legacyEpoch;
    if (includeLegacyLoginPurge) {
      _pendingLegacyLoginOsPurge = true;
      _pendingLegacyLoginOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
      legacyEpoch = _pendingLegacyLoginOsPurgeEpoch;
    }
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: _pendingFullOsPurge,
      legacyLoginPurge: _pendingLegacyLoginOsPurge,
      wallets: _pendingWalletOsPurges,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted && includeLegacyLoginPurge) {
      _hasPendingOsKeychainPurges = true;
      _logger.warning(
        'Failed persisting pre-deletion OS purge marker for $walletId; '
        'retaining purge targets in memory for retry',
      );
    }
    return (
      persisted: persisted,
      walletEpoch: walletEpoch,
      legacyLoginPurgeEpoch: legacyEpoch,
    );
  });

  Future<
    ({
      bool persisted,
      int fullPurgeEpoch,
      int? legacyLoginPurgeEpoch,
      Map<String, int> walletEpochs,
    })
  >
  _recordPendingFullPurgeBeforeRun({
    required bool includeLegacyLoginPurge,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    _pendingFullOsPurge = true;
    _pendingFullOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
    final int fullEpoch = _pendingFullOsPurgeEpoch;
    int? legacyEpoch;
    if (includeLegacyLoginPurge) {
      _pendingLegacyLoginOsPurge = true;
      _pendingLegacyLoginOsPurgeEpoch = ++_pendingOsPurgeEpochCounter;
      legacyEpoch = _pendingLegacyLoginOsPurgeEpoch;
    }
    final Map<String, int> capturedWalletEpochs = Map<String, int>.from(
      _pendingWalletOsPurgeEpochs,
    );
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: _pendingFullOsPurge,
      legacyLoginPurge: _pendingLegacyLoginOsPurge,
      wallets: _pendingWalletOsPurges,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted) {
      _logger.warning(
        'Failed persisting pre-purge fullPurge marker; retaining full OS '
        'keychain purge target in memory for retry',
      );
    }
    return (
      persisted: persisted,
      fullPurgeEpoch: fullEpoch,
      legacyLoginPurgeEpoch: legacyEpoch,
      walletEpochs: capturedWalletEpochs,
    );
  });

  Future<void> _removePendingOsKeychainPurge({
    required String walletId,
    required int? expectedEpoch,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    if (!_pendingWalletOsPurges.contains(walletId)) {
      return;
    }
    final int? currentEpoch = _pendingWalletOsPurgeEpochs[walletId];
    if (expectedEpoch != null && currentEpoch != expectedEpoch) {
      return;
    }
    final Set<String> nextWallets = Set<String>.from(_pendingWalletOsPurges)
      ..remove(walletId);
    // Persist the retirement BEFORE clearing in-memory state so a failed
    // marker update never reopens the namespace while the stale marker stays
    // on disk.
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: _pendingFullOsPurge,
      legacyLoginPurge: _pendingLegacyLoginOsPurge,
      wallets: nextWallets,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted) {
      _hasPendingOsKeychainPurges = true;
      return;
    }
    _pendingWalletOsPurges.remove(walletId);
    _pendingWalletOsPurgeEpochs.remove(walletId);
    if (!_pendingFullOsPurge &&
        !_pendingLegacyLoginOsPurge &&
        _pendingWalletOsPurges.isEmpty) {
      _hasPendingOsKeychainPurges = false;
    }
  });

  Future<void> _retireVerifiedFullOsKeychainPurge({
    required int expectedFullPurgeEpoch,
    required Map<String, int> verifiedWalletEpochs,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    final bool nextFull =
        _pendingFullOsPurge &&
        _pendingFullOsPurgeEpoch != expectedFullPurgeEpoch;
    final Set<String> nextWallets = Set<String>.from(_pendingWalletOsPurges);
    final List<String> walletsToRemove = <String>[];
    for (final MapEntry<String, int> entry in verifiedWalletEpochs.entries) {
      if (_pendingWalletOsPurgeEpochs[entry.key] == entry.value &&
          nextWallets.remove(entry.key)) {
        walletsToRemove.add(entry.key);
      }
    }
    final bool changed =
        nextFull != _pendingFullOsPurge || walletsToRemove.isNotEmpty;
    if (!changed) {
      return;
    }
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: nextFull,
      legacyLoginPurge: _pendingLegacyLoginOsPurge,
      wallets: nextWallets,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted) {
      _hasPendingOsKeychainPurges = true;
      return;
    }
    _pendingFullOsPurge = nextFull;
    for (final String walletId in walletsToRemove) {
      _pendingWalletOsPurges.remove(walletId);
      _pendingWalletOsPurgeEpochs.remove(walletId);
    }
    if (!_pendingFullOsPurge &&
        !_pendingLegacyLoginOsPurge &&
        _pendingWalletOsPurges.isEmpty) {
      _hasPendingOsKeychainPurges = false;
    }
  });

  Future<void> _retireVerifiedLegacyLoginOsPurge({
    required int expectedEpoch,
    Directory? cacheDirectory,
  }) => _pendingOsPurgeMarkerMutex.protect(() async {
    await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
    if (!_pendingLegacyLoginOsPurge ||
        _pendingLegacyLoginOsPurgeEpoch != expectedEpoch) {
      return;
    }
    final bool persisted = await _persistPendingOsPurgeMarker(
      fullPurge: _pendingFullOsPurge,
      legacyLoginPurge: false,
      wallets: _pendingWalletOsPurges,
      cacheDirectory: cacheDirectory,
    );
    if (!persisted) {
      _hasPendingOsKeychainPurges = true;
      return;
    }
    _pendingLegacyLoginOsPurge = false;
    if (!_pendingFullOsPurge &&
        !_pendingLegacyLoginOsPurge &&
        _pendingWalletOsPurges.isEmpty) {
      _hasPendingOsKeychainPurges = false;
    }
  });

  void _schedulePendingOsPurgeDrain({
    required Directory? cacheDirectory,
    required FlutterSecureStorage osDelegate,
  }) {
    if (_isDisposed || _pendingOsPurgeDrainInFlight != null) {
      return;
    }
    late final Future<void> task;
    task =
        _drainPendingOsKeychainPurges(
              cacheDirectory: cacheDirectory,
              secureStorageOverride: osDelegate,
            )
            .then<void>((_) {
              if (!_isDisposed) {
                _syncFallbackWarningState();
              }
            })
            .whenComplete(() {
              if (identical(_pendingOsPurgeDrainInFlight, task)) {
                _pendingOsPurgeDrainInFlight = null;
              }
            });
    _pendingOsPurgeDrainInFlight = task;
    unawaited(task);
  }

  Future<
    ({
      bool allDrained,
      bool allActionableDrained,
      bool pendingFullPurge,
      bool pendingLegacyLoginPurge,
      Set<String> pendingWallets,
    })
  >
  _drainPendingOsKeychainPurges({
    Directory? cacheDirectory,
    FlutterSecureStorage? secureStorageOverride,
  }) async {
    final ({
      bool fullPurge,
      bool legacyLoginPurge,
      Set<String> wallets,
      int fullPurgeEpoch,
      int legacyLoginPurgeEpoch,
      Map<String, int> walletEpochs,
    })
    snapshot = await _snapshotPendingOsPurges(cacheDirectory: cacheDirectory);
    if (!snapshot.fullPurge &&
        !snapshot.legacyLoginPurge &&
        snapshot.wallets.isEmpty) {
      _hasPendingOsKeychainPurges = false;
      return (
        allDrained: true,
        allActionableDrained: true,
        pendingFullPurge: false,
        pendingLegacyLoginPurge: false,
        pendingWallets: const <String>{},
      );
    }
    final FlutterSecureStorage osDelegate =
        secureStorageOverride ??
        MacOsKeychainFallbackSecureStorage(allowLegacyLoginKeychain: false);
    bool anyActionableError = false;
    bool fullPurgeVerified = false;
    bool legacyLoginPurgeVerified = false;
    final Map<String, int> verifiedPurgedEpochs = <String, int>{};

    if (snapshot.fullPurge) {
      try {
        final bool ran = await _runTrackedFullOsPurgeIfPending(
          () => WalletScopedSecureStorage.purgeAllWalletConnectEntries(
            osDelegate,
          ),
          expectedEpoch: snapshot.fullPurgeEpoch,
        );
        if (ran) {
          fullPurgeVerified = true;
        }
      } on Object catch (error) {
        if (!MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(
          error,
        )) {
          anyActionableError = true;
        }
      }
    } else if (snapshot.wallets.isNotEmpty) {
      for (final String deletedWalletId in snapshot.wallets) {
        final int? capturedEpoch = snapshot.walletEpochs[deletedWalletId];
        if (capturedEpoch == null) {
          continue;
        }
        try {
          final WalletScopedSecureStorage scopedOs = WalletScopedSecureStorage(
            walletId: deletedWalletId,
            delegate: osDelegate,
          );
          final bool ran = await _runTrackedWalletOsPurgeIfPending(
            deletedWalletId,
            scopedOs.deleteAll,
            expectedEpoch: capturedEpoch,
          );
          if (ran) {
            verifiedPurgedEpochs[deletedWalletId] = capturedEpoch;
          }
        } on Object catch (error) {
          if (!MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(
            error,
          )) {
            anyActionableError = true;
          }
        }
      }
    }

    if (snapshot.legacyLoginPurge) {
      if (osDelegate is MacOsKeychainFallbackSecureStorage) {
        try {
          final bool ran = await _runTrackedLegacyLoginOsPurgeIfPending(
            osDelegate.purgeLegacyLoginKeychainWalletConnectEntries,
            expectedEpoch: snapshot.legacyLoginPurgeEpoch,
          );
          if (ran) {
            legacyLoginPurgeVerified = true;
          }
        } on Object {
          anyActionableError = true;
        }
      } else {
        anyActionableError = true;
      }
    }

    return await _pendingOsPurgeMarkerMutex.protect(() async {
      await _mergeDiskPendingOsPurgesLocked(cacheDirectory: cacheDirectory);
      bool nextFull = _pendingFullOsPurge;
      bool nextLegacy = _pendingLegacyLoginOsPurge;
      final Set<String> nextWallets = Set<String>.from(_pendingWalletOsPurges);
      final List<String> walletsToRemove = <String>[];
      if (fullPurgeVerified) {
        if (_pendingFullOsPurgeEpoch == snapshot.fullPurgeEpoch) {
          nextFull = false;
        }
        for (final MapEntry<String, int> entry
            in snapshot.walletEpochs.entries) {
          if (_pendingWalletOsPurgeEpochs[entry.key] == entry.value &&
              nextWallets.remove(entry.key)) {
            walletsToRemove.add(entry.key);
          }
        }
      } else {
        for (final MapEntry<String, int> entry
            in verifiedPurgedEpochs.entries) {
          if (_pendingWalletOsPurgeEpochs[entry.key] == entry.value &&
              nextWallets.remove(entry.key)) {
            walletsToRemove.add(entry.key);
          }
        }
      }
      if (legacyLoginPurgeVerified &&
          _pendingLegacyLoginOsPurgeEpoch == snapshot.legacyLoginPurgeEpoch) {
        nextLegacy = false;
      }
      // Persist retirement BEFORE mutating in-memory targets so a failed
      // marker update keeps every covered namespace blocked until durable.
      final bool persisted = await _persistPendingOsPurgeMarker(
        fullPurge: nextFull,
        legacyLoginPurge: nextLegacy,
        wallets: nextWallets,
        cacheDirectory: cacheDirectory,
      );
      if (persisted) {
        _pendingFullOsPurge = nextFull;
        _pendingLegacyLoginOsPurge = nextLegacy;
        for (final String walletId in walletsToRemove) {
          _pendingWalletOsPurges.remove(walletId);
          _pendingWalletOsPurgeEpochs.remove(walletId);
        }
      } else {
        anyActionableError = true;
      }
      final bool hasRemaining =
          _pendingFullOsPurge ||
          _pendingLegacyLoginOsPurge ||
          _pendingWalletOsPurges.isNotEmpty;
      final bool newTargetArrivedDuringDrain =
          (_pendingFullOsPurge &&
              _pendingFullOsPurgeEpoch != snapshot.fullPurgeEpoch) ||
          (_pendingLegacyLoginOsPurge &&
              _pendingLegacyLoginOsPurgeEpoch !=
                  snapshot.legacyLoginPurgeEpoch) ||
          _pendingWalletOsPurges.any(
            (String id) =>
                !snapshot.walletEpochs.containsKey(id) ||
                _pendingWalletOsPurgeEpochs[id] != snapshot.walletEpochs[id],
          );
      if (!hasRemaining) {
        _hasPendingOsKeychainPurges = false;
      } else if (anyActionableError || _pendingLegacyLoginOsPurge) {
        _hasPendingOsKeychainPurges = true;
      } else if (!newTargetArrivedDuringDrain) {
        // Every remaining pending target failed solely with
        // errSecMissingEntitlement (-34018) and the marker persisted cleanly.
        _hasPendingOsKeychainPurges = false;
      }
      return (
        allDrained: !hasRemaining,
        allActionableDrained:
            !anyActionableError &&
            !_pendingLegacyLoginOsPurge &&
            !newTargetArrivedDuringDrain &&
            !_hasPendingOsKeychainPurges,
        pendingFullPurge: _pendingFullOsPurge,
        pendingLegacyLoginPurge: _pendingLegacyLoginOsPurge,
        pendingWallets: Set<String>.from(_pendingWalletOsPurges),
      );
    });
  }

  Future<void> _protectSessionWhenNoRekeyActive(
    Future<void> Function() action,
  ) async {
    while (true) {
      Completer<void>? activeRekey;
      final bool completed = await _walletSessionMutex.protect(() async {
        if (_isDisposed) {
          return true;
        }
        if (_activeRekeyDone != null) {
          activeRekey = _activeRekeyDone;
          return false;
        }
        await action();
        return true;
      });
      if (completed) {
        return;
      }
      await activeRekey?.future;
    }
  }

  /// Opens the per-wallet encrypted WalletConnect store for [walletId] and
  /// binds a wallet-scoped OS secure storage namespace
  /// (`wc_wallet_<walletId>:`) using [walletId] (the wallet base address) as
  /// the consistent wallet owner identity across both stores so password
  /// rotations never orphan OS keychain credentials.
  @override
  Future<void> unlockForWallet({
    required String walletId,
    required List<int> encryptionKey,
    bool allowLegacyPlaintextMigration = false,
    Directory? cacheDirectory,
    bool startBackgroundInit = true,
    bool Function()? isSessionStillValid,
    @visibleForTesting FlutterSecureStorage? secureStorageOverride,
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
    @visibleForTesting
    Future<bool> Function({required bool reloadPrefs})? legacyScrubberOverride,
    @visibleForTesting
    ReownWalletKit Function(IReownCore core)? walletKitBuilder,
    @visibleForTesting String? projectIdOverride,
  }) async {
    bool isCallerSessionValid() =>
        !_isDisposed && (isSessionStillValid == null || isSessionStillValid());

    ({
      EncryptedWalletConnectStore store,
      String walletId,
      int sessionEpoch,
      MacOsKeychainFallbackSecureStorage osDelegate,
      Directory? cacheDirectory,
    })?
    pendingLegacyLoginMigration;
    ({
      String walletId,
      int sessionEpoch,
      MacOsKeychainFallbackSecureStorage osDelegate,
      Set<String> legacyKeys,
      Directory? cacheDirectory,
    })?
    pendingLegacyLoginSourceCleanup;
    ({Directory? cacheDirectory, FlutterSecureStorage osDelegate})?
    pendingOsPurgeDrain;
    bool notifyDeclinedOnUnlock = false;

    await _protectSessionWhenNoRekeyActive(() async {
      if (!isCallerSessionValid()) {
        return;
      }
      final String normalizedId = EncryptedWalletConnectStore.normalizeWalletId(
        walletId,
      );
      await _teardownActiveSessionLocked();

      final EncryptedWalletConnectStore encryptedStore =
          EncryptedWalletConnectStore(
            walletId: normalizedId,
            encryptionKey: encryptionKey,
            cacheDirectory: cacheDirectory,
            allowLegacyPlaintextMigration: allowLegacyPlaintextMigration,
            legacyPrefsStoreOverride: legacyPrefsStoreOverride,
            legacyScrubberOverride: legacyScrubberOverride,
          );
      try {
        await encryptedStore.init();
      } on Object catch (error, stackTrace) {
        try {
          await encryptedStore.close();
        } on Object {
          // Best-effort close of partially initialized store.
        }
        _logger.warning(
          'Encrypted WalletConnect store initialization failed; leaving '
          'WalletConnect unavailable for this session without blocking wallet '
          'unlock',
          error,
          stackTrace,
        );
        if (isCallerSessionValid()) {
          _unavailableStoreWalletId = normalizedId;
          _notifyEncryptedStoreUnavailable();
          _syncFallbackWarningState();
        }
        return;
      }

      if (!isCallerSessionValid()) {
        await encryptedStore.close();
        return;
      }

      try {
        _activeCacheDirectory = cacheDirectory;
        _activeOsStorageOverride = secureStorageOverride;

        final FlutterSecureStorage osDelegate =
            secureStorageOverride ??
            MacOsKeychainFallbackSecureStorage(allowLegacyLoginKeychain: false);
        // Snapshot persisted pending OS purges locally inside the session mutex
        // so PurgeGatedSecureStorage immediately blocks any covered namespace,
        // while deferring actual OS Keychain I/O outside the mutex so stalled
        // Keychain prompts never wedge lock/switch transitions.
        final ({
          bool fullPurge,
          bool legacyLoginPurge,
          Set<String> wallets,
          int fullPurgeEpoch,
          int legacyLoginPurgeEpoch,
          Map<String, int> walletEpochs,
        })
        pendingPurges = await _snapshotPendingOsPurges(
          cacheDirectory: cacheDirectory,
        );
        if (pendingPurges.fullPurge ||
            pendingPurges.legacyLoginPurge ||
            pendingPurges.wallets.isNotEmpty) {
          pendingOsPurgeDrain = (
            cacheDirectory: cacheDirectory,
            osDelegate: osDelegate,
          );
        }
        if (!isCallerSessionValid()) {
          pendingOsPurgeDrain = null;
          await encryptedStore.close();
          return;
        }

        encryptedStore.hasPendingLegacyPlaintextCleanupListenable.addListener(
          _syncFallbackWarningState,
        );

        final String effectiveProjectId = projectIdOverride ?? kWcProjectId;
        if (effectiveProjectId.isEmpty && walletKitBuilder == null) {
          _activeEncryptedStore = encryptedStore;
          _activeWalletId = normalizedId;
          _syncFallbackWarningState();
          _logger.warning('WalletConnect project id missing');
          return;
        }

        bool hasPendingLegacyLogin =
            encryptedStore.hasPendingLegacyLoginKeychainMigration;
        Set<String> pendingLegacySourceKeys = const <String>{};
        bool suppressAutoLegacyMigration = false;
        bool pausedLegacyImportOnUnlock = false;
        if (osDelegate is MacOsKeychainFallbackSecureStorage &&
            osDelegate.isMacOs) {
          final ({
            Set<String> pendingImportOwners,
            Set<String> declinedLegacyOwners,
            Set<String> pausedImportOwners,
            Map<String, Set<String>> stagedSourceCleanup,
            Map<String, Set<String>> pendingSourceCleanup,
          })
          legacyState = await _readPendingLegacyLoginState(
            cacheDirectory: cacheDirectory,
          );
          if (!isCallerSessionValid()) {
            pendingOsPurgeDrain = null;
            encryptedStore.hasPendingLegacyPlaintextCleanupListenable
                .removeListener(_syncFallbackWarningState);
            if (!encryptedStore.isClosed) {
              await encryptedStore.close();
            }
            return;
          }
          final Set<String>? cleanupKeys =
              legacyState.pendingSourceCleanup[normalizedId];
          final bool wasDeclined = legacyState.declinedLegacyOwners.contains(
            normalizedId,
          );
          final bool wasPaused = legacyState.pausedImportOwners.contains(
            normalizedId,
          );
          if (cleanupKeys != null && cleanupKeys.isNotEmpty) {
            pendingLegacySourceKeys = Set<String>.from(cleanupKeys);
            // `pendingSourceCleanup` is only populated AFTER a verified
            // encrypted import + live handoff. If a previous session crashed
            // before clearing `pendingLegacyLoginKeychainMigration`, this fresh
            // client already loaded the verified encrypted snapshot: finalize
            // the flag so reopen runs source-only cleanup without re-importing.
            if (hasPendingLegacyLogin) {
              await encryptedStore.markLegacyLoginKeychainMigrationComplete();
              hasPendingLegacyLogin = false;
            }
            if (wasPaused) {
              await _clearLegacyLoginImportPaused(
                normalizedWalletId: normalizedId,
                cacheDirectory: cacheDirectory,
              );
            }
          } else if (hasPendingLegacyLogin && wasDeclined) {
            // Prior session durably recorded explicit user cancellation before
            // the encrypted snapshot finished pruning keyless sessions. Resume
            // local cleanup without touching the legacy login Keychain again.
            suppressAutoLegacyMigration = true;
            final ({
              bool persisted,
              Set<String> droppedSessionTopics,
              Set<String> droppedPairingTopics,
            })
            discarded = await encryptedStore
                .discardKeylessLegacySessionsAndPairings();
            if (!isCallerSessionValid()) {
              pendingOsPurgeDrain = null;
              encryptedStore.hasPendingLegacyPlaintextCleanupListenable
                  .removeListener(_syncFallbackWarningState);
              if (!encryptedStore.isClosed) {
                await encryptedStore.close();
              }
              return;
            }
            if (encryptedStore.isClosed) {
              throw StateError(
                'Encrypted WalletConnect store closed after failed '
                'post-rename sync during declined legacy migration cleanup',
              );
            }
            if (discarded.persisted) {
              hasPendingLegacyLogin = false;
              notifyDeclinedOnUnlock =
                  discarded.droppedSessionTopics.isNotEmpty ||
                  discarded.droppedPairingTopics.isNotEmpty;
            }
          } else if (hasPendingLegacyLogin && wasPaused) {
            // Prior session hit ambiguous errSecAuthFailed (-25293): suppress
            // repeated automatic prompts while keeping sessions, pairings,
            // pending migration, and cold-delete ownership intact until the
            // user explicitly retries from the banner.
            suppressAutoLegacyMigration = true;
            pausedLegacyImportOnUnlock = true;
          } else if (!hasPendingLegacyLogin && wasPaused) {
            await _clearLegacyLoginImportPaused(
              normalizedWalletId: normalizedId,
              cacheDirectory: cacheDirectory,
            );
          }

          if (!suppressAutoLegacyMigration) {
            await _setPendingLegacyLoginImportOwner(
              normalizedWalletId: normalizedId,
              pending: hasPendingLegacyLogin,
              cacheDirectory: cacheDirectory,
            );
          }
          if (!isCallerSessionValid()) {
            pendingOsPurgeDrain = null;
            notifyDeclinedOnUnlock = false;
            encryptedStore.hasPendingLegacyPlaintextCleanupListenable
                .removeListener(_syncFallbackWarningState);
            if (!encryptedStore.isClosed) {
              await encryptedStore.close();
            }
            return;
          }
        }

        // Gate OS storage for this wallet while any unresolved purge covers it
        // so unlock cannot read erased credentials or write new keys into an
        // unpurged OS namespace, while leaving unrelated wallets unblocked and
        // keeping the wallet itself accessible on encrypted local storage.
        final FlutterSecureStorage scopedSecureStorage =
            PurgeGatedSecureStorage(
              delegate: WalletScopedSecureStorage(
                walletId: normalizedId,
                allowLegacyUnscopedMigration: allowLegacyPlaintextMigration,
                delegate: osDelegate,
              ),
              isBlocked: () => _isWalletBlockedByPendingOsPurge(normalizedId),
            );
        final ReownCore core = createDesktopReownCore(
          projectId: kWcProjectId.isEmpty ? 'syrius-test' : kWcProjectId,
          coreStorage: encryptedStore,
          fallbackIsEncrypted: true,
          secureStorage: scopedSecureStorage,
        );

        _activeEncryptedStore = encryptedStore;
        _activeWalletId = normalizedId;
        _wcClient = walletKitBuilder != null
            ? walletKitBuilder(core)
            : DesktopSigningWalletKit(
                core: core,
                metadata: _defaultPairingMetadata,
              );
        _subscribeListeners();
        _attachSecureStoreFallbackListener();
        if (pausedLegacyImportOnUnlock && !_isDisposed) {
          _hasPausedLegacyKeychainImport.value = true;
        }

        if (osDelegate is MacOsKeychainFallbackSecureStorage &&
            osDelegate.isMacOs &&
            !_pendingLegacyLoginOsPurge &&
            _inFlightLegacyLoginOsPurgeOp == null &&
            !_isWalletBlockedByPendingOsPurge(normalizedId)) {
          if (pendingLegacySourceKeys.isNotEmpty) {
            pendingLegacyLoginSourceCleanup = (
              walletId: normalizedId,
              sessionEpoch: _walletSessionEpoch,
              osDelegate: osDelegate,
              legacyKeys: pendingLegacySourceKeys,
              cacheDirectory: cacheDirectory,
            );
          } else if (hasPendingLegacyLogin && !suppressAutoLegacyMigration) {
            pendingLegacyLoginMigration = (
              store: encryptedStore,
              walletId: normalizedId,
              sessionEpoch: _walletSessionEpoch,
              osDelegate: osDelegate,
              cacheDirectory: cacheDirectory,
            );
          }
        }

        if (startBackgroundInit) {
          final int capturedEpoch = _walletSessionEpoch;
          unawaited(
            retry<void>(
              () async {
                if (_isDisposed ||
                    _walletSessionEpoch != capturedEpoch ||
                    (isSessionStillValid != null && !isSessionStillValid())) {
                  return;
                }
                await init();
              },
              retryIf: (Exception e) =>
                  !_isDisposed &&
                  _walletSessionEpoch == capturedEpoch &&
                  (isSessionStillValid == null || isSessionStillValid()) &&
                  (e is SocketException || e is TimeoutException),
              maxAttempts: 0x7FFFFFFFFFFFFFFF,
            ).catchError((Object e, StackTrace s) {
              if (!_isDisposed && _walletSessionEpoch == capturedEpoch) {
                _logger.warning('Background WalletConnect init failed', e, s);
              }
            }),
          );
        }
      } on Object catch (error, stackTrace) {
        pendingOsPurgeDrain = null;
        pendingLegacyLoginMigration = null;
        pendingLegacyLoginSourceCleanup = null;
        notifyDeclinedOnUnlock = false;
        try {
          if (identical(_activeEncryptedStore, encryptedStore) ||
              _wcClient != null) {
            await _teardownActiveSessionLocked();
          } else {
            encryptedStore.hasPendingLegacyPlaintextCleanupListenable
                .removeListener(_syncFallbackWarningState);
            if (!encryptedStore.isClosed) {
              await encryptedStore.close();
            }
          }
        } on Object {
          // Best-effort cleanup of half-initialized session state.
        }
        _logger.warning(
          'WalletConnect setup failed during wallet unlock; leaving '
          'WalletConnect unavailable for this session without blocking wallet '
          'unlock',
          error,
          stackTrace,
        );
        if (isCallerSessionValid()) {
          _unavailableStoreWalletId = normalizedId;
          _notifyEncryptedStoreUnavailable();
          _syncFallbackWarningState();
        }
      }
    });

    if (!isCallerSessionValid()) {
      return;
    }

    if (notifyDeclinedOnUnlock) {
      _notifyLegacyKeychainImportDeclined();
    }

    // Run pending OS purge draining and any one-time interactive legacy macOS
    // login-Keychain migration OUTSIDE _walletSessionMutex so an unanswered OS
    // prompt never blocks locking or switching wallets.
    final ({Directory? cacheDirectory, FlutterSecureStorage osDelegate})?
    purgeDrain = pendingOsPurgeDrain;
    if (purgeDrain != null) {
      _schedulePendingOsPurgeDrain(
        cacheDirectory: purgeDrain.cacheDirectory,
        osDelegate: purgeDrain.osDelegate,
      );
    }
    final ({
      EncryptedWalletConnectStore store,
      String walletId,
      int sessionEpoch,
      MacOsKeychainFallbackSecureStorage osDelegate,
      Directory? cacheDirectory,
    })?
    migration = pendingLegacyLoginMigration;
    if (migration != null) {
      _scheduleLegacyMacOsLoginKeychainMigration(
        store: migration.store,
        walletId: migration.walletId,
        sessionEpoch: migration.sessionEpoch,
        osDelegate: migration.osDelegate,
        cacheDirectory: migration.cacheDirectory,
      );
    } else {
      final ({
        String walletId,
        int sessionEpoch,
        MacOsKeychainFallbackSecureStorage osDelegate,
        Set<String> legacyKeys,
        Directory? cacheDirectory,
      })?
      sourceCleanup = pendingLegacyLoginSourceCleanup;
      if (sourceCleanup != null) {
        _scheduleLegacyMacOsLoginKeychainSourceCleanup(
          walletId: sourceCleanup.walletId,
          sessionEpoch: sourceCleanup.sessionEpoch,
          osDelegate: sourceCleanup.osDelegate,
          legacyKeys: sourceCleanup.legacyKeys,
          cacheDirectory: sourceCleanup.cacheDirectory,
        );
      }
    }
  }

  @override
  Future<bool> retryLegacyKeychainImport() async {
    if (_isDisposed) {
      return false;
    }
    final Future<void>? inFlight = _legacyLoginKeychainMigrationInFlight;
    if (inFlight != null) {
      try {
        await inFlight;
      } on Object {
        // Re-check state after in-flight migration finishes.
      }
    }
    if (_isDisposed) {
      return false;
    }
    final EncryptedWalletConnectStore? store = _activeEncryptedStore;
    final String? walletId = _activeWalletId;
    final int sessionEpoch = _walletSessionEpoch;
    if (store == null || store.isClosed || walletId == null) {
      return false;
    }
    if (!store.hasPendingLegacyLoginKeychainMigration) {
      if (!_isDisposed && _hasPausedLegacyKeychainImport.value) {
        _hasPausedLegacyKeychainImport.value = false;
      }
      await _clearLegacyLoginImportPaused(
        normalizedWalletId: walletId,
        cacheDirectory: _activeCacheDirectory,
      );
      return true;
    }
    final FlutterSecureStorage osDelegate =
        _activeOsStorageOverride ??
        MacOsKeychainFallbackSecureStorage(allowLegacyLoginKeychain: false);
    if (osDelegate is! MacOsKeychainFallbackSecureStorage ||
        !osDelegate.isMacOs ||
        _pendingLegacyLoginOsPurge ||
        _inFlightLegacyLoginOsPurgeOp != null ||
        _isWalletBlockedByPendingOsPurge(walletId)) {
      return false;
    }
    final Directory? cacheDirectory = _activeCacheDirectory;
    final Completer<bool> completer = Completer<bool>();
    late final Future<void> trackedTask;
    trackedTask =
        _runLegacyMacOsLoginKeychainMigration(
              store: store,
              walletId: walletId,
              sessionEpoch: sessionEpoch,
              osDelegate: osDelegate,
              cacheDirectory: cacheDirectory,
            )
            .then<void>(
              (bool completed) {
                if (!completer.isCompleted) {
                  completer.complete(completed);
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!completer.isCompleted) {
                  completer.complete(false);
                }
              },
            )
            .whenComplete(() {
              if (identical(
                _legacyLoginKeychainMigrationInFlight,
                trackedTask,
              )) {
                _legacyLoginKeychainMigrationInFlight = null;
              }
            });
    _legacyLoginKeychainMigrationInFlight = trackedTask;
    return await completer.future;
  }

  void _scheduleLegacyMacOsLoginKeychainMigration({
    required EncryptedWalletConnectStore store,
    required String walletId,
    required int sessionEpoch,
    required MacOsKeychainFallbackSecureStorage osDelegate,
    required Directory? cacheDirectory,
  }) {
    late final Future<void> task;
    task =
        _runLegacyMacOsLoginKeychainMigration(
          store: store,
          walletId: walletId,
          sessionEpoch: sessionEpoch,
          osDelegate: osDelegate,
          cacheDirectory: cacheDirectory,
        ).whenComplete(() {
          if (identical(_legacyLoginKeychainMigrationInFlight, task)) {
            _legacyLoginKeychainMigrationInFlight = null;
          }
        });
    _legacyLoginKeychainMigrationInFlight = task;
    unawaited(task);
  }

  void _scheduleLegacyMacOsLoginKeychainSourceCleanup({
    required String walletId,
    required int sessionEpoch,
    required MacOsKeychainFallbackSecureStorage osDelegate,
    required Set<String> legacyKeys,
    required Directory? cacheDirectory,
  }) {
    late final Future<void> task;
    task =
        _runLegacyMacOsLoginKeychainSourceCleanup(
          walletId: walletId,
          sessionEpoch: sessionEpoch,
          osDelegate: osDelegate,
          legacyKeys: legacyKeys,
          cacheDirectory: cacheDirectory,
        ).whenComplete(() {
          if (identical(_legacyLoginKeychainMigrationInFlight, task)) {
            _legacyLoginKeychainMigrationInFlight = null;
          }
        });
    _legacyLoginKeychainMigrationInFlight = task;
    unawaited(task);
  }

  Future<void> _runLegacyMacOsLoginKeychainSourceCleanup({
    required String walletId,
    required int sessionEpoch,
    required MacOsKeychainFallbackSecureStorage osDelegate,
    required Set<String> legacyKeys,
    required Directory? cacheDirectory,
  }) async {
    if (_isDisposed ||
        _walletSessionEpoch != sessionEpoch ||
        _activeWalletId != walletId ||
        _pendingLegacyLoginOsPurge ||
        _inFlightLegacyLoginOsPurgeOp != null ||
        legacyKeys.isEmpty) {
      return;
    }
    final bool legacyDeleted = await osDelegate
        .deleteLegacyLoginKeychainWalletConnectBuckets(legacyKeys);
    if (legacyDeleted) {
      await _clearPendingLegacyLoginSourceCleanup(
        normalizedWalletId: walletId,
        deletedKeys: legacyKeys,
        cacheDirectory: cacheDirectory,
      );
    }
  }

  Future<bool> _runLegacyMacOsLoginKeychainMigration({
    required EncryptedWalletConnectStore store,
    required String walletId,
    required int sessionEpoch,
    required MacOsKeychainFallbackSecureStorage osDelegate,
    required Directory? cacheDirectory,
  }) async {
    bool isSessionStillActive() =>
        !_isDisposed &&
        _walletSessionEpoch == sessionEpoch &&
        _activeWalletId == walletId &&
        identical(_activeEncryptedStore, store) &&
        !store.isClosed;

    if (!isSessionStillActive()) {
      return false;
    }
    final ({
      LegacyLoginKeychainReadStatus status,
      Map<String, Map<String, dynamic>> buckets,
    })
    readResult = await osDelegate
        .readLegacyLoginKeychainWalletConnectBucketsWithStatus();
    if (!isSessionStillActive()) {
      // Session ended while prompt was pending: discard stale result without
      // mutating the store or deleting the legacy login Keychain source.
      return false;
    }
    switch (readResult.status) {
      case LegacyLoginKeychainReadStatus.notApplicable:
        if (osDelegate.isUsingDataProtectionKeychain) {
          await _protectSessionWhenNoRekeyActive(() async {
            if (!isSessionStillActive()) {
              return;
            }
            await store.markLegacyLoginKeychainMigrationComplete();
            if (isSessionStillActive() &&
                _hasPausedLegacyKeychainImport.value) {
              _hasPausedLegacyKeychainImport.value = false;
            }
          });
          await _clearLegacyLoginImportPaused(
            normalizedWalletId: walletId,
            cacheDirectory: cacheDirectory,
          );
          return true;
        }
        return false;
      case LegacyLoginKeychainReadStatus.transientFailure:
        // Transient Keychain unavailability (e.g. -25308 locked) or corrupt
        // legacy bucket: keep pendingLegacyLoginKeychainMigration intact so a
        // subsequent unlock retries cleanly even if Reown wrote a fresh
        // CLIENT_SEED.
        return false;
      case LegacyLoginKeychainReadStatus.authFailed:
        // macOS errSecAuthFailed (-25293) is returned both for an ACL Deny
        // click AND for an incorrect Keychain password or transient auth
        // failure. Never discard sessions or pairings on -25293: pause
        // automatic unlock prompts, preserve the pending migration flag and
        // cold-delete ownership, and let the user retry explicitly from the
        // banner.
        await _markLegacyLoginImportPaused(
          normalizedWalletId: walletId,
          cacheDirectory: cacheDirectory,
        );
        if (isSessionStillActive() && !_hasPausedLegacyKeychainImport.value) {
          _hasPausedLegacyKeychainImport.value = true;
        }
        return false;
      case LegacyLoginKeychainReadStatus.userCanceled:
        // User explicitly canceled (`errSecUserCanceled` / `-128`) the one-time
        // legacy macOS Keychain prompt: durably record `declinedLegacyOwners`
        // BEFORE clearing keyless sessions/pairings so a failed sidecar write
        // never forgets cold-delete cleanup, then drop unusable keyless
        // migrated sessions/pairings (preserving any sessions/pairings with
        // local transport keys), mark migration complete so the prompt never
        // repeats on future unlocks, and notify the user to re-pair.
        bool droppedPersisted = false;
        Set<String> droppedSessions = const <String>{};
        Set<String> droppedPairings = const <String>{};
        while (isSessionStillActive()) {
          while ((_inFlightDisconnectCalls.isNotEmpty ||
                  _resetInFlight != null) &&
              isSessionStillActive()) {
            final List<Future<void>> pendingOps = <Future<void>>[
              ..._inFlightDisconnectCalls,
              ?_resetInFlight,
            ];
            await Future.wait<void>(
              pendingOps.map((Future<void> f) => f.catchError((Object _) {})),
            );
          }
          if (!isSessionStillActive()) {
            return false;
          }
          bool retryAfterDisconnects = false;
          await _protectSessionWhenNoRekeyActive(() async {
            if (!isSessionStillActive() || _hasActiveOrPendingReset) {
              return;
            }
            if (_inFlightDisconnectCalls.isNotEmpty || _resetInFlight != null) {
              retryAfterDisconnects = true;
              return;
            }
            final bool declinedPersisted =
                await _markLegacyLoginImportDeclined(
                  normalizedWalletId: walletId,
                  cacheDirectory: cacheDirectory,
                );
            if (!declinedPersisted) {
              _logger.warning(
                'Failed to durably persist declined legacy macOS login '
                'Keychain state for wallet $walletId; keeping legacy '
                'migration pending so cold cleanup is not lost',
              );
              return;
            }
            if (!isSessionStillActive() || _hasActiveOrPendingReset) {
              return;
            }
            if (_inFlightDisconnectCalls.isNotEmpty || _resetInFlight != null) {
              retryAfterDisconnects = true;
              return;
            }
            final ({
              bool persisted,
              Set<String> droppedSessionTopics,
              Set<String> droppedPairingTopics,
            })
            discarded = await store.discardKeylessLegacySessionsAndPairings();
            if (store.isClosed &&
                !_isDisposed &&
                identical(_activeEncryptedStore, store)) {
              _logger.warning(
                'Encrypted WalletConnect store closed after failed '
                'post-rename sync during declined legacy migration cleanup '
                'for wallet $walletId; tearing down active WalletConnect '
                'session',
              );
              await _teardownActiveSessionLocked();
              if (!_isDisposed) {
                _unavailableStoreWalletId = walletId;
                _notifyEncryptedStoreUnavailable();
                _syncFallbackWarningState();
              }
              return;
            }
            droppedPersisted = discarded.persisted;
            droppedSessions = discarded.droppedSessionTopics;
            droppedPairings = discarded.droppedPairingTopics;
            if (!droppedPersisted) {
              return;
            }
            if (!_isDisposed && _hasPausedLegacyKeychainImport.value) {
              _hasPausedLegacyKeychainImport.value = false;
            }
            final ReownWalletKit? client = _wcClient;
            if (client != null) {
              final Object rawSessionStore = client.sessions;
              if (rawSessionStore is GenericStore<SessionData>) {
                droppedSessions.forEach(rawSessionStore.data.remove);
              } else {
                for (final String topic in droppedSessions) {
                  try {
                    if (client.sessions.has(topic)) {
                      await client.sessions.delete(topic);
                    }
                  } on Object {
                    // Best-effort live session store prune.
                  }
                }
              }
              final IPairingStore pairingStore = client.core.pairing.getStore();
              final Object rawPairingStore = pairingStore;
              if (rawPairingStore is GenericStore<PairingInfo>) {
                droppedPairings.forEach(rawPairingStore.data.remove);
              } else {
                for (final String topic in droppedPairings) {
                  try {
                    if (pairingStore.has(topic)) {
                      await pairingStore.delete(topic);
                    }
                  } on Object {
                    // Best-effort live pairing store prune.
                  }
                }
              }
              if (_isInitialized &&
                  (droppedSessions.isNotEmpty || droppedPairings.isNotEmpty)) {
                _reloadStores();
              }
            }
          });
          if (retryAfterDisconnects && isSessionStillActive()) {
            continue;
          }
          break;
        }
        if (droppedPersisted &&
            (droppedSessions.isNotEmpty || droppedPairings.isNotEmpty) &&
            !_isDisposed) {
          _notifyLegacyKeychainImportDeclined();
        }
        return droppedPersisted;
      case LegacyLoginKeychainReadStatus.ok:
        break;
    }
    final Map<String, Map<String, dynamic>> legacyBuckets = readResult.buckets;
    if (legacyBuckets.isEmpty) {
      await _protectSessionWhenNoRekeyActive(() async {
        if (!isSessionStillActive()) {
          return;
        }
        await store.markLegacyLoginKeychainMigrationComplete();
        if (isSessionStillActive() && _hasPausedLegacyKeychainImport.value) {
          _hasPausedLegacyKeychainImport.value = false;
        }
      });
      await _clearPendingLegacyLoginWalletState(
        normalizedWalletId: walletId,
        cacheDirectory: cacheDirectory,
      );
      return true;
    }

    String? extractLegacyClientSeed() {
      for (final MapEntry<String, Map<String, dynamic>> entry
          in legacyBuckets.entries) {
        final String unprefixed =
            entry.key.startsWith(ReownConstants.CORE_STORAGE_PREFIX)
            ? entry.key.substring(ReownConstants.CORE_STORAGE_PREFIX.length)
            : entry.key;
        if (unprefixed ==
            '${StoreVersions.VERSION_KEYCHAIN}//'
                '${StoreVersions.CONTEXT_KEYCHAIN}') {
          final Object? rawSeed = entry.value['CLIENT_SEED'];
          if (rawSeed is String && rawSeed.isNotEmpty) {
            return rawSeed;
          }
        }
      }
      return null;
    }

    bool legacyBucketsContainAnySubKey(Set<String> subKeys) {
      if (subKeys.isEmpty) {
        return false;
      }
      for (final Map<String, dynamic> bucket in legacyBuckets.values) {
        for (final String subKey in subKeys) {
          if (bucket.containsKey(subKey)) {
            return true;
          }
        }
      }
      return false;
    }

    Set<String> collectUnconfirmedDeactivationSubKeys() {
      final Set<String> unconfirmed = <String>{};
      void addCascaded(Map<String, Map<String, String>> entries) {
        for (final MapEntry<String, Map<String, String>> entry
            in entries.entries) {
          if (entry.key.isNotEmpty) {
            unconfirmed.add(entry.key);
          }
          for (final MapEntry<String, String> session in entry.value.entries) {
            if (session.key.isNotEmpty) {
              unconfirmed.add(session.key);
            }
            if (session.value.isNotEmpty) {
              unconfirmed.add(session.value);
            }
          }
        }
      }

      addCascaded(_activeUnconfirmedDeactivations);
      _stagingUnconfirmedDeactivations.forEach(addCascaded);
      for (final String topic in _activePairingStagingCounts.keys) {
        if (topic.isNotEmpty) {
          unconfirmed.add(topic);
        }
      }
      for (final String topic in _activeSessionStagingCounts.keys) {
        if (topic.isNotEmpty) {
          unconfirmed.add(topic);
          final String? pubKey = _pendingTransientSessionKeyDeletions[topic];
          if (pubKey != null && pubKey.isNotEmpty) {
            unconfirmed.add(pubKey);
          }
        }
      }
      return unconfirmed;
    }

    Set<String> collectPendingKeyChainSubKeyDeletions({
      required Set<String> unconfirmedSubKeys,
    }) {
      final Set<String> excluded = <String>{
        ..._pendingTransientPairingKeyDeletions,
        ..._pendingPairingCleanups,
      };
      for (final MapEntry<String, String> e
          in _pendingTransientSessionKeyDeletions.entries) {
        if (e.key.isNotEmpty) {
          excluded.add(e.key);
        }
        if (e.value.isNotEmpty) {
          excluded.add(e.value);
        }
      }
      for (final MapEntry<String, String> e
          in _pendingSessionCleanups.entries) {
        if (e.key.isNotEmpty) {
          excluded.add(e.key);
        }
        if (e.value.isNotEmpty) {
          excluded.add(e.value);
        }
      }
      excluded.removeAll(unconfirmedSubKeys);
      return excluded;
    }

    bool imported = false;
    bool liveSynced = false;
    while (true) {
      while ((_inFlightDisconnectCalls.isNotEmpty || _resetInFlight != null) &&
          isSessionStillActive()) {
        final List<Future<void>> pendingOps = <Future<void>>[
          ..._inFlightDisconnectCalls,
          ?_resetInFlight,
        ];
        await Future.wait<void>(
          pendingOps.map((Future<void> f) => f.catchError((Object _) {})),
        );
      }
      if (!isSessionStillActive()) {
        return false;
      }
      bool retryAfterDisconnects = false;
      bool deferredForUnconfirmed = false;
      await _protectSessionWhenNoRekeyActive(() async {
        if (!isSessionStillActive()) {
          return;
        }
        if (_inFlightDisconnectCalls.isNotEmpty || _resetInFlight != null) {
          retryAfterDisconnects = true;
          return;
        }
        if (_hasActiveOrPendingReset) {
          deferredForUnconfirmed = true;
          return;
        }
        final Set<String> unconfirmedSubKeys =
            collectUnconfirmedDeactivationSubKeys();
        if (unconfirmedSubKeys.isNotEmpty &&
            legacyBucketsContainAnySubKey(unconfirmedSubKeys)) {
          // Never discard transport keys or delete the legacy login Keychain
          // source while an overlapping deactivation is still unconfirmed: if
          // the remote disconnect fails and rolls back, the surviving pairing
          // or session must retain its key.
          deferredForUnconfirmed = true;
          return;
        }
        final Set<String> excludedSubKeys =
            collectPendingKeyChainSubKeyDeletions(
              unconfirmedSubKeys: unconfirmedSubKeys,
            );
        // Phase 1: Durably stage the exact legacy source bucket keys BEFORE
        // writing the encrypted import so an exit or sidecar write failure can
        // never lose source cleanup targets while leaving staged keys immune to
        // premature deletion until the encrypted copy and live sync succeed.
        final bool staged = await _stagePendingLegacyLoginSourceCleanup(
          normalizedWalletId: walletId,
          legacyKeys: legacyBuckets.keys,
          cacheDirectory: cacheDirectory,
        );
        if (!staged || !isSessionStillActive()) {
          return;
        }
        // Keep `pendingLegacyLoginKeychainMigration == true` on disk until BOTH
        // live keyChain sync AND durable `pendingSourceCleanup` promotion
        // succeed, so a failed live write or crash never strands un-hydrated
        // live state or uncleaned legacy Keychain buckets.
        imported = await store.importLegacyOsKeychainBuckets(
          legacyBuckets,
          excludedKeyChainSubKeys: excludedSubKeys,
          markMigrationComplete: false,
        );
        if (!imported) {
          return;
        }
        final Map<String, Map<String, dynamic>> mergedBuckets =
            <String, Map<String, dynamic>>{};
        for (final String rawKey in legacyBuckets.keys) {
          final String unprefixed =
              rawKey.startsWith(ReownConstants.CORE_STORAGE_PREFIX)
              ? rawKey.substring(ReownConstants.CORE_STORAGE_PREFIX.length)
              : rawKey;
          if (store.has(unprefixed)) {
            final Map<String, dynamic>? merged = store.get(unprefixed);
            if (merged != null) {
              mergedBuckets[unprefixed] = merged;
            }
          }
        }
        if (store.has(StoreVersions.CONTEXT_KEYCHAIN)) {
          final Map<String, dynamic>? meta = store.get(
            StoreVersions.CONTEXT_KEYCHAIN,
          );
          if (meta != null) {
            mergedBuckets[StoreVersions.CONTEXT_KEYCHAIN] = meta;
          }
        }
        final String? legacyClientSeed = extractLegacyClientSeed();
        final Object? rawLiveKeyChain = _wcClient?.core.crypto.keyChain;
        final GenericStore<String>? liveKeyChain =
            rawLiveKeyChain is GenericStore<String> ? rawLiveKeyChain : null;
        final StickyFallbackSecureStore? sticky = _attachedSecureStore;
        if (sticky != null) {
          liveSynced = await sticky.syncImportedFallbackBuckets(
            mergedBuckets,
            overrideClientSeed: legacyClientSeed,
            extraKeyChain: liveKeyChain,
            excludedKeyChainSubKeys: excludedSubKeys,
          );
        } else if (liveKeyChain != null) {
          final Map<String, dynamic>? mergedKeyChain =
              mergedBuckets[liveKeyChain.storageKey];
          if (mergedKeyChain != null) {
            try {
              final Map<String, String> hydrated = <String, String>{};
              for (final MapEntry<String, dynamic> entry
                  in mergedKeyChain.entries) {
                if (excludedSubKeys.contains(entry.key) &&
                    !liveKeyChain.data.containsKey(entry.key)) {
                  continue;
                }
                hydrated[entry.key] = liveKeyChain.fromJson(entry.value);
              }
              liveKeyChain.data.addAll(hydrated);
              if (legacyClientSeed != null &&
                  !excludedSubKeys.contains('CLIENT_SEED')) {
                liveKeyChain.data['CLIENT_SEED'] = legacyClientSeed;
              }
              liveSynced = true;
            } on Object catch (error) {
              _logger.warning(
                'Failed syncing imported legacy keychain entries into live '
                'Reown keyChain (${error.runtimeType})',
              );
              liveSynced = false;
            }
          } else {
            liveSynced = true;
          }
        } else {
          liveSynced = true;
        }
      });
      if (retryAfterDisconnects && isSessionStillActive()) {
        continue;
      }
      if (deferredForUnconfirmed) {
        return false;
      }
      break;
    }
    if (imported && liveSynced && isSessionStillActive()) {
      // Phase 2: Durably promote staged keys to `pendingSourceCleanup` BEFORE
      // clearing `pendingLegacyLoginKeychainMigration` in `.enc` and BEFORE
      // deleting legacy login-Keychain buckets. If promotion fails to persist,
      // leave `pendingLegacyLoginKeychainMigration` pending so the next unlock
      // retries cleanly without losing cleanup targets.
      final ({bool persisted, Set<String> keys}) promoted =
          await _promoteStagedLegacyLoginToSourceCleanup(
            normalizedWalletId: walletId,
            legacyKeys: legacyBuckets.keys,
            cacheDirectory: cacheDirectory,
          );
      if (!promoted.persisted || !isSessionStillActive()) {
        return false;
      }
      await _protectSessionWhenNoRekeyActive(() async {
        if (!isSessionStillActive()) {
          return;
        }
        await store.markLegacyLoginKeychainMigrationComplete();
        if (isSessionStillActive() && _hasPausedLegacyKeychainImport.value) {
          _hasPausedLegacyKeychainImport.value = false;
        }
      });
      if (promoted.keys.isEmpty || !isSessionStillActive()) {
        return true;
      }
      final bool legacyDeleted = await osDelegate
          .deleteLegacyLoginKeychainWalletConnectBuckets(promoted.keys);
      if (legacyDeleted) {
        await _clearPendingLegacyLoginSourceCleanup(
          normalizedWalletId: walletId,
          deletedKeys: promoted.keys,
          cacheDirectory: cacheDirectory,
        );
      }
      return true;
    }
    return false;
  }

  @override
  Future<void> lockWalletSession() =>
      _protectSessionWhenNoRekeyActive(_teardownActiveSessionLocked);

  @override
  Future<LegacyWalletConnectCleanupStatus> deleteWalletStore(
    String walletId, {
    Directory? cacheDirectory,
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
    @visibleForTesting FlutterSecureStorage? secureStorageOverride,
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
    @visibleForTesting
    Future<bool> Function({required bool reloadPrefs})? legacyScrubberOverride,
    @visibleForTesting Future<void> Function(File file)? deleteFileOverride,
  }) async {
    final String normalizedId = EncryptedWalletConnectStore.normalizeWalletId(
      walletId,
    );
    final bool hadPendingLegacyLoginMigration =
        !_isDisposed &&
        _activeWalletId == normalizedId &&
        (_activeEncryptedStore?.hasPendingLegacyLoginKeychainMigration ??
            false);
    final ({
      Set<String> pendingImportOwners,
      Set<String> declinedLegacyOwners,
      Set<String> pausedImportOwners,
      Map<String, Set<String>> stagedSourceCleanup,
      Map<String, Set<String>> pendingSourceCleanup,
    })
    persistedLegacyState = await _readPendingLegacyLoginState(
      cacheDirectory: cacheDirectory,
    );
    final bool hasPersistedLegacyOwnerState =
        persistedLegacyState.pendingImportOwners.contains(normalizedId) ||
        persistedLegacyState.declinedLegacyOwners.contains(normalizedId) ||
        persistedLegacyState.pausedImportOwners.contains(normalizedId) ||
        (persistedLegacyState.stagedSourceCleanup[normalizedId]?.isNotEmpty ??
            false) ||
        (persistedLegacyState.pendingSourceCleanup[normalizedId]?.isNotEmpty ??
            false);
    final bool shouldPurgeLegacyLogin =
        purgeLegacyLoginKeychain ||
        hadPendingLegacyLoginMigration ||
        hasPersistedLegacyOwnerState;

    if (!_isDisposed &&
        (_activeWalletId == normalizedId ||
            _unavailableStoreWalletId == normalizedId)) {
      if (_wcClient != null && _isInitialized) {
        try {
          await disconnectEverything();
        } on Object catch (error, stackTrace) {
          _logger.warning(
            'Remote WalletConnect disconnect did not complete before local '
            'store deletion for wallet $normalizedId',
            error,
            stackTrace,
          );
        }
        if (_hasUnresolvedReset ||
            _hasPendingOrUnconfirmedRelayUnsubscriptions) {
          _logger.warning(
            'WalletConnect remote/relay cleanup remained unfinished when '
            'destroying deleted wallet $normalizedId local store',
          );
        }
      } else if (_wcClient != null) {
        _logger.warning(
          'WalletConnect client was uninitialized when deleting wallet '
          '$normalizedId; local store will be destroyed without remote relay '
          'disconnect',
        );
      }
      await lockWalletSession();
    }

    final FlutterSecureStorage osDelegate =
        secureStorageOverride ??
        MacOsKeychainFallbackSecureStorage(allowLegacyLoginKeychain: false);
    final bool includeLegacyPurge =
        shouldPurgeLegacyLogin &&
        osDelegate is MacOsKeychainFallbackSecureStorage &&
        osDelegate.isMacOs;
    // Persist durable wallet-scoped purge (and legacyLoginPurge when
    // applicable) BEFORE removing the wallet's `.enc` file and BEFORE waiting
    // on any in-flight OS purge so concurrent unlocks are immediately blocked
    // and crashes mid-delete never lose pending cleanup targets.
    final ({
      bool persisted,
      int walletEpoch,
      int? legacyLoginPurgeEpoch,
    })
    recordedBeforeDelete = await _recordPendingWalletPurgeBeforeDelete(
      walletId: normalizedId,
      includeLegacyLoginPurge: includeLegacyPurge,
      cacheDirectory: cacheDirectory,
    );

    if (!skipLocalStoreDeletion) {
      await EncryptedWalletConnectStore.deleteStoreForWallet(
        normalizedId,
        cacheDirectory: cacheDirectory,
        throwOnDeleteFailure: true,
        deleteFileOverride: deleteFileOverride,
      );
    }

    // Scrub unscoped legacy plaintext WalletConnect SharedPreferences entries
    // before clearing legacy owner state so a failed local delete or failed
    // scrub never forgets the wallet's legacy owner obligation on retry.
    bool legacyPlaintextScrubbed = true;
    if (shouldPurgeLegacyLogin) {
      Future<bool> runScrub({required bool reloadPrefs}) =>
          legacyScrubberOverride != null
          ? legacyScrubberOverride(reloadPrefs: reloadPrefs)
          : EncryptedWalletConnectStore.scrubLegacyPlaintextSharedPreferences(
              legacyPrefsStoreOverride: legacyPrefsStoreOverride,
              reloadPrefs: reloadPrefs,
            );
      legacyPlaintextScrubbed = await runScrub(reloadPrefs: false);
      if (!legacyPlaintextScrubbed) {
        legacyPlaintextScrubbed = await runScrub(reloadPrefs: true);
      }
      if (!legacyPlaintextScrubbed) {
        _hasPendingLegacyPlaintextCleanupOnReset = true;
        _pendingResetLegacyScrubberOverride = legacyScrubberOverride;
        final bool scrubMarkerPersisted =
            await InitUtils.markLegacyWalletConnectPlaintextScrubPending();
        _logger.warning(
          scrubMarkerPersisted
              ? 'Legacy plaintext WalletConnect SharedPreferences cleanup '
                    'failed for deleted legacy owner wallet $normalizedId; '
                    'keeping migration blocked until retry succeeds'
              : 'Legacy plaintext WalletConnect SharedPreferences cleanup '
                    'failed for deleted legacy owner wallet $normalizedId and '
                    'pending scrub marker persistence failed; keeping legacy '
                    'owner state intact for reset retry',
        );
      } else {
        _hasPendingLegacyPlaintextCleanupOnReset = false;
        _pendingResetLegacyScrubberOverride = null;
        await InitUtils.clearPendingLegacyWalletConnectPlaintextScrub();
      }
    }

    // Only retire persisted legacy owner records after local deletion has
    // succeeded, any required legacy OS purge marker is persisted, and legacy
    // plaintext preferences have been scrubbed cleanly.
    if ((!includeLegacyPurge || recordedBeforeDelete.persisted) &&
        (!shouldPurgeLegacyLogin || legacyPlaintextScrubbed) &&
        (includeLegacyPurge || hasPersistedLegacyOwnerState)) {
      await _clearPendingLegacyLoginWalletState(
        normalizedWalletId: normalizedId,
        cacheDirectory: cacheDirectory,
      );
    }

    bool scopedPurgeCompleted = false;
    bool scopedPurgeDurable = false;
    final WalletScopedSecureStorage scopedOs = WalletScopedSecureStorage(
      walletId: normalizedId,
      delegate: osDelegate,
    );
    try {
      final bool ran = await _runTrackedWalletOsPurgeIfPending(
        normalizedId,
        scopedOs.deleteAll,
        expectedEpoch: recordedBeforeDelete.walletEpoch,
      );
      if (ran) {
        await _removePendingOsKeychainPurge(
          walletId: normalizedId,
          expectedEpoch: recordedBeforeDelete.walletEpoch,
          cacheDirectory: cacheDirectory,
        );
      }
      scopedPurgeCompleted = ran;
      scopedPurgeDurable = ran || recordedBeforeDelete.persisted;
    } on Object catch (error, stackTrace) {
      final bool persisted =
          recordedBeforeDelete.persisted ||
          await _recordPendingOsKeychainPurge(
            walletId: normalizedId,
            cacheDirectory: cacheDirectory,
          );
      scopedPurgeDurable = persisted;
      if (!persisted ||
          !MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(
            error,
          )) {
        _hasPendingOsKeychainPurges = true;
      }
      _logger.warning(
        persisted
            ? 'OS keychain purge failed for deleted wallet $normalizedId '
                  '(${error.runtimeType}); recorded wallet-scoped cleanup '
                  'target for retry'
            : 'OS keychain purge failed for deleted wallet $normalizedId '
                  '(${error.runtimeType}) and pending marker persistence '
                  'failed; retained wallet-scoped target in memory for retry',
        error,
        stackTrace,
      );
    }

    bool legacyLoginPurgeCompleted = true;
    bool legacyLoginPurgeDurable = true;
    if (recordedBeforeDelete.legacyLoginPurgeEpoch != null &&
        osDelegate is MacOsKeychainFallbackSecureStorage) {
      legacyLoginPurgeCompleted = false;
      legacyLoginPurgeDurable = false;
      try {
        final bool ran = await _runTrackedLegacyLoginOsPurgeIfPending(
          osDelegate.purgeLegacyLoginKeychainWalletConnectEntries,
          expectedEpoch: recordedBeforeDelete.legacyLoginPurgeEpoch,
        );
        if (ran) {
          await _retireVerifiedLegacyLoginOsPurge(
            expectedEpoch: recordedBeforeDelete.legacyLoginPurgeEpoch!,
            cacheDirectory: cacheDirectory,
          );
        }
        legacyLoginPurgeCompleted = ran;
        legacyLoginPurgeDurable = ran || recordedBeforeDelete.persisted;
      } on Object catch (error, stackTrace) {
        final bool persisted =
            recordedBeforeDelete.persisted ||
            await _recordPendingOsKeychainPurge(
              legacyLoginPurge: true,
              cacheDirectory: cacheDirectory,
            );
        legacyLoginPurgeDurable = persisted;
        _hasPendingOsKeychainPurges = true;
        _logger.warning(
          persisted
              ? 'macOS legacy login Keychain purge failed for deleted wallet '
                    '$normalizedId (${error.runtimeType}); recorded legacy '
                    'login purge for retry'
              : 'macOS legacy login Keychain purge failed for deleted wallet '
                    '$normalizedId (${error.runtimeType}) and pending marker '
                    'persistence failed; retained legacy login purge in memory '
                    'for retry',
          error,
          stackTrace,
        );
      }
    }
    final LegacyWalletConnectCleanupStatus legacyStatus;
    if ((!scopedPurgeCompleted && !scopedPurgeDurable) ||
        (!legacyLoginPurgeCompleted && !legacyLoginPurgeDurable) ||
        (shouldPurgeLegacyLogin && !legacyPlaintextScrubbed)) {
      legacyStatus = LegacyWalletConnectCleanupStatus.inMemoryRetryOnly;
    } else if (!scopedPurgeCompleted || !legacyLoginPurgeCompleted) {
      legacyStatus = LegacyWalletConnectCleanupStatus.durableRetryRecorded;
    } else {
      legacyStatus = LegacyWalletConnectCleanupStatus.completed;
    }
    _activeCacheDirectory = cacheDirectory ?? _activeCacheDirectory;
    _activeOsStorageOverride =
        secureStorageOverride ?? _activeOsStorageOverride;
    _syncFallbackWarningState();
    return legacyStatus;
  }

  @override
  Future<LegacyWalletConnectCleanupStatus> purgeAllWalletStores({
    Directory? cacheDirectory,
    @visibleForTesting FlutterSecureStorage? secureStorageOverride,
    @visibleForTesting SharedPrefsStores? legacyPrefsStoreOverride,
    @visibleForTesting
    Future<bool> Function({required bool reloadPrefs})? legacyScrubberOverride,
    @visibleForTesting Future<void> Function(File file)? deleteFileOverride,
  }) async {
    if (!_isDisposed &&
        (_wcClient != null ||
            _activeEncryptedStore != null ||
            _activeWalletId != null ||
            _unavailableStoreWalletId != null)) {
      if (_wcClient != null) {
        if (_isInitialized) {
          try {
            await disconnectEverything();
          } on Object catch (error, stackTrace) {
            _logger.warning(
              'Remote WalletConnect disconnect did not complete before full '
              'wallet store purge',
              error,
              stackTrace,
            );
          }
          if (_hasUnresolvedReset ||
              _hasPendingOrUnconfirmedRelayUnsubscriptions) {
            _logger.warning(
              'WalletConnect remote/relay cleanup remained unfinished when '
              'purging all local WalletConnect stores',
            );
          }
        } else {
          _logger.warning(
            'WalletConnect client was uninitialized during full wallet store '
            'purge; local stores will be destroyed without remote relay '
            'disconnect',
          );
        }
      }
      await lockWalletSession();
    }
    final FlutterSecureStorage osDelegate =
        secureStorageOverride ??
        MacOsKeychainFallbackSecureStorage(allowLegacyLoginKeychain: false);
    final bool includeLegacyPurge =
        osDelegate is MacOsKeychainFallbackSecureStorage && osDelegate.isMacOs;
    // Record fullPurge (and legacyLoginPurge on macOS) BEFORE wiping `.enc`
    // files and BEFORE waiting on any in-flight wallet OS purge so concurrent
    // unlocks are immediately blocked and crashes mid-reset never lose targets.
    final ({
      bool persisted,
      int fullPurgeEpoch,
      int? legacyLoginPurgeEpoch,
      Map<String, int> walletEpochs,
    })
    recordedFull = await _recordPendingFullPurgeBeforeRun(
      includeLegacyLoginPurge: includeLegacyPurge,
      cacheDirectory: cacheDirectory,
    );

    final bool prefsScrubbed =
        await EncryptedWalletConnectStore.deleteAllWalletStores(
          cacheDirectory: cacheDirectory,
          throwOnDeleteFailure: true,
          legacyPrefsStoreOverride: legacyPrefsStoreOverride,
          legacyScrubberOverride: legacyScrubberOverride,
          deleteFileOverride: deleteFileOverride,
        );
    _hasPendingLegacyPlaintextCleanupOnReset = !prefsScrubbed;
    bool prefsScrubDurable = true;
    if (prefsScrubbed) {
      _pendingResetLegacyScrubberOverride = null;
      await InitUtils.clearPendingLegacyWalletConnectPlaintextScrub();
    } else {
      _pendingResetLegacyScrubberOverride = legacyScrubberOverride;
      prefsScrubDurable =
          await InitUtils.markLegacyWalletConnectPlaintextScrubPending();
      if (!prefsScrubDurable) {
        _logger.warning(
          'Legacy plaintext WalletConnect SharedPreferences cleanup failed '
          'during full reset and pending scrub marker persistence failed; '
          'reset must remain retryable',
        );
      }
    }

    bool osFullPurgeCompleted = false;
    bool osFullPurgeDurable = false;
    try {
      final bool ran = await _runTrackedFullOsPurgeIfPending(
        () => WalletScopedSecureStorage.purgeAllWalletConnectEntries(
          osDelegate,
        ),
        expectedEpoch: recordedFull.fullPurgeEpoch,
      );
      if (ran) {
        await _retireVerifiedFullOsKeychainPurge(
          expectedFullPurgeEpoch: recordedFull.fullPurgeEpoch,
          verifiedWalletEpochs: recordedFull.walletEpochs,
          cacheDirectory: cacheDirectory,
        );
      }
      osFullPurgeCompleted = ran;
      osFullPurgeDurable = ran || recordedFull.persisted;
    } on Object catch (error, stackTrace) {
      final bool persisted =
          recordedFull.persisted ||
          await _recordPendingOsKeychainPurge(
            fullPurge: true,
            cacheDirectory: cacheDirectory,
          );
      osFullPurgeDurable = persisted;
      if (!persisted ||
          !MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(
            error,
          )) {
        _hasPendingOsKeychainPurges = true;
      }
      _logger.warning(
        persisted
            ? 'OS keychain WalletConnect namespace purge failed during full '
                  'reset (${error.runtimeType}); recorded full purge for retry'
            : 'OS keychain WalletConnect namespace purge failed during full '
                  'reset (${error.runtimeType}) and pending marker persistence '
                  'failed; retained full purge in memory for retry',
        error,
        stackTrace,
      );
    }

    bool legacyLoginPurgeCompleted = true;
    bool legacyLoginPurgeDurable = true;
    if (recordedFull.legacyLoginPurgeEpoch != null &&
        osDelegate is MacOsKeychainFallbackSecureStorage) {
      legacyLoginPurgeCompleted = false;
      legacyLoginPurgeDurable = false;
      try {
        final bool ran = await _runTrackedLegacyLoginOsPurgeIfPending(
          osDelegate.purgeLegacyLoginKeychainWalletConnectEntries,
          expectedEpoch: recordedFull.legacyLoginPurgeEpoch,
        );
        if (ran) {
          await _retireVerifiedLegacyLoginOsPurge(
            expectedEpoch: recordedFull.legacyLoginPurgeEpoch!,
            cacheDirectory: cacheDirectory,
          );
        }
        legacyLoginPurgeCompleted = ran;
        legacyLoginPurgeDurable = ran || recordedFull.persisted;
        if (ran && (prefsScrubbed || prefsScrubDurable)) {
          await _clearAllPendingLegacyLoginOwners(
            cacheDirectory: cacheDirectory,
          );
        }
      } on Object catch (error, stackTrace) {
        final bool persisted =
            recordedFull.persisted ||
            await _recordPendingOsKeychainPurge(
              legacyLoginPurge: true,
              cacheDirectory: cacheDirectory,
            );
        legacyLoginPurgeDurable = persisted;
        if (persisted && (prefsScrubbed || prefsScrubDurable)) {
          await _clearAllPendingLegacyLoginOwners(
            cacheDirectory: cacheDirectory,
          );
        }
        _hasPendingOsKeychainPurges = true;
        _logger.warning(
          persisted
              ? 'macOS legacy login Keychain WalletConnect purge failed during '
                    'full reset (${error.runtimeType}); recorded legacy login '
                    'purge for retry'
              : 'macOS legacy login Keychain WalletConnect purge failed during '
                    'full reset (${error.runtimeType}) and pending marker '
                    'persistence failed; retained legacy login purge in memory '
                    'for retry',
          error,
          stackTrace,
        );
      }
    } else if (osFullPurgeCompleted && (prefsScrubbed || prefsScrubDurable)) {
      await _clearAllPendingLegacyLoginOwners(cacheDirectory: cacheDirectory);
    }
    _activeCacheDirectory = cacheDirectory ?? _activeCacheDirectory;
    _activeOsStorageOverride =
        secureStorageOverride ?? _activeOsStorageOverride;
    _syncFallbackWarningState();

    if ((!osFullPurgeCompleted && !osFullPurgeDurable) ||
        (!legacyLoginPurgeCompleted && !legacyLoginPurgeDurable) ||
        (!prefsScrubbed && !prefsScrubDurable)) {
      return LegacyWalletConnectCleanupStatus.inMemoryRetryOnly;
    }
    if (!osFullPurgeCompleted || !legacyLoginPurgeCompleted || !prefsScrubbed) {
      return LegacyWalletConnectCleanupStatus.durableRetryRecorded;
    }
    return LegacyWalletConnectCleanupStatus.completed;
  }

  @override
  Future<void> beginRekeyActiveWalletStore({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
    String? expectedWalletId,
  }) => _walletSessionMutex.protect(() async {
    if (_rekeyingStore != null) {
      throw StateError('A WalletConnect store rekey is already in progress');
    }
    final EncryptedWalletConnectStore? store = _activeEncryptedStore;
    if (_isDisposed || store == null || store.isClosed) {
      throw StateError(
        'Cannot rekey WalletConnect store: no active unlocked store',
      );
    }
    if (expectedWalletId != null && expectedWalletId.trim().isNotEmpty) {
      final String expectedNormalized =
          EncryptedWalletConnectStore.normalizeWalletId(expectedWalletId);
      if (_activeWalletId != expectedNormalized) {
        throw StateError(
          'Cannot rekey WalletConnect store: active store wallet '
          '($_activeWalletId) does not match $expectedNormalized',
        );
      }
    }
    await store.beginRekey(
      oldEncryptionKey: oldEncryptionKey,
      newEncryptionKey: newEncryptionKey,
    );
    if (_isDisposed ||
        !identical(_activeEncryptedStore, store) ||
        store.isClosed) {
      if (!store.isClosed) {
        try {
          await store.close();
        } on Object {
          // Best-effort close on disposal race.
        }
      }
      throw StateError(
        'Cannot rekey WalletConnect store: service was disposed during rekey '
        'prepare',
      );
    }
    _rekeyingStore = store;
    _activeRekeyDone = Completer<void>();
  });

  @override
  Future<void> rollbackRekeyActiveWalletStore(
    List<int> oldEncryptionKey,
  ) async {
    final EncryptedWalletConnectStore? store = _rekeyingStore;
    final Completer<void>? done = _activeRekeyDone;
    if (store == null ||
        !identical(store, _activeEncryptedStore) ||
        store.isClosed) {
      _rekeyingStore = null;
      _activeRekeyDone = null;
      if (done != null && !done.isCompleted) {
        done.complete();
      }
      throw StateError(
        'Cannot roll back WalletConnect store rekey: active rekey store is '
        'no longer open',
      );
    }
    try {
      await store.rollbackRekey(oldEncryptionKey);
    } finally {
      if (identical(_rekeyingStore, store)) {
        _rekeyingStore = null;
      }
      if (identical(_activeRekeyDone, done)) {
        _activeRekeyDone = null;
      }
      if (done != null && !done.isCompleted) {
        done.complete();
      }
    }
  }

  @override
  Future<void> commitRekeyActiveWalletStore() async {
    final EncryptedWalletConnectStore? store = _rekeyingStore;
    final Completer<void>? done = _activeRekeyDone;
    if (store == null ||
        !identical(store, _activeEncryptedStore) ||
        store.isClosed) {
      _rekeyingStore = null;
      _activeRekeyDone = null;
      if (done != null && !done.isCompleted) {
        done.complete();
      }
      throw StateError(
        'Cannot commit WalletConnect store rekey: active rekey store is '
        'no longer open',
      );
    }
    try {
      await store.commitRekey();
    } finally {
      if (identical(_rekeyingStore, store)) {
        _rekeyingStore = null;
      }
      if (identical(_activeRekeyDone, done)) {
        _activeRekeyDone = null;
      }
      if (done != null && !done.isCompleted) {
        done.complete();
      }
    }
  }

  Future<void> _teardownActiveSessionLocked() async {
    _walletSessionEpoch++;
    _resetGeneration++;
    _notifyResetStarted();

    final ReownWalletKit? previousClient = _wcClient;
    final EncryptedWalletConnectStore? previousStore = _activeEncryptedStore;

    _resetTransientSessionFields();

    if (previousClient is DesktopSigningWalletKit) {
      await previousClient.close();
    }
    if (previousStore != null && !previousStore.isClosed) {
      await previousStore.close();
    }

    if (!_isDisposed) {
      pairings.value = <PairingInfo>[];
      sessions.value = <SessionData>[];
      _syncFallbackWarningState();
    }
  }

  @override
  Future<void> init() async {
    if (!_isCreated) {
      _logger.warning('init called before create');
      return;
    }

    if (_isInitialized) {
      return;
    }

    final Future<void>? pendingInit = _initFuture;
    if (pendingInit != null) {
      await pendingInit;
      return;
    }

    final int capturedSessionEpoch = _walletSessionEpoch;
    final Future<void> createdInit = _initialize(
      capturedSessionEpoch: capturedSessionEpoch,
    );
    _initFuture = createdInit;
    try {
      await createdInit;
    } finally {
      if (!_isInitialized &&
          _walletSessionEpoch == capturedSessionEpoch &&
          identical(_initFuture, createdInit)) {
        _initFuture = null;
      }
    }
  }

  Future<void> _initialize({required int capturedSessionEpoch}) async {
    final ReownWalletKit? capturedClient = _wcClient;
    if (capturedClient == null) {
      return;
    }
    bool isSessionStale() =>
        _isDisposed ||
        _walletSessionEpoch != capturedSessionEpoch ||
        !identical(_wcClient, capturedClient);

    _suppressFallbackWarningNotification = true;
    bool launchedStartupRecovery = false;
    try {
      if (!_listenersSubscribed) {
        _subscribeListeners();
      }
      _registerEventEmitters();
      _registerRequestHandlers();
      registerAccountsIfNeeded();

      await capturedClient.init();
      if (isSessionStale()) {
        return;
      }
      _attachSecureStoreFallbackListener();

      registerAccountsIfNeeded();

      final bool hasPendingReset =
          _pendingDisconnectEverything || _hasPendingResetMarker();
      await _loadPersistedPendingRelayUnsubscriptions(
        deferLiveTopicPruning: hasPendingReset,
      );
      if (isSessionStale()) {
        return;
      }

      if (hasPendingReset ||
          _pendingDisconnectEverything ||
          _hasPendingResetMarker()) {
        bool forceFullReset = _pendingDisconnectEverything;
        _pendingDisconnectEverything = false;
        _hasUnresolvedReset = true;
        await _runInitializedReset(
          forceFullReset: forceFullReset,
          rethrowMarkerWriteError: false,
          storesReady: true,
        );
        while (_pendingDisconnectEverything && !isSessionStale()) {
          _pendingDisconnectEverything = false;
          forceFullReset = true;
          await _runInitializedReset(
            forceFullReset: forceFullReset,
            rethrowMarkerWriteError: false,
            storesReady: true,
          );
        }
        if (isSessionStale()) {
          return;
        }
        _isInitialized = true;
        if (!_hasUnresolvedReset) {
          _reloadStores();
          await _pruneLivePendingRelayUnsubscriptions();
          await _disconnectUnsupportedSessions();
          if (!isSessionStale() &&
              !_hasActiveOrPendingReset &&
              !_needsRelayReconnectAfterRecovery &&
              _pendingRecoveryRelayReconnect == null &&
              _hasPendingOrUnconfirmedRelayUnsubscriptions &&
              _isRelayConnected()) {
            unawaited(_reconcilePendingRelayUnsubscriptions());
          }
          if (!isSessionStale() && !_hasActiveOrPendingReset) {
            unawaited(_drainPendingSessionRequests());
          }
          if (!isSessionStale() && !_hasBlockingResetForSecureStorageRecovery) {
            launchedStartupRecovery = _scheduleStartupSecureStorageRecovery();
          }
        }
        return;
      }

      _isInitialized = true;
      _reloadStores();
      await _pruneLivePendingRelayUnsubscriptions();
      await _disconnectUnsupportedSessions();
      if (!isSessionStale() &&
          !_hasActiveOrPendingReset &&
          !_needsRelayReconnectAfterRecovery &&
          _pendingRecoveryRelayReconnect == null &&
          _hasPendingOrUnconfirmedRelayUnsubscriptions &&
          _isRelayConnected()) {
        unawaited(_reconcilePendingRelayUnsubscriptions());
      }
      if (!isSessionStale() && !_hasActiveOrPendingReset) {
        unawaited(_drainPendingSessionRequests());
      }
      if (!isSessionStale() && !_hasBlockingResetForSecureStorageRecovery) {
        launchedStartupRecovery = _scheduleStartupSecureStorageRecovery();
      }
    } finally {
      if (!isSessionStale() && !launchedStartupRecovery) {
        _suppressFallbackWarningNotification = false;
        _syncFallbackWarningState();
      }
    }
  }

  void _resetTransientSessionFields() {
    if (_wcClient != null && _listenersSubscribed) {
      _unsubscribeListeners();
    }
    _detachSecureStoreFallbackListener();

    _approvedProposalIds.clear();
    _proposalIdsInFlight.clear();
    _proposalPairingTopicsInFlight.clear();
    _inFlightRequestIds.clear();
    _completedRequestIds.clear();
    _pendingUnsentResponses.clear();
    _stalePendingTopics.clear();
    _registeredAccounts.clear();
    _pendingSessionCleanups.clear();
    _abortedApprovalSessionCleanupTopics.clear();
    _abortedApprovalCleanupInFlight = null;
    _pendingTransientSessionKeyDeletions.clear();
    _pendingRollbackMarkerSessions.clear();
    _pendingPairingCleanups.clear();
    _pendingTransientPairingKeyDeletions.clear();
    _pendingRollbackMarkerPairings.clear();
    _activeUnconfirmedDeactivations.clear();
    _stagingUnconfirmedDeactivations.clear();
    _activeSessionStagingCounts.clear();
    _activePairingStagingCounts.clear();
    _sessionStagingBaselines.clear();
    _sessionStagingRollbackBaselines.clear();
    _sessionStagingCommitted.clear();
    _pairingStagingAdded.clear();
    _pairingStagingRollbackBaselines.clear();
    _pairingStagingCommitted.clear();
    _knownSessionPublicKeys.clear();
    _knownSessionPairingTopics.clear();
    _topicsNeedingSessionStorePersist.clear();
    _topicsNeedingPairingStorePersist.clear();
    _pendingDisconnectEverything = false;
    _resetInFlight = null;
    _pendingRecoveryRelayDisconnect = null;
    _pendingRecoveryRelayReconnect = null;
    _hasUnresolvedReset = false;
    _hasUnresolvedFullReset = false;
    _hasUnconfirmedResetMarkerWrite = false;
    _hasUnconfirmedResetMarkerClear = false;
    _hasUnconfirmedTombstoneOnlyMarkerClear = false;
    _hasLoadedPersistedRelayUnsubscriptions = false;
    _hasUnconfirmedRelayUnsubPersist = false;
    _needsRelayReconnectAfterRecovery = false;
    _needsKeyChainPersist = false;
    _needsExpirerPersist = false;
    _isReconcilingRelayUnsubscriptions = false;
    _reconcileRelayUnsubscriptionsAgain = false;
    _inFlightPairCalls.clear();
    _timedOutInFlightPairCalls.clear();
    _inFlightPairTopics.clear();
    _inFlightPairSweptTopics.clear();
    _activePairingSweepTopics.clear();
    _pairingDeactivationEpoch.clear();
    _allPairingsDeactivationEpoch = 0;
    _inFlightStaleCleanupDisconnects.clear();
    _pairingCreateEpoch.clear();
    _topicSubscriptionEpoch.clear();
    _pendingRelayUnsubscriptions.clear();
    _persistedRelayUnsubscriptionIds.clear();
    _removedPendingRelayUnsubTopics.clear();
    _inFlightUnsubscribeTopics.clear();
    _provisionalPairingTopics.clear();
    _inFlightReconcileUnsubscribes.clear();
    _inFlightApproveCalls.clear();
    _timedOutInFlightApproveCalls.clear();
    _inFlightDisconnectCalls.clear();
    _pendingTimedOutTopicOps.clear();
    _startupRecoveryGraceTimer?.cancel();
    _startupRecoveryGraceTimer = null;
    _startupSecureStorageRecoveryInFlight = null;
    _hasNotifiedFallbackWarning = false;
    _suppressFallbackWarningNotification = false;
    _hasAttemptedStartupSecureStorageRecovery = false;
    if (!_isDisposed && _hasPausedLegacyKeychainImport.value) {
      _hasPausedLegacyKeychainImport.value = false;
    }
    _pendingResetMarkerPersist = null;
    _initFuture = null;
    _isInitialized = false;
    _activeEncryptedStore = null;
    _activeWalletId = null;
    _unavailableStoreWalletId = null;
    _wcClient = null;
  }

  @override
  FutureOr<void> onDispose() {
    if (_isDisposed) {
      return null;
    }
    _isDisposed = true;
    _walletSessionEpoch++;
    _notifyResetStarted();
    _rekeyingStore = null;
    final Completer<void>? pendingRekey = _activeRekeyDone;
    _activeRekeyDone = null;
    if (pendingRekey != null && !pendingRekey.isCompleted) {
      pendingRekey.complete();
    }

    final ReownWalletKit? previousClient = _wcClient;
    final EncryptedWalletConnectStore? previousStore = _activeEncryptedStore;
    _resetTransientSessionFields();

    if (previousClient is DesktopSigningWalletKit) {
      unawaited(previousClient.close());
    }
    if (previousStore != null && !previousStore.isClosed) {
      unawaited(previousStore.close());
    }

    pairings.dispose();
    sessions.dispose();
  }

  @override
  ReownWalletKit getWeb3Wallet() => _wcClient!;

  @override
  Future<PairingInfo> pair(Uri uri) async {
    if (_wcClient == null) {
      throw StateError('WalletConnect client not created');
    }

    await init();

    if (!_isInitialized) {
      throw StateError('WalletConnect client not initialized');
    }

    if (_hasActiveOrPendingReset) {
      await _runInitializedReset(
        forceFullReset: false,
        rethrowMarkerWriteError: false,
      );
      if (_hasActiveOrPendingReset) {
        throw StateError(
          'WalletConnect reset cleanup is still pending; cannot create a new '
          'pairing until the reset marker is cleared',
        );
      }
      unawaited(_drainPendingSessionRequests());
    }
    if (_abortedApprovalSessionCleanupTopics.isNotEmpty &&
        !_hasActiveOrPendingReset &&
        _resetInFlight == null &&
        _abortedApprovalCleanupInFlight == null) {
      unawaited(_retryPendingAbortedApprovalSessionCleanups());
    }

    if (kAddressLabelMap.isEmpty) {
      throw StateError('No wallet addresses available');
    }

    final int capturedResetGeneration = _resetGeneration;
    registerAccountsIfNeeded();
    await _cleanupStalePairings(
      expectedResetGeneration: capturedResetGeneration,
    );

    if (_isDisposed || _wcClient == null) {
      throw StateError('WalletConnect client not initialized');
    }
    if (_hasActiveOrPendingReset ||
        _resetGeneration != capturedResetGeneration) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; cannot '
        'create a new pairing until the reset marker is cleared',
      );
    }

    final String? requestedTopic = _extractPairingTopicFromUri(uri);
    final Set<String> sweptTopicsDuringPair = <String>{};
    _inFlightPairSweptTopics.add(sweptTopicsDuringPair);
    if (requestedTopic != null) {
      _inFlightPairTopics[requestedTopic] =
          (_inFlightPairTopics[requestedTopic] ?? 0) + 1;
      _recordPairingCreationEpoch(requestedTopic);
    }

    late final PairingInfo pairing;
    int? epochBeforePair;
    bool hadConfirmedStoredPairingBeforePair = false;
    bool pairCallSucceeded = false;
    bool shouldPurgeProvisionalPairing = false;
    try {
      await _awaitPendingRecoveryRelayReconnect(
        expectedResetGeneration: capturedResetGeneration,
      );

      if (requestedTopic != null) {
        await _awaitInFlightTopicCleanups(
          topic: requestedTopic,
          expectedResetGeneration: capturedResetGeneration,
        );
        if (_pendingTimedOutTopicOps.containsKey(requestedTopic) ||
            _activePairingSweepTopics.containsKey(requestedTopic)) {
          throw StateError(
            'WalletConnect cleanup for pairing topic $requestedTopic is still '
            'settling; retry pairing once unsubscribe completes',
          );
        }
      }

      if (_isDisposed || _wcClient == null) {
        throw StateError('WalletConnect client not initialized');
      }
      if (_hasActiveOrPendingReset ||
          _resetGeneration != capturedResetGeneration) {
        throw StateError(
          'WalletConnect reset cleanup is in progress or pending; cannot '
          'create a new pairing until the reset marker is cleared',
        );
      }
      if (requestedTopic != null &&
          sweptTopicsDuringPair.contains(requestedTopic)) {
        throw StateError(
          'WalletConnect reset ran while creating pairing; pairing was aborted',
        );
      }

      epochBeforePair = requestedTopic == null
          ? null
          : _currentTopicSubscriptionEpoch(requestedTopic);
      hadConfirmedStoredPairingBeforePair =
          requestedTopic != null &&
          !_provisionalPairingTopics.contains(requestedTopic) &&
          _findStoredPairing(requestedTopic) != null;

      final Completer<void> pairDone = Completer<void>();
      _inFlightPairCalls.add(pairDone.future);
      try {
        pairing = await _wcClient!.pair(uri: uri);
        pairCallSucceeded = true;
        _recordPairingCreationEpoch(pairing.topic);
      } finally {
        if (!pairCallSucceeded &&
            requestedTopic != null &&
            (!hadConfirmedStoredPairingBeforePair ||
                _provisionalPairingTopics.contains(requestedTopic)) &&
            _currentTopicSubscriptionEpoch(requestedTopic) == epochBeforePair &&
            _findStoredPairing(requestedTopic) != null) {
          _markProvisionalPairingTopic(requestedTopic);
          shouldPurgeProvisionalPairing = true;
        }
        _inFlightPairCalls.remove(pairDone.future);
        _timedOutInFlightPairCalls.remove(pairDone.future);
        pairDone.complete();
      }
    } finally {
      _inFlightPairSweptTopics.remove(sweptTopicsDuringPair);
      if (requestedTopic != null) {
        final bool isLastInFlightPair =
            (_inFlightPairTopics[requestedTopic] ?? 1) <= 1;
        if (shouldPurgeProvisionalPairing &&
            isLastInFlightPair &&
            !_isDisposed &&
            _wcClient != null &&
            !_hasActiveOrPendingReset &&
            _resetGeneration == capturedResetGeneration &&
            _currentTopicSubscriptionEpoch(requestedTopic) == epochBeforePair) {
          await _purgeProvisionalPairingAfterFailedPair(
            topic: requestedTopic,
            epochBeforePair: epochBeforePair,
          );
        }
        final int remaining = (_inFlightPairTopics[requestedTopic] ?? 1) - 1;
        if (remaining <= 0) {
          _inFlightPairTopics.remove(requestedTopic);
        } else {
          _inFlightPairTopics[requestedTopic] = remaining;
        }
      }
    }

    if (_isDisposed ||
        _wcClient == null ||
        _resetGeneration != capturedResetGeneration ||
        sweptTopicsDuringPair.contains(pairing.topic) ||
        _isProposalBlockedByReset(pairingTopic: pairing.topic)) {
      _reloadStores();
      throw StateError(
        'WalletConnect reset ran while creating pairing; pairing was aborted',
      );
    }

    _markTopicSubscriptionInstanceActive(pairing.topic);
    _reloadStores();
    return pairing;
  }

  void _recordPairingCreationEpoch(String topic) {
    if (topic.isEmpty) {
      return;
    }
    _pairingCreateEpoch.remove(topic);
    _pairingCreateEpoch[topic] = ++_pairingCreateCounter;
    if (_pairingCreateEpoch.length > _maxTrackedPairingEpochs) {
      _pairingCreateEpoch.remove(_pairingCreateEpoch.keys.first);
    }
  }

  int _currentTopicSubscriptionEpoch(String topic) =>
      _topicSubscriptionEpoch[topic] ?? 0;

  int _ensureTopicSubscriptionEpoch(String topic) {
    final int? existing = _topicSubscriptionEpoch[topic];
    if (existing != null) {
      return existing;
    }
    final int next = ++_topicSubscriptionEpochCounter;
    _topicSubscriptionEpoch[topic] = next;
    _trimTopicSubscriptionEpochs(protectedTopic: topic);
    return next;
  }

  void _markTopicSubscriptionInstanceActive(String topic) {
    if (topic.isEmpty || _isDisposed) {
      return;
    }
    _provisionalPairingTopics.remove(topic);
    _topicSubscriptionEpoch.remove(topic);
    _topicSubscriptionEpoch[topic] = ++_topicSubscriptionEpochCounter;
    _removedPendingRelayUnsubTopics.add(topic);
    _removePendingRelayUnsubscription(topic);
    _trimTopicSubscriptionEpochs(protectedTopic: topic);
  }

  void _incrementInFlightUnsubscribeTopic(String topic) {
    if (topic.isEmpty || _isDisposed) {
      return;
    }
    _inFlightUnsubscribeTopics[topic] =
        (_inFlightUnsubscribeTopics[topic] ?? 0) + 1;
  }

  void _decrementInFlightUnsubscribeTopic(String topic) {
    if (topic.isEmpty) {
      return;
    }
    final int remaining = (_inFlightUnsubscribeTopics[topic] ?? 1) - 1;
    if (remaining <= 0) {
      _inFlightUnsubscribeTopics.remove(topic);
      if (!_isDisposed) {
        _trimTopicSubscriptionEpochs();
      }
    } else {
      _inFlightUnsubscribeTopics[topic] = remaining;
    }
  }

  void _markProvisionalPairingTopic(String topic) {
    if (topic.isEmpty || _isDisposed) {
      return;
    }
    _provisionalPairingTopics
      ..remove(topic)
      ..add(topic);
    if (_provisionalPairingTopics.length > _maxTrackedPairingEpochs) {
      final List<String> evictable = <String>[];
      int excess = _provisionalPairingTopics.length - _maxTrackedPairingEpochs;
      for (final String key in _provisionalPairingTopics) {
        if (excess <= 0) {
          break;
        }
        if (key != topic &&
            !_pendingRelayUnsubscriptions.containsKey(key) &&
            !_inFlightUnsubscribeTopics.containsKey(key) &&
            !_inFlightReconcileUnsubscribes.containsKey(key) &&
            !_pendingTimedOutTopicOps.containsKey(key) &&
            !_inFlightPairTopics.containsKey(key)) {
          evictable.add(key);
          excess--;
        }
      }
      evictable.forEach(_provisionalPairingTopics.remove);
    }
  }

  void _bumpPairingDeactivationEpoch(String topic) {
    if (topic.isEmpty) {
      return;
    }
    _pairingDeactivationEpoch[topic] =
        (_pairingDeactivationEpoch[topic] ?? 0) + 1;
  }

  Future<void> _purgeProvisionalPairingAfterFailedPair({
    required String topic,
    required int? epochBeforePair,
  }) async {
    _bumpPairingDeactivationEpoch(topic);
    _activePairingSweepTopics[topic] =
        (_activePairingSweepTopics[topic] ?? 0) + 1;
    try {
      final _LocalPurgeResult purgeResult = await _purgePairingLocally(
        topic: topic,
        deferRelayUnsubscribe: true,
      );
      if (purgeResult.succeeded && !_isDisposed) {
        _reloadStores();
      } else if (!purgeResult.tombstoneSucceeded && !_isDisposed) {
        _pendingTransientPairingKeyDeletions.add(topic);
        if (_isUsingNonAuthoritativeFallbackSecureStore()) {
          await _reconcilePartialPendingCleanups();
        }
      }
      if (!_isDisposed &&
          _wcClient != null &&
          _currentTopicSubscriptionEpoch(topic) == epochBeforePair) {
        final IRelayClient relayClient = _wcClient!.core.relayClient;
        final bool hasRelaySubscription =
            relayClient is ConfirmingRelayClient &&
            (relayClient.topicMap.has(topic) ||
                relayClient.hasUnconfirmedUnsubscribe(topic));
        if (_pendingRelayUnsubscriptions.containsKey(topic)) {
          _recordPendingRelayUnsubscription(topic, epoch: epochBeforePair);
        } else if (hasRelaySubscription) {
          _recordPendingRelayUnsubscription(
            topic,
            epoch: (epochBeforePair != null && epochBeforePair > 0)
                ? epochBeforePair
                : null,
          );
        }
      }
    } on Object catch (e, s) {
      _logger.warning(
        'Failed purging provisional pairing $topic after pair() failure',
        e,
        s,
      );
    } finally {
      final int remaining = (_activePairingSweepTopics[topic] ?? 1) - 1;
      if (remaining <= 0) {
        _activePairingSweepTopics.remove(topic);
      } else {
        _activePairingSweepTopics[topic] = remaining;
      }
    }
  }

  void _trimTopicSubscriptionEpochs({String? protectedTopic}) {
    if (_topicSubscriptionEpoch.length <= _maxTrackedPairingEpochs) {
      return;
    }
    int excess = _topicSubscriptionEpoch.length - _maxTrackedPairingEpochs;
    final List<String> evictable = <String>[];
    for (final String key in _topicSubscriptionEpoch.keys) {
      if (excess <= 0) {
        break;
      }
      if (key != protectedTopic &&
          !_pendingRelayUnsubscriptions.containsKey(key) &&
          !_inFlightUnsubscribeTopics.containsKey(key) &&
          !_inFlightReconcileUnsubscribes.containsKey(key) &&
          !_pendingTimedOutTopicOps.containsKey(key) &&
          !_inFlightPairTopics.containsKey(key)) {
        evictable.add(key);
        excess--;
      }
    }
    evictable.forEach(_topicSubscriptionEpoch.remove);
  }

  void _recordPendingRelayUnsubscription(String topic, {int? epoch}) {
    if (topic.isEmpty || _isDisposed) {
      return;
    }
    final int resolvedEpoch = epoch ?? _ensureTopicSubscriptionEpoch(topic);
    if (_currentTopicSubscriptionEpoch(topic) != resolvedEpoch) {
      return;
    }
    final String? capturedSubId = _captureRelaySubscriptionId(topic);
    final bool subIdUpdated =
        capturedSubId != null &&
        capturedSubId.isNotEmpty &&
        _persistedRelayUnsubscriptionIds[topic] != capturedSubId;
    if (subIdUpdated) {
      _persistedRelayUnsubscriptionIds[topic] = capturedSubId;
    }
    final int? previousEpoch = _pendingRelayUnsubscriptions[topic];
    _pendingRelayUnsubscriptions.remove(topic);
    _pendingRelayUnsubscriptions[topic] = resolvedEpoch;
    _removedPendingRelayUnsubTopics.remove(topic);
    while (_pendingRelayUnsubscriptions.length >
        _maxPersistedPendingRelayUnsubscriptions) {
      final String evicted = _pendingRelayUnsubscriptions.keys.first;
      if (evicted == topic) {
        break;
      }
      _pendingRelayUnsubscriptions.remove(evicted);
      _persistedRelayUnsubscriptionIds.remove(evicted);
    }
    if (previousEpoch != resolvedEpoch ||
        subIdUpdated ||
        _hasUnconfirmedRelayUnsubPersist) {
      _schedulePersistPendingRelayUnsubscriptions();
    }
  }

  bool _removePendingRelayUnsubscription(String topic, {int? expectedEpoch}) {
    if (topic.isEmpty) {
      return false;
    }
    if (expectedEpoch != null &&
        _pendingRelayUnsubscriptions[topic] != expectedEpoch) {
      return false;
    }
    final bool removed = _pendingRelayUnsubscriptions.remove(topic) != null;
    if (removed) {
      _persistedRelayUnsubscriptionIds.remove(topic);
      _removedPendingRelayUnsubTopics.add(topic);
      if (!_isDisposed) {
        _schedulePersistPendingRelayUnsubscriptions();
      }
    }
    return removed;
  }

  String? _captureRelaySubscriptionId(String topic) {
    final ReownWalletKit? client = _wcClient;
    if (client == null || topic.isEmpty) {
      return null;
    }
    final IRelayClient relayClient = client.core.relayClient;
    if (relayClient is ConfirmingRelayClient) {
      final String? preserved = relayClient.preservedUnsubscribeId(topic);
      if (preserved != null && preserved.isNotEmpty) {
        return preserved;
      }
      try {
        final String? mapped = relayClient.topicMap.get(topic);
        if (mapped != null && mapped.isNotEmpty) {
          return mapped;
        }
      } on Object {
        // Ignore uninitialized or mocked topicMap reads.
      }
    }
    return null;
  }

  ({Set<String> topics, Map<String, String> subscriptionIds})
  _readPersistedPendingRelayUnsubscriptions(ReownWalletKit client) {
    final Set<String> topics = <String>{};
    final Map<String, String> subscriptionIds = <String, String>{};
    try {
      if (!client.core.storage.has(pendingRelayUnsubscriptionsStorageKey)) {
        return (topics: topics, subscriptionIds: subscriptionIds);
      }
      final Map<String, dynamic>? raw = client.core.storage.get(
        pendingRelayUnsubscriptionsStorageKey,
      );
      if (raw == null) {
        return (topics: topics, subscriptionIds: subscriptionIds);
      }
      final Object? rawTopics = raw['topics'];
      if (rawTopics is List) {
        for (final Object? item in rawTopics) {
          if (item is String && item.isNotEmpty) {
            topics.add(item);
          }
        }
      }
      final Object? rawSubscriptionIds = raw['subscriptionIds'];
      if (rawSubscriptionIds is Map) {
        for (final MapEntry<Object?, Object?> entry
            in rawSubscriptionIds.entries) {
          final Object? key = entry.key;
          final Object? value = entry.value;
          if (key is String &&
              key.isNotEmpty &&
              value is String &&
              value.isNotEmpty &&
              topics.contains(key)) {
            subscriptionIds[key] = value;
          }
        }
      }
    } on Object catch (e, s) {
      _logger.warning(
        'Failed reading persisted pending WalletConnect relay unsubscriptions',
        e,
        s,
      );
    }
    return (topics: topics, subscriptionIds: subscriptionIds);
  }

  Future<void> _loadPersistedPendingRelayUnsubscriptions({
    required bool deferLiveTopicPruning,
  }) async {
    final ReownWalletKit? client = _wcClient;
    if (client == null || _isDisposed) {
      return;
    }
    try {
      await client.core.storage.init();
    } on Object catch (e, s) {
      _logger.warning(
        'Failed initializing storage while loading persisted WalletConnect '
        'relay unsubscriptions',
        e,
        s,
      );
      return;
    }
    if (_isDisposed || !identical(_wcClient, client)) {
      return;
    }

    final ({Set<String> topics, Map<String, String> subscriptionIds})
    persisted = _readPersistedPendingRelayUnsubscriptions(client);
    _hasLoadedPersistedRelayUnsubscriptions = true;
    if (persisted.topics.isEmpty) {
      return;
    }

    final IRelayClient relayClient = client.core.relayClient;
    bool needsRewrite = false;
    for (final String topic in persisted.topics) {
      if (_removedPendingRelayUnsubTopics.contains(topic)) {
        needsRewrite = true;
        continue;
      }
      if (!deferLiveTopicPruning &&
          !_inFlightPairTopics.containsKey(topic) &&
          _isTopicLiveInStores(topic)) {
        needsRewrite = true;
        continue;
      }
      final String? persistedSubId = persisted.subscriptionIds[topic];
      if (persistedSubId != null && persistedSubId.isNotEmpty) {
        _persistedRelayUnsubscriptionIds.putIfAbsent(
          topic,
          () => persistedSubId,
        );
        if (relayClient is ConfirmingRelayClient) {
          relayClient.restorePreservedUnsubscribeId(
            topic: topic,
            subscriptionId: persistedSubId,
          );
        }
      }
      if (_pendingRelayUnsubscriptions.containsKey(topic)) {
        continue;
      }
      final int epoch = _ensureTopicSubscriptionEpoch(topic);
      _pendingRelayUnsubscriptions[topic] = epoch;
    }

    while (_pendingRelayUnsubscriptions.length >
        _maxPersistedPendingRelayUnsubscriptions) {
      final String evicted = _pendingRelayUnsubscriptions.keys.first;
      _pendingRelayUnsubscriptions.remove(evicted);
      _persistedRelayUnsubscriptionIds.remove(evicted);
      needsRewrite = true;
    }

    if (needsRewrite) {
      _schedulePersistPendingRelayUnsubscriptions();
      await _flushPendingRelayUnsubscriptionsPersist();
    }
  }

  Future<void> _pruneLivePendingRelayUnsubscriptions() async {
    if (_isDisposed ||
        _wcClient == null ||
        _pendingRelayUnsubscriptions.isEmpty) {
      return;
    }
    bool prunedAny = false;
    final List<MapEntry<String, int>> snapshot = _pendingRelayUnsubscriptions
        .entries
        .toList();
    for (final MapEntry<String, int> entry in snapshot) {
      final String topic = entry.key;
      final int queuedEpoch = entry.value;
      if (_inFlightPairTopics.containsKey(topic)) {
        continue;
      }
      if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
        if (_removePendingRelayUnsubscription(
          topic,
          expectedEpoch: queuedEpoch,
        )) {
          prunedAny = true;
        }
      }
    }
    if (prunedAny) {
      await _flushPendingRelayUnsubscriptionsPersist();
    }
  }

  void _schedulePersistPendingRelayUnsubscriptions() {
    _relayUnsubPersistQueue = _relayUnsubPersistQueue.then((_) async {
      try {
        await _persistPendingRelayUnsubscriptionsLocked();
      } on Object catch (e, s) {
        _logger.warning(
          'Failed persisting pending WalletConnect relay unsubscriptions',
          e,
          s,
        );
      }
    });
  }

  Future<void> _flushPendingRelayUnsubscriptionsPersist() async {
    if (_hasUnconfirmedRelayUnsubPersist && !_isDisposed && _wcClient != null) {
      _schedulePersistPendingRelayUnsubscriptions();
    }
    await _relayUnsubPersistQueue;
  }

  Future<void> _persistPendingRelayUnsubscriptionsLocked() async {
    final ReownWalletKit? client = _wcClient;
    if (_isDisposed || client == null) {
      return;
    }

    try {
      await client.core.storage.init();
    } on Object {
      _hasUnconfirmedRelayUnsubPersist = true;
      rethrow;
    }
    if (_isDisposed || !identical(_wcClient, client)) {
      return;
    }

    final Set<String> topicsToPersist = Set<String>.from(
      _pendingRelayUnsubscriptions.keys,
    );
    final Map<String, String> subscriptionIds = <String, String>{};

    if (!_hasLoadedPersistedRelayUnsubscriptions) {
      final ({Set<String> topics, Map<String, String> subscriptionIds})
      existing = _readPersistedPendingRelayUnsubscriptions(client);
      for (final String topic in existing.topics) {
        if (_removedPendingRelayUnsubTopics.contains(topic)) {
          continue;
        }
        if (!_inFlightPairTopics.containsKey(topic) &&
            _isTopicLiveInStores(topic)) {
          continue;
        }
        topicsToPersist.add(topic);
        final String? existingSubId = existing.subscriptionIds[topic];
        if (existingSubId != null && existingSubId.isNotEmpty) {
          subscriptionIds[topic] = existingSubId;
        }
      }
    }

    for (final String topic in topicsToPersist) {
      final String? liveOrPreserved = _captureRelaySubscriptionId(topic);
      if (liveOrPreserved != null && liveOrPreserved.isNotEmpty) {
        subscriptionIds[topic] = liveOrPreserved;
        _persistedRelayUnsubscriptionIds[topic] = liveOrPreserved;
      } else {
        final String? cached = _persistedRelayUnsubscriptionIds[topic];
        if (cached != null && cached.isNotEmpty) {
          subscriptionIds[topic] = cached;
        }
      }
    }

    if (topicsToPersist.length > _maxPersistedPendingRelayUnsubscriptions) {
      final List<String> trimmed = topicsToPersist.toList();
      final int excess =
          trimmed.length - _maxPersistedPendingRelayUnsubscriptions;
      for (final String evicted in trimmed.take(excess)) {
        topicsToPersist.remove(evicted);
        subscriptionIds.remove(evicted);
      }
    }

    if (topicsToPersist.isEmpty) {
      try {
        if (_hasUnconfirmedRelayUnsubPersist ||
            client.core.storage.has(pendingRelayUnsubscriptionsStorageKey)) {
          await client.core.storage.delete(
            pendingRelayUnsubscriptionsStorageKey,
          );
        }
        _hasUnconfirmedRelayUnsubPersist = false;
      } on Object {
        _hasUnconfirmedRelayUnsubPersist = true;
        rethrow;
      }
      return;
    }

    final List<String> sortedTopics = topicsToPersist.toList()..sort();
    final Map<String, String> sortedSubscriptionIds = <String, String>{
      for (final String topic in sortedTopics)
        if (subscriptionIds[topic] != null &&
            subscriptionIds[topic]!.isNotEmpty)
          topic: subscriptionIds[topic]!,
    };
    final Map<String, dynamic> payload = <String, dynamic>{
      'topics': sortedTopics,
      if (sortedSubscriptionIds.isNotEmpty)
        'subscriptionIds': sortedSubscriptionIds,
    };

    try {
      await client.core.storage.set(
        pendingRelayUnsubscriptionsStorageKey,
        payload,
      );
      _hasUnconfirmedRelayUnsubPersist = false;
    } on Object {
      _hasUnconfirmedRelayUnsubPersist = true;
      rethrow;
    }
  }

  bool _isTopicLiveInStores(String topic) {
    final bool hasStoredPairing = _findStoredPairing(topic) != null;
    if (!hasStoredPairing) {
      _provisionalPairingTopics.remove(topic);
    } else if (!_provisionalPairingTopics.contains(topic)) {
      return true;
    }
    if (_findStoredSession(topic) != null) {
      return true;
    }
    if (!_provisionalPairingTopics.contains(topic) &&
        pairings.value.any((PairingInfo p) => p.topic == topic)) {
      return true;
    }
    if (sessions.value.any((SessionData s) => s.topic == topic)) {
      return true;
    }
    return false;
  }

  bool _isPendingUnsubscriptionObsolete(String topic, int queuedEpoch) {
    if (_pendingRelayUnsubscriptions[topic] != queuedEpoch) {
      return true;
    }
    if (_currentTopicSubscriptionEpoch(topic) != queuedEpoch) {
      return true;
    }
    if (_inFlightPairTopics.containsKey(topic)) {
      return false;
    }
    if (_isTopicLiveInStores(topic)) {
      return true;
    }
    return false;
  }

  bool get _hasPendingOrUnconfirmedRelayUnsubscriptions {
    if (_pendingRelayUnsubscriptions.isNotEmpty) {
      return true;
    }
    final IRelayClient? relayClient = _wcClient?.core.relayClient;
    return relayClient is ConfirmingRelayClient &&
        relayClient.unconfirmedUnsubscribeTopics.isNotEmpty;
  }

  bool _isRelayConnected() {
    final ReownWalletKit? client = _wcClient;
    if (client == null || _isDisposed) {
      return false;
    }
    try {
      return client.core.relayClient.isConnected;
    } on Object {
      return false;
    }
  }

  void _notifyResetStarted() {
    if (_startupSecureStorageRecoveryInFlight != null) {
      _startupRecoveryGraceTimer?.cancel();
      _startupRecoveryGraceTimer = null;
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
    }
    if (_resetWaiters.isEmpty) {
      return;
    }
    final List<Completer<void>> waiters = _resetWaiters.toList();
    _resetWaiters.clear();
    for (final Completer<void> waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  Completer<void> _registerResetWaiter() {
    final Completer<void> waiter = Completer<void>();
    _resetWaiters.add(waiter);
    return waiter;
  }

  void _unregisterResetWaiter(Completer<void> waiter) {
    _resetWaiters.remove(waiter);
  }

  PairingInfo? _findStoredPairing(String topic) {
    if (_wcClient == null) {
      return null;
    }
    try {
      for (final PairingInfo pairing in _wcClient!.pairings.getAll()) {
        if (pairing.topic == topic) {
          return pairing;
        }
      }
    } on Object {
      return null;
    }
    return null;
  }

  Future<void> _awaitInFlightTopicCleanups({
    required String topic,
    required int expectedResetGeneration,
  }) async {
    final _RelayTimeoutBudget budget = _RelayTimeoutBudget(
      _inFlightPairWaitTimeout,
    );
    while (true) {
      final List<Future<void>> pending = <Future<void>>[
        ...?_inFlightStaleCleanupDisconnects[topic],
        ...?_inFlightReconcileUnsubscribes[topic],
      ];
      if (pending.isEmpty) {
        return;
      }
      final Duration remaining = budget.remaining;
      if (remaining == Duration.zero) {
        throw StateError(
          'WalletConnect cleanup for topic $topic is still '
          'settling; retry pairing once disconnect completes',
        );
      }
      try {
        await Future.wait<void>(pending).timeout(remaining);
      } on TimeoutException {
        throw StateError(
          'WalletConnect cleanup for topic $topic is still '
          'settling; retry pairing once disconnect completes',
        );
      }
      if (_isDisposed || _wcClient == null) {
        throw StateError('WalletConnect client not initialized');
      }
      if (_hasActiveOrPendingReset ||
          _resetGeneration != expectedResetGeneration) {
        throw StateError(
          'WalletConnect reset cleanup is in progress or pending; cannot '
          'create a new pairing until the reset marker is cleared',
        );
      }
    }
  }

  Future<void> _cleanupStalePairings({
    required int expectedResetGeneration,
  }) async {
    if (_wcClient == null ||
        _isDisposed ||
        _hasActiveOrPendingReset ||
        _resetGeneration != expectedResetGeneration) {
      return;
    }

    final int cleanupStartEpoch = _pairingCreateCounter;
    final List<PairingInfo> currentPairings = List<PairingInfo>.from(
      _wcClient!.pairings.getAll(),
    );
    final _RelayTimeoutBudget budget = _RelayTimeoutBudget(
      _inFlightPairWaitTimeout,
    );

    for (final PairingInfo snapshotPairing in currentPairings) {
      if (_wcClient == null ||
          _isDisposed ||
          _hasActiveOrPendingReset ||
          _resetGeneration != expectedResetGeneration ||
          budget.isExhausted) {
        break;
      }

      final String topic = snapshotPairing.topic;
      if (_inFlightPairTopics.containsKey(topic) ||
          _inFlightStaleCleanupDisconnects.containsKey(topic) ||
          _activePairingSweepTopics.containsKey(topic) ||
          _pendingTimedOutTopicOps.containsKey(topic)) {
        continue;
      }
      final int? createdEpoch = _pairingCreateEpoch[topic];
      if (createdEpoch != null && createdEpoch > cleanupStartEpoch) {
        continue;
      }

      final PairingInfo? livePairing = _findStoredPairing(topic);
      if (livePairing == null) {
        continue;
      }
      if (livePairing.expiry > snapshotPairing.expiry) {
        continue;
      }
      if (_isPairingProtectedByProposal(livePairing.topic)) {
        continue;
      }

      final Map<String, SessionData> sessionsForPairing = _wcClient!
          .getSessionsForPairing(pairingTopic: livePairing.topic);
      if (sessionsForPairing.isNotEmpty) {
        continue;
      }

      final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final bool isExpired = livePairing.expiry <= nowSeconds;
      final bool isInactive = !livePairing.active;
      if (!isInactive && !isExpired) {
        continue;
      }

      final Duration waitBudget = budget.remaining;
      if (waitBudget == Duration.zero) {
        budget.markTimedOut();
        break;
      }

      final ReownWalletKit client = _wcClient!;
      final Completer<void> disconnectDone = Completer<void>();
      _inFlightStaleCleanupDisconnects
          .putIfAbsent(livePairing.topic, () => <Future<void>>{})
          .add(disconnectDone.future);
      Future<void>? disconnectFuture;
      try {
        _logger.info('Removing stale orphan pairing: ${livePairing.topic}');
        disconnectFuture = client.core.pairing.disconnect(
          topic: livePairing.topic,
        );
        await disconnectFuture.timeout(waitBudget);
      } on TimeoutException catch (e, s) {
        budget.markTimedOut();
        if (disconnectFuture != null) {
          _trackTimedOutTopicCleanup(livePairing.topic, disconnectFuture);
        }
        _logger.warning(
          'Timed out removing orphan pairing ${livePairing.topic}',
          e,
          s,
        );
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to remove orphan pairing ${livePairing.topic}',
          e,
          s,
        );
      } finally {
        final Set<Future<void>>? pending =
            _inFlightStaleCleanupDisconnects[livePairing.topic];
        pending?.remove(disconnectDone.future);
        if (pending != null && pending.isEmpty) {
          _inFlightStaleCleanupDisconnects.remove(livePairing.topic);
        }
        disconnectDone.complete();
      }
    }

    if (_wcClient == null ||
        _isDisposed ||
        _hasActiveOrPendingReset ||
        _resetGeneration != expectedResetGeneration) {
      return;
    }
    _reloadStores();
  }

  bool _isPairingProtectedByProposal(String pairingTopic) {
    return _proposalPairingTopicsInFlight.containsValue(pairingTopic) ||
        _safeGetPendingProposalPairingTopics().contains(pairingTopic);
  }

  Set<String> _safeGetPendingProposalPairingTopics() {
    try {
      return _wcClient!
          .getPendingSessionProposals()
          .values
          .map((ProposalData proposal) => proposal.pairingTopic)
          .where((String topic) => topic.isNotEmpty)
          .toSet();
    } on Object {
      return const <String>{};
    }
  }

  Future<void> _disconnectUnsupportedSessions() async {
    if (_wcClient == null ||
        _isDisposed ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null) {
      return;
    }

    final List<SessionData> unsupportedSessions = <SessionData>[];
    final List<SessionData> currentSessions = List<SessionData>.from(
      _wcClient!.sessions.getAll(),
    );
    for (final SessionData session in currentSessions) {
      final List<String>? chains =
          session.namespaces[NoMService.namespace]?.chains;
      final bool hasSupportedChain =
          chains != null &&
          chains.isNotEmpty &&
          _isSupportedChainId(chains.first);
      if (!hasSupportedChain) {
        _logger.warning(
          'Disconnecting stored session ${session.topic} with unsupported '
          'chain(s): $chains',
        );
        unsupportedSessions.add(session);
      }
    }

    if (unsupportedSessions.isEmpty) {
      return;
    }

    final int capturedResetGeneration = _resetGeneration;
    final Completer<void> callDone = Completer<void>();
    _inFlightDisconnectCalls.add(callDone.future);
    final Completer<void> resetWaiter = _registerResetWaiter();

    bool isInterruptedByReset() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration;

    try {
      final bool trackTransientKeyDeletions =
          _isUsingNonAuthoritativeFallbackSecureStore();
      final Map<String, String> unsupportedTargets = <String, String>{
        for (final SessionData session in unsupportedSessions)
          session.topic: session.self.publicKey,
      };
      bool prePersistedPartialTargets = false;
      if (trackTransientKeyDeletions) {
        try {
          await _stagePartialPendingCleanups(sessions: unsupportedTargets);
          prePersistedPartialTargets = true;
        } on Object catch (e, s) {
          _logger.warning(
            'Failed persisting pending unsupported-session cleanup targets '
            'before disconnecting; deferring unsupported-session cleanup',
            e,
            s,
          );
          return;
        }
      }

      final _RelayTimeoutBudget budget = _RelayTimeoutBudget(
        _inFlightPairWaitTimeout,
      );
      final List<SessionData> sessionsNeedingLocalPurge =
          await _disconnectSessionsRemotelyBounded(
            unsupportedSessions,
            reason: Errors.getSdkError(Errors.UNSUPPORTED_CHAINS).toSignError(),
            budget: budget,
            interruptSignal: resetWaiter,
          );

      final Set<String> failedSessionTopics = sessionsNeedingLocalPurge
          .map((SessionData s) => s.topic)
          .toSet();
      final Map<String, String> confirmedTransientSessions = <String, String>{};
      final Map<String, String> failedTransientKeySessions = <String, String>{};
      for (final SessionData session in unsupportedSessions) {
        if (failedSessionTopics.contains(session.topic)) {
          continue;
        }
        if (trackTransientKeyDeletions ||
            _isUsingNonAuthoritativeFallbackSecureStore()) {
          try {
            await _recordTransientKeyChainSubKeyDeletions(<String>[
              session.topic,
              if (session.self.publicKey.isNotEmpty) session.self.publicKey,
            ], forceIfCutOver: trackTransientKeyDeletions);
            confirmedTransientSessions[session.topic] = session.self.publicKey;
          } on Object catch (e, s) {
            _pendingTransientSessionKeyDeletions[session.topic] =
                session.self.publicKey;
            failedTransientKeySessions[session.topic] = session.self.publicKey;
            _logger.warning(
              'Failed recording transient key deletion for unsupported '
              'session ${session.topic}',
              e,
              s,
            );
          }
        } else {
          confirmedTransientSessions[session.topic] = session.self.publicKey;
        }
      }

      final Set<String> topicsToUnsubscribe = <String>{};
      for (int i = 0; i < sessionsNeedingLocalPurge.length; i++) {
        final SessionData session = sessionsNeedingLocalPurge[i];
        if (isInterruptedByReset()) {
          for (int j = i; j < sessionsNeedingLocalPurge.length; j++) {
            final SessionData remaining = sessionsNeedingLocalPurge[j];
            _pendingSessionCleanups[remaining.topic] = remaining.self.publicKey;
          }
          break;
        }
        final _LocalPurgeResult purgeResult = await _purgeSessionLocally(
          topic: session.topic,
          publicKey: session.self.publicKey,
          deferRelayUnsubscribe: true,
        );
        if (purgeResult.succeeded) {
          _pendingSessionCleanups.remove(session.topic);
          confirmedTransientSessions[session.topic] = session.self.publicKey;
        } else if (purgeResult.nonTombstoneSucceeded) {
          // Session record, crypto store, and expirer were purged cleanly;
          // only the OS-keychain tombstone remains pending.
          _pendingSessionCleanups.remove(session.topic);
          _pendingTransientSessionKeyDeletions[session.topic] =
              session.self.publicKey;
          failedTransientKeySessions[session.topic] = session.self.publicKey;
        } else {
          _pendingSessionCleanups[session.topic] = session.self.publicKey;
          if (!purgeResult.tombstoneSucceeded &&
              (trackTransientKeyDeletions ||
                  _isUsingNonAuthoritativeFallbackSecureStore())) {
            _pendingTransientSessionKeyDeletions[session.topic] =
                session.self.publicKey;
            failedTransientKeySessions[session.topic] = session.self.publicKey;
          } else if (purgeResult.tombstoneSucceeded) {
            confirmedTransientSessions[session.topic] = session.self.publicKey;
          }
        }
        topicsToUnsubscribe.add(session.topic);
      }

      if (topicsToUnsubscribe.isNotEmpty) {
        await _unsubscribeTopicsBounded(
          topicsToUnsubscribe,
          budget: budget,
          interruptSignal: resetWaiter,
        );
      }
      if (!isInterruptedByReset()) {
        _reloadStores();
        if (prePersistedPartialTargets ||
            failedTransientKeySessions.isNotEmpty) {
          await _reconcilePartialPendingCleanups(
            confirmedSessions: confirmedTransientSessions,
          );
        }
      }
    } finally {
      _unregisterResetWaiter(resetWaiter);
      _inFlightDisconnectCalls.remove(callDone.future);
      callDone.complete();
    }
  }

  @override
  Future<void> activatePairing({required String topic}) async {
    if (_wcClient == null) {
      return;
    }
    await _wcClient!.core.pairing.activate(topic: topic);
    _reloadStores();
  }

  @override
  Future<void> deactivatePairing({required String topic}) async {
    if (_wcClient == null) {
      throw StateError('WalletConnect client not created');
    }
    if (_isDisposed) {
      throw StateError('WalletConnect client not initialized');
    }
    if (_hasActiveOrPendingReset || _resetInFlight != null) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; '
        'cannot deactivate pairing until reset completes',
      );
    }

    final int capturedResetGeneration = _resetGeneration;
    final Completer<void> callDone = Completer<void>();
    _inFlightDisconnectCalls.add(callDone.future);
    if (topic.isNotEmpty) {
      _bumpPairingDeactivationEpoch(topic);
      _activePairingSweepTopics[topic] =
          (_activePairingSweepTopics[topic] ?? 0) + 1;
    }
    final Completer<void> resetWaiter = _registerResetWaiter();

    bool isInterruptedByReset() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration;

    Future<void>? disconnectFuture;
    bool disconnectSettled = false;
    bool interruptedDuringRemote = false;
    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    final Map<String, String> cascadedSessions = _collectLiveSessionsForPairing(
      topic,
    );
    bool prePersistedPartialTargets = false;

    try {
      final ReownWalletKit client = _wcClient!;
      if (trackTransientKeyDeletions && topic.isNotEmpty) {
        await _stagePartialPendingCleanups(
          unconfirmedDeactivations: <String, Map<String, String>>{
            topic: cascadedSessions,
          },
        );
        prePersistedPartialTargets = true;
      }
      disconnectFuture = client.core.pairing.disconnect(topic: topic);
      final Future<bool> remoteOutcome = disconnectFuture.then<bool>(
        (_) {
          disconnectSettled = true;
          return true;
        },
        onError: (Object error, StackTrace stackTrace) {
          disconnectSettled = true;
          Error.throwWithStackTrace(error, stackTrace);
        },
      );
      final bool completedRemotely = await Future.any<bool>(<Future<bool>>[
        remoteOutcome,
        resetWaiter.future.then<bool>((_) => false),
      ]);

      if (!completedRemotely || isInterruptedByReset()) {
        interruptedDuringRemote = true;
        if (!disconnectSettled) {
          _trackTimedOutTopicCleanup(topic, disconnectFuture);
        }
        _topicsNeedingPairingStorePersist.add(topic);
        _pendingPairingCleanups.add(topic);
        if (completedRemotely && !_isDisposed && _wcClient != null) {
          _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
        }
        throw StateError(
          'WalletConnect reset ran while deactivating pairing; '
          'reset will complete cleanup',
        );
      }

      _recordUnconfirmedRelayUnsubscribeIfNeeded(client, topic);
      await _flushPendingRelayUnsubscriptionsPersist();
      if (isInterruptedByReset()) {
        _pendingPairingCleanups.add(topic);
        throw StateError(
          'WalletConnect reset ran while deactivating pairing; '
          'reset will complete cleanup',
        );
      }
      if (trackTransientKeyDeletions ||
          _isUsingNonAuthoritativeFallbackSecureStore()) {
        final Set<String> confirmedPairings = <String>{};
        final Map<String, String> confirmedSessions = <String, String>{};
        bool anyTombstoneFailed = false;
        bool hasUnfinishedCleanup = false;
        if (topic.isNotEmpty) {
          if (_pairingStillExists(topic)) {
            hasUnfinishedCleanup = true;
            _pendingTransientPairingKeyDeletions.remove(topic);
            _pendingPairingCleanups.add(topic);
          } else {
            try {
              await _recordTransientKeyChainSubKeyDeletions(<String>[
                topic,
              ], forceIfCutOver: trackTransientKeyDeletions);
              confirmedPairings.add(topic);
            } on Object catch (e, s) {
              anyTombstoneFailed = true;
              _pendingTransientPairingKeyDeletions.add(topic);
              _logger.warning(
                'Failed recording transient key deletion for deactivated '
                'pairing $topic',
                e,
                s,
              );
            }
          }
        }
        for (final MapEntry<String, String> entry in cascadedSessions.entries) {
          if (_sessionMayStillExist(entry.key)) {
            // Reown Sign's pairing-delete cascade is un-awaited and sequential;
            // never tombstone keys for a session still present in the SDK
            // store. Keep it as an unfinished session cleanup so recovery stays
            // blocked until the cascade or an explicit disconnect deletes it.
            hasUnfinishedCleanup = true;
            if (_pendingTransientSessionKeyDeletions[entry.key] ==
                entry.value) {
              _pendingTransientSessionKeyDeletions.remove(entry.key);
            }
            _pendingSessionCleanups[entry.key] = entry.value;
            continue;
          }
          try {
            await _recordTransientKeyChainSubKeyDeletions(<String>[
              entry.key,
              if (entry.value.isNotEmpty) entry.value,
            ], forceIfCutOver: trackTransientKeyDeletions);
            confirmedSessions[entry.key] = entry.value;
          } on Object catch (e, s) {
            anyTombstoneFailed = true;
            _pendingTransientSessionKeyDeletions[entry.key] = entry.value;
            _logger.warning(
              'Failed recording transient key deletion for cascaded session '
              '${entry.key} on pairing $topic',
              e,
              s,
            );
          }
        }
        if (isInterruptedByReset()) {
          _pendingPairingCleanups.add(topic);
          throw StateError(
            'WalletConnect reset ran while deactivating pairing; '
            'reset will complete cleanup',
          );
        }
        if (prePersistedPartialTargets ||
            anyTombstoneFailed ||
            hasUnfinishedCleanup) {
          await _reconcilePartialPendingCleanups(
            confirmedPairings: confirmedPairings,
            confirmedSessions: confirmedSessions,
            retiredUnconfirmedDeactivations: topic.isNotEmpty
                ? <String>{topic}
                : const <String>{},
          );
        }
      }
      _approvedProposalIds.clear();
      _reloadStores();
    } on ReownCoreError catch (e) {
      if (isInterruptedByReset()) {
        _topicsNeedingPairingStorePersist.add(topic);
        _pendingPairingCleanups.add(topic);
        throw StateError(
          'WalletConnect reset ran while deactivating pairing; '
          'reset will complete cleanup',
        );
      }
      if (prePersistedPartialTargets) {
        await _reconcileFailedDeactivatePairingTargets(
          topic: topic,
          cascadedSessions: cascadedSessions,
        );
      }
      _logger.warning('Failed to deactivate pairing: ${e.code} ${e.message}');
      rethrow;
    } on Object catch (e, s) {
      if (interruptedDuringRemote) {
        rethrow;
      }
      if (isInterruptedByReset()) {
        if (!disconnectSettled && disconnectFuture != null) {
          _trackTimedOutTopicCleanup(topic, disconnectFuture);
        }
        _topicsNeedingPairingStorePersist.add(topic);
        _pendingPairingCleanups.add(topic);
        throw StateError(
          'WalletConnect reset ran while deactivating pairing; '
          'reset will complete cleanup',
        );
      }
      if (prePersistedPartialTargets) {
        await _reconcileFailedDeactivatePairingTargets(
          topic: topic,
          cascadedSessions: cascadedSessions,
        );
      }
      _logger.severe('Unexpected error while deactivating pairing', e, s);
      rethrow;
    } finally {
      _unregisterResetWaiter(resetWaiter);
      if (topic.isNotEmpty) {
        final int remaining = (_activePairingSweepTopics[topic] ?? 1) - 1;
        if (remaining <= 0) {
          _activePairingSweepTopics.remove(topic);
        } else {
          _activePairingSweepTopics[topic] = remaining;
        }
      }
      _inFlightDisconnectCalls.remove(callDone.future);
      callDone.complete();
    }
  }

  Map<String, String> _collectLiveSessionsForPairing(
    String pairingTopic, {
    bool includeCached = false,
  }) {
    final Map<String, String> matched = <String, String>{};
    if (pairingTopic.isEmpty || _wcClient == null) {
      return matched;
    }
    if (includeCached) {
      for (final MapEntry<String, String> entry
          in _knownSessionPairingTopics.entries) {
        if (entry.value == pairingTopic) {
          matched[entry.key] = _knownSessionPublicKeys[entry.key] ?? '';
        }
      }
    }
    for (final SessionData session in sessions.value) {
      if (session.pairingTopic == pairingTopic) {
        matched[session.topic] = session.self.publicKey;
      }
    }
    try {
      for (final SessionData session in _wcClient!.sessions.getAll()) {
        if (session.pairingTopic == pairingTopic) {
          matched[session.topic] = session.self.publicKey;
        }
      }
    } on Object {
      // Best-effort lookup when store is uninitialized or mocked.
    }
    try {
      for (final SessionData session
          in _wcClient!
              .getSessionsForPairing(pairingTopic: pairingTopic)
              .values) {
        matched[session.topic] = session.self.publicKey;
      }
    } on Object {
      // Best-effort lookup when store is uninitialized or mocked.
    }
    return matched;
  }

  bool _sessionMayStillExist(String topic) {
    if (_wcClient == null || topic.isEmpty) {
      return false;
    }
    try {
      for (final SessionData session in _wcClient!.sessions.getAll()) {
        if (session.topic == topic) {
          return true;
        }
      }
      return false;
    } on Object {
      // Fail closed: if the sessions store cannot be queried, do not treat the
      // session as confirmed deleted.
      return true;
    }
  }

  /// Returns `true` if [topic] is confirmed present in the SDK pairings store,
  /// `false` if confirmed absent, or `null` if neither `pairings.has` nor
  /// `pairings.getAll` succeeded.
  bool? _tryCheckPairingExists(String topic) {
    if (_wcClient == null || topic.isEmpty) {
      return false;
    }
    bool hasSucceeded = false;
    try {
      if (_wcClient!.pairings.has(topic)) {
        return true;
      }
      hasSucceeded = true;
    } on Object {
      // Fall back to scanning pairings.getAll() when has() is unstubbed.
    }
    try {
      for (final PairingInfo pairing in _wcClient!.pairings.getAll()) {
        if (pairing.topic == topic) {
          return true;
        }
      }
      return false;
    } on Object {
      return hasSucceeded ? false : null;
    }
  }

  bool _pairingStillExists(String topic) =>
      _tryCheckPairingExists(topic) ?? true;

  Future<void> _reconcileFailedDeactivatePairingTargets({
    required String topic,
    required Map<String, String> cascadedSessions,
  }) async {
    if (_isDisposed || _wcClient == null) {
      return;
    }
    final Set<String> confirmedPairings = <String>{};
    final Set<String> rolledBackPairings = <String>{};
    final bool? pairingExists = topic.isNotEmpty
        ? _tryCheckPairingExists(topic)
        : false;
    if (pairingExists == null) {
      // Fail closed when the pairings store cannot be queried: drop transient
      // tombstone ownership so same-process Retry cannot tombstone possibly
      // live keys, while keeping the unconfirmed deactivation intact on disk
      // so recovery stays blocked until the store can be queried again.
      if (topic.isNotEmpty) {
        _pendingTransientPairingKeyDeletions.remove(topic);
      }
      for (final MapEntry<String, String> entry in cascadedSessions.entries) {
        if (_pendingTransientSessionKeyDeletions[entry.key] == entry.value) {
          _pendingTransientSessionKeyDeletions.remove(entry.key);
        }
      }
      return;
    }
    final bool pairingStillExists = pairingExists;
    if (topic.isNotEmpty) {
      if (pairingStillExists) {
        // The pairing was never deleted; track rollback-only marker cleanup
        // separately so a failed marker removal never causes Retry to tombstone
        // the live pairing's key.
        _pendingTransientPairingKeyDeletions.remove(topic);
        if (!_pendingPairingCleanups.contains(topic)) {
          _pendingRollbackMarkerPairings.add(topic);
          rolledBackPairings.add(topic);
        }
      } else {
        try {
          await _recordTransientKeyChainSubKeyDeletions(<String>[
            topic,
          ], forceIfCutOver: true);
          confirmedPairings.add(topic);
        } on Object catch (e, s) {
          _pendingTransientPairingKeyDeletions.add(topic);
          _logger.warning(
            'Failed recording transient key deletion after deactivatePairing '
            'error for $topic',
            e,
            s,
          );
        }
      }
    }
    final Map<String, String> confirmedSessions = <String, String>{};
    final Map<String, String> rolledBackSessions = <String, String>{};
    for (final MapEntry<String, String> entry in cascadedSessions.entries) {
      if (_sessionMayStillExist(entry.key)) {
        if (_pendingTransientSessionKeyDeletions[entry.key] == entry.value) {
          _pendingTransientSessionKeyDeletions.remove(entry.key);
        }
        if (pairingStillExists) {
          if (!_pendingSessionCleanups.containsKey(entry.key)) {
            _pendingRollbackMarkerSessions[entry.key] = entry.value;
            rolledBackSessions[entry.key] = entry.value;
          }
        } else {
          // The pairing itself was deleted, so any surviving session is an
          // unfinished cascade cleanup rather than a rollback.
          _pendingSessionCleanups[entry.key] = entry.value;
        }
      } else {
        try {
          await _recordTransientKeyChainSubKeyDeletions(<String>[
            entry.key,
            if (entry.value.isNotEmpty) entry.value,
          ], forceIfCutOver: true);
          confirmedSessions[entry.key] = entry.value;
        } on Object catch (e, s) {
          _pendingTransientSessionKeyDeletions[entry.key] = entry.value;
          _logger.warning(
            'Failed recording transient key deletion for cascaded session '
            '${entry.key} after deactivatePairing error',
            e,
            s,
          );
        }
      }
    }
    await _reconcilePartialPendingCleanups(
      confirmedPairings: confirmedPairings,
      confirmedSessions: confirmedSessions,
      rolledBackPairings: rolledBackPairings,
      rolledBackSessions: rolledBackSessions,
      retiredUnconfirmedDeactivations: topic.isNotEmpty
          ? <String>{topic}
          : const <String>{},
    );
  }

  @override
  Map<String, SessionData> getSessionsForPairing(String pairingTopic) {
    if (_wcClient == null) {
      return <String, SessionData>{};
    }
    return _wcClient!.getSessionsForPairing(pairingTopic: pairingTopic);
  }

  @override
  Future<void> emitAddressChangeEvent(String newAddress) {
    return _emitEventPairedDApps(
      changeName: 'addressChange',
      newValue: newAddress,
    );
  }

  @override
  Future<void> emitChainIdChangeEvent(String newChainId) {
    registerAccountsIfNeeded();
    return _emitEventPairedDApps(
      changeName: 'chainIdChange',
      newValue: newChainId,
    );
  }

  @override
  Future<void> disconnectSessions() async {
    if (_wcClient == null || _isDisposed) {
      return;
    }
    if (_hasActiveOrPendingReset || _resetInFlight != null) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; '
        'cannot disconnect sessions until reset completes',
      );
    }

    final int capturedResetGeneration = _resetGeneration;
    final Completer<void> callDone = Completer<void>();
    _inFlightDisconnectCalls.add(callDone.future);
    final Completer<void> resetWaiter = _registerResetWaiter();

    bool isInterruptedByReset() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration;

    try {
      final bool trackTransientKeyDeletions =
          _isUsingNonAuthoritativeFallbackSecureStore();
      final Map<String, String> initialResidualSessions =
          Map<String, String>.from(_pendingSessionCleanups);
      final Map<String, String> targetSessions = <String, String>{
        for (final SessionData session in sessions.value)
          session.topic: session.self.publicKey,
        if (_isInitialized)
          for (final SessionData session in _wcClient!.sessions.getAll())
            session.topic: session.self.publicKey,
        ...initialResidualSessions,
      };
      bool prePersistedPartialTargets = false;
      if (trackTransientKeyDeletions && targetSessions.isNotEmpty) {
        await _stagePartialPendingCleanups(sessions: targetSessions);
        prePersistedPartialTargets = true;
      }

      final Set<String> purgedTopics = <String>{};
      final Map<String, String> unfinishedNonTombstone = <String, String>{};
      final Map<String, String> failedTransientKeys = <String, String>{};
      final Map<String, String> unfinished = await _disconnectSessionsInternal(
        includeLiveSessions: true,
        residualSessions: prePersistedPartialTargets
            ? initialResidualSessions
            : Map<String, String>.from(_pendingSessionCleanups),
        allowedLiveTopics: prePersistedPartialTargets
            ? targetSessions.keys.toSet()
            : null,
        interruptSignal: resetWaiter,
        purgedTopicsOut: purgedTopics,
        unfinishedNonTombstoneOut: unfinishedNonTombstone,
        failedTransientSessionsOut: failedTransientKeys,
      );
      final Map<String, String> confirmedTransientSessions = <String, String>{};
      for (final String topic in purgedTopics) {
        if (!unfinished.containsKey(topic)) {
          _pendingSessionCleanups.remove(topic);
          final String? targetPubKey =
              targetSessions[topic] ??
              _pendingTransientSessionKeyDeletions[topic];
          if (targetPubKey != null) {
            confirmedTransientSessions[topic] = targetPubKey;
          }
        }
      }
      for (final MapEntry<String, String> entry in unfinished.entries) {
        if (unfinishedNonTombstone.containsKey(entry.key)) {
          _pendingSessionCleanups[entry.key] = entry.value;
          if (!failedTransientKeys.containsKey(entry.key) &&
              targetSessions.containsKey(entry.key)) {
            confirmedTransientSessions[entry.key] = entry.value;
          }
        } else {
          _pendingSessionCleanups.remove(entry.key);
        }
      }
      _pendingTransientSessionKeyDeletions.addAll(failedTransientKeys);

      if (isInterruptedByReset()) {
        _pendingSessionCleanups.addAll(unfinished);
        throw StateError(
          'WalletConnect reset ran while disconnecting sessions; '
          'reset will complete cleanup',
        );
      }
      if (prePersistedPartialTargets ||
          failedTransientKeys.isNotEmpty ||
          (_hasPendingResetMarker() && confirmedTransientSessions.isNotEmpty)) {
        await _reconcilePartialPendingCleanups(
          confirmedSessions: confirmedTransientSessions,
        );
      } else {
        confirmedTransientSessions.keys.forEach(
          _pendingTransientSessionKeyDeletions.remove,
        );
      }
    } finally {
      _unregisterResetWaiter(resetWaiter);
      _inFlightDisconnectCalls.remove(callDone.future);
      callDone.complete();
    }
  }

  Future<List<SessionData>> _disconnectSessionsRemotelyBounded(
    List<SessionData> liveSessions, {
    required ReownSignError reason,
    required _RelayTimeoutBudget budget,
    Completer<void>? interruptSignal,
  }) async {
    if (liveSessions.isEmpty) {
      return const <SessionData>[];
    }
    if ((interruptSignal?.isCompleted ?? false) || budget.isExhausted) {
      return List<SessionData>.from(liveSessions);
    }

    final Duration waitBudget = budget.remaining;
    if (waitBudget == Duration.zero) {
      budget.markTimedOut();
      return List<SessionData>.from(liveSessions);
    }

    final List<bool> succeeded = await Future.wait<bool>(
      liveSessions.map((SessionData session) async {
        final ReownWalletKit? client = _wcClient;
        if (client == null ||
            _isDisposed ||
            (interruptSignal?.isCompleted ?? false)) {
          return false;
        }
        if (_pendingTimedOutTopicOps.containsKey(session.topic)) {
          _topicsNeedingSessionStorePersist.add(session.topic);
          _needsKeyChainPersist = true;
          _needsExpirerPersist = true;
          return false;
        }
        Future<void>? disconnectFuture;
        bool disconnectSettled = false;
        try {
          disconnectFuture = client.disconnectSession(
            topic: session.topic,
            reason: reason,
          );
          final bool completedRemotely;
          if (interruptSignal != null) {
            final Future<bool> remoteOutcome = disconnectFuture.then<bool>(
              (_) {
                disconnectSettled = true;
                return true;
              },
              onError: (Object error, StackTrace stackTrace) {
                disconnectSettled = true;
                Error.throwWithStackTrace(error, stackTrace);
              },
            );
            completedRemotely = await Future.any<bool>(<Future<bool>>[
              remoteOutcome,
              interruptSignal.future.then<bool>((_) => false),
            ]).timeout(waitBudget);
          } else {
            await disconnectFuture.timeout(waitBudget);
            disconnectSettled = true;
            completedRemotely = true;
          }
          if (!completedRemotely) {
            if (!disconnectSettled) {
              _trackTimedOutTopicCleanup(session.topic, disconnectFuture);
            }
            _topicsNeedingSessionStorePersist.add(session.topic);
            _needsKeyChainPersist = true;
            _needsExpirerPersist = true;
            return false;
          }
          _topicsNeedingSessionStorePersist.remove(session.topic);
          _recordUnconfirmedRelayUnsubscribeIfNeeded(client, session.topic);
          return true;
        } on Object catch (e, s) {
          if (e is TimeoutException) {
            budget.markTimedOut();
            if (disconnectFuture != null && !disconnectSettled) {
              _trackTimedOutTopicCleanup(session.topic, disconnectFuture);
            }
          }
          _logger.warning(
            'Failed to disconnect session ${session.topic} remotely; '
            'purging local session state and key material',
            e,
            s,
          );
          // Reown's disconnectSession can delete in-memory session, keychain,
          // and expirer entries before calling persist(), so ensure the
          // follow-up local purge flushes all three stores even if delete() is
          // a no-op.
          _topicsNeedingSessionStorePersist.add(session.topic);
          _needsKeyChainPersist = true;
          _needsExpirerPersist = true;
          return false;
        }
      }),
    );

    final List<SessionData> failedSessions = <SessionData>[];
    for (int i = 0; i < liveSessions.length; i++) {
      if (!succeeded[i]) {
        failedSessions.add(liveSessions[i]);
      }
    }
    return failedSessions;
  }

  Future<Map<String, String>> _disconnectSessionsInternal({
    required bool includeLiveSessions,
    Map<String, String> residualSessions = const <String, String>{},
    Set<String>? allowedLiveTopics,
    bool storesReady = false,
    _RelayTimeoutBudget? relayBudget,
    Completer<void>? interruptSignal,
    Set<String>? purgedTopicsOut,
    Map<String, String>? unfinishedNonTombstoneOut,
    Map<String, String>? failedTransientSessionsOut,
  }) async {
    if (_wcClient == null) {
      unfinishedNonTombstoneOut?.addAll(residualSessions);
      return Map<String, String>.from(residualSessions);
    }

    final _RelayTimeoutBudget budget =
        relayBudget ?? _RelayTimeoutBudget(_inFlightPairWaitTimeout);
    final Map<String, SessionData> sessionsByTopic = <String, SessionData>{
      if (includeLiveSessions) ...<String, SessionData>{
        for (final SessionData session in sessions.value)
          if (allowedLiveTopics == null ||
              allowedLiveTopics.contains(session.topic))
            session.topic: session,
        if (_isInitialized || storesReady)
          for (final SessionData session in _wcClient!.sessions.getAll())
            if (allowedLiveTopics == null ||
                allowedLiveTopics.contains(session.topic))
              session.topic: session,
      },
    };
    final Map<String, String> unfinishedSessions = <String, String>{};
    final Set<String> topicsToUnsubscribe = <String>{};

    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    final List<SessionData> sessionsNeedingLocalPurge =
        await _disconnectSessionsRemotelyBounded(
          sessionsByTopic.values.toList(),
          reason: Errors.getSdkError(Errors.USER_DISCONNECTED).toSignError(),
          budget: budget,
          interruptSignal: interruptSignal,
        );

    final Set<String> failedSessionTopics = sessionsNeedingLocalPurge
        .map((SessionData s) => s.topic)
        .toSet();
    for (final MapEntry<String, SessionData> entry in sessionsByTopic.entries) {
      if (failedSessionTopics.contains(entry.key)) {
        continue;
      }
      if (trackTransientKeyDeletions ||
          _isUsingNonAuthoritativeFallbackSecureStore()) {
        try {
          await _recordTransientKeyChainSubKeyDeletions(<String>[
            entry.key,
            if (entry.value.self.publicKey.isNotEmpty)
              entry.value.self.publicKey,
          ], forceIfCutOver: trackTransientKeyDeletions);
        } on Object catch (e, s) {
          unfinishedSessions[entry.key] = entry.value.self.publicKey;
          failedTransientSessionsOut?[entry.key] = entry.value.self.publicKey;
          _logger.warning(
            'Failed recording transient key deletion for disconnected '
            'session ${entry.key}',
            e,
            s,
          );
          continue;
        }
      }
      purgedTopicsOut?.add(entry.key);
    }

    for (final SessionData session in sessionsNeedingLocalPurge) {
      if (interruptSignal?.isCompleted ?? false) {
        unfinishedSessions[session.topic] = session.self.publicKey;
        unfinishedNonTombstoneOut?[session.topic] = session.self.publicKey;
        continue;
      }
      final _LocalPurgeResult purgeResult = await _purgeSessionLocally(
        topic: session.topic,
        publicKey: session.self.publicKey,
        deferRelayUnsubscribe: true,
      );
      if (purgeResult.succeeded) {
        purgedTopicsOut?.add(session.topic);
      } else {
        unfinishedSessions[session.topic] = session.self.publicKey;
        if (!purgeResult.nonTombstoneSucceeded) {
          unfinishedNonTombstoneOut?[session.topic] = session.self.publicKey;
        }
        if (!purgeResult.tombstoneSucceeded &&
            (trackTransientKeyDeletions ||
                _isUsingNonAuthoritativeFallbackSecureStore())) {
          failedTransientSessionsOut?[session.topic] = session.self.publicKey;
        }
      }
      topicsToUnsubscribe.add(session.topic);
    }

    for (final MapEntry<String, String> residual in residualSessions.entries) {
      if (sessionsByTopic.containsKey(residual.key)) {
        continue;
      }
      if (interruptSignal?.isCompleted ?? false) {
        unfinishedSessions[residual.key] = residual.value;
        unfinishedNonTombstoneOut?[residual.key] = residual.value;
        continue;
      }
      final _LocalPurgeResult purgeResult = await _purgeSessionLocally(
        topic: residual.key,
        publicKey: residual.value,
        deferRelayUnsubscribe: true,
      );
      if (purgeResult.succeeded) {
        purgedTopicsOut?.add(residual.key);
      } else {
        unfinishedSessions[residual.key] = residual.value;
        if (!purgeResult.nonTombstoneSucceeded) {
          unfinishedNonTombstoneOut?[residual.key] = residual.value;
        }
        if (!purgeResult.tombstoneSucceeded &&
            (trackTransientKeyDeletions ||
                _isUsingNonAuthoritativeFallbackSecureStore())) {
          failedTransientSessionsOut?[residual.key] = residual.value;
        }
      }
      topicsToUnsubscribe.add(residual.key);
    }

    await _unsubscribeTopicsBounded(
      topicsToUnsubscribe,
      budget: budget,
      interruptSignal: interruptSignal,
    );

    if (!(interruptSignal?.isCompleted ?? false)) {
      _approvedProposalIds.clear();
      _pendingUnsentResponses.clear();
      _reloadStores();
    }
    return unfinishedSessions;
  }

  Future<_LocalPurgeResult> _purgeSessionLocally({
    required String topic,
    required String publicKey,
    bool deferRelayUnsubscribe = false,
  }) async {
    if (_wcClient == null) {
      return const _LocalPurgeResult(
        nonTombstoneSucceeded: false,
        tombstoneSucceeded: false,
      );
    }

    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    bool sessionStoreSucceeded = true;
    bool cryptoDeletesSucceeded = true;
    bool keyChainPersistSucceeded = true;
    bool transientTombstoneSucceeded = true;
    bool expirerDeleteSucceeded = true;
    bool expirerPersistSucceeded = true;

    try {
      await _wcClient!.sessions.delete(topic);
      if (_topicsNeedingSessionStorePersist.contains(topic)) {
        await _wcClient!.sessions.persist();
        _topicsNeedingSessionStorePersist.remove(topic);
      }
    } on Object catch (e, s) {
      sessionStoreSucceeded = false;
      _topicsNeedingSessionStorePersist.add(topic);
      _logger.warning('Failed deleting local session $topic', e, s);
    }
    if (publicKey.isNotEmpty) {
      try {
        await _wcClient!.core.crypto.deleteKeyPair(publicKey);
      } on Object catch (e, s) {
        cryptoDeletesSucceeded = false;
        _needsKeyChainPersist = true;
        _logger.warning('Failed deleting session key pair for $topic', e, s);
      }
    }
    try {
      await _wcClient!.core.crypto.deleteSymKey(topic);
    } on Object catch (e, s) {
      cryptoDeletesSucceeded = false;
      _needsKeyChainPersist = true;
      _logger.warning('Failed deleting session symKey for $topic', e, s);
    }
    if (cryptoDeletesSucceeded && _needsKeyChainPersist) {
      try {
        await _wcClient!.core.crypto.keyChain.persist();
        _needsKeyChainPersist = false;
      } on Object catch (e, s) {
        keyChainPersistSucceeded = false;
        _logger.warning(
          'Failed persisting keychain after deleting keys for session $topic',
          e,
          s,
        );
      }
    }
    final bool shouldTrackTombstone =
        trackTransientKeyDeletions ||
        _isUsingNonAuthoritativeFallbackSecureStore();
    if (cryptoDeletesSucceeded && shouldTrackTombstone) {
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
          if (publicKey.isNotEmpty) publicKey,
        ], forceIfCutOver: trackTransientKeyDeletions);
      } on Object catch (e, s) {
        transientTombstoneSucceeded = false;
        _logger.warning(
          'Failed recording transient key deletion for session $topic',
          e,
          s,
        );
      }
    } else if (!cryptoDeletesSucceeded && shouldTrackTombstone) {
      transientTombstoneSucceeded = false;
    }
    try {
      await _wcClient!.core.expirer.delete(topic);
    } on Object catch (e, s) {
      expirerDeleteSucceeded = false;
      _needsExpirerPersist = true;
      _logger.warning('Failed deleting session expirer entry for $topic', e, s);
    }
    if (expirerDeleteSucceeded && _needsExpirerPersist) {
      try {
        await _wcClient!.core.expirer.persist();
        _needsExpirerPersist = false;
      } on Object catch (e, s) {
        expirerPersistSucceeded = false;
        _logger.warning(
          'Failed persisting expirer after deleting session $topic',
          e,
          s,
        );
      }
    }
    if (!deferRelayUnsubscribe) {
      await _unsubscribeTopicBounded(topic);
    }

    return _LocalPurgeResult(
      nonTombstoneSucceeded:
          sessionStoreSucceeded &&
          cryptoDeletesSucceeded &&
          keyChainPersistSucceeded &&
          expirerDeleteSucceeded &&
          expirerPersistSucceeded,
      tombstoneSucceeded: transientTombstoneSucceeded,
    );
  }

  Future<_LocalPurgeResult> _purgePairingLocally({
    required String topic,
    bool deferRelayUnsubscribe = false,
  }) async {
    if (_wcClient == null) {
      return const _LocalPurgeResult(
        nonTombstoneSucceeded: false,
        tombstoneSucceeded: false,
      );
    }

    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    bool pairingStoreSucceeded = true;
    bool cryptoDeleteSucceeded = true;
    bool keyChainPersistSucceeded = true;
    bool transientTombstoneSucceeded = true;
    bool expirerDeleteSucceeded = true;
    bool expirerPersistSucceeded = true;

    try {
      await _wcClient!.pairings.delete(topic);
      _provisionalPairingTopics.remove(topic);
      if (_topicsNeedingPairingStorePersist.contains(topic)) {
        await _wcClient!.pairings.persist();
        _topicsNeedingPairingStorePersist.remove(topic);
      }
    } on Object catch (e, s) {
      pairingStoreSucceeded = false;
      _topicsNeedingPairingStorePersist.add(topic);
      _logger.warning('Failed deleting local pairing $topic', e, s);
    }
    try {
      await _wcClient!.core.crypto.deleteSymKey(topic);
    } on Object catch (e, s) {
      cryptoDeleteSucceeded = false;
      _needsKeyChainPersist = true;
      _logger.warning('Failed deleting pairing symKey for $topic', e, s);
    }
    if (cryptoDeleteSucceeded && _needsKeyChainPersist) {
      try {
        await _wcClient!.core.crypto.keyChain.persist();
        _needsKeyChainPersist = false;
      } on Object catch (e, s) {
        keyChainPersistSucceeded = false;
        _logger.warning(
          'Failed persisting keychain after deleting symKey for pairing $topic',
          e,
          s,
        );
      }
    }
    final bool shouldTrackTombstone =
        trackTransientKeyDeletions ||
        _isUsingNonAuthoritativeFallbackSecureStore();
    if (cryptoDeleteSucceeded && shouldTrackTombstone) {
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
        ], forceIfCutOver: trackTransientKeyDeletions);
      } on Object catch (e, s) {
        transientTombstoneSucceeded = false;
        _logger.warning(
          'Failed recording transient key deletion for pairing $topic',
          e,
          s,
        );
      }
    } else if (!cryptoDeleteSucceeded && shouldTrackTombstone) {
      transientTombstoneSucceeded = false;
    }
    try {
      await _wcClient!.core.expirer.delete(topic);
    } on Object catch (e, s) {
      expirerDeleteSucceeded = false;
      _needsExpirerPersist = true;
      _logger.warning('Failed deleting pairing expirer entry for $topic', e, s);
    }
    if (expirerDeleteSucceeded && _needsExpirerPersist) {
      try {
        await _wcClient!.core.expirer.persist();
        _needsExpirerPersist = false;
      } on Object catch (e, s) {
        expirerPersistSucceeded = false;
        _logger.warning(
          'Failed persisting expirer after deleting pairing $topic',
          e,
          s,
        );
      }
    }
    if (!deferRelayUnsubscribe) {
      await _unsubscribeTopicBounded(topic);
    }

    return _LocalPurgeResult(
      nonTombstoneSucceeded:
          pairingStoreSucceeded &&
          cryptoDeleteSucceeded &&
          keyChainPersistSucceeded &&
          expirerDeleteSucceeded &&
          expirerPersistSucceeded,
      tombstoneSucceeded: transientTombstoneSucceeded,
    );
  }

  String? _extractPairingTopicFromUri(Uri uri) {
    final List<String> pathParts = uri.path.split('@');
    if (pathParts.length >= 2 && pathParts.first.isNotEmpty) {
      return pathParts.first;
    }
    if (uri.userInfo.isNotEmpty) {
      return uri.userInfo;
    }
    return null;
  }

  void _trackTimedOutTopicCleanup<T>(
    String topic,
    Future<T> operation, {
    void Function(T result)? onSuccess,
  }) {
    if (topic.isEmpty) {
      return;
    }
    _pendingTimedOutTopicOps
        .putIfAbsent(topic, () => <Future<Object?>>{})
        .add(operation);
    unawaited(
      operation
          .then<void>((T result) {
            onSuccess?.call(result);
          }, onError: (Object _, StackTrace _) {})
          .whenComplete(() {
            final Set<Future<Object?>>? ops = _pendingTimedOutTopicOps[topic];
            ops?.remove(operation);
            if (ops != null && ops.isEmpty) {
              _pendingTimedOutTopicOps.remove(topic);
              if (!_isDisposed) {
                _trimTopicSubscriptionEpochs();
              }
            }
          }),
    );
  }

  Future<bool> _unsubscribeFromRelay(
    ReownWalletKit client,
    String topic,
  ) async {
    final IRelayClient relayClient = client.core.relayClient;
    if (relayClient is ConfirmingRelayClient) {
      return await relayClient.unsubscribeWithConfirmation(topic: topic);
    }

    bool observedRelayError = false;
    void onRelayError(ErrorEvent? _) {
      observedRelayError = true;
    }

    relayClient.onRelayClientError.subscribe(onRelayError);
    try {
      await relayClient.unsubscribe(topic: topic);
    } finally {
      relayClient.onRelayClientError.unsubscribe(onRelayError);
    }
    return !observedRelayError;
  }

  void _recordUnconfirmedRelayUnsubscribeIfNeeded(
    ReownWalletKit client,
    String topic,
  ) {
    final IRelayClient relayClient = client.core.relayClient;
    if (relayClient is ConfirmingRelayClient &&
        relayClient.hasUnconfirmedUnsubscribe(topic)) {
      _recordPendingRelayUnsubscription(topic);
    }
  }

  void _enqueueAllUnconfirmedRelayUnsubscribes() {
    final ReownWalletKit? client = _wcClient;
    if (client == null || _isDisposed) {
      return;
    }
    final IRelayClient relayClient = client.core.relayClient;
    if (relayClient is! ConfirmingRelayClient) {
      return;
    }
    for (final String topic in relayClient.unconfirmedUnsubscribeTopics) {
      if (_pendingRelayUnsubscriptions.containsKey(topic) ||
          _inFlightPairTopics.containsKey(topic) ||
          _inFlightUnsubscribeTopics.containsKey(topic) ||
          _inFlightReconcileUnsubscribes.containsKey(topic) ||
          _pendingTimedOutTopicOps.containsKey(topic) ||
          _isTopicLiveInStores(topic)) {
        continue;
      }
      _recordPendingRelayUnsubscription(topic);
    }
  }

  Future<void> _unsubscribeTopicBounded(
    String topic, {
    _RelayTimeoutBudget? budget,
  }) {
    return _unsubscribeTopicsBounded(<String>[
      topic,
    ], budget: budget ?? _RelayTimeoutBudget(_inFlightPairWaitTimeout));
  }

  Future<void> _unsubscribeTopicsBounded(
    Iterable<String> topics, {
    required _RelayTimeoutBudget budget,
    Completer<void>? interruptSignal,
  }) async {
    final ReownWalletKit? client = _wcClient;
    if (client == null || _isDisposed) {
      return;
    }

    final List<String> uniqueTopics = topics
        .where((String topic) => topic.isNotEmpty)
        .toSet()
        .toList();
    if (uniqueTopics.isEmpty) {
      return;
    }

    if ((interruptSignal?.isCompleted ?? false) || budget.isExhausted) {
      uniqueTopics.forEach(_recordPendingRelayUnsubscription);
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    final List<String> eligibleTopics = <String>[];
    for (final String topic in uniqueTopics) {
      if (_pendingTimedOutTopicOps.containsKey(topic)) {
        _recordPendingRelayUnsubscription(topic);
        continue;
      }
      eligibleTopics.add(topic);
    }
    if (eligibleTopics.isEmpty) {
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    final Duration waitBudget = budget.remaining;
    if (waitBudget == Duration.zero) {
      budget.markTimedOut();
      eligibleTopics.forEach(_recordPendingRelayUnsubscription);
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    await Future.wait<void>(
      eligibleTopics.map((String topic) async {
        if (interruptSignal?.isCompleted ?? false) {
          _recordPendingRelayUnsubscription(topic);
          return;
        }
        _incrementInFlightUnsubscribeTopic(topic);
        try {
          final int capturedEpoch = _ensureTopicSubscriptionEpoch(topic);
          Future<bool>? unsubscribeFuture;
          bool unsubscribeSettled = false;
          try {
            unsubscribeFuture = _unsubscribeFromRelay(client, topic);
            final bool? confirmed;
            if (interruptSignal != null) {
              final Future<bool?> outcome = unsubscribeFuture.then<bool?>(
                (bool result) {
                  unsubscribeSettled = true;
                  return result;
                },
                onError: (Object error, StackTrace stackTrace) {
                  unsubscribeSettled = true;
                  Error.throwWithStackTrace(error, stackTrace);
                },
              );
              confirmed = await Future.any<bool?>(<Future<bool?>>[
                outcome,
                interruptSignal.future.then<bool?>((_) => null),
              ]).timeout(waitBudget);
            } else {
              confirmed = await unsubscribeFuture.timeout(waitBudget);
              unsubscribeSettled = true;
            }
            if (confirmed == true) {
              _removePendingRelayUnsubscription(
                topic,
                expectedEpoch: capturedEpoch,
              );
            } else {
              if (!unsubscribeSettled) {
                _trackTimedOutTopicCleanup<bool>(
                  topic,
                  unsubscribeFuture,
                  onSuccess: (bool lateConfirmed) {
                    if (lateConfirmed) {
                      _removePendingRelayUnsubscription(
                        topic,
                        expectedEpoch: capturedEpoch,
                      );
                    }
                  },
                );
              }
              _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
            }
          } on TimeoutException {
            budget.markTimedOut();
            if (unsubscribeFuture != null && !unsubscribeSettled) {
              _trackTimedOutTopicCleanup<bool>(
                topic,
                unsubscribeFuture,
                onSuccess: (bool confirmed) {
                  if (confirmed) {
                    _removePendingRelayUnsubscription(
                      topic,
                      expectedEpoch: capturedEpoch,
                    );
                  }
                },
              );
            }
            _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
          } on Object {
            // Relay may be offline or unresponsive during local reset.
            _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
          }
        } finally {
          _decrementInFlightUnsubscribeTopic(topic);
        }
      }),
    );
    await _flushPendingRelayUnsubscriptionsPersist();
  }

  Future<void> _reconcilePendingRelayUnsubscriptions() async {
    if (_isReconcilingRelayUnsubscriptions) {
      _reconcileRelayUnsubscriptionsAgain = true;
      return;
    }
    _isReconcilingRelayUnsubscriptions = true;
    try {
      do {
        _reconcileRelayUnsubscriptionsAgain = false;
        await _reconcilePendingRelayUnsubscriptionsPass();
      } while (_reconcileRelayUnsubscriptionsAgain &&
          !_isDisposed &&
          _wcClient != null &&
          _isInitialized &&
          !_hasActiveOrPendingReset &&
          _hasPendingOrUnconfirmedRelayUnsubscriptions);
    } finally {
      _isReconcilingRelayUnsubscriptions = false;
    }
  }

  Future<void> _reconcilePendingRelayUnsubscriptionsPass() async {
    final ReownWalletKit? client = _wcClient;
    if (client == null ||
        _isDisposed ||
        !_isInitialized ||
        _hasActiveOrPendingReset) {
      return;
    }
    _enqueueAllUnconfirmedRelayUnsubscribes();
    if (_pendingRelayUnsubscriptions.isEmpty) {
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    final _RelayTimeoutBudget budget = _RelayTimeoutBudget(
      _inFlightPairWaitTimeout,
    );
    final List<MapEntry<String, int>> snapshot = _pendingRelayUnsubscriptions
        .entries
        .toList();
    final List<MapEntry<String, int>> eligible = <MapEntry<String, int>>[];

    for (final MapEntry<String, int> entry in snapshot) {
      final String topic = entry.key;
      final int queuedEpoch = entry.value;
      if (_inFlightPairTopics.containsKey(topic) ||
          _inFlightUnsubscribeTopics.containsKey(topic) ||
          _pendingTimedOutTopicOps.containsKey(topic) ||
          _inFlightReconcileUnsubscribes.containsKey(topic) ||
          _activePairingSweepTopics.containsKey(topic) ||
          _inFlightStaleCleanupDisconnects.containsKey(topic)) {
        continue;
      }
      if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
        _removePendingRelayUnsubscription(topic, expectedEpoch: queuedEpoch);
        continue;
      }
      eligible.add(entry);
    }

    if (eligible.isEmpty) {
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    final Duration waitBudget = budget.remaining;
    if (waitBudget == Duration.zero) {
      await _flushPendingRelayUnsubscriptionsPersist();
      return;
    }

    await Future.wait<void>(
      eligible.map((MapEntry<String, int> entry) async {
        final String topic = entry.key;
        final int queuedEpoch = entry.value;

        if (_isDisposed ||
            !identical(_wcClient, client) ||
            _hasActiveOrPendingReset) {
          return;
        }
        if (_inFlightPairTopics.containsKey(topic) ||
            _inFlightUnsubscribeTopics.containsKey(topic) ||
            _pendingTimedOutTopicOps.containsKey(topic) ||
            _inFlightReconcileUnsubscribes.containsKey(topic) ||
            _activePairingSweepTopics.containsKey(topic) ||
            _inFlightStaleCleanupDisconnects.containsKey(topic)) {
          return;
        }
        if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
          _removePendingRelayUnsubscription(topic, expectedEpoch: queuedEpoch);
          return;
        }

        final Completer<void> unsubDone = Completer<void>();
        _inFlightReconcileUnsubscribes
            .putIfAbsent(topic, () => <Future<void>>{})
            .add(unsubDone.future);
        Future<bool>? unsubscribeFuture;
        try {
          unsubscribeFuture = _unsubscribeFromRelay(client, topic);
          final bool confirmed = await unsubscribeFuture.timeout(waitBudget);
          if (confirmed) {
            _removePendingRelayUnsubscription(
              topic,
              expectedEpoch: queuedEpoch,
            );
          } else if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
            _removePendingRelayUnsubscription(
              topic,
              expectedEpoch: queuedEpoch,
            );
          }
        } on TimeoutException {
          budget.markTimedOut();
          if (unsubscribeFuture != null) {
            _trackTimedOutTopicCleanup<bool>(
              topic,
              unsubscribeFuture,
              onSuccess: (bool confirmed) {
                if (confirmed) {
                  _removePendingRelayUnsubscription(
                    topic,
                    expectedEpoch: queuedEpoch,
                  );
                }
              },
            );
          }
          if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
            _removePendingRelayUnsubscription(
              topic,
              expectedEpoch: queuedEpoch,
            );
          }
        } on Object catch (e, s) {
          _logger.fine(
            'Failed reconciling deferred WalletConnect relay unsubscribe '
            'for $topic',
            e,
            s,
          );
          if (_isPendingUnsubscriptionObsolete(topic, queuedEpoch)) {
            _removePendingRelayUnsubscription(
              topic,
              expectedEpoch: queuedEpoch,
            );
          }
        } finally {
          final Set<Future<void>>? pending =
              _inFlightReconcileUnsubscribes[topic];
          pending?.remove(unsubDone.future);
          if (pending != null && pending.isEmpty) {
            _inFlightReconcileUnsubscribes.remove(topic);
          }
          unsubDone.complete();
        }
      }),
    );
    await _flushPendingRelayUnsubscriptionsPersist();
  }

  @override
  Future<void> disconnectAllPairings() async {
    if (_wcClient == null || _isDisposed) {
      return;
    }
    if (_hasActiveOrPendingReset || _resetInFlight != null) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; '
        'cannot disconnect pairings until reset completes',
      );
    }

    final int capturedResetGeneration = _resetGeneration;
    _allPairingsDeactivationEpoch++;
    final Completer<void> callDone = Completer<void>();
    _inFlightDisconnectCalls.add(callDone.future);
    final Completer<void> resetWaiter = _registerResetWaiter();

    bool isInterruptedByReset() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration;

    try {
      final bool trackTransientKeyDeletions =
          _isUsingNonAuthoritativeFallbackSecureStore();
      final Set<String> initialResidualPairings = Set<String>.from(
        _pendingPairingCleanups,
      );
      final Set<String> targetPairings = <String>{
        for (final PairingInfo pairing in pairings.value) pairing.topic,
        if (_isInitialized)
          for (final PairingInfo pairing in _wcClient!.pairings.getAll())
            pairing.topic,
        ...initialResidualPairings,
      };
      final Map<String, String> targetCascadedSessions = <String, String>{};
      for (final String pairingTopic in targetPairings) {
        targetCascadedSessions.addAll(
          _collectLiveSessionsForPairing(pairingTopic),
        );
      }
      bool prePersistedPartialTargets = false;
      if (trackTransientKeyDeletions &&
          (targetPairings.isNotEmpty || targetCascadedSessions.isNotEmpty)) {
        await _stagePartialPendingCleanups(
          pairings: targetPairings,
          sessions: targetCascadedSessions,
        );
        prePersistedPartialTargets = true;
      }

      final Set<String> purgedTopics = <String>{};
      final Set<String> unfinishedNonTombstone = <String>{};
      final Set<String> failedTransientPairings = <String>{};
      final Map<String, String> confirmedCascadedSessions = <String, String>{};
      final Map<String, String> failedCascadedSessions = <String, String>{};
      final Map<String, String> unfinishedCascadedSessions = <String, String>{};
      final Set<String> unfinished = await _disconnectPairingsInternal(
        includeLivePairings: true,
        residualPairings: prePersistedPartialTargets
            ? initialResidualPairings
            : Set<String>.from(_pendingPairingCleanups),
        allowedLiveTopics: prePersistedPartialTargets ? targetPairings : null,
        interruptSignal: resetWaiter,
        purgedTopicsOut: purgedTopics,
        unfinishedNonTombstoneOut: unfinishedNonTombstone,
        failedTransientPairingsOut: failedTransientPairings,
        confirmedCascadedSessionsOut: confirmedCascadedSessions,
        failedCascadedSessionsOut: failedCascadedSessions,
        unfinishedCascadedSessionsOut: unfinishedCascadedSessions,
      );
      if (prePersistedPartialTargets && !isInterruptedByReset()) {
        for (final MapEntry<String, String> entry
            in targetCascadedSessions.entries) {
          if (confirmedCascadedSessions.containsKey(entry.key) ||
              failedCascadedSessions.containsKey(entry.key) ||
              unfinishedCascadedSessions.containsKey(entry.key)) {
            continue;
          }
          if (_sessionMayStillExist(entry.key)) {
            if (_pendingTransientSessionKeyDeletions[entry.key] ==
                entry.value) {
              _pendingTransientSessionKeyDeletions.remove(entry.key);
            }
            _pendingSessionCleanups[entry.key] = entry.value;
            unfinishedCascadedSessions[entry.key] = entry.value;
          } else {
            try {
              await _recordTransientKeyChainSubKeyDeletions(<String>[
                entry.key,
                if (entry.value.isNotEmpty) entry.value,
              ], forceIfCutOver: true);
              confirmedCascadedSessions[entry.key] = entry.value;
            } on Object catch (e, s) {
              failedCascadedSessions[entry.key] = entry.value;
              _logger.warning(
                'Failed recording transient key deletion for pre-staged '
                'cascaded session ${entry.key}',
                e,
                s,
              );
            }
          }
        }
      }
      if (!isInterruptedByReset()) {
        for (final MapEntry<String, String> entry
            in unfinishedCascadedSessions.entries) {
          if (!_pendingSessionCleanups.containsKey(entry.key)) {
            // A late onSessionDelete already claimed and cleared this session
            // while subsequent pairings were still disconnecting.
            continue;
          }
          if (!_sessionMayStillExist(entry.key)) {
            try {
              await _recordTransientKeyChainSubKeyDeletions(<String>[
                entry.key,
                if (entry.value.isNotEmpty) entry.value,
              ], forceIfCutOver: true);
              _pendingSessionCleanups.remove(entry.key);
              confirmedCascadedSessions[entry.key] = entry.value;
            } on Object catch (e, s) {
              _pendingSessionCleanups.remove(entry.key);
              failedCascadedSessions[entry.key] = entry.value;
              _logger.warning(
                'Failed recording transient key deletion for cascaded session '
                '${entry.key} after disconnectAllPairings',
                e,
                s,
              );
            }
          }
        }
      }
      final Set<String> confirmedTransientPairings = <String>{};
      for (final String topic in purgedTopics) {
        if (!unfinished.contains(topic)) {
          _pendingPairingCleanups.remove(topic);
          confirmedTransientPairings.add(topic);
        }
      }
      for (final String topic in unfinished) {
        if (unfinishedNonTombstone.contains(topic)) {
          _pendingPairingCleanups.add(topic);
          if (!failedTransientPairings.contains(topic) &&
              targetPairings.contains(topic)) {
            confirmedTransientPairings.add(topic);
          }
        } else {
          _pendingPairingCleanups.remove(topic);
        }
      }
      _pendingTransientPairingKeyDeletions.addAll(failedTransientPairings);
      _pendingTransientSessionKeyDeletions.addAll(failedCascadedSessions);

      if (isInterruptedByReset()) {
        _pendingPairingCleanups.addAll(unfinished);
        throw StateError(
          'WalletConnect reset ran while disconnecting pairings; '
          'reset will complete cleanup',
        );
      }
      if (prePersistedPartialTargets ||
          failedTransientPairings.isNotEmpty ||
          failedCascadedSessions.isNotEmpty ||
          unfinishedCascadedSessions.isNotEmpty ||
          (_hasPendingResetMarker() &&
              (confirmedTransientPairings.isNotEmpty ||
                  confirmedCascadedSessions.isNotEmpty))) {
        await _reconcilePartialPendingCleanups(
          confirmedPairings: confirmedTransientPairings,
          confirmedSessions: confirmedCascadedSessions,
        );
      } else {
        _pendingTransientPairingKeyDeletions.removeAll(
          confirmedTransientPairings,
        );
        confirmedCascadedSessions.keys.forEach(
          _pendingTransientSessionKeyDeletions.remove,
        );
      }
    } finally {
      _unregisterResetWaiter(resetWaiter);
      _inFlightDisconnectCalls.remove(callDone.future);
      callDone.complete();
    }
  }

  Future<Set<String>> _disconnectPairingsInternal({
    required bool includeLivePairings,
    Set<String> residualPairings = const <String>{},
    Set<String>? allowedLiveTopics,
    bool storesReady = false,
    _RelayTimeoutBudget? relayBudget,
    Completer<void>? interruptSignal,
    Set<String>? purgedTopicsOut,
    Set<String>? unfinishedNonTombstoneOut,
    Set<String>? failedTransientPairingsOut,
    Map<String, String>? confirmedCascadedSessionsOut,
    Map<String, String>? failedCascadedSessionsOut,
    Map<String, String>? unfinishedCascadedSessionsOut,
  }) async {
    if (_wcClient == null) {
      unfinishedNonTombstoneOut?.addAll(residualPairings);
      return Set<String>.from(residualPairings);
    }

    final _RelayTimeoutBudget budget =
        relayBudget ?? _RelayTimeoutBudget(_inFlightPairWaitTimeout);
    final Map<String, PairingInfo> pairingsByTopic = <String, PairingInfo>{
      if (includeLivePairings) ...<String, PairingInfo>{
        for (final PairingInfo pairing in pairings.value)
          if (allowedLiveTopics == null ||
              allowedLiveTopics.contains(pairing.topic))
            pairing.topic: pairing,
        if (_isInitialized || storesReady)
          for (final PairingInfo pairing in _wcClient!.pairings.getAll())
            if (allowedLiveTopics == null ||
                allowedLiveTopics.contains(pairing.topic))
              pairing.topic: pairing,
      },
    };
    final Set<String> unfinishedPairings = <String>{};
    final Set<String> topicsToUnsubscribe = <String>{};
    final Set<String> ownedSweepTopics = <String>{
      ...pairingsByTopic.keys,
      ...residualPairings,
    };
    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    for (final String topic in ownedSweepTopics) {
      _bumpPairingDeactivationEpoch(topic);
      _activePairingSweepTopics[topic] =
          (_activePairingSweepTopics[topic] ?? 0) + 1;
    }

    try {
      for (final PairingInfo pairing in pairingsByTopic.values) {
        final Map<String, String> cascadedSessions =
            _collectLiveSessionsForPairing(pairing.topic);
        for (final Set<String> swept in _inFlightPairSweptTopics) {
          swept.add(pairing.topic);
        }
        final ReownWalletKit? client = _wcClient;
        if (client == null ||
            _isDisposed ||
            (interruptSignal?.isCompleted ?? false)) {
          unfinishedPairings.add(pairing.topic);
          unfinishedNonTombstoneOut?.add(pairing.topic);
          continue;
        }

        if (_pendingTimedOutTopicOps.containsKey(pairing.topic)) {
          _topicsNeedingPairingStorePersist.add(pairing.topic);
        } else if (!budget.isExhausted) {
          final Duration waitBudget = budget.remaining;
          if (waitBudget == Duration.zero) {
            budget.markTimedOut();
          } else {
            Future<void>? disconnectFuture;
            bool disconnectSettled = false;
            try {
              disconnectFuture = client.core.pairing.disconnect(
                topic: pairing.topic,
              );
              final bool completedRemotely;
              if (interruptSignal != null) {
                final Future<bool> remoteOutcome = disconnectFuture.then<bool>(
                  (_) {
                    disconnectSettled = true;
                    return true;
                  },
                  onError: (Object error, StackTrace stackTrace) {
                    disconnectSettled = true;
                    Error.throwWithStackTrace(error, stackTrace);
                  },
                );
                completedRemotely = await Future.any<bool>(<Future<bool>>[
                  remoteOutcome,
                  interruptSignal.future.then<bool>((_) => false),
                ]).timeout(waitBudget);
              } else {
                await disconnectFuture.timeout(waitBudget);
                disconnectSettled = true;
                completedRemotely = true;
              }
              if (!completedRemotely) {
                if (!disconnectSettled) {
                  _trackTimedOutTopicCleanup(pairing.topic, disconnectFuture);
                }
                _topicsNeedingPairingStorePersist.add(pairing.topic);
                unfinishedPairings.add(pairing.topic);
                unfinishedNonTombstoneOut?.add(pairing.topic);
                continue;
              }
              _topicsNeedingPairingStorePersist.remove(pairing.topic);
              _recordUnconfirmedRelayUnsubscribeIfNeeded(client, pairing.topic);
            } on Object catch (e, s) {
              if (e is TimeoutException) {
                budget.markTimedOut();
                if (disconnectFuture != null && !disconnectSettled) {
                  _trackTimedOutTopicCleanup(pairing.topic, disconnectFuture);
                }
              }
              _logger.warning(
                'Failed to disconnect pairing ${pairing.topic} remotely; '
                'purging local pairing state and key material',
                e,
                s,
              );
              // Reown's pairing.disconnect deletes the in-memory pairing record
              // before calling persist(), so ensure the follow-up local purge
              // flushes pairings.persist() even if pairings.delete() sees it
              // already absent.
              _topicsNeedingPairingStorePersist.add(pairing.topic);
            }
          }
        }

        if (interruptSignal?.isCompleted ?? false) {
          unfinishedPairings.add(pairing.topic);
          unfinishedNonTombstoneOut?.add(pairing.topic);
          continue;
        }

        // Reown's pairing.disconnect removes the pairing record and broadcasts
        // onPairingDelete, but does not delete the topic's symmetric key or
        // expirer entry. Always complete local key/expirer cleanup before
        // treating the pairing as finished.
        final _LocalPurgeResult purgeResult = await _purgePairingLocally(
          topic: pairing.topic,
          deferRelayUnsubscribe: true,
        );
        if (purgeResult.succeeded) {
          _topicsNeedingPairingStorePersist.remove(pairing.topic);
          purgedTopicsOut?.add(pairing.topic);
        } else {
          unfinishedPairings.add(pairing.topic);
          if (!purgeResult.nonTombstoneSucceeded) {
            unfinishedNonTombstoneOut?.add(pairing.topic);
          }
          if (!purgeResult.tombstoneSucceeded &&
              (trackTransientKeyDeletions ||
                  _isUsingNonAuthoritativeFallbackSecureStore())) {
            failedTransientPairingsOut?.add(pairing.topic);
          }
        }
        if (cascadedSessions.isNotEmpty &&
            (trackTransientKeyDeletions ||
                _isUsingNonAuthoritativeFallbackSecureStore())) {
          for (final MapEntry<String, String> entry
              in cascadedSessions.entries) {
            if (_sessionMayStillExist(entry.key)) {
              // Do not tombstone keys for a session that survived the pairing
              // cascade; immediately hand off from transient staging to
              // _pendingSessionCleanups so a late onSessionDelete arriving
              // while subsequent pairings are disconnecting is not dropped.
              if (unfinishedCascadedSessionsOut != null) {
                if (_pendingTransientSessionKeyDeletions[entry.key] ==
                    entry.value) {
                  _pendingTransientSessionKeyDeletions.remove(entry.key);
                }
                _pendingSessionCleanups[entry.key] = entry.value;
                unfinishedCascadedSessionsOut[entry.key] = entry.value;
              }
              continue;
            }
            try {
              await _recordTransientKeyChainSubKeyDeletions(<String>[
                entry.key,
                if (entry.value.isNotEmpty) entry.value,
              ], forceIfCutOver: trackTransientKeyDeletions);
              confirmedCascadedSessionsOut?[entry.key] = entry.value;
            } on Object catch (e, s) {
              failedCascadedSessionsOut?[entry.key] = entry.value;
              _logger.warning(
                'Failed recording transient key deletion for cascaded session '
                '${entry.key} on pairing ${pairing.topic}',
                e,
                s,
              );
            }
          }
        }
        topicsToUnsubscribe.add(pairing.topic);
      }

      for (final String topic in residualPairings) {
        if (pairingsByTopic.containsKey(topic)) {
          continue;
        }
        for (final Set<String> swept in _inFlightPairSweptTopics) {
          swept.add(topic);
        }
        if (interruptSignal?.isCompleted ?? false) {
          unfinishedPairings.add(topic);
          unfinishedNonTombstoneOut?.add(topic);
          continue;
        }
        final _LocalPurgeResult purgeResult = await _purgePairingLocally(
          topic: topic,
          deferRelayUnsubscribe: true,
        );
        if (purgeResult.succeeded) {
          purgedTopicsOut?.add(topic);
        } else {
          unfinishedPairings.add(topic);
          if (!purgeResult.nonTombstoneSucceeded) {
            unfinishedNonTombstoneOut?.add(topic);
          }
          if (!purgeResult.tombstoneSucceeded &&
              (trackTransientKeyDeletions ||
                  _isUsingNonAuthoritativeFallbackSecureStore())) {
            failedTransientPairingsOut?.add(topic);
          }
        }
        topicsToUnsubscribe.add(topic);
      }

      await _unsubscribeTopicsBounded(
        topicsToUnsubscribe,
        budget: budget,
        interruptSignal: interruptSignal,
      );
    } finally {
      for (final String topic in ownedSweepTopics) {
        final int remaining = (_activePairingSweepTopics[topic] ?? 1) - 1;
        if (remaining <= 0) {
          _activePairingSweepTopics.remove(topic);
        } else {
          _activePairingSweepTopics[topic] = remaining;
        }
      }
    }

    if (!(interruptSignal?.isCompleted ?? false)) {
      _approvedProposalIds.clear();
      _reloadStores();
    }
    return unfinishedPairings;
  }

  Future<T> _synchronizedMarkerOp<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    _markerOpQueue = _markerOpQueue.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  @override
  Future<void> disconnectEverything() async {
    if (_wcClient == null) {
      // When locked (_wcClient == null), do NOT sweep all per-wallet encrypted
      // stores implicitly; full multi-wallet erasure requires explicit
      // authorization via purgeAllWalletStores().
      return;
    }

    if (!_isInitialized) {
      // Persist a durable reset marker and defer full store wipe until init()
      // completes so offline wallet resets never block, never invoke
      // uninitialized ReownWalletKit methods, and survive an immediate exit.
      _pendingDisconnectEverything = true;
      _hasUnresolvedReset = true;
      _hasUnresolvedFullReset = true;
      _resetRequestEpoch++;
      _resetGeneration++;
      _notifyResetStarted();
      final Future<void> persistFuture = _synchronizedMarkerOp<void>(() async {
        await _wcClient!.core.storage.init();
        await _persistFullResetMarkerMergingPendingLocked();
      });
      _pendingResetMarkerPersist = persistFuture;
      try {
        await persistFuture;
      } finally {
        if (identical(_pendingResetMarkerPersist, persistFuture)) {
          _pendingResetMarkerPersist = null;
        }
      }
      _approvedProposalIds.clear();
      _pendingUnsentResponses.clear();
      if (!_isDisposed) {
        sessions.value = <SessionData>[];
        pairings.value = <PairingInfo>[];
      }
      return;
    }

    await _runInitializedReset(
      forceFullReset: true,
      rethrowMarkerWriteError: true,
    );
  }

  Future<void> _runInitializedReset({
    required bool forceFullReset,
    required bool rethrowMarkerWriteError,
    bool storesReady = false,
  }) async {
    if (_isDisposed || _wcClient == null) {
      return;
    }

    bool generationBumpedForCall = false;
    if (forceFullReset) {
      _hasUnresolvedReset = true;
      _hasUnresolvedFullReset = true;
      _resetRequestEpoch++;
      _resetGeneration++;
      _notifyResetStarted();
      generationBumpedForCall = true;
      if (_resetInFlight != null) {
        // Persist fullReset: true before waiting on an in-flight partial reset
        // so a crash while the partial reset is still running cannot lose the
        // full-reset request.
        try {
          await _synchronizedMarkerOp<void>(() async {
            if (_isDisposed || _wcClient == null) {
              return;
            }
            await _persistFullResetMarkerMergingPendingLocked();
          });
        } on Object {
          if (rethrowMarkerWriteError) {
            rethrow;
          }
        }
      }
    }

    while (_resetInFlight != null) {
      try {
        await _resetInFlight;
      } on Object {
        // Prior reset attempt failed; continue with this call's own run.
      }
    }
    if (_isDisposed || _wcClient == null) {
      return;
    }

    final Completer<void> resetCompleter = Completer<void>();
    _resetInFlight = resetCompleter.future;
    _activeResetDepth++;
    _notifyResetStarted();
    try {
      await _performInitializedReset(
        forceFullReset: forceFullReset,
        rethrowMarkerWriteError: rethrowMarkerWriteError,
        storesReady: storesReady,
        generationAlreadyBumped: generationBumpedForCall,
      );
    } finally {
      if (_activeResetDepth > 0) {
        _activeResetDepth--;
      }
      if (identical(_resetInFlight, resetCompleter.future)) {
        _resetInFlight = null;
      }
      resetCompleter.complete();
    }

    if (!_isDisposed && _wcClient != null && !_hasActiveOrPendingReset) {
      if (_needsRelayReconnectAfterRecovery) {
        _needsRelayReconnectAfterRecovery = false;
        unawaited(_startRecoveryRelayReconnect());
      } else if (_isInitialized &&
          _pendingRecoveryRelayReconnect == null &&
          _hasPendingOrUnconfirmedRelayUnsubscriptions &&
          _isRelayConnected()) {
        unawaited(_reconcilePendingRelayUnsubscriptions());
      }
    }
  }

  Future<void> _performInitializedReset({
    required bool forceFullReset,
    required bool rethrowMarkerWriteError,
    required bool storesReady,
    bool generationAlreadyBumped = false,
  }) async {
    final Future<void>? inFlightPersist = _pendingResetMarkerPersist;
    if (inFlightPersist != null) {
      try {
        await inFlightPersist;
      } on Object {
        // Proceed with live reset even if an earlier pre-init persist failed.
      } finally {
        if (identical(_pendingResetMarkerPersist, inFlightPersist)) {
          _pendingResetMarkerPersist = null;
        }
      }
    }

    final int capturedEpoch = _resetRequestEpoch;
    _pendingDisconnectEverything = false;

    _RelayTimeoutBudget? relayBudget;
    final Set<String> attemptedSessionTopics = <String>{};
    final Set<String> attemptedPairingTopics = <String>{};
    Map<String, String> unfinishedSessions = <String, String>{};
    Set<String> unfinishedPairings = <String>{};
    Map<String, Map<String, String>> unresolvedUnconfirmedDeactivations =
        <String, Map<String, String>>{};
    bool runFullSweep = forceFullReset;
    bool hasSweptOnce = false;
    bool bumpedResetGeneration = generationAlreadyBumped;
    bool persistedInitialFullResetMarker = false;

    while (!_isDisposed && _wcClient != null) {
      final ({
        bool aborted,
        bool runFullSweep,
        Map<String, String> targetSessions,
        Set<String> targetPairings,
      })
      snapshot = await _synchronizedMarkerOp(() async {
        final _PendingResetState markerState = _readPendingResetMarker();
        final bool passRunFullSweep = !hasSweptOnce
            ? (forceFullReset ||
                  _hasUnresolvedFullReset ||
                  markerState.fullReset)
            : runFullSweep;
        if (passRunFullSweep) {
          _hasUnresolvedFullReset = true;
          if (!bumpedResetGeneration) {
            bumpedResetGeneration = true;
            _resetGeneration++;
          }
        }
        final Map<String, String> resolvedUnconfirmedSessions =
            <String, String>{};
        final Set<String> resolvedUnconfirmedPairings = <String>{};
        final Map<String, Map<String, String>> passUnresolvedUnconfirmed =
            <String, Map<String, String>>{};
        if (!hasSweptOnce && markerState.unconfirmedDeactivations.isNotEmpty) {
          for (final MapEntry<String, Map<String, String>> entry
              in markerState.unconfirmedDeactivations.entries) {
            final String pairingTopic = entry.key;
            if (passRunFullSweep) {
              resolvedUnconfirmedPairings.add(pairingTopic);
              resolvedUnconfirmedSessions.addAll(entry.value);
              continue;
            }
            final bool? pairingExists = _tryCheckPairingExists(pairingTopic);
            if (pairingExists == null) {
              // Store unreadable: fail closed and preserve the unconfirmed
              // deactivation entry on disk.
              passUnresolvedUnconfirmed[pairingTopic] =
                  Map<String, String>.from(entry.value);
              continue;
            }
            if (!pairingExists) {
              // The pairing was already deleted before the crash/restart;
              // finish sweeping the pairing and all of its cascaded sessions.
              resolvedUnconfirmedPairings.add(pairingTopic);
              resolvedUnconfirmedSessions.addAll(entry.value);
            } else {
              // The pairing is still live after restart (deactivation failed or
              // crashed before deleting it); preserve the live pairing and any
              // still-live sessions, cleaning up only sessions already gone.
              for (final MapEntry<String, String> s in entry.value.entries) {
                if (!_sessionMayStillExist(s.key)) {
                  resolvedUnconfirmedSessions[s.key] = s.value;
                }
              }
            }
          }
          unresolvedUnconfirmedDeactivations = passUnresolvedUnconfirmed;
        }
        final Map<String, String> residualSessions = !hasSweptOnce
            ? <String, String>{
                for (final MapEntry<String, String> entry
                    in markerState.pendingSessions.entries)
                  if (passRunFullSweep ||
                      _pendingRollbackMarkerSessions[entry.key] !=
                          entry.value ||
                      _pendingSessionCleanups.containsKey(entry.key) ||
                      _pendingTransientSessionKeyDeletions.containsKey(
                        entry.key,
                      ))
                    entry.key: entry.value,
                ...resolvedUnconfirmedSessions,
                ..._pendingSessionCleanups,
                ..._pendingTransientSessionKeyDeletions,
              }
            : <String, String>{
                ...unfinishedSessions,
                for (final MapEntry<String, String> entry
                    in _pendingSessionCleanups.entries)
                  if (!attemptedSessionTopics.contains(entry.key))
                    entry.key: entry.value,
                for (final MapEntry<String, String> entry
                    in _pendingTransientSessionKeyDeletions.entries)
                  if (!attemptedSessionTopics.contains(entry.key))
                    entry.key: entry.value,
              };
        final Set<String> residualPairings = !hasSweptOnce
            ? <String>{
                for (final String topic in markerState.pendingPairings)
                  if (passRunFullSweep ||
                      !_pendingRollbackMarkerPairings.contains(topic) ||
                      _pendingPairingCleanups.contains(topic) ||
                      _pendingTransientPairingKeyDeletions.contains(topic))
                    topic,
                ...resolvedUnconfirmedPairings,
                ..._pendingPairingCleanups,
                ..._pendingTransientPairingKeyDeletions,
              }
            : <String>{
                ...unfinishedPairings,
                for (final String topic in _pendingPairingCleanups)
                  if (!attemptedPairingTopics.contains(topic)) topic,
                for (final String topic in _pendingTransientPairingKeyDeletions)
                  if (!attemptedPairingTopics.contains(topic)) topic,
              };

        // Snapshot all live session (topic + publicKey) and pairing targets so
        // they are persisted in the reset marker BEFORE the first destructive
        // operation. A crash after deleting a record but before deleting its
        // keys can then still finish key cleanup on restart.
        final Map<String, String> targetSessions = <String, String>{
          ...residualSessions,
          if (passRunFullSweep) ...<String, String>{
            for (final SessionData session in sessions.value)
              if (!hasSweptOnce ||
                  !attemptedSessionTopics.contains(session.topic))
                session.topic: session.self.publicKey,
            if (_isInitialized || storesReady)
              for (final SessionData session in _wcClient!.sessions.getAll())
                if (!hasSweptOnce ||
                    !attemptedSessionTopics.contains(session.topic))
                  session.topic: session.self.publicKey,
          },
        };
        final Set<String> targetPairings = <String>{
          ...residualPairings,
          if (passRunFullSweep) ...<String>{
            for (final PairingInfo pairing in pairings.value)
              if (!hasSweptOnce ||
                  !attemptedPairingTopics.contains(pairing.topic))
                pairing.topic,
            if (_isInitialized || storesReady)
              for (final PairingInfo pairing in _wcClient!.pairings.getAll())
                if (!hasSweptOnce ||
                    !attemptedPairingTopics.contains(pairing.topic))
                  pairing.topic,
          },
        };

        final bool markerMissingTargets =
            !_sameStringMap(markerState.pendingSessions, targetSessions) ||
            !_sameStringSet(markerState.pendingPairings, targetPairings);
        final bool mustPersistMarker =
            (!persistedInitialFullResetMarker && forceFullReset) ||
            _hasUnconfirmedResetMarkerWrite ||
            markerMissingTargets;
        if (mustPersistMarker) {
          _hasUnresolvedReset = true;
          try {
            await _persistPendingResetMarkerLocked(
              fullReset: passRunFullSweep,
              pendingSessions: targetSessions,
              pendingPairings: targetPairings,
              unconfirmedDeactivations: unresolvedUnconfirmedDeactivations,
            );
            if (passRunFullSweep) {
              persistedInitialFullResetMarker = true;
            }
          } on Object {
            if (rethrowMarkerWriteError) {
              rethrow;
            }
            // Abort before any destructive sweep so records are never deleted
            // without their target key identifiers durably saved first.
            return (
              aborted: true,
              runFullSweep: passRunFullSweep,
              targetSessions: targetSessions,
              targetPairings: targetPairings,
            );
          }
        }

        return (
          aborted: false,
          runFullSweep: passRunFullSweep,
          targetSessions: targetSessions,
          targetPairings: targetPairings,
        );
      });

      if (snapshot.aborted) {
        return;
      }

      runFullSweep = snapshot.runFullSweep;

      if (_inFlightDisconnectCalls.isNotEmpty ||
          (snapshot.runFullSweep &&
              (_inFlightPairCalls.isNotEmpty ||
                  _inFlightApproveCalls.isNotEmpty))) {
        final List<Future<void>> pendingCalls = <Future<void>>[
          ..._inFlightDisconnectCalls,
          if (snapshot.runFullSweep) ...<Future<void>>[
            ..._inFlightPairCalls,
            ..._inFlightApproveCalls,
          ],
        ];
        final bool hasPreviouslyTimedOutCalls = pendingCalls.any(
          (Future<void> call) =>
              _timedOutInFlightPairCalls.contains(call) ||
              _timedOutInFlightApproveCalls.contains(call),
        );
        if (hasPreviouslyTimedOutCalls) {
          // A prior reset attempt already timed out waiting for these SDK
          // pair() / approveSession() calls (typically hung on an unanswered
          // relay subscribe JSON-RPC request). Close the relay connection
          // owning them so the SDK call fails and settles before we sweep local
          // state.
          _needsRelayReconnectAfterRecovery = true;
          final Future<void> disconnectFuture =
              _pendingRecoveryRelayDisconnect ??
              _startRecoveryRelayDisconnect();
          try {
            await disconnectFuture.timeout(_inFlightPairWaitTimeout);
          } on Object catch (e, s) {
            _logger.warning(
              'Failed disconnecting relay while recovering from hung '
              'WalletConnect SDK call',
              e,
              s,
            );
          }
          if (_isDisposed || _wcClient == null) {
            return;
          }
        }

        // Wait (with a bounded deadline) for any SDK pair(), approveSession(),
        // or standalone disconnectSession() calls that were admitted before
        // this reset began so they finish or yield cleanly BEFORE the first
        // purge runs. Because _isResetting is true, no new calls can enter
        // while waiting.
        try {
          await Future.wait<void>(
            pendingCalls,
          ).timeout(_inFlightPairWaitTimeout);
        } on TimeoutException {
          if (_isDisposed) {
            return;
          }
          // Keep the reset marker on disk and unresolved so any late writes
          // from the still-in-flight SDK call are swept on retry or next
          // launch, record timed-out pair/approve calls so retry can close the
          // relay connection to unblock them, and propagate the error to
          // runtime callers (such as the splash reset/cache-deletion flow).
          if (snapshot.runFullSweep) {
            _timedOutInFlightPairCalls.addAll(_inFlightPairCalls);
            _timedOutInFlightApproveCalls.addAll(_inFlightApproveCalls);
            _hasUnresolvedFullReset = true;
          }
          _hasUnresolvedReset = true;
          if (rethrowMarkerWriteError) {
            rethrow;
          }
          return;
        }
        if (_isDisposed || _wcClient == null) {
          return;
        }
        // Re-snapshot with all newly settled targets committed to the marker
        // before running the first purge.
        continue;
      }

      hasSweptOnce = true;
      attemptedSessionTopics.addAll(snapshot.targetSessions.keys);
      attemptedPairingTopics.addAll(snapshot.targetPairings);
      relayBudget ??= _RelayTimeoutBudget(_inFlightPairWaitTimeout);

      unfinishedSessions = await _disconnectSessionsInternal(
        includeLiveSessions: snapshot.runFullSweep,
        residualSessions: snapshot.targetSessions,
        allowedLiveTopics: snapshot.targetSessions.keys.toSet(),
        storesReady: storesReady,
        relayBudget: relayBudget,
      );
      unfinishedPairings = await _disconnectPairingsInternal(
        includeLivePairings: snapshot.runFullSweep,
        residualPairings: snapshot.targetPairings,
        allowedLiveTopics: snapshot.targetPairings,
        storesReady: storesReady,
        relayBudget: relayBudget,
      );

      for (final String topic in snapshot.targetSessions.keys) {
        if (!unfinishedSessions.containsKey(topic)) {
          _pendingSessionCleanups.remove(topic);
          _pendingTransientSessionKeyDeletions.remove(topic);
          _pendingRollbackMarkerSessions.remove(topic);
        }
      }
      _pendingSessionCleanups.addAll(unfinishedSessions);
      for (final String topic in snapshot.targetPairings) {
        if (!unfinishedPairings.contains(topic)) {
          _pendingPairingCleanups.remove(topic);
          _pendingTransientPairingKeyDeletions.remove(topic);
          _pendingRollbackMarkerPairings.remove(topic);
        }
      }
      _pendingPairingCleanups.addAll(unfinishedPairings);

      if (_isDisposed || _wcClient == null) {
        break;
      }

      final bool hasNewPendingSessions =
          _pendingSessionCleanups.keys.any(
            (String topic) => !attemptedSessionTopics.contains(topic),
          ) ||
          _pendingTransientSessionKeyDeletions.keys.any(
            (String topic) => !attemptedSessionTopics.contains(topic),
          );
      final bool hasNewPendingPairings =
          _pendingPairingCleanups.any(
            (String topic) => !attemptedPairingTopics.contains(topic),
          ) ||
          _pendingTransientPairingKeyDeletions.any(
            (String topic) => !attemptedPairingTopics.contains(topic),
          );
      final bool hasNewLiveSessions =
          snapshot.runFullSweep &&
          _collectLiveSessionTopics(
            storesReady: storesReady,
          ).any((String topic) => !attemptedSessionTopics.contains(topic));
      final bool hasNewLivePairings =
          snapshot.runFullSweep &&
          _collectLivePairingTopics(
            storesReady: storesReady,
          ).any((String topic) => !attemptedPairingTopics.contains(topic));
      if (!hasNewPendingSessions &&
          !hasNewPendingPairings &&
          !hasNewLiveSessions &&
          !hasNewLivePairings) {
        break;
      }
    }

    await _synchronizedMarkerOp<void>(() async {
      final bool newerResetRequested =
          _resetRequestEpoch != capturedEpoch || _pendingDisconnectEverything;
      final Map<String, String> remainingPendingSessions = <String, String>{
        ..._pendingSessionCleanups,
        ..._pendingTransientSessionKeyDeletions,
        ...unfinishedSessions,
      };
      final Set<String> remainingPendingPairings = <String>{
        ..._pendingPairingCleanups,
        ..._pendingTransientPairingKeyDeletions,
        ...unfinishedPairings,
      };

      if (remainingPendingSessions.isNotEmpty ||
          remainingPendingPairings.isNotEmpty ||
          unresolvedUnconfirmedDeactivations.isNotEmpty) {
        _hasUnresolvedReset = true;
        if (newerResetRequested) {
          _hasUnresolvedFullReset = true;
        }
        try {
          await _persistPendingResetMarkerLocked(
            fullReset: newerResetRequested,
            pendingSessions: remainingPendingSessions,
            pendingPairings: remainingPendingPairings,
            unconfirmedDeactivations: unresolvedUnconfirmedDeactivations,
          );
          _pendingRollbackMarkerSessions.clear();
          _pendingRollbackMarkerPairings.clear();
          _activeUnconfirmedDeactivations
            ..clear()
            ..addAll(unresolvedUnconfirmedDeactivations);
          final bool newerResetRequestedAfterPersist =
              _resetRequestEpoch != capturedEpoch ||
              _pendingDisconnectEverything;
          _hasUnresolvedFullReset = newerResetRequestedAfterPersist;
        } on Object {
          if (rethrowMarkerWriteError) {
            rethrow;
          }
        }
        return;
      }

      // If a newer full-reset request arrived while this run was in flight,
      // preserve its marker on disk instead of deleting it in the gap before
      // the next loop iteration executes.
      if (newerResetRequested) {
        _hasUnresolvedReset = true;
        _hasUnresolvedFullReset = true;
        return;
      }

      final bool cleared = await _clearPendingResetMarkerLocked();
      final bool newerResetRequestedAfterClear =
          _resetRequestEpoch != capturedEpoch || _pendingDisconnectEverything;
      if (newerResetRequestedAfterClear) {
        _hasUnresolvedReset = true;
        _hasUnresolvedFullReset = true;
        return;
      }
      _hasUnresolvedReset = !cleared;
      if (cleared) {
        _hasUnresolvedFullReset = false;
        _pendingRollbackMarkerSessions.clear();
        _pendingRollbackMarkerPairings.clear();
        _activeUnconfirmedDeactivations.clear();
        _abortedApprovalSessionCleanupTopics.clear();
        _syncFallbackWarningState();
      }
    });

    await _flushPendingRelayUnsubscriptionsPersist();
  }

  Future<void> _startRecoveryRelayDisconnect() {
    final Future<void> disconnectFuture = Future<void>.sync(
      () => _wcClient!.core.relayClient.disconnect(),
    );
    late final Future<void> settledFuture;
    settledFuture = disconnectFuture
        .then<void>(
          (_) {},
          onError: (Object e, StackTrace s) {
            _logger.fine(
              'Recovery relay disconnect completed with error',
              e,
              s,
            );
          },
        )
        .whenComplete(() {
          if (identical(_pendingRecoveryRelayDisconnect, settledFuture)) {
            _pendingRecoveryRelayDisconnect = null;
          }
        });
    _pendingRecoveryRelayDisconnect = settledFuture;
    return settledFuture;
  }

  Future<void> _startRecoveryRelayReconnect() {
    final Future<void>? existing = _pendingRecoveryRelayReconnect;
    if (existing != null) {
      return existing;
    }
    final int token = ++_recoveryReconnectToken;
    late final Future<void> reconnectFuture;
    reconnectFuture = _reconnectRelayAfterRecovery(token).whenComplete(() {
      if (_recoveryReconnectToken == token &&
          identical(_pendingRecoveryRelayReconnect, reconnectFuture)) {
        _pendingRecoveryRelayReconnect = null;
      }
    });
    _pendingRecoveryRelayReconnect = reconnectFuture;
    unawaited(reconnectFuture);
    return reconnectFuture;
  }

  Future<void> _awaitPendingRecoveryRelayReconnect({
    required int expectedResetGeneration,
  }) async {
    Future<void>? pendingReconnect = _pendingRecoveryRelayReconnect;
    if (pendingReconnect == null &&
        _needsRelayReconnectAfterRecovery &&
        !_hasActiveOrPendingReset) {
      _needsRelayReconnectAfterRecovery = false;
      pendingReconnect = _startRecoveryRelayReconnect();
    }
    final Future<void>? pendingDisconnect = _pendingRecoveryRelayDisconnect;
    if (pendingReconnect == null && pendingDisconnect == null) {
      return;
    }

    try {
      if (pendingReconnect != null) {
        await pendingReconnect.timeout(_inFlightPairWaitTimeout);
      } else if (pendingDisconnect != null) {
        await pendingDisconnect.timeout(_inFlightPairWaitTimeout);
      }
    } on TimeoutException {
      throw StateError(
        'WalletConnect relay is still recovering from a reset; '
        'retry pairing once reconnection completes',
      );
    }

    if (_isDisposed || _wcClient == null) {
      throw StateError('WalletConnect client not initialized');
    }
    if (_hasActiveOrPendingReset ||
        _resetGeneration != expectedResetGeneration) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; cannot '
        'create a new pairing until the reset marker is cleared',
      );
    }
  }

  Future<void> _reconnectRelayAfterRecovery(int token) async {
    // Unbounded wait on the tracked recovery disconnect future guarantees
    // relayClient.connect() never runs concurrently with an in-flight
    // disconnect(). Trade-off: if the underlying socket close never settles,
    // background relay reconnection stays paused until close completes or the
    // service is disposed, without blocking the already-completed reset.
    while (_pendingRecoveryRelayDisconnect != null) {
      await _pendingRecoveryRelayDisconnect;
      if (_isDisposed || _wcClient == null) {
        return;
      }
    }
    if (_isDisposed || _wcClient == null) {
      return;
    }
    if (_hasActiveOrPendingReset) {
      // Callers only invoke _startRecoveryRelayReconnect when no reset is
      // active or pending, so reaching this branch happens after awaiting
      // _pendingRecoveryRelayDisconnect (once _pendingRecoveryRelayReconnect
      // has already been assigned). Clearing the handle synchronously before
      // re-arming ensures a reset completing on the next microtask starts a
      // fresh reconnect rather than coalescing onto this exiting future.
      if (_recoveryReconnectToken == token) {
        _pendingRecoveryRelayReconnect = null;
      }
      _needsRelayReconnectAfterRecovery = true;
      return;
    }
    try {
      await _wcClient!.core.relayClient.connect();
      if (!_isDisposed &&
          _wcClient != null &&
          _isInitialized &&
          !_hasActiveOrPendingReset &&
          _hasPendingOrUnconfirmedRelayUnsubscriptions &&
          _isRelayConnected()) {
        unawaited(_reconcilePendingRelayUnsubscriptions());
      }
    } on Object catch (e, s) {
      _logger.fine(
        'Failed reconnecting relay after hung WalletConnect pair recovery',
        e,
        s,
      );
    }
  }

  Future<void> _persistFullResetMarkerMergingPendingLocked() async {
    final _PendingResetState existingMarker = _readPendingResetMarker();
    final Map<String, String> mergedSessions = <String, String>{
      ...existingMarker.pendingSessions,
      for (final Map<String, String> cascaded
          in existingMarker.unconfirmedDeactivations.values)
        ...cascaded,
      ..._pendingSessionCleanups,
      ..._pendingTransientSessionKeyDeletions,
    };
    final Set<String> mergedPairings = <String>{
      ...existingMarker.pendingPairings,
      ...existingMarker.unconfirmedDeactivations.keys,
      ..._pendingPairingCleanups,
      ..._pendingTransientPairingKeyDeletions,
    };
    await _persistPendingResetMarkerLocked(
      fullReset: true,
      pendingSessions: mergedSessions,
      pendingPairings: mergedPairings,
    );
  }

  /// Persists a value into `_wcClient!.core.storage`, checking the boolean
  /// return value of `SharedPreferences.setString` on non-memory
  /// [SharedPrefsStores] so failed disk writes fail closed instead of silently
  /// succeeding in memory only.
  Future<void> _setCoreStorageEntryPersistently(
    String key,
    Map<String, dynamic> value,
  ) async {
    final IStore<Map<String, dynamic>> storage = _wcClient!.core.storage;
    await storage.init();
    if (storage is SharedPrefsStores && !storage.memoryStore) {
      final String prefixedKey = '${storage.storagePrefix}$key';
      final bool saved = await storage.prefs.setString(
        prefixedKey,
        jsonEncode(value),
      );
      if (!saved) {
        try {
          await storage.prefs.reload();
        } on Object {
          // Best-effort cache refresh after failed disk write.
        }
        throw StateError('SharedPreferences.setString returned false for $key');
      }
      storage.map[prefixedKey] = value;
      return;
    }
    await storage.set(key, value);
  }

  /// Removes a key from `_wcClient!.core.storage` persistently, checking the
  /// boolean return value of `SharedPreferences.remove` on non-memory
  /// [SharedPrefsStores].
  Future<void> _deleteCoreStorageEntryPersistently(String key) async {
    final IStore<Map<String, dynamic>> storage = _wcClient!.core.storage;
    if (storage is SharedPrefsStores && !storage.memoryStore) {
      await storage.init();
      final String prefixedKey = '${storage.storagePrefix}$key';
      final bool removed = await storage.prefs.remove(prefixedKey);
      if (!removed) {
        try {
          await storage.prefs.reload();
        } on Object {
          // Best-effort cache refresh after failed disk write.
        }
        throw StateError('SharedPreferences.remove returned false for $key');
      }
      storage.map.remove(prefixedKey);
      return;
    }
    await storage.delete(key);
  }

  Future<void> _persistPendingResetMarkerLocked({
    required bool fullReset,
    Map<String, String> pendingSessions = const <String, String>{},
    Set<String> pendingPairings = const <String>{},
    Map<String, Map<String, String>> unconfirmedDeactivations =
        const <String, Map<String, String>>{},
  }) async {
    final List<Map<String, String>> serializedSessions =
        pendingSessions.entries
            .map(
              (MapEntry<String, String> entry) => <String, String>{
                'topic': entry.key,
                'publicKey': entry.value,
              },
            )
            .toList()
          ..sort(
            (Map<String, String> a, Map<String, String> b) =>
                a['topic']!.compareTo(b['topic']!),
          );
    final List<String> serializedPairings = pendingPairings.toList()..sort();
    final List<Map<String, dynamic>> serializedUnconfirmed =
        unconfirmedDeactivations.entries.map((
          MapEntry<String, Map<String, String>> entry,
        ) {
          final List<Map<String, String>> sessionsList =
              entry.value.entries
                  .map(
                    (MapEntry<String, String> s) => <String, String>{
                      'topic': s.key,
                      'publicKey': s.value,
                    },
                  )
                  .toList()
                ..sort(
                  (Map<String, String> a, Map<String, String> b) =>
                      a['topic']!.compareTo(b['topic']!),
                );
          return <String, dynamic>{
            'pairing': entry.key,
            if (sessionsList.isNotEmpty) 'sessions': sessionsList,
          };
        }).toList()..sort(
          (Map<String, dynamic> a, Map<String, dynamic> b) =>
              (a['pairing']! as String).compareTo(b['pairing']! as String),
        );

    final Map<String, dynamic> payload = <String, dynamic>{
      'pending': true,
      'fullReset': fullReset,
      if (serializedSessions.isNotEmpty) 'pendingSessions': serializedSessions,
      if (serializedPairings.isNotEmpty) 'pendingPairings': serializedPairings,
      if (serializedUnconfirmed.isNotEmpty)
        'unconfirmedDeactivations': serializedUnconfirmed,
    };

    try {
      await _setCoreStorageEntryPersistently(pendingResetStorageKey, payload);
      _hasUnconfirmedResetMarkerWrite = false;
      _hasUnconfirmedResetMarkerClear = false;
      _hasUnconfirmedTombstoneOnlyMarkerClear = false;
    } on Object catch (e, s) {
      _hasUnconfirmedResetMarkerWrite = true;
      _logger.warning('Failed persisting WalletConnect reset marker', e, s);
      rethrow;
    }
  }

  Set<String> _collectLiveSessionTopics({required bool storesReady}) {
    if (_wcClient == null) {
      return const <String>{};
    }
    return <String>{
      for (final SessionData session in sessions.value) session.topic,
      if (_isInitialized || storesReady)
        for (final SessionData session in _wcClient!.sessions.getAll())
          session.topic,
    };
  }

  Set<String> _collectLivePairingTopics({required bool storesReady}) {
    if (_wcClient == null) {
      return const <String>{};
    }
    return <String>{
      for (final PairingInfo pairing in pairings.value) pairing.topic,
      if (_isInitialized || storesReady)
        for (final PairingInfo pairing in _wcClient!.pairings.getAll())
          pairing.topic,
    };
  }

  bool _hasPendingResetMarker() {
    try {
      return _wcClient != null &&
          _wcClient!.core.storage.has(pendingResetStorageKey);
    } on Object {
      return false;
    }
  }

  _PendingResetState _readPendingResetMarker() {
    if (_wcClient == null) {
      return const _PendingResetState.none();
    }
    try {
      if (!_wcClient!.core.storage.has(pendingResetStorageKey)) {
        return const _PendingResetState.none();
      }
      final Map<String, dynamic>? raw = _wcClient!.core.storage.get(
        pendingResetStorageKey,
      );
      if (raw == null) {
        return const _PendingResetState.full();
      }
      final bool fullReset = (raw['fullReset'] as bool?) ?? true;
      final Map<String, String> pendingSessions = <String, String>{};
      final Object? rawSessions = raw['pendingSessions'];
      if (rawSessions is List) {
        for (final Object? item in rawSessions) {
          if (item is Map) {
            final Object? topic = item['topic'];
            final Object? publicKey = item['publicKey'];
            if (topic is String && topic.isNotEmpty) {
              pendingSessions[topic] = publicKey is String ? publicKey : '';
            }
          }
        }
      }
      final Set<String> pendingPairings = <String>{};
      final Object? rawPairings = raw['pendingPairings'];
      if (rawPairings is List) {
        for (final Object? item in rawPairings) {
          if (item is String && item.isNotEmpty) {
            pendingPairings.add(item);
          }
        }
      }
      final Map<String, Map<String, String>> unconfirmedDeactivations =
          <String, Map<String, String>>{};
      final Object? rawUnconfirmed = raw['unconfirmedDeactivations'];
      if (rawUnconfirmed is List) {
        for (final Object? item in rawUnconfirmed) {
          if (item is Map) {
            final Object? pairing = item['pairing'];
            if (pairing is String && pairing.isNotEmpty) {
              final Map<String, String> cascaded = <String, String>{};
              final Object? rawCascaded = item['sessions'];
              if (rawCascaded is List) {
                for (final Object? sessionItem in rawCascaded) {
                  if (sessionItem is Map) {
                    final Object? topic = sessionItem['topic'];
                    final Object? publicKey = sessionItem['publicKey'];
                    if (topic is String && topic.isNotEmpty) {
                      cascaded[topic] = publicKey is String ? publicKey : '';
                    }
                  }
                }
              }
              unconfirmedDeactivations[pairing] = cascaded;
            }
          }
        }
      }
      return _PendingResetState(
        fullReset: fullReset,
        pendingSessions: pendingSessions,
        pendingPairings: pendingPairings,
        unconfirmedDeactivations: unconfirmedDeactivations,
      );
    } on Object catch (e, s) {
      _logger.warning(
        'Failed reading WalletConnect reset marker; falling back to full reset',
        e,
        s,
      );
      return const _PendingResetState.full();
    }
  }

  Future<bool> _clearPendingResetMarkerLocked({
    bool tombstoneOnly = false,
  }) async {
    try {
      if (_wcClient != null &&
          (_hasUnconfirmedResetMarkerClear ||
              _wcClient!.core.storage.has(pendingResetStorageKey))) {
        await _deleteCoreStorageEntryPersistently(pendingResetStorageKey);
      }
      _hasUnconfirmedResetMarkerWrite = false;
      _hasUnconfirmedResetMarkerClear = false;
      _hasUnconfirmedTombstoneOnlyMarkerClear = false;
      return true;
    } on Object catch (e, s) {
      final bool canKeepTombstoneScoped =
          tombstoneOnly &&
          (!_hasUnconfirmedResetMarkerClear ||
              _hasUnconfirmedTombstoneOnlyMarkerClear);
      _hasUnconfirmedResetMarkerClear = true;
      _hasUnconfirmedTombstoneOnlyMarkerClear = canKeepTombstoneScoped;
      _logger.warning('Failed clearing WalletConnect reset marker', e, s);
      return false;
    }
  }

  bool _sameStringMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final MapEntry<String, String> entry in a.entries) {
      if (b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  bool _sameStringSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  Future<void> _unsubscribeTopicInterruptible(String topic) async {
    final ReownWalletKit? client = _wcClient;
    if (client == null || _isDisposed || topic.isEmpty) {
      return;
    }
    if (_pendingTimedOutTopicOps.containsKey(topic)) {
      _recordPendingRelayUnsubscription(topic);
      return;
    }

    _incrementInFlightUnsubscribeTopic(topic);
    final Completer<void> resetWaiter = _registerResetWaiter();
    try {
      final int capturedEpoch = _ensureTopicSubscriptionEpoch(topic);
      Future<bool>? unsubscribeFuture;
      bool unsubscribeSettled = false;
      try {
        unsubscribeFuture = _unsubscribeFromRelay(client, topic);
        final Future<bool?> outcome = unsubscribeFuture.then<bool?>(
          (bool confirmed) {
            unsubscribeSettled = true;
            return confirmed;
          },
          onError: (Object error, StackTrace stackTrace) {
            unsubscribeSettled = true;
            Error.throwWithStackTrace(error, stackTrace);
          },
        );
        final bool? result = await Future.any<bool?>(<Future<bool?>>[
          outcome,
          resetWaiter.future.then<bool?>((_) => null),
        ]).timeout(_inFlightPairWaitTimeout);

        if (result == true) {
          _removePendingRelayUnsubscription(
            topic,
            expectedEpoch: capturedEpoch,
          );
          return;
        }

        if (!unsubscribeSettled) {
          _trackTimedOutTopicCleanup<bool>(
            topic,
            unsubscribeFuture,
            onSuccess: (bool confirmed) {
              if (confirmed) {
                _removePendingRelayUnsubscription(
                  topic,
                  expectedEpoch: capturedEpoch,
                );
              }
            },
          );
        }
        _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
      } on TimeoutException {
        if (unsubscribeFuture != null) {
          _trackTimedOutTopicCleanup<bool>(
            topic,
            unsubscribeFuture,
            onSuccess: (bool confirmed) {
              if (confirmed) {
                _removePendingRelayUnsubscription(
                  topic,
                  expectedEpoch: capturedEpoch,
                );
              }
            },
          );
        }
        _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
      } on Object {
        _recordPendingRelayUnsubscription(topic, epoch: capturedEpoch);
      }
    } finally {
      _unregisterResetWaiter(resetWaiter);
      _decrementInFlightUnsubscribeTopic(topic);
      await _flushPendingRelayUnsubscriptionsPersist();
    }
  }

  @override
  Future<void> disconnectSession({required String topic}) async {
    if (_wcClient == null) {
      throw StateError('WalletConnect client not created');
    }
    if (_isDisposed) {
      throw StateError('WalletConnect client not initialized');
    }
    if (_hasActiveOrPendingReset || _resetInFlight != null) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; '
        'cannot disconnect session until reset completes',
      );
    }

    final int capturedResetGeneration = _resetGeneration;
    final Completer<void> callDone = Completer<void>();
    _inFlightDisconnectCalls.add(callDone.future);

    bool isInterruptedByReset() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _resetGeneration != capturedResetGeneration;

    try {
      final String? pendingPublicKey = _pendingSessionCleanups[topic];
      final SessionData? storedSession =
          _findStoredSession(topic) ??
          sessions.value.cast<SessionData?>().firstWhere(
            (SessionData? session) => session?.topic == topic,
            orElse: () => null,
          );

      if (pendingPublicKey != null && storedSession == null) {
        final bool trackTransientOnResidual =
            _isUsingNonAuthoritativeFallbackSecureStore();
        final _LocalPurgeResult purgeResult = await _purgeSessionLocally(
          topic: topic,
          publicKey: pendingPublicKey,
          deferRelayUnsubscribe: true,
        );
        final bool purged = purgeResult.succeeded;
        if (!purged && purgeResult.nonTombstoneSucceeded) {
          _pendingSessionCleanups.remove(topic);
          _pendingTransientSessionKeyDeletions[topic] = pendingPublicKey;
        } else if (!purged &&
            !purgeResult.tombstoneSucceeded &&
            (trackTransientOnResidual ||
                _isUsingNonAuthoritativeFallbackSecureStore())) {
          _pendingTransientSessionKeyDeletions[topic] = pendingPublicKey;
        }
        if (isInterruptedByReset()) {
          if (purged) {
            _pendingSessionCleanups.remove(topic);
            _pendingTransientSessionKeyDeletions.remove(topic);
            _recordPendingRelayUnsubscription(topic);
          }
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        await _unsubscribeTopicInterruptible(topic);
        if (isInterruptedByReset()) {
          if (purged) {
            _pendingSessionCleanups.remove(topic);
            _pendingTransientSessionKeyDeletions.remove(topic);
          }
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (purged) {
          if (_hasPendingResetMarker()) {
            _pendingTransientSessionKeyDeletions.putIfAbsent(
              topic,
              () => pendingPublicKey,
            );
          }
          _pendingSessionCleanups.remove(topic);
        }
        if (trackTransientOnResidual ||
            _isUsingNonAuthoritativeFallbackSecureStore() ||
            (_hasPendingResetMarker() && purged)) {
          await _reconcilePartialPendingCleanups(
            confirmedSessions: purgeResult.tombstoneSucceeded
                ? <String, String>{topic: pendingPublicKey}
                : const <String, String>{},
          );
        } else if (purged) {
          _pendingTransientSessionKeyDeletions.remove(topic);
        }
        if (purged && _abortedApprovalSessionCleanupTopics.remove(topic)) {
          _syncFallbackWarningState();
        }
        _reloadStores();
        if (!purged) {
          throw StateError(
            'Failed finishing local WalletConnect session cleanup for $topic',
          );
        }
        return;
      }

      final String savedTransientPublicKey =
          _pendingTransientSessionKeyDeletions[topic] ?? '';
      final _PendingResetState persistedMarker = _readPendingResetMarker();
      String persistedMarkerPublicKey =
          persistedMarker.pendingSessions[topic] ?? '';
      if (persistedMarkerPublicKey.isEmpty) {
        for (final Map<String, String> cascaded
            in persistedMarker.unconfirmedDeactivations.values) {
          final String? candidate = cascaded[topic];
          if (candidate != null && candidate.isNotEmpty) {
            persistedMarkerPublicKey = candidate;
            break;
          }
        }
      }
      final String publicKey =
          (storedSession?.self.publicKey.isNotEmpty ?? false)
          ? storedSession!.self.publicKey
          : (pendingPublicKey != null && pendingPublicKey.isNotEmpty)
          ? pendingPublicKey
          : savedTransientPublicKey.isNotEmpty
          ? savedTransientPublicKey
          : persistedMarkerPublicKey;

      final bool trackTransientKeyDeletions =
          _isUsingNonAuthoritativeFallbackSecureStore();
      bool prePersistedPartialTarget = false;
      if (trackTransientKeyDeletions && topic.isNotEmpty) {
        await _stagePartialPendingCleanups(
          sessions: <String, String>{topic: publicKey},
        );
        prePersistedPartialTarget = true;
      }
      Future<void>? disconnectFuture;
      bool disconnectSettled = false;
      bool interruptedDuringRemote = false;
      try {
        final Completer<void> resetWaiter = _registerResetWaiter();
        final bool completedRemotely;
        try {
          disconnectFuture = _wcClient!.disconnectSession(
            topic: topic,
            reason: Errors.getSdkError(Errors.USER_DISCONNECTED).toSignError(),
          );
          final Future<bool> remoteOutcome = disconnectFuture.then<bool>(
            (_) {
              disconnectSettled = true;
              return true;
            },
            onError: (Object error, StackTrace stackTrace) {
              disconnectSettled = true;
              Error.throwWithStackTrace(error, stackTrace);
            },
          );
          completedRemotely = await Future.any<bool>(<Future<bool>>[
            remoteOutcome,
            resetWaiter.future.then<bool>((_) => false),
          ]).timeout(_inFlightPairWaitTimeout);
        } finally {
          _unregisterResetWaiter(resetWaiter);
        }

        if (!completedRemotely || isInterruptedByReset()) {
          interruptedDuringRemote = true;
          if (!disconnectSettled) {
            _trackTimedOutTopicCleanup(topic, disconnectFuture);
          }
          _topicsNeedingSessionStorePersist.add(topic);
          _needsKeyChainPersist = true;
          _needsExpirerPersist = true;
          _pendingSessionCleanups[topic] = publicKey;
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }

        _topicsNeedingSessionStorePersist.remove(topic);
        _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
        await _flushPendingRelayUnsubscriptionsPersist();
        if (isInterruptedByReset()) {
          interruptedDuringRemote = true;
          _needsKeyChainPersist = true;
          _needsExpirerPersist = true;
          _pendingSessionCleanups[topic] = publicKey;
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (trackTransientKeyDeletions ||
            _isUsingNonAuthoritativeFallbackSecureStore()) {
          await _recordTransientKeyChainSubKeyDeletions(<String>[
            topic,
            if (publicKey.isNotEmpty) publicKey,
          ], forceIfCutOver: trackTransientKeyDeletions);
          if (isInterruptedByReset()) {
            interruptedDuringRemote = true;
            _needsKeyChainPersist = true;
            _needsExpirerPersist = true;
            _pendingSessionCleanups[topic] = publicKey;
            throw StateError(
              'WalletConnect reset ran while disconnecting session; '
              'reset will complete cleanup',
            );
          }
        }
        if (_needsKeyChainPersist) {
          await _wcClient!.core.crypto.keyChain.persist();
          _needsKeyChainPersist = false;
        }
        if (isInterruptedByReset()) {
          interruptedDuringRemote = true;
          _needsExpirerPersist = true;
          _pendingSessionCleanups[topic] = publicKey;
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (_needsExpirerPersist) {
          await _wcClient!.core.expirer.persist();
          _needsExpirerPersist = false;
        }
        if (isInterruptedByReset()) {
          interruptedDuringRemote = true;
          _pendingSessionCleanups[topic] = publicKey;
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (prePersistedPartialTarget || _hasPendingResetMarker()) {
          _pendingTransientSessionKeyDeletions.putIfAbsent(
            topic,
            () => publicKey,
          );
          _pendingSessionCleanups.remove(topic);
          await _reconcilePartialPendingCleanups(
            confirmedSessions: <String, String>{topic: publicKey},
          );
        } else {
          _pendingSessionCleanups.remove(topic);
          _pendingTransientSessionKeyDeletions.remove(topic);
        }
      } on Object catch (e, s) {
        if (interruptedDuringRemote) {
          rethrow;
        }
        if (isInterruptedByReset()) {
          if (!disconnectSettled && disconnectFuture != null) {
            _trackTimedOutTopicCleanup(topic, disconnectFuture);
          }
          _topicsNeedingSessionStorePersist.add(topic);
          _needsKeyChainPersist = true;
          _needsExpirerPersist = true;
          _pendingSessionCleanups[topic] = publicKey;
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (e is TimeoutException && disconnectFuture != null) {
          _trackTimedOutTopicCleanup(topic, disconnectFuture);
        }
        _logger.warning(
          'Failed to disconnect session $topic remotely; '
          'purging local session state and key material',
          e,
          s,
        );
        _topicsNeedingSessionStorePersist.add(topic);
        _needsKeyChainPersist = true;
        _needsExpirerPersist = true;
        final _LocalPurgeResult purgeResult = await _purgeSessionLocally(
          topic: topic,
          publicKey: publicKey,
          deferRelayUnsubscribe: true,
        );
        final bool purged = purgeResult.succeeded;
        if (isInterruptedByReset()) {
          if (!purged) {
            _pendingSessionCleanups[topic] = publicKey;
          } else {
            _pendingSessionCleanups.remove(topic);
            _pendingTransientSessionKeyDeletions.remove(topic);
            _recordPendingRelayUnsubscription(topic);
          }
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        await _unsubscribeTopicInterruptible(topic);
        if (isInterruptedByReset()) {
          if (!purged) {
            _pendingSessionCleanups[topic] = publicKey;
          } else {
            _pendingSessionCleanups.remove(topic);
            _pendingTransientSessionKeyDeletions.remove(topic);
          }
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        if (!purged) {
          // Record for retry on the next reset without escalating a single
          // session disconnect into a full-wallet reset marker.
          final bool inTransientFallback =
              prePersistedPartialTarget ||
              trackTransientKeyDeletions ||
              _isUsingNonAuthoritativeFallbackSecureStore();
          if (purgeResult.nonTombstoneSucceeded) {
            _pendingSessionCleanups.remove(topic);
            _pendingTransientSessionKeyDeletions[topic] = publicKey;
            if (inTransientFallback) {
              await _reconcilePartialPendingCleanups();
            }
          } else {
            _pendingSessionCleanups[topic] = publicKey;
            if (!purgeResult.tombstoneSucceeded && inTransientFallback) {
              _pendingTransientSessionKeyDeletions[topic] = publicKey;
            }
            if (inTransientFallback) {
              await _reconcilePartialPendingCleanups(
                confirmedSessions: purgeResult.tombstoneSucceeded
                    ? <String, String>{topic: publicKey}
                    : const <String, String>{},
              );
            }
          }
          _reloadStores();
          rethrow;
        }
        if (prePersistedPartialTarget || _hasPendingResetMarker()) {
          _pendingTransientSessionKeyDeletions.putIfAbsent(
            topic,
            () => publicKey,
          );
          _pendingSessionCleanups.remove(topic);
          await _reconcilePartialPendingCleanups(
            confirmedSessions: <String, String>{topic: publicKey},
          );
        } else {
          _pendingSessionCleanups.remove(topic);
          _pendingTransientSessionKeyDeletions.remove(topic);
        }
      }

      if (isInterruptedByReset()) {
        throw StateError(
          'WalletConnect reset ran while disconnecting session; '
          'reset will complete cleanup',
        );
      }
      if (!_pendingSessionCleanups.containsKey(topic) &&
          !_sessionMayStillExist(topic) &&
          _abortedApprovalSessionCleanupTopics.remove(topic)) {
        _syncFallbackWarningState();
      }
      _reloadStores();
    } finally {
      _inFlightDisconnectCalls.remove(callDone.future);
      callDone.complete();
    }
  }

  @override
  Map<String, SessionData> getActiveSessions() {
    if (_wcClient == null) {
      return <String, SessionData>{};
    }
    return _wcClient!.getActiveSessions();
  }

  @override
  Map<String, SessionRequest> getPendingSessionRequests() {
    if (_wcClient == null) {
      return const <String, SessionRequest>{};
    }
    return _safeGetPendingRequests();
  }

  @override
  Map<String, ProposalData> getPendingSessionProposals() {
    if (_wcClient == null) {
      return const <String, ProposalData>{};
    }
    try {
      return _wcClient!.getPendingSessionProposals();
    } on Object {
      return const <String, ProposalData>{};
    }
  }

  @override
  Future<bool> reviewPendingSessionRequest(String requestId) async {
    if (_wcClient == null || _isDisposed) {
      return false;
    }
    final SessionRequest? req = _safeGetPendingRequests()[requestId];
    if (req == null) {
      return true;
    }
    await _processSessionRequest(
      id: req.id,
      topic: req.topic,
      chainId: req.chainId,
      method: req.method,
      params: req.params,
      verifyContext: req.verifyContext,
      sourceLabel: 'notifications drawer',
    );
    return !_safeGetPendingRequests().containsKey(requestId);
  }

  @override
  Future<bool> declinePendingSessionRequest(String requestId) async {
    if (_wcClient == null || _isDisposed) {
      return false;
    }
    final SessionRequest? req = _safeGetPendingRequests()[requestId];
    if (req == null) {
      return true;
    }
    // Never reject a request that is already in-flight (e.g. mid-PoW/signing)
    // or already has a completed unsent response queued for retry.
    if (_inFlightRequestIds.contains(req.id) ||
        _pendingUnsentResponses.containsKey(req.id) ||
        !_markRequestInFlight(req.id)) {
      return false;
    }
    final ReownCoreError rejected = Errors.getSdkError(Errors.USER_REJECTED);
    final JsonRpcResponse<dynamic> response = JsonRpcResponse<dynamic>(
      id: req.id,
      error: JsonRpcError(code: rejected.code, message: rejected.message),
    );
    await _deliverSessionResponse(
      topic: req.topic,
      requestId: req.id,
      method: req.method,
      response: response,
      sourceLabel: 'notifications drawer decline',
    );
    return !_safeGetPendingRequests().containsKey(requestId);
  }

  @override
  Future<bool> reviewPendingSessionProposal(String proposalId) async {
    if (_wcClient == null || _isDisposed) {
      return false;
    }
    final ProposalData? proposal = getPendingSessionProposals()[proposalId];
    if (proposal == null) {
      return true;
    }
    await _onSessionProposal(SessionProposalEvent(proposal.id, proposal));
    return !getPendingSessionProposals().containsKey(proposalId);
  }

  @override
  Future<bool> declinePendingSessionProposal(String proposalId) async {
    if (_wcClient == null || _isDisposed) {
      return false;
    }
    final ProposalData? proposal = getPendingSessionProposals()[proposalId];
    if (proposal == null) {
      return true;
    }
    // Never reject a proposal that is already being reviewed/approved in flight
    // or already approved.
    if (_proposalIdsInFlight.contains(proposal.id) ||
        _approvedProposalIds.contains(proposal.id) ||
        !_proposalIdsInFlight.add(proposal.id)) {
      return false;
    }
    try {
      await _wcClient!.rejectSession(
        id: proposal.id,
        reason: Errors.getSdkError(Errors.USER_REJECTED).toSignError(),
      );
      _approvedProposalIds.add(proposal.id);
      _reloadStores();
    } on Object catch (e, s) {
      _logger.warning(
        'Failed rejecting WalletConnect proposal ${proposal.id}',
        e,
        s,
      );
    } finally {
      _proposalIdsInFlight.remove(proposal.id);
    }
    return !getPendingSessionProposals().containsKey(proposalId);
  }

  void _subscribeListeners() {
    _wcClient!.core.relayClient.onRelayClientConnect.subscribe(
      _onRelayClientConnect,
    );
    _wcClient!.core.relayClient.onRelayClientDisconnect.subscribe(
      _onRelayClientDisconnect,
    );
    _wcClient!.core.relayClient.onRelayClientError.subscribe(
      _onRelayClientError,
    );

    _wcClient!.core.pairing.onPairingCreate.subscribe(_onPairingCreate);
    _wcClient!.core.pairing.onPairingActivate.subscribe(_onPairingActivate);
    _wcClient!.core.pairing.onPairingPing.subscribe(_onPairingPing);
    _wcClient!.core.pairing.onPairingInvalid.subscribe(_onPairingInvalid);
    _wcClient!.core.pairing.onPairingDelete.subscribe(_onPairingDelete);
    try {
      _wcClient!.core.pairing.onPairingExpire.subscribe(_onPairingExpire);
    } on Object {
      // Optional event stream when pairing is mocked without expire stubs.
    }

    _wcClient!.pairings.onSync.subscribe(_onPairingsSync);
    _wcClient!.sessions.onSync.subscribe(_onSessionsSync);

    _wcClient!.onSessionProposal.subscribe(_onSessionProposal);
    _wcClient!.onSessionConnect.subscribe(_onSessionConnect);
    _wcClient!.onSessionRequest.subscribe(_onSessionRequest);
    _wcClient!.onSessionProposalError.subscribe(_onSessionProposalError);
    _wcClient!.onSessionDelete.subscribe(_onSessionDelete);
    try {
      _wcClient!.onSessionExpire.subscribe(_onSessionExpire);
    } on Object {
      // Optional event stream when walletKit is mocked without expire stubs.
    }
    _listenersSubscribed = true;
  }

  void _unsubscribeListeners() {
    _wcClient!.core.relayClient.onRelayClientConnect.unsubscribe(
      _onRelayClientConnect,
    );
    _wcClient!.core.relayClient.onRelayClientDisconnect.unsubscribe(
      _onRelayClientDisconnect,
    );
    _wcClient!.core.relayClient.onRelayClientError.unsubscribe(
      _onRelayClientError,
    );

    _wcClient!.core.pairing.onPairingCreate.unsubscribe(_onPairingCreate);
    _wcClient!.core.pairing.onPairingActivate.unsubscribe(_onPairingActivate);
    _wcClient!.core.pairing.onPairingPing.unsubscribe(_onPairingPing);
    _wcClient!.core.pairing.onPairingInvalid.unsubscribe(_onPairingInvalid);
    _wcClient!.core.pairing.onPairingDelete.unsubscribe(_onPairingDelete);
    try {
      _wcClient!.core.pairing.onPairingExpire.unsubscribe(_onPairingExpire);
    } on Object {
      // Optional event stream when pairing is mocked without expire stubs.
    }

    _wcClient!.pairings.onSync.unsubscribe(_onPairingsSync);
    _wcClient!.sessions.onSync.unsubscribe(_onSessionsSync);

    _wcClient!.onSessionProposal.unsubscribe(_onSessionProposal);
    _wcClient!.onSessionConnect.unsubscribe(_onSessionConnect);
    _wcClient!.onSessionRequest.unsubscribe(_onSessionRequest);
    _wcClient!.onSessionProposalError.unsubscribe(_onSessionProposalError);
    _wcClient!.onSessionDelete.unsubscribe(_onSessionDelete);
    try {
      _wcClient!.onSessionExpire.unsubscribe(_onSessionExpire);
    } on Object {
      // Optional event stream when walletKit is mocked without expire stubs.
    }
    _listenersSubscribed = false;
  }

  @override
  void registerAccountsIfNeeded() {
    if (_wcClient == null) {
      _logger.warning(
        'registerAccountsIfNeeded called before WalletConnect client exists',
      );
      return;
    }

    if (!_isSupportedChainId(_namespaceChainId)) {
      _logger.warning(
        'Skipping account registration for unsupported chain '
        '$_namespaceChainId',
      );
      return;
    }

    if (kAddressLabelMap.isEmpty) {
      _logger.warning('No wallet addresses available to register');
      return;
    }

    for (final String address in kAddressLabelMap.keys) {
      final String accountKey = '$_namespaceChainId::$address';

      if (_registeredAccounts.contains(accountKey)) {
        continue;
      }

      _logger.info('Register account for $_namespaceChainId -> $address');
      _wcClient!.registerAccount(
        chainId: _namespaceChainId,
        accountAddress: address,
      );
      _registeredAccounts.add(accountKey);
    }
  }

  void _registerEventEmitters() {
    for (final String chainId in _supportedNoMChainIds) {
      for (final String event in _supportedNoMEvents) {
        _wcClient!.registerEventEmitter(chainId: chainId, event: event);
      }
    }
  }

  void _registerRequestHandlers() {
    // Register supported methods with no handler (default null) so upstream
    // reown_sign includes them in NamespaceUtils.generateNamespaces /
    // conformance checks while delivering incoming requests via
    // onSessionRequest (with event.id) instead of discarding return values.
    for (final String chainId in _supportedNoMChainIds) {
      for (final String method in _supportedNoMMethods) {
        _wcClient!.registerRequestHandler(chainId: chainId, method: method);
      }
    }
  }

  IChain _resolveChainService(String topic, {String? chainId}) {
    String resolvedChainId = chainId ?? _namespaceChainId;

    try {
      final SessionData session = _wcClient!
          .getActiveSessions()
          .values
          .firstWhere((SessionData element) => element.topic == topic);

      final List<String>? chains =
          session.namespaces[NoMService.namespace]?.chains;
      if (chains != null && chains.isNotEmpty) {
        resolvedChainId = chains.first;
      }
    } on Object {
      // Session may not be in active store yet; fallback to provided chainId.
    }

    if (!_isSupportedChainId(resolvedChainId)) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw ReownCoreError(
        code: Errors.getSdkError(Errors.UNSUPPORTED_CHAINS).code,
        message: 'Unsupported Zenon chain: $resolvedChainId',
      );
    }

    final IChain Function(String chainId)? customResolver = _chainResolver;
    if (customResolver != null) {
      return customResolver(resolvedChainId);
    }

    if (!sl.isRegistered<IChain>(instanceName: resolvedChainId)) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw ReownCoreError(
        code: Errors.getSdkError(Errors.UNSUPPORTED_CHAINS).code,
        message: 'No chain handler registered for $resolvedChainId',
      );
    }

    return sl<IChain>(instanceName: resolvedChainId);
  }

  Future<dynamic> _handleZnnInfoRequest(
    String topic,
    dynamic params, {
    String? chainId,
    int? requestId,
    VerifyContext? verifyContext,
  }) {
    final IChain chain = _resolveChainService(topic, chainId: chainId);
    if (chain is NoMService) {
      return chain.handleZnnInfo(
        topic,
        params,
        requestId: requestId,
        verifyContext: verifyContext,
      );
    }
    throw UnsupportedError(
      'znn_info not implemented for chain ${chain.getChainId()}',
    );
  }

  Future<dynamic> _handleZnnSignRequest(
    String topic,
    dynamic params, {
    String? chainId,
    int? requestId,
    VerifyContext? verifyContext,
  }) {
    final IChain chain = _resolveChainService(topic, chainId: chainId);
    if (chain is NoMService) {
      return chain.handleZnnSign(
        topic,
        params,
        requestId: requestId,
        verifyContext: verifyContext,
      );
    }
    throw UnsupportedError(
      'znn_sign not implemented for chain ${chain.getChainId()}',
    );
  }

  Future<dynamic> _handleZnnSendRequest(
    String topic,
    dynamic params, {
    String? chainId,
    int? requestId,
    VerifyContext? verifyContext,
  }) {
    final IChain chain = _resolveChainService(topic, chainId: chainId);
    if (chain is NoMService) {
      return chain.handleZnnSend(
        topic,
        params,
        requestId: requestId,
        verifyContext: verifyContext,
      );
    }
    throw UnsupportedError(
      'znn_send not implemented for chain ${chain.getChainId()}',
    );
  }

  Future<void> _onSessionRequest(SessionRequestEvent? event) async {
    if (event == null) return;

    // Wait for ongoing init so respondSessionRequest never hits NOT_INITIALIZED
    // if the relay delivers a queued session request mid-startup.
    final Future<void>? pendingInit = _initFuture;
    if (!_isInitialized && pendingInit != null) {
      try {
        await pendingInit;
      } on Object {
        return;
      }
    }

    if (_isDisposed || _isResetting || _hasUnresolvedReset) {
      return;
    }

    await _processSessionRequest(
      id: event.id,
      topic: event.topic,
      chainId: event.chainId,
      method: event.method,
      params: event.params,
      verifyContext:
          _safeGetPendingRequests()[event.id.toString()]?.verifyContext,
      sourceLabel: 'live event',
    );
  }

  Future<void> _drainPendingSessionRequests() async {
    if (_wcClient == null) return;

    final Map<String, SessionRequest> pendingRequests =
        _safeGetPendingRequests();
    if (pendingRequests.isEmpty) return;

    for (final SessionRequest request in pendingRequests.values) {
      if (_isDisposed || _isResetting || _hasUnresolvedReset) {
        return;
      }

      await _processSessionRequest(
        id: request.id,
        topic: request.topic,
        chainId: request.chainId,
        method: request.method,
        params: request.params,
        verifyContext: request.verifyContext,
        sourceLabel: 'startup pending backlog',
      );
    }
  }

  Future<void> _processSessionRequest({
    required int id,
    required String topic,
    required String? chainId,
    required String method,
    required dynamic params,
    required String sourceLabel,
    VerifyContext? verifyContext,
  }) async {
    if (_wcClient == null) return;

    if (!_markRequestInFlight(id)) {
      return;
    }

    if (!_hasActiveSessionTopic(topic)) {
      final JsonRpcResponse<dynamic>? unsent = _pendingUnsentResponses.remove(
        id,
      );
      final bool isSideEffecting = method == 'znn_send' || method == 'znn_sign';
      if (isSideEffecting && unsent != null && unsent.error == null) {
        final dynamic result = unsent.result;
        final String blockHashSuffix = result is AccountBlockTemplate
            ? ' blockHash=${result.hash}'
            : '';
        _logger.warning(
          'WalletConnect session closed before side-effecting response '
          'could be delivered ($sourceLabel): method=$method id=$id '
          'topic=$topic$blockHashSuffix',
        );
      } else {
        final String staleKey = '$method:$topic';
        if (_stalePendingTopics.add(staleKey)) {
          _logger.finer(
            'Skipping stale WalletConnect request without active session '
            '($sourceLabel): $method ($id) topic=$topic',
          );
        }
      }
      _markRequestCompleted(id);
      return;
    }

    // If the handler already ran and only response delivery failed (e.g.
    // relay disconnected offline), resend ONLY the cached response without
    // re-running the interactive handler or re-broadcasting side effects.
    final JsonRpcResponse<dynamic>? cachedResponse =
        _pendingUnsentResponses[id];
    if (cachedResponse != null) {
      await _deliverSessionResponse(
        topic: topic,
        requestId: id,
        method: method,
        response: cachedResponse,
        sourceLabel: '$sourceLabel retry',
      );
      return;
    }

    final VerifyContext? resolvedVerifyContext =
        verifyContext ??
        _safeGetPendingRequests()[id.toString()]?.verifyContext;

    late final JsonRpcResponse<dynamic> responseToDeliver;
    try {
      if (isWalletConnectVerifyScam(resolvedVerifyContext)) {
        _logger.warning(
          'Blocking WalletConnect session request flagged as scam '
          '($sourceLabel): $method ($id) topic=$topic '
          'origin=${resolvedVerifyContext?.origin}',
        );
        // ReownCoreError does not implement Error/Exception upstream.
        // ignore: only_throw_errors
        throw ReownCoreError(
          code: Errors.getSdkError(Errors.USER_REJECTED).code,
          message: 'WalletConnect request blocked: peer flagged as scam',
        );
      }

      _logger.fine(
        'Handling WalletConnect session request ($sourceLabel): $method ($id)',
      );

      final dynamic result = await _dispatchSessionRequest(
        topic: topic,
        chainId: chainId,
        requestId: id,
        method: method,
        params: params,
        verifyContext: resolvedVerifyContext,
      );

      responseToDeliver = JsonRpcResponse<dynamic>(id: id, result: result);
    } on Object catch (e, s) {
      if (_isStaleSessionError(e)) {
        _logger.finer(
          'Dropping stale WalletConnect request ($sourceLabel): $method ($id) '
          'topic=$topic error=$e',
        );
        _markRequestCompleted(id);
        return;
      }

      if (_isAlreadyRespondedError(e)) {
        _logger.fine(
          'WalletConnect request already responded ($sourceLabel): '
          '$method ($id)',
        );
        _markRequestCompleted(id);
        return;
      }

      _logger.severe(
        'Failed handling session request ($sourceLabel): $method',
        e,
        s,
      );
      responseToDeliver = JsonRpcResponse<dynamic>(
        id: id,
        error: walletConnectErrorToJsonRpcError(e),
      );
    }

    _cacheUnsentResponse(id, responseToDeliver);
    await _deliverSessionResponse(
      topic: topic,
      requestId: id,
      method: method,
      response: responseToDeliver,
      sourceLabel: sourceLabel,
    );
  }

  void _cacheUnsentResponse(int id, JsonRpcResponse<dynamic> response) {
    _pendingUnsentResponses[id] = response;
    if (_pendingUnsentResponses.length > _maxCompletedRequestIds) {
      _pendingUnsentResponses.remove(_pendingUnsentResponses.keys.first);
    }
  }

  Future<void> _deliverSessionResponse({
    required String topic,
    required int requestId,
    required String method,
    required JsonRpcResponse<dynamic> response,
    required String sourceLabel,
  }) async {
    final bool isSideEffectingSuccess =
        (method == 'znn_send' || method == 'znn_sign') &&
        response.error == null;

    try {
      await _wcClient!.respondSessionRequest(topic: topic, response: response);
      _pendingUnsentResponses.remove(requestId);
      _markRequestCompleted(requestId);
    } on Object catch (respondError, respondStack) {
      if (_isExpiredOrMissingPendingRequestError(respondError) ||
          _isStaleSessionError(respondError)) {
        if (isSideEffectingSuccess) {
          final dynamic result = response.result;
          final String blockHashSuffix = result is AccountBlockTemplate
              ? ' blockHash=${result.hash}'
              : '';
          _logger.warning(
            'WalletConnect side-effecting request could not deliver success '
            'response ($sourceLabel): method=$method id=$requestId '
            'topic=$topic$blockHashSuffix',
            respondError,
            respondStack,
          );
        } else if (_isStaleSessionError(respondError)) {
          _logger.finer(
            'WalletConnect stale response skipped ($sourceLabel): '
            '$method ($requestId) topic=$topic error=$respondError',
          );
        } else {
          _logger.fine(
            'WalletConnect request already responded or expired '
            '($sourceLabel): $method ($requestId)',
          );
        }
        _pendingUnsentResponses.remove(requestId);
        _markRequestCompleted(requestId);
      } else if (_isAlreadyRespondedError(respondError)) {
        _logger.fine(
          'WalletConnect response skipped (already responded): '
          '$method ($requestId)',
        );
        _pendingUnsentResponses.remove(requestId);
        _markRequestCompleted(requestId);
      } else {
        // Keep the computed response cached so _onRelayClientConnect retries
        // ONLY delivery without re-executing the handler.
        _markRequestFailed(requestId);
        _logger.warning(
          'Failed delivering WalletConnect response for $method ($requestId); '
          'will retry cached response on relay reconnect',
          respondError,
          respondStack,
        );
      }
    }
  }

  Future<dynamic> _dispatchSessionRequest({
    required String topic,
    required String method,
    required dynamic params,
    String? chainId,
    int? requestId,
    VerifyContext? verifyContext,
  }) {
    switch (method) {
      case 'znn_info':
        return _handleZnnInfoRequest(
          topic,
          params,
          chainId: chainId,
          requestId: requestId,
          verifyContext: verifyContext,
        );
      case 'znn_sign':
        return _handleZnnSignRequest(
          topic,
          params,
          chainId: chainId,
          requestId: requestId,
          verifyContext: verifyContext,
        );
      case 'znn_send':
        return _handleZnnSendRequest(
          topic,
          params,
          chainId: chainId,
          requestId: requestId,
          verifyContext: verifyContext,
        );
      default:
        throw UnsupportedError('Unsupported WalletConnect method: $method');
    }
  }

  Map<String, SessionRequest> _safeGetPendingRequests() {
    try {
      return _wcClient!.getPendingSessionRequests();
    } on Object {
      return const <String, SessionRequest>{};
    }
  }

  bool _markRequestInFlight(int id) {
    if (_completedRequestIds.contains(id) || _inFlightRequestIds.contains(id)) {
      return false;
    }
    _inFlightRequestIds.add(id);
    return true;
  }

  bool _hasActiveSessionTopic(String topic) {
    if (_abortedApprovalSessionCleanupTopics.contains(topic)) {
      return false;
    }
    try {
      return _wcClient!.getActiveSessions().containsKey(topic);
    } on Object {
      return false;
    }
  }

  bool _isStaleSessionError(Object error) {
    final String message = error.toString().toLowerCase();
    return message.contains('session not found') ||
        message.contains("session topic doesn't exist") ||
        message.contains('session topic does not exist') ||
        message.contains('no matching key. session topic');
  }

  void _markRequestCompleted(int id) {
    _inFlightRequestIds.remove(id);
    _completedRequestIds.add(id);
    if (_completedRequestIds.length > _maxCompletedRequestIds) {
      _completedRequestIds.remove(_completedRequestIds.first);
    }
  }

  void _markRequestFailed(int id) {
    _inFlightRequestIds.remove(id);
  }

  bool _isExpiredOrMissingPendingRequestError(Object error) {
    final String message = error.toString().toLowerCase();
    return message.contains("proposal id doesn't exist") ||
        message.contains('expired');
  }

  bool _isAlreadyRespondedError(Object error) {
    final String message = error.toString().toLowerCase();
    return message.contains('already responded') ||
        message.contains('response already') ||
        message.contains('request already') ||
        message.contains('duplicate response') ||
        message.contains('request not found') ||
        // Thrown by reown_sign's _isValidPendingRequest once the pending
        // request has been deleted after a direct handler response.
        _isExpiredOrMissingPendingRequestError(error);
  }

  void _rememberSessionMetadata(Iterable<SessionData> liveSessions) {
    for (final SessionData session in liveSessions) {
      if (session.topic.isEmpty) {
        continue;
      }
      if (session.self.publicKey.isNotEmpty) {
        _knownSessionPublicKeys.remove(session.topic);
        _knownSessionPublicKeys[session.topic] = session.self.publicKey;
        if (_knownSessionPublicKeys.length > _maxKnownSessionMetadataEntries) {
          _knownSessionPublicKeys.remove(_knownSessionPublicKeys.keys.first);
        }
      }
      if (session.pairingTopic.isNotEmpty) {
        _knownSessionPairingTopics.remove(session.topic);
        _knownSessionPairingTopics[session.topic] = session.pairingTopic;
        if (_knownSessionPairingTopics.length >
            _maxKnownSessionMetadataEntries) {
          _knownSessionPairingTopics.remove(
            _knownSessionPairingTopics.keys.first,
          );
        }
      }
    }
  }

  void _reloadStores() {
    if (_wcClient == null || _isDisposed) return;

    final List<PairingInfo> updatedPairings = List<PairingInfo>.from(
      _wcClient!.pairings.getAll(),
    );
    final List<SessionData> allStoredSessions = List<SessionData>.from(
      _wcClient!.sessions.getAll(),
    );
    _rememberSessionMetadata(allStoredSessions);
    final List<SessionData> updatedSessions =
        _abortedApprovalSessionCleanupTopics.isEmpty
        ? allStoredSessions
        : allStoredSessions
              .where(
                (SessionData s) =>
                    !_abortedApprovalSessionCleanupTopics.contains(s.topic),
              )
              .toList();

    pairings.value = updatedPairings;
    sessions.value = updatedSessions;

    _logger.info(
      'Reloaded WalletConnect stores: '
      '${updatedPairings.length} pairings, ${updatedSessions.length} sessions',
    );
  }

  bool _isProposalBlockedByReset({String? pairingTopic}) {
    if (_pendingDisconnectEverything || _hasUnresolvedFullReset) {
      return true;
    }
    if (pairingTopic != null &&
        pairingTopic.isNotEmpty &&
        _activePairingSweepTopics.containsKey(pairingTopic)) {
      return true;
    }
    if (_activeUnconfirmedDeactivations.isNotEmpty ||
        _stagingUnconfirmedDeactivations.isNotEmpty) {
      if (pairingTopic == null ||
          pairingTopic.isEmpty ||
          _activeUnconfirmedDeactivations.containsKey(pairingTopic) ||
          _hasStagedUnconfirmedDeactivationForPairing(pairingTopic)) {
        return true;
      }
    }
    if (_isResetting || _hasUnresolvedReset || _hasPendingResetMarker()) {
      final _PendingResetState markerState = _readPendingResetMarker();
      if (markerState.fullReset) {
        return true;
      }
      if (pairingTopic == null || pairingTopic.isEmpty) {
        return true;
      }
      return markerState.pendingPairings.contains(pairingTopic) ||
          markerState.unconfirmedDeactivations.containsKey(pairingTopic) ||
          _pendingPairingCleanups.contains(pairingTopic);
    }
    return false;
  }

  Future<void> _rejectProposalForReset(int id) async {
    if (_wcClient == null || _isDisposed) {
      return;
    }
    try {
      await _wcClient!.rejectSession(
        id: id,
        reason: Errors.getSdkError(
          Errors.USER_REJECTED,
          context: 'WalletConnect reset in progress',
        ).toSignError(),
      );
    } on Object catch (e, s) {
      _logger.fine(
        'Failed rejecting proposal $id during WalletConnect reset',
        e,
        s,
      );
    }
  }

  SessionData? _findStoredSession(String topic) {
    if (_wcClient == null) {
      return null;
    }
    try {
      for (final SessionData session in _wcClient!.sessions.getAll()) {
        if (session.topic == topic) {
          return session;
        }
      }
    } on Object {
      return null;
    }
    return null;
  }

  Future<void> _onSessionProposal(SessionProposalEvent? event) async {
    if (event == null || _wcClient == null || _isDisposed) {
      return;
    }

    if (_approvedProposalIds.contains(event.id) ||
        !_proposalIdsInFlight.add(event.id)) {
      _logger.fine('Ignoring duplicate WalletConnect proposal ${event.id}');
      return;
    }
    final String pairingTopic = event.params.pairingTopic;
    final int capturedResetGeneration = _resetGeneration;

    try {
      if (_isProposalBlockedByReset(pairingTopic: pairingTopic)) {
        await _rejectProposalForReset(event.id);
        return;
      }
      if (pairingTopic.isNotEmpty) {
        _proposalPairingTopicsInFlight[event.id] = pairingTopic;
      }
      final PairingMetadata dAppMetadata = event.params.proposer.metadata;
      final String dAppName = _dAppName(dAppMetadata);
      final String dAppDescription = _dAppDescription(dAppMetadata);
      final String? dAppUrl = _dAppUrl(dAppMetadata);
      final String? unsupportedProposalReason =
          unsupportedRequiredNamespaceReason(event.params.requiredNamespaces);

      if (unsupportedProposalReason != null) {
        try {
          _approvedProposalIds.add(event.id);
          await _wcClient!.rejectSession(
            id: event.id,
            reason: Errors.getSdkError(
              Errors.UNSUPPORTED_NAMESPACE_KEY,
              context: unsupportedProposalReason,
            ).toSignError(),
          );
          await NotificationUtils.sendNotificationError(
            unsupportedProposalReason,
            'WalletConnect session proposal rejected',
          );
        } on Object catch (e, s) {
          _logger.severe(
            'Failed rejecting unsupported WalletConnect proposal',
            e,
            s,
          );
        } finally {
          _reloadStores();
        }
        return;
      }

      if (isWalletConnectVerifyScam(event.verifyContext)) {
        try {
          _approvedProposalIds.add(event.id);
          _logger.warning(
            'Blocking WalletConnect session proposal flagged as scam: '
            'id=${event.id} origin=${event.verifyContext?.origin}',
          );
          await _wcClient!.rejectSession(
            id: event.id,
            reason: Errors.getSdkError(
              Errors.USER_REJECTED,
              context: 'Flagged as scam by WalletConnect Verify API',
            ).toSignError(),
          );
          await NotificationUtils.sendNotificationError(
            'This peer was flagged as a known scam by WalletConnect Verify.',
            'WalletConnect session proposal blocked',
          );
        } on Object catch (e, s) {
          _logger.severe('Failed rejecting scam WalletConnect proposal', e, s);
        } finally {
          _reloadStores();
        }
        return;
      }

      await resolveHostWindowService().showAndFocus();
      if (_wcClient == null || _isDisposed) {
        return;
      }
      if (_resetGeneration != capturedResetGeneration ||
          _isProposalBlockedByReset(pairingTopic: pairingTopic)) {
        await _rejectProposalForReset(event.id);
        return;
      }

      final BuildContext? context = globalNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        _logger.warning('No navigator context available for session proposal');
        return;
      }

      final String previewChainId = _namespaceChainId;
      final List<String> availableAddresses = _availableWalletAddresses();
      final Set<String> selectedAddresses = _defaultApprovedAddresses(
        availableAddresses,
      ).toSet();
      final Map<String, Namespace> previewNamespaces = buildApprovedNamespaces(
        event.params,
        approvedAddresses: selectedAddresses.toList(),
      );
      final String approvedChains = _approvedChainsLabel(previewNamespaces);
      final String approvedMethods = _approvedMethodsLabel(previewNamespaces);
      final String approvedEvents = _approvedEventsLabel(previewNamespaces);
      final WalletConnectVerifySummary verifySummary =
          describeWalletConnectVerifyContext(event.verifyContext);

      final bool? accepted = await showDialogWithNoAndYesOptions(
        context: context,
        isBarrierDismissible: false,
        title: 'Approve session',
        content: StatefulBuilder(
          builder: (BuildContext dialogContext, StateSetter setDialogState) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text('Are you sure you want to connect to $dAppName?'),
                  kVerticalSpacing,
                  _buildVerifyStatusBanner(verifySummary),
                  kVerticalSpacing,
                  Text('Chains: $approvedChains'),
                  kVerticalSpacing,
                  Text('Methods: $approvedMethods'),
                  kVerticalSpacing,
                  Text('Events: $approvedEvents'),
                  if (availableAddresses.isNotEmpty) ...<Widget>[
                    kVerticalSpacing,
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Builder(
                        builder: (BuildContext innerContext) {
                          final String accountsHeader =
                              AppLocalizations.of(
                                innerContext,
                              )?.accountsToShare ??
                              'Accounts to share';
                          return Text(
                            '$accountsHeader:',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          );
                        },
                      ),
                    ),
                    ...availableAddresses.map((String address) {
                      final String label = kAddressLabelMap[address] ?? '';
                      final bool checked = selectedAddresses.contains(address);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: checked,
                        title: Text(
                          label.isNotEmpty ? label : address,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: label.isNotEmpty
                            ? Text(
                                address,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              )
                            : null,
                        onChanged: (bool? next) {
                          if (next == null) {
                            return;
                          }
                          if (!next && selectedAddresses.length <= 1) {
                            return;
                          }
                          setDialogState(() {
                            if (next) {
                              selectedAddresses.add(address);
                            } else {
                              selectedAddresses.remove(address);
                            }
                          });
                        },
                      );
                    }),
                  ],
                  kVerticalSpacing,
                  WalletConnectDAppBadge(dAppName: dAppName),
                  kVerticalSpacing,
                  Text(dAppDescription),
                  kVerticalSpacing,
                  if (dAppUrl != null)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Flexible(
                          child: Text(dAppUrl, overflow: TextOverflow.ellipsis),
                        ),
                        LinkIcon(url: dAppUrl),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      );

      if (_wcClient == null || _isDisposed) {
        return;
      }
      if (_resetGeneration != capturedResetGeneration ||
          _isProposalBlockedByReset(pairingTopic: pairingTopic)) {
        await _rejectProposalForReset(event.id);
        return;
      }

      if (accepted ?? false) {
        if (_namespaceChainId != previewChainId) {
          _logger.warning(
            'Rejecting WalletConnect session proposal ${event.id} because '
            'active chain changed from $previewChainId to $_namespaceChainId '
            'while awaiting user confirmation',
          );
          _approvedProposalIds.add(event.id);
          try {
            await _wcClient!.rejectSession(
              id: event.id,
              reason: Errors.getSdkError(
                Errors.USER_REJECTED_CHAINS,
              ).toSignError(),
            );
          } on Object catch (e, s) {
            _logger.warning(
              'Failed rejecting WalletConnect session after chain change',
              e,
              s,
            );
          } finally {
            _reloadStores();
          }
          await NotificationUtils.sendNotificationError(
            'The active network changed while confirming this connection '
                '($previewChainId -> $_namespaceChainId). Please reconnect and '
                'confirm again.',
            'WalletConnect session approval cancelled',
          );
          return;
        }

        final Map<String, Namespace> approvedNamespaces =
            applySelectedAccountsToPreviewNamespaces(
              previewNamespaces,
              approvedAddresses: availableAddresses
                  .where(selectedAddresses.contains)
                  .toList(),
              expectedChainId: previewChainId,
            );

        try {
          final ApproveResponse approveResponse = await approveSession(
            id: event.id,
            namespaces: approvedNamespaces,
            pairingTopic: pairingTopic,
          );

          await finalizeApprovedSession(
            proposalId: event.id,
            approveResponse: approveResponse,
            dAppMetadata: dAppMetadata,
            pairingTopic: pairingTopic,
            expectedResetGeneration: capturedResetGeneration,
          );
        } on Object catch (e, s) {
          _logger.severe('Failed approving WalletConnect session', e, s);
          await NotificationUtils.sendNotificationError(
            e,
            'WalletConnect session approval failed',
          );
        }
        return;
      }

      _approvedProposalIds.add(event.id);
      try {
        await _wcClient!.rejectSession(
          id: event.id,
          reason: Errors.getSdkError(Errors.USER_REJECTED).toSignError(),
        );
      } on Object catch (e, s) {
        _logger.warning('Failed rejecting WalletConnect session', e, s);
      } finally {
        _reloadStores();
      }
    } finally {
      _proposalIdsInFlight.remove(event.id);
      _proposalPairingTopicsInFlight.remove(event.id);
    }
  }

  /// Validates [requiredNamespaces] against the currently active Zenon chain
  /// and supported methods/events, returning a human-readable rejection reason
  /// or `null` when conforming.
  @visibleForTesting
  String? unsupportedRequiredNamespaceReason(
    Map<String, RequiredNamespace> requiredNamespaces,
  ) {
    if (!_isSupportedChainId(_namespaceChainId)) {
      return 'Unsupported active chain $_namespaceChainId';
    }

    for (final MapEntry<String, RequiredNamespace> entry
        in requiredNamespaces.entries) {
      final String namespaceKey = entry.key.split(':').first;
      if (namespaceKey != NoMService.namespace) {
        return 'Unsupported namespace ${entry.key}';
      }

      final Set<String> requestedChains = _requestedChains(
        entry.key,
        entry.value,
      );
      final List<String> unsupportedChains = requestedChains
          .where(
            (String chainId) =>
                chainId != _namespaceChainId || !_isSupportedChainId(chainId),
          )
          .toList();
      if (unsupportedChains.isNotEmpty) {
        return 'Unsupported chain(s): ${unsupportedChains.join(', ')}';
      }

      final List<String> unsupportedMethods = entry.value.methods
          .where((String method) => !_supportedNoMMethods.contains(method))
          .toList();
      if (unsupportedMethods.isNotEmpty) {
        return 'Unsupported method(s): ${unsupportedMethods.join(', ')}';
      }

      final List<String> unsupportedEvents = entry.value.events
          .where((String event) => !_supportedNoMEvents.contains(event))
          .toList();
      if (unsupportedEvents.isNotEmpty) {
        return 'Unsupported event(s): ${unsupportedEvents.join(', ')}';
      }
    }

    return null;
  }

  Set<String> _requestedChains(
    String namespaceKey,
    RequiredNamespace namespace,
  ) {
    return <String>{
      if (namespaceKey.contains(':')) namespaceKey,
      ...?namespace.chains,
    };
  }

  /// Builds the effective approved [Namespace] map for [proposal] containing
  /// the active Zenon chain, user-approved wallet accounts (defaulting to only
  /// the currently selected address), all required methods/events, and only the
  /// optional methods/events supported by this wallet.
  @visibleForTesting
  Map<String, Namespace> buildApprovedNamespaces(
    ProposalData proposal, {
    List<String>? approvedAddresses,
  }) {
    final Set<String> approvedMethods = <String>{};
    final Set<String> approvedEvents = <String>{};
    final bool hasAnyRequestedNamespace =
        proposal.requiredNamespaces.isNotEmpty ||
        proposal.optionalNamespaces.isNotEmpty;

    void collectFrom(Map<String, RequiredNamespace> namespaces) {
      for (final MapEntry<String, RequiredNamespace> entry
          in namespaces.entries) {
        final String namespaceKey = entry.key.split(':').first;
        if (namespaceKey != NoMService.namespace) {
          continue;
        }
        final Set<String> entryChains = _requestedChains(
          entry.key,
          entry.value,
        );
        if (entryChains.isNotEmpty &&
            !entryChains.contains(_namespaceChainId)) {
          continue;
        }
        for (final String method in entry.value.methods) {
          if (_supportedNoMMethods.contains(method)) {
            approvedMethods.add(method);
          }
        }
        for (final String event in entry.value.events) {
          if (_supportedNoMEvents.contains(event)) {
            approvedEvents.add(event);
          }
        }
      }
    }

    collectFrom(proposal.requiredNamespaces);
    collectFrom(proposal.optionalNamespaces);

    final List<String> methods = hasAnyRequestedNamespace
        ? approvedMethods.toList()
        : List<String>.from(_supportedNoMMethods);
    final List<String> events = hasAnyRequestedNamespace
        ? approvedEvents.toList()
        : List<String>.from(_supportedNoMEvents);

    return <String, Namespace>{
      NoMService.namespace: Namespace(
        chains: <String>[_namespaceChainId],
        accounts: _walletAccounts(approvedAddresses: approvedAddresses),
        methods: methods,
        events: events,
      ),
    };
  }

  /// Applies user-selected [approvedAddresses] onto [previewNamespaces] while
  /// preserving the exact chain, methods, and events previewed in the approval
  /// dialog.
  ///
  /// Throws [StateError] if the active chain no longer matches
  /// [expectedChainId], preventing silent approval on a different network.
  @visibleForTesting
  Map<String, Namespace> applySelectedAccountsToPreviewNamespaces(
    Map<String, Namespace> previewNamespaces, {
    required List<String> approvedAddresses,
    required String expectedChainId,
  }) {
    if (_namespaceChainId != expectedChainId) {
      throw StateError(
        'Active chain changed from $expectedChainId to $_namespaceChainId '
        'while applying approved accounts',
      );
    }
    final Namespace? preview = previewNamespaces[NoMService.namespace];
    if (preview == null) {
      return Map<String, Namespace>.from(previewNamespaces);
    }
    final List<String> previewChains =
        preview.chains != null && preview.chains!.isNotEmpty
        ? List<String>.from(preview.chains!)
        : <String>[expectedChainId];
    return <String, Namespace>{
      ...previewNamespaces,
      NoMService.namespace: Namespace(
        chains: previewChains,
        accounts: _walletAccounts(
          approvedAddresses: approvedAddresses,
          chainIdOverride: previewChains.first,
        ),
        methods: List<String>.from(preview.methods),
        events: List<String>.from(preview.events),
      ),
    };
  }

  String _approvedChainsLabel(Map<String, Namespace> namespaces) {
    final List<String> chains =
        namespaces[NoMService.namespace]?.chains ?? const <String>[];
    return chains.isEmpty ? 'None' : chains.join(', ');
  }

  String _approvedMethodsLabel(Map<String, Namespace> namespaces) {
    final List<String> methods =
        namespaces[NoMService.namespace]?.methods ?? const <String>[];
    return methods.isEmpty ? 'None' : methods.join(', ');
  }

  String _approvedEventsLabel(Map<String, Namespace> namespaces) {
    final List<String> events =
        namespaces[NoMService.namespace]?.events ?? const <String>[];
    return events.isEmpty ? 'None' : events.join(', ');
  }

  void _onSessionConnect(SessionConnect? args) {
    if (args != null) {
      if (!_hasActiveOrPendingReset) {
        _markTopicSubscriptionInstanceActive(args.session.topic);
      }
      _upsertSession(args.session);
    }

    _reloadStores();
  }

  Future<void> _sendSuccessfullyApprovedSessionNotification(
    PairingMetadata dAppMetadata,
  ) {
    final String dAppName = _dAppName(dAppMetadata);

    return sl.get<NotificationsBloc>().addNotification(
      WalletNotification(
        title: 'Successfully connected to $dAppName',
        timestamp: DateTime.now().millisecondsSinceEpoch,
        details: 'Successfully connected to $dAppName via WalletConnect',
        type: NotificationType.paymentSent,
      ),
    );
  }

  /// Finalizes an approved WalletConnect session using the current SDK store
  /// record so a session removed by a concurrent reset is neither re-inserted
  /// into [sessions] nor reported as connected.
  @visibleForTesting
  Future<bool> finalizeApprovedSession({
    required int proposalId,
    required ApproveResponse approveResponse,
    required PairingMetadata dAppMetadata,
    String? pairingTopic,
    int? expectedResetGeneration,
  }) async {
    if (_wcClient == null ||
        _isDisposed ||
        _isProposalBlockedByReset(pairingTopic: pairingTopic) ||
        (expectedResetGeneration != null &&
            _resetGeneration != expectedResetGeneration)) {
      if (!_isDisposed &&
          _wcClient != null &&
          !_isResetting &&
          !_hasUnresolvedReset &&
          !_pendingDisconnectEverything &&
          !_hasUnresolvedFullReset &&
          (expectedResetGeneration == null ||
              _resetGeneration == expectedResetGeneration)) {
        _reloadStores();
      }
      return false;
    }

    final SessionData? approvedSession = approveResponse.session;
    if (approvedSession == null) {
      throw StateError('WalletConnect approveSession returned null');
    }

    final SessionData? liveSession = _findStoredSession(approvedSession.topic);
    if (liveSession == null) {
      _reloadStores();
      return false;
    }

    // Mark the proposal as approved only after approveSession succeeds and
    // the session is still present in the SDK store.
    _approvedProposalIds.add(proposalId);
    _markTopicSubscriptionInstanceActive(liveSession.topic);
    _upsertSession(liveSession);
    await _sendSuccessfullyApprovedSessionNotification(dAppMetadata);

    _reloadStores();
    return true;
  }

  /// Approves a pending WalletConnect session proposal unless a wallet reset
  /// affecting [pairingTopic] (or any full reset) is in progress or pending.
  @visibleForTesting
  Future<ApproveResponse> approveSession({
    required int id,
    required Map<String, Namespace> namespaces,
    String? pairingTopic,
  }) async {
    if (_isDisposed ||
        _wcClient == null ||
        _isProposalBlockedByReset(pairingTopic: pairingTopic)) {
      throw StateError(
        'WalletConnect reset cleanup is in progress or pending; '
        'cannot approve session proposal',
      );
    }

    final int capturedResetGeneration = _resetGeneration;
    final String effectivePairingTopic = pairingTopic ?? '';
    final int capturedPairingDeactivationEpoch =
        effectivePairingTopic.isNotEmpty
        ? (_pairingDeactivationEpoch[effectivePairingTopic] ?? 0)
        : 0;
    final Map<String, int>? capturedPairingDeactivationSnapshot =
        effectivePairingTopic.isEmpty
        ? Map<String, int>.from(_pairingDeactivationEpoch)
        : null;
    final int capturedAllPairingsDeactivationEpoch =
        _allPairingsDeactivationEpoch;

    bool isPairingDeactivatedAfterAdmission({String? resolvedTopic}) {
      if (_allPairingsDeactivationEpoch !=
          capturedAllPairingsDeactivationEpoch) {
        return true;
      }
      if (effectivePairingTopic.isNotEmpty) {
        return (_pairingDeactivationEpoch[effectivePairingTopic] ?? 0) !=
            capturedPairingDeactivationEpoch;
      }
      final String target = resolvedTopic ?? '';
      if (target.isEmpty || capturedPairingDeactivationSnapshot == null) {
        return false;
      }
      return (_pairingDeactivationEpoch[target] ?? 0) !=
          (capturedPairingDeactivationSnapshot[target] ?? 0);
    }

    final bool addedInFlight = _proposalIdsInFlight.add(id);
    try {
      await resolveHostWindowService().showAndFocus();

      if (_isDisposed ||
          _wcClient == null ||
          _resetGeneration != capturedResetGeneration ||
          isPairingDeactivatedAfterAdmission() ||
          _isProposalBlockedByReset(pairingTopic: pairingTopic)) {
        throw StateError(
          'WalletConnect reset cleanup is in progress or pending; '
          'cannot approve session proposal',
        );
      }

      _logger.info('Approving session with negotiated namespaces: $namespaces');

      final Completer<void> approveDone = Completer<void>();
      _inFlightApproveCalls.add(approveDone.future);
      late final ApproveResponse response;
      try {
        response = await _wcClient!.approveSession(
          id: id,
          namespaces: namespaces,
        );
      } finally {
        _inFlightApproveCalls.remove(approveDone.future);
        _timedOutInFlightApproveCalls.remove(approveDone.future);
        approveDone.complete();
      }

      final String? responsePairingTopic = response.session?.pairingTopic;
      final String? effectivePostPairingTopic = effectivePairingTopic.isNotEmpty
          ? effectivePairingTopic
          : responsePairingTopic;
      if (_isDisposed ||
          _wcClient == null ||
          _resetGeneration != capturedResetGeneration ||
          isPairingDeactivatedAfterAdmission(
            resolvedTopic: responsePairingTopic,
          ) ||
          _isProposalBlockedByReset(pairingTopic: effectivePostPairingTopic)) {
        if (!_isDisposed &&
            _wcClient != null &&
            _resetGeneration == capturedResetGeneration &&
            !_isResetting &&
            !_hasUnresolvedReset &&
            !_pendingDisconnectEverything &&
            !_hasUnresolvedFullReset) {
          final SessionData? racedSession = response.session;
          if (racedSession != null && racedSession.topic.isNotEmpty) {
            _rememberSessionMetadata(<SessionData>[racedSession]);
            if (_findStoredSession(racedSession.topic) != null) {
              _abortedApprovalSessionCleanupTopics.add(racedSession.topic);
              try {
                await disconnectSession(topic: racedSession.topic);
                if (!_pendingSessionCleanups.containsKey(racedSession.topic) &&
                    !_sessionMayStillExist(racedSession.topic)) {
                  if (_abortedApprovalSessionCleanupTopics.remove(
                    racedSession.topic,
                  )) {
                    _syncFallbackWarningState();
                  }
                } else {
                  _syncFallbackWarningState();
                }
              } on Object catch (e, s) {
                if (!_isDisposed &&
                    (_sessionMayStillExist(racedSession.topic) ||
                        _pendingSessionCleanups.containsKey(
                          racedSession.topic,
                        ))) {
                  final String existingKey =
                      _pendingSessionCleanups[racedSession.topic] ?? '';
                  final String preservedKey =
                      racedSession.self.publicKey.isNotEmpty
                      ? racedSession.self.publicKey
                      : existingKey;
                  _pendingSessionCleanups[racedSession.topic] = preservedKey;
                  _abortedApprovalSessionCleanupTopics.add(racedSession.topic);
                  _syncFallbackWarningState();
                  try {
                    await _synchronizedMarkerOp<void>(() async {
                      if (_isDisposed || _wcClient == null) {
                        return;
                      }
                      final _PendingResetState existingMarker =
                          _readPendingResetMarker();
                      await _persistPendingResetMarkerLocked(
                        fullReset: existingMarker.fullReset,
                        pendingSessions: <String, String>{
                          ...existingMarker.pendingSessions,
                          ..._pendingSessionCleanups,
                        },
                        pendingPairings: <String>{
                          ...existingMarker.pendingPairings,
                          ..._pendingPairingCleanups,
                        },
                        unconfirmedDeactivations:
                            existingMarker.unconfirmedDeactivations,
                      );
                    });
                  } on Object {
                    // Best-effort durability: in-memory _pendingSessionCleanups
                    // and _abortedApprovalSessionCleanupTopics retain the exact
                    // topic & public key for retry once storage recovers.
                  }
                } else if (_abortedApprovalSessionCleanupTopics.remove(
                  racedSession.topic,
                )) {
                  _syncFallbackWarningState();
                }
                _logger.warning(
                  'Failed disconnecting session ${racedSession.topic} that '
                  'raced with pairing deactivation',
                  e,
                  s,
                );
              }
            }
          }
          if (!_isDisposed && _wcClient != null) {
            _reloadStores();
          }
        }
        throw StateError(
          'WalletConnect reset ran while approving session; '
          'approval was aborted',
        );
      }

      if (response.topic.isNotEmpty) {
        _markTopicSubscriptionInstanceActive(response.topic);
      }
      final String? approvedSessionTopic = response.session?.topic;
      if (approvedSessionTopic != null && approvedSessionTopic.isNotEmpty) {
        _markTopicSubscriptionInstanceActive(approvedSessionTopic);
      }

      return response;
    } finally {
      if (addedInFlight) {
        _proposalIdsInFlight.remove(id);
      }
    }
  }

  List<String> _availableWalletAddresses() {
    final Set<String> ordered = <String>{};
    for (final String address in kAddressLabelMap.keys) {
      if (address.isNotEmpty) {
        ordered.add(address);
      }
    }
    for (final String? address in kDefaultAddressList) {
      if (address != null && address.isNotEmpty) {
        ordered.add(address);
      }
    }
    return ordered.toList();
  }

  List<String> _defaultApprovedAddresses(List<String> availableAddresses) {
    final String? selected = kSelectedAddress;
    if (selected != null &&
        selected.isNotEmpty &&
        (availableAddresses.isEmpty || availableAddresses.contains(selected))) {
      return <String>[selected];
    }
    if (availableAddresses.isNotEmpty) {
      return <String>[availableAddresses.first];
    }
    return const <String>[];
  }

  List<String> _walletAccounts({
    List<String>? approvedAddresses,
    String? chainIdOverride,
  }) {
    final String chainPrefix =
        chainIdOverride ?? '$kZenonNameSpace:${getChainIdentifier()}';
    final List<String> available = _availableWalletAddresses();
    final List<String> chosen;
    if (approvedAddresses != null) {
      final Set<String> ownedSet = available.toSet();
      chosen = approvedAddresses
          .where(
            (String address) =>
                address.isNotEmpty &&
                (ownedSet.isEmpty || ownedSet.contains(address)),
          )
          .toSet()
          .toList();
    } else {
      chosen = _defaultApprovedAddresses(available);
    }
    return chosen.map((String address) => '$chainPrefix:$address').toList();
  }

  Widget _buildVerifyStatusBanner(WalletConnectVerifySummary summary) {
    final Color accentColor = switch (summary.severity) {
      WalletConnectVerifySeverity.verified => Colors.green,
      WalletConnectVerifySeverity.unverified => Colors.orange,
      WalletConnectVerifySeverity.invalid ||
      WalletConnectVerifySeverity.scam => Colors.red,
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.12),
        border: Border.all(color: accentColor),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            summary.title,
            style: TextStyle(fontWeight: FontWeight.bold, color: accentColor),
          ),
          const SizedBox(height: 4),
          Text(summary.detail),
        ],
      ),
    );
  }

  String _dAppName(PairingMetadata metadata) {
    return walletConnectDisplayValue(metadata.name, 'Unknown dApp');
  }

  String _dAppDescription(PairingMetadata metadata) {
    return walletConnectDisplayValue(
      metadata.description,
      'No description provided',
    );
  }

  String? _dAppUrl(PairingMetadata metadata) {
    return sanitizeWalletConnectHttpUrl(metadata.url);
  }

  void _upsertSession(SessionData session) {
    if (_isDisposed) {
      return;
    }

    final List<SessionData> updated = List<SessionData>.from(sessions.value);
    final int index = updated.indexWhere(
      (SessionData item) => item.topic == session.topic,
    );

    if (index == -1) {
      updated.add(session);
    } else {
      updated[index] = session;
    }

    sessions.value = updated;
  }

  Future<void> _emitEventPairedDApps({
    required String changeName,
    required String newValue,
  }) async {
    if (_wcClient == null || !_isInitialized) {
      return;
    }

    final List<SessionData> activeSessions = List<SessionData>.from(
      getActiveSessions().values,
    );

    for (final SessionData session in activeSessions) {
      final Namespace? nomNamespace = session.namespaces[NoMService.namespace];
      if (nomNamespace != null && !nomNamespace.events.contains(changeName)) {
        continue;
      }
      if (changeName == 'addressChange' &&
          nomNamespace != null &&
          nomNamespace.accounts.isNotEmpty) {
        final Set<String> authorizedAddresses = nomNamespace.accounts
            .map((String account) => account.split(':').last)
            .where((String address) => address.isNotEmpty)
            .toSet();
        if (!authorizedAddresses.contains(newValue)) {
          continue;
        }
      }
      final List<String>? chains = nomNamespace?.chains;
      final String sessionChainId = (chains != null && chains.isNotEmpty)
          ? chains.first
          : _namespaceChainId;

      try {
        await _emitDAppEvent(
          sessionTopic: session.topic,
          chainId: sessionChainId,
          changeName: changeName,
          newValue: newValue,
        );
      } on Object catch (e, s) {
        _logger.warning(
          'Failed emitting $changeName event to session ${session.topic}',
          e,
          s,
        );
      }
    }
  }

  Future<void> _emitDAppEvent({
    required String sessionTopic,
    required String chainId,
    required String changeName,
    required String newValue,
  }) {
    return _wcClient!.emitSessionEvent(
      topic: sessionTopic,
      chainId: chainId,
      event: SessionEventParams(name: changeName, data: newValue),
    );
  }

  void _onSessionsSync(StoreSyncEvent? args) {
    if (args == null) return;
    _reloadStores();
  }

  void _onPairingsSync(StoreSyncEvent? args) {
    if (args == null) return;
    _reloadStores();
  }

  String _lookupSessionPublicKey(String topic) {
    final SessionData? stored = _findStoredSession(topic);
    if (stored != null && stored.self.publicKey.isNotEmpty) {
      return stored.self.publicKey;
    }
    for (final SessionData session in sessions.value) {
      if (session.topic == topic && session.self.publicKey.isNotEmpty) {
        return session.self.publicKey;
      }
    }
    return _knownSessionPublicKeys[topic] ?? '';
  }

  void _onSessionDelete(SessionDelete? args) {
    final String? topic = args?.topic;
    if (topic != null &&
        topic.isNotEmpty &&
        _wcClient != null &&
        !_isDisposed) {
      final String publicKey = _lookupSessionPublicKey(topic);
      _knownSessionPublicKeys.remove(topic);
      _knownSessionPairingTopics.remove(topic);
      _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
      _enqueueUnownedTransientKeyDeletion(
        sessions: <String, String>{topic: publicKey},
      );
      if (!_pendingSessionCleanups.containsKey(topic) &&
          !_sessionMayStillExist(topic) &&
          _abortedApprovalSessionCleanupTopics.remove(topic)) {
        _syncFallbackWarningState();
      }
    }
    _reloadStores();
  }

  void _onSessionExpire(SessionExpire? args) {
    final String? topic = args?.topic;
    if (topic != null &&
        topic.isNotEmpty &&
        _wcClient != null &&
        !_isDisposed) {
      final String publicKey = _lookupSessionPublicKey(topic);
      _knownSessionPublicKeys.remove(topic);
      _knownSessionPairingTopics.remove(topic);
      _enqueueUnownedTransientKeyDeletion(
        sessions: <String, String>{topic: publicKey},
      );
      if (!_pendingSessionCleanups.containsKey(topic) &&
          !_sessionMayStillExist(topic) &&
          _abortedApprovalSessionCleanupTopics.remove(topic)) {
        _syncFallbackWarningState();
      }
    }
    _reloadStores();
  }

  void _onSessionProposalError(SessionProposalErrorEvent? args) {
    _logger.severe('Session proposal error: $args');

    if (args != null) {
      _proposalIdsInFlight.remove(args.id);
      _proposalPairingTopicsInFlight.remove(args.id);
    }
    _reloadStores();
  }

  void _onPairingCreate(PairingEvent? args) {
    final String? topic = args?.topic;
    if (topic != null && topic.isNotEmpty && !_hasActiveOrPendingReset) {
      _markTopicSubscriptionInstanceActive(topic);
    }
    _reloadStores();
  }

  void _onPairingActivate(PairingActivateEvent? args) {
    _reloadStores();
  }

  void _onPairingPing(PairingEvent? args) {
    _reloadStores();
  }

  void _onPairingInvalid(PairingInvalidEvent? args) {
    _reloadStores();
  }

  void _onPairingDelete(PairingEvent? args) {
    final String? topic = args?.topic;
    if (topic != null && topic.isNotEmpty) {
      _bumpPairingDeactivationEpoch(topic);
      _provisionalPairingTopics.remove(topic);
      if (_wcClient != null && !_isDisposed) {
        final Map<String, String> candidateSessions =
            _collectLiveSessionsForPairing(topic, includeCached: true);
        final Map<String, String> deletedCascadedSessions = <String, String>{};
        for (final MapEntry<String, String> entry
            in candidateSessions.entries) {
          // Only tombstone sessions whose deletion is already confirmed in the
          // SDK store; keep surviving sessions' cached public keys intact so a
          // subsequent onSessionDelete event can still tombstone them.
          if (!_sessionMayStillExist(entry.key)) {
            deletedCascadedSessions[entry.key] = entry.value;
            _knownSessionPublicKeys.remove(entry.key);
            _knownSessionPairingTopics.remove(entry.key);
          }
        }
        _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
        _enqueueUnownedTransientKeyDeletion(
          pairings: <String>{topic},
          sessions: deletedCascadedSessions,
        );
        bool prunedAbortedTopic = false;
        for (final String sessionTopic in deletedCascadedSessions.keys) {
          if (!_pendingSessionCleanups.containsKey(sessionTopic) &&
              !_sessionMayStillExist(sessionTopic) &&
              _abortedApprovalSessionCleanupTopics.remove(sessionTopic)) {
            prunedAbortedTopic = true;
          }
        }
        if (prunedAbortedTopic) {
          _syncFallbackWarningState();
        }
      }
    }
    _reloadStores();
  }

  void _onPairingExpire(PairingEvent? args) {
    final String? topic = args?.topic;
    if (topic != null &&
        topic.isNotEmpty &&
        _wcClient != null &&
        !_isDisposed) {
      _bumpPairingDeactivationEpoch(topic);
      final Map<String, String> candidateSessions =
          _collectLiveSessionsForPairing(topic, includeCached: true);
      final Map<String, String> deletedCascadedSessions = <String, String>{};
      for (final MapEntry<String, String> entry in candidateSessions.entries) {
        if (!_sessionMayStillExist(entry.key)) {
          deletedCascadedSessions[entry.key] = entry.value;
          _knownSessionPublicKeys.remove(entry.key);
          _knownSessionPairingTopics.remove(entry.key);
        }
      }
      _enqueueUnownedTransientKeyDeletion(
        pairings: <String>{topic},
        sessions: deletedCascadedSessions,
      );
      bool prunedAbortedTopic = false;
      for (final String sessionTopic in deletedCascadedSessions.keys) {
        if (!_pendingSessionCleanups.containsKey(sessionTopic) &&
            !_sessionMayStillExist(sessionTopic) &&
            _abortedApprovalSessionCleanupTopics.remove(sessionTopic)) {
          prunedAbortedTopic = true;
        }
      }
      if (prunedAbortedTopic) {
        _syncFallbackWarningState();
      }
    }
    _reloadStores();
  }

  void _onRelayClientConnect(dynamic args) {
    _reloadStores();
    if (_isInitialized && !_isDisposed && !_hasActiveOrPendingReset) {
      unawaited(_reconcilePendingRelayUnsubscriptions());
      unawaited(_drainPendingSessionRequests());
      if (_abortedApprovalSessionCleanupTopics.isNotEmpty &&
          _resetInFlight == null &&
          _abortedApprovalCleanupInFlight == null) {
        unawaited(_retryPendingAbortedApprovalSessionCleanups());
      }
    }
  }

  void _onRelayClientDisconnect(dynamic args) {
    _reloadStores();
  }

  void _onRelayClientError(dynamic args) {
    _logger.warning('Relay client error: $args');
  }
}

class _RelayTimeoutBudget {
  _RelayTimeoutBudget(this._timeout) : _stopwatch = Stopwatch()..start();

  final Duration _timeout;
  final Stopwatch _stopwatch;
  bool _timedOut = false;

  Duration get remaining {
    final Duration left = _timeout - _stopwatch.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  bool get isExhausted => _timedOut || remaining == Duration.zero;

  void markTimedOut() {
    _timedOut = true;
  }
}

class _PendingResetState {
  const _PendingResetState({
    required this.fullReset,
    required this.pendingSessions,
    required this.pendingPairings,
    this.unconfirmedDeactivations = const <String, Map<String, String>>{},
  });

  const _PendingResetState.none()
    : fullReset = false,
      pendingSessions = const <String, String>{},
      pendingPairings = const <String>{},
      unconfirmedDeactivations = const <String, Map<String, String>>{};

  const _PendingResetState.full()
    : fullReset = true,
      pendingSessions = const <String, String>{},
      pendingPairings = const <String>{},
      unconfirmedDeactivations = const <String, Map<String, String>>{};

  final bool fullReset;
  final Map<String, String> pendingSessions;
  final Set<String> pendingPairings;
  final Map<String, Map<String, String>> unconfirmedDeactivations;
}

class _LocalPurgeResult {
  const _LocalPurgeResult({
    required this.nonTombstoneSucceeded,
    required this.tombstoneSucceeded,
  });

  final bool nonTombstoneSucceeded;
  final bool tombstoneSucceeded;

  bool get succeeded => nonTombstoneSucceeded && tombstoneSucceeded;
}
