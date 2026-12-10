import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:reown_core/relay_client/i_relay_client.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/notification_type.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/wallet_connect_metadata_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/wallet_connect_dapp_badge.dart';
import 'package:zenon_syrius_wallet_flutter/services/desktop_signing_wallet_kit.dart';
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
  /// Optional [walletKit], [_chainResolver], [inFlightPairWaitTimeout], and
  /// [startupRecoveryNotificationGrace] overrides exist solely for
  /// deterministic unit testing without a live relay or global service locator.
  Web3WalletService({
    @visibleForTesting ReownWalletKit? walletKit,
    @visibleForTesting this._chainResolver,
    @visibleForTesting Duration? inFlightPairWaitTimeout,
    @visibleForTesting Duration? startupRecoveryNotificationGrace,
  }) : _wcClient = walletKit,
       _inFlightPairWaitTimeout =
           inFlightPairWaitTimeout ?? _defaultInFlightPairWaitTimeout,
       _startupRecoveryNotificationGrace =
           startupRecoveryNotificationGrace ??
           _defaultStartupRecoveryNotificationGrace;

  static const Duration _defaultInFlightPairWaitTimeout = Duration(seconds: 5);
  static const Duration _defaultStartupRecoveryNotificationGrace = Duration(
    seconds: 2,
  );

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
      _hasUnconfirmedResetMarkerClear ||
      _pendingDisconnectEverything ||
      _hasPendingResetMarker();

  final Set<Future<void>> _inFlightPairCalls = <Future<void>>{};
  final Set<Future<void>> _timedOutInFlightPairCalls = <Future<void>>{};
  final Map<String, int> _inFlightPairTopics = <String, int>{};
  final Set<Set<String>> _inFlightPairSweptTopics = <Set<String>>{};
  final Map<String, int> _activePairingSweepTopics = <String, int>{};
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
  final Map<String, String> _pendingTransientSessionKeyDeletions =
      <String, String>{};
  final Set<String> _pendingPairingCleanups = <String>{};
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
  StickyFallbackSecureStore? _attachedSecureStore;
  Future<void>? _startupSecureStorageRecoveryInFlight;
  Timer? _startupRecoveryGraceTimer;
  bool _hasNotifiedFallbackWarning = false;
  bool _suppressFallbackWarningNotification = false;
  bool _hasAttemptedStartupSecureStorageRecovery = false;

  /// In-flight background startup OS keychain recovery task, if any.
  @visibleForTesting
  Future<void>? get startupSecureStorageRecoveryInFlight =>
      _startupSecureStorageRecoveryInFlight;

  @override
  ValueListenable<bool> get isUsingInsecureFallbackStorage =>
      _isUsingInsecureFallbackStorage;

  bool get _hasBlockingResetForSecureStorageRecovery {
    if (_isResetting ||
        _hasUnresolvedReset ||
        _hasUnconfirmedResetMarkerClear ||
        _pendingDisconnectEverything ||
        _resetInFlight != null) {
      return true;
    }
    if (!_hasPendingResetMarker()) {
      return false;
    }
    // A partial pending reset marker created solely to retain unrecorded
    // transient key deletions from unsupported-session cleanup can be retried
    // and cleared before recovery cutover; any full reset or unrelated pending
    // cleanup still blocks recovery.
    final _PendingResetState marker = _readPendingResetMarker();
    if (marker.fullReset ||
        marker.pendingPairings.isNotEmpty ||
        marker.pendingSessions.isEmpty) {
      return true;
    }
    return marker.pendingSessions.entries.any(
      (MapEntry<String, String> entry) =>
          _pendingTransientSessionKeyDeletions[entry.key] != entry.value,
    );
  }

  Future<void> _persistPartialPendingSessionCleanups(
    Map<String, String> failedSessions,
  ) async {
    if (_isDisposed || _wcClient == null || failedSessions.isEmpty) {
      return;
    }
    try {
      await _synchronizedMarkerOp<void>(() async {
        if (_isDisposed || _wcClient == null) {
          return;
        }
        final _PendingResetState existingMarker = _readPendingResetMarker();
        final Map<String, String> mergedSessions = <String, String>{
          ...existingMarker.pendingSessions,
          ..._pendingSessionCleanups,
          ...failedSessions,
        };
        final Set<String> mergedPairings = <String>{
          ...existingMarker.pendingPairings,
          ..._pendingPairingCleanups,
        };
        await _persistPendingResetMarkerLocked(
          fullReset: existingMarker.fullReset,
          pendingSessions: mergedSessions,
          pendingPairings: mergedPairings,
        );
      });
    } on Object catch (e, s) {
      _logger.warning(
        'Failed persisting pending unsupported-session cleanup targets',
        e,
        s,
      );
    }
  }

  Future<bool> _flushPendingTransientSessionKeyDeletions() async {
    if (_pendingTransientSessionKeyDeletions.isEmpty) {
      return true;
    }
    if (_isDisposed ||
        _wcClient == null ||
        _hasBlockingResetForSecureStorageRecovery) {
      return false;
    }

    final Map<String, String> snapshot = Map<String, String>.from(
      _pendingTransientSessionKeyDeletions,
    );
    final Set<String> flushedTopics = <String>{};
    bool allFlushed = true;
    for (final MapEntry<String, String> entry in snapshot.entries) {
      if (_isDisposed ||
          _wcClient == null ||
          _hasBlockingResetForSecureStorageRecovery) {
        return false;
      }
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          entry.key,
          if (entry.value.isNotEmpty) entry.value,
        ], forceIfCutOver: true);
        flushedTopics.add(entry.key);
        if (_pendingTransientSessionKeyDeletions[entry.key] == entry.value) {
          _pendingTransientSessionKeyDeletions.remove(entry.key);
        }
        if (_pendingSessionCleanups[entry.key] == entry.value) {
          _pendingSessionCleanups.remove(entry.key);
        }
      } on Object catch (e, s) {
        allFlushed = false;
        _logger.warning(
          'Retry recording transient key deletion for session '
          '${entry.key} failed',
          e,
          s,
        );
      }
    }

    bool markerSyncSucceeded = true;
    try {
      await _synchronizedMarkerOp<void>(() async {
        if (_isDisposed || _wcClient == null) {
          markerSyncSucceeded = false;
          return;
        }
        final bool hasMarker = _hasPendingResetMarker();
        final _PendingResetState existingMarker = _readPendingResetMarker();
        final Map<String, String> remainingSessions = <String, String>{
          for (final MapEntry<String, String> entry
              in existingMarker.pendingSessions.entries)
            if (!flushedTopics.contains(entry.key) ||
                _pendingTransientSessionKeyDeletions.containsKey(entry.key))
              entry.key: entry.value,
          ..._pendingTransientSessionKeyDeletions,
        };
        final Set<String> remainingPairings = <String>{
          ...existingMarker.pendingPairings,
          ..._pendingPairingCleanups,
        };

        if (allFlushed && _pendingTransientSessionKeyDeletions.isEmpty) {
          if (hasMarker) {
            if (!existingMarker.fullReset &&
                !_hasUnresolvedFullReset &&
                remainingSessions.isEmpty &&
                remainingPairings.isEmpty) {
              markerSyncSucceeded = await _clearPendingResetMarkerLocked();
            } else if (flushedTopics.isNotEmpty) {
              await _persistPendingResetMarkerLocked(
                fullReset: existingMarker.fullReset,
                pendingSessions: remainingSessions,
                pendingPairings: remainingPairings,
              );
            }
          }
        } else if (remainingSessions.isNotEmpty ||
            remainingPairings.isNotEmpty) {
          await _persistPendingResetMarkerLocked(
            fullReset: existingMarker.fullReset,
            pendingSessions: remainingSessions,
            pendingPairings: remainingPairings,
          );
        }
      });
    } on Object catch (e, s) {
      markerSyncSucceeded = false;
      _logger.warning(
        'Failed updating pending cleanup marker after transient key '
        'deletion retry',
        e,
        s,
      );
    }

    return allFlushed &&
        markerSyncSucceeded &&
        _pendingTransientSessionKeyDeletions.isEmpty;
  }

  @override
  Future<bool> retrySecureStorage() async {
    _attachSecureStoreFallbackListener();
    final StickyFallbackSecureStore? store = _attachedSecureStore;
    if (store == null) {
      return true;
    }
    if (_isDisposed ||
        _wcClient == null ||
        _hasBlockingResetForSecureStorageRecovery) {
      return false;
    }
    final int capturedResetGeneration = _resetGeneration;
    if (!await _flushPendingTransientSessionKeyDeletions()) {
      _startupRecoveryGraceTimer?.cancel();
      _startupRecoveryGraceTimer = null;
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
      return false;
    }
    final bool restored = await store.retrySecureStorage(
      preflightOutsideQueue: store.isInitialized,
      shouldAbort: () =>
          _isDisposed ||
          _wcClient == null ||
          _hasActiveOrPendingReset ||
          _resetInFlight != null ||
          _pendingTransientSessionKeyDeletions.isNotEmpty ||
          _resetGeneration != capturedResetGeneration,
    );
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
    if (store == null || !store.isInitialized || !store.isUsingFallback) {
      return false;
    }
    _hasAttemptedStartupSecureStorageRecovery = true;
    final int capturedResetGeneration = _resetGeneration;
    _startupRecoveryGraceTimer?.cancel();
    _startupRecoveryGraceTimer = Timer(_startupRecoveryNotificationGrace, () {
      _startupRecoveryGraceTimer = null;
      if (_isDisposed) {
        return;
      }
      _suppressFallbackWarningNotification = false;
      _syncFallbackWarningState();
    });
    late final Future<void> recoveryFuture;
    recoveryFuture =
        _runStartupSecureStorageRecovery(
          store: store,
          capturedResetGeneration: capturedResetGeneration,
        ).whenComplete(() {
          _startupRecoveryGraceTimer?.cancel();
          _startupRecoveryGraceTimer = null;
          if (identical(
            _startupSecureStorageRecoveryInFlight,
            recoveryFuture,
          )) {
            _startupSecureStorageRecoveryInFlight = null;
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
  }) async {
    bool shouldAbort() =>
        _isDisposed ||
        _wcClient == null ||
        _hasActiveOrPendingReset ||
        _resetInFlight != null ||
        _pendingTransientSessionKeyDeletions.isNotEmpty ||
        _resetGeneration != capturedResetGeneration;

    if (_isDisposed ||
        _wcClient == null ||
        _hasBlockingResetForSecureStorageRecovery ||
        _resetGeneration != capturedResetGeneration) {
      return;
    }
    if (!await _flushPendingTransientSessionKeyDeletions()) {
      return;
    }
    if (shouldAbort()) {
      return;
    }
    try {
      final bool restored = await store.retrySecureStorage(
        preflightOutsideQueue: true,
        shouldAbort: shouldAbort,
      );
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
  }

  void _syncFallbackWarningState() {
    if (_isDisposed) {
      return;
    }
    final bool usingFallback = _attachedSecureStore?.isUsingFallback ?? false;
    if (_isUsingInsecureFallbackStorage.value != usingFallback) {
      _isUsingInsecureFallbackStorage.value = usingFallback;
    }
    if (usingFallback &&
        !_suppressFallbackWarningNotification &&
        !_hasNotifiedFallbackWarning) {
      _hasNotifiedFallbackWarning = true;
      _notifyInsecureFallbackActive();
    } else if (!usingFallback) {
      _hasNotifiedFallbackWarning = false;
    }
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
        metadata: const PairingMetadata(
          name: 's y r i u s',
          description: 'A wallet for interacting with Zenon Network',
          url: 'https://zenon.network',
          icons: <String>[
            'https://raw.githubusercontent.com/zenon-network/syrius/master/macos/Runner/Assets.xcassets/AppIcon.appiconset/Icon-MacOS-512x512%402x.png',
          ],
        ),
      );
    }

    if (!_listenersSubscribed) {
      _subscribeListeners();
    }
    _attachSecureStoreFallbackListener();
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

    _initFuture = _initialize();
    try {
      await _initFuture;
    } finally {
      if (!_isInitialized) {
        _initFuture = null;
      }
    }
  }

  Future<void> _initialize() async {
    _suppressFallbackWarningNotification = true;
    bool launchedStartupRecovery = false;
    try {
      if (!_listenersSubscribed) {
        _subscribeListeners();
      }
      _registerEventEmitters();
      _registerRequestHandlers();
      registerAccountsIfNeeded();

      await _wcClient!.init();
      if (_isDisposed || _wcClient == null) {
        return;
      }
      _attachSecureStoreFallbackListener();

      registerAccountsIfNeeded();

      final bool hasPendingReset =
          _pendingDisconnectEverything || _hasPendingResetMarker();
      await _loadPersistedPendingRelayUnsubscriptions(
        deferLiveTopicPruning: hasPendingReset,
      );
      if (_isDisposed || _wcClient == null) {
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
        while (_pendingDisconnectEverything &&
            !_isDisposed &&
            _wcClient != null) {
          _pendingDisconnectEverything = false;
          forceFullReset = true;
          await _runInitializedReset(
            forceFullReset: forceFullReset,
            rethrowMarkerWriteError: false,
            storesReady: true,
          );
        }
        if (_isDisposed || _wcClient == null) {
          return;
        }
        _isInitialized = true;
        if (!_hasUnresolvedReset) {
          _reloadStores();
          await _pruneLivePendingRelayUnsubscriptions();
          await _disconnectUnsupportedSessions();
          if (!_isDisposed &&
              _wcClient != null &&
              !_hasActiveOrPendingReset &&
              !_needsRelayReconnectAfterRecovery &&
              _pendingRecoveryRelayReconnect == null &&
              _hasPendingOrUnconfirmedRelayUnsubscriptions &&
              _isRelayConnected()) {
            unawaited(_reconcilePendingRelayUnsubscriptions());
          }
          if (!_isDisposed && !_hasActiveOrPendingReset) {
            unawaited(_drainPendingSessionRequests());
          }
          if (!_isDisposed &&
              _wcClient != null &&
              !_hasBlockingResetForSecureStorageRecovery) {
            launchedStartupRecovery = _scheduleStartupSecureStorageRecovery();
          }
        }
        return;
      }

      _isInitialized = true;
      _reloadStores();
      await _pruneLivePendingRelayUnsubscriptions();
      await _disconnectUnsupportedSessions();
      if (!_isDisposed &&
          _wcClient != null &&
          !_hasActiveOrPendingReset &&
          !_needsRelayReconnectAfterRecovery &&
          _pendingRecoveryRelayReconnect == null &&
          _hasPendingOrUnconfirmedRelayUnsubscriptions &&
          _isRelayConnected()) {
        unawaited(_reconcilePendingRelayUnsubscriptions());
      }
      if (!_isDisposed && !_hasActiveOrPendingReset) {
        unawaited(_drainPendingSessionRequests());
      }
      if (!_isDisposed &&
          _wcClient != null &&
          !_hasBlockingResetForSecureStorageRecovery) {
        launchedStartupRecovery = _scheduleStartupSecureStorageRecovery();
      }
    } finally {
      if (!launchedStartupRecovery) {
        _suppressFallbackWarningNotification = false;
        _syncFallbackWarningState();
      }
    }
  }

  @override
  FutureOr<void> onDispose() {
    if (_isDisposed) {
      return null;
    }
    _isDisposed = true;
    _notifyResetStarted();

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
    _pendingTransientSessionKeyDeletions.clear();
    _pendingPairingCleanups.clear();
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
    _pendingResetMarkerPersist = null;
    _initFuture = null;
    _isInitialized = false;
    _wcClient = null;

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

  Future<void> _purgeProvisionalPairingAfterFailedPair({
    required String topic,
    required int? epochBeforePair,
  }) async {
    _activePairingSweepTopics[topic] =
        (_activePairingSweepTopics[topic] ?? 0) + 1;
    try {
      final bool purged = await _purgePairingLocally(
        topic: topic,
        deferRelayUnsubscribe: true,
      );
      if (purged && !_isDisposed) {
        _reloadStores();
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
      final Map<String, String> failedTransientKeySessions = <String, String>{};
      if (trackTransientKeyDeletions ||
          _isUsingNonAuthoritativeFallbackSecureStore()) {
        for (final SessionData session in unsupportedSessions) {
          if (failedSessionTopics.contains(session.topic)) {
            continue;
          }
          try {
            await _recordTransientKeyChainSubKeyDeletions(<String>[
              session.topic,
              if (session.self.publicKey.isNotEmpty) session.self.publicKey,
            ], forceIfCutOver: trackTransientKeyDeletions);
          } on Object catch (e, s) {
            _pendingSessionCleanups[session.topic] = session.self.publicKey;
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
        final bool purged = await _purgeSessionLocally(
          topic: session.topic,
          publicKey: session.self.publicKey,
          deferRelayUnsubscribe: true,
        );
        if (!purged) {
          _pendingSessionCleanups[session.topic] = session.self.publicKey;
          if (trackTransientKeyDeletions ||
              _isUsingNonAuthoritativeFallbackSecureStore()) {
            _pendingTransientSessionKeyDeletions[session.topic] =
                session.self.publicKey;
            failedTransientKeySessions[session.topic] = session.self.publicKey;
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
      }
      if (failedTransientKeySessions.isNotEmpty) {
        await _persistPartialPendingSessionCleanups(failedTransientKeySessions);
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

    try {
      final ReownWalletKit client = _wcClient!;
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
      final Set<String> purgedTopics = <String>{};
      final Map<String, String> unfinished = await _disconnectSessionsInternal(
        includeLiveSessions: true,
        residualSessions: Map<String, String>.from(_pendingSessionCleanups),
        interruptSignal: resetWaiter,
        purgedTopicsOut: purgedTopics,
      );
      for (final String topic in purgedTopics) {
        if (!unfinished.containsKey(topic)) {
          _pendingSessionCleanups.remove(topic);
          _pendingTransientSessionKeyDeletions.remove(topic);
        }
      }
      _pendingSessionCleanups.addAll(unfinished);

      if (isInterruptedByReset()) {
        throw StateError(
          'WalletConnect reset ran while disconnecting sessions; '
          'reset will complete cleanup',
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
  }) async {
    if (_wcClient == null) {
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
        continue;
      }
      final bool purged = await _purgeSessionLocally(
        topic: session.topic,
        publicKey: session.self.publicKey,
        deferRelayUnsubscribe: true,
      );
      if (purged) {
        purgedTopicsOut?.add(session.topic);
      } else {
        unfinishedSessions[session.topic] = session.self.publicKey;
      }
      topicsToUnsubscribe.add(session.topic);
    }

    for (final MapEntry<String, String> residual in residualSessions.entries) {
      if (sessionsByTopic.containsKey(residual.key)) {
        continue;
      }
      if (interruptSignal?.isCompleted ?? false) {
        unfinishedSessions[residual.key] = residual.value;
        continue;
      }
      final bool purged = await _purgeSessionLocally(
        topic: residual.key,
        publicKey: residual.value,
        deferRelayUnsubscribe: true,
      );
      if (purged) {
        purgedTopicsOut?.add(residual.key);
      } else {
        unfinishedSessions[residual.key] = residual.value;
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

  Future<bool> _purgeSessionLocally({
    required String topic,
    required String publicKey,
    bool deferRelayUnsubscribe = false,
  }) async {
    if (_wcClient == null) return false;

    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    bool allLocalDeletesSucceeded = true;
    bool keyChainDeletesSucceeded = true;
    bool expirerDeleteSucceeded = true;

    try {
      await _wcClient!.sessions.delete(topic);
      if (_topicsNeedingSessionStorePersist.contains(topic)) {
        await _wcClient!.sessions.persist();
        _topicsNeedingSessionStorePersist.remove(topic);
      }
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      _topicsNeedingSessionStorePersist.add(topic);
      _logger.warning('Failed deleting local session $topic', e, s);
    }
    if (publicKey.isNotEmpty) {
      try {
        await _wcClient!.core.crypto.deleteKeyPair(publicKey);
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
        keyChainDeletesSucceeded = false;
        _needsKeyChainPersist = true;
        _logger.warning('Failed deleting session key pair for $topic', e, s);
      }
    }
    try {
      await _wcClient!.core.crypto.deleteSymKey(topic);
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      keyChainDeletesSucceeded = false;
      _needsKeyChainPersist = true;
      _logger.warning('Failed deleting session symKey for $topic', e, s);
    }
    if (keyChainDeletesSucceeded &&
        (trackTransientKeyDeletions ||
            _isUsingNonAuthoritativeFallbackSecureStore())) {
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
          if (publicKey.isNotEmpty) publicKey,
        ], forceIfCutOver: trackTransientKeyDeletions);
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
        keyChainDeletesSucceeded = false;
        _logger.warning(
          'Failed recording transient key deletion for session $topic',
          e,
          s,
        );
      }
    }
    if (keyChainDeletesSucceeded && _needsKeyChainPersist) {
      try {
        await _wcClient!.core.crypto.keyChain.persist();
        _needsKeyChainPersist = false;
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
        _logger.warning(
          'Failed persisting keychain after deleting keys for session $topic',
          e,
          s,
        );
      }
    }
    try {
      await _wcClient!.core.expirer.delete(topic);
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      expirerDeleteSucceeded = false;
      _needsExpirerPersist = true;
      _logger.warning('Failed deleting session expirer entry for $topic', e, s);
    }
    if (expirerDeleteSucceeded && _needsExpirerPersist) {
      try {
        await _wcClient!.core.expirer.persist();
        _needsExpirerPersist = false;
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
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

    return allLocalDeletesSucceeded;
  }

  Future<bool> _purgePairingLocally({
    required String topic,
    bool deferRelayUnsubscribe = false,
  }) async {
    if (_wcClient == null) return false;

    final bool trackTransientKeyDeletions =
        _isUsingNonAuthoritativeFallbackSecureStore();
    bool allLocalDeletesSucceeded = true;
    bool keyChainDeleteSucceeded = true;
    bool expirerDeleteSucceeded = true;

    try {
      await _wcClient!.pairings.delete(topic);
      _provisionalPairingTopics.remove(topic);
      if (_topicsNeedingPairingStorePersist.contains(topic)) {
        await _wcClient!.pairings.persist();
        _topicsNeedingPairingStorePersist.remove(topic);
      }
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      _topicsNeedingPairingStorePersist.add(topic);
      _logger.warning('Failed deleting local pairing $topic', e, s);
    }
    try {
      await _wcClient!.core.crypto.deleteSymKey(topic);
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      keyChainDeleteSucceeded = false;
      _needsKeyChainPersist = true;
      _logger.warning('Failed deleting pairing symKey for $topic', e, s);
    }
    if (keyChainDeleteSucceeded &&
        (trackTransientKeyDeletions ||
            _isUsingNonAuthoritativeFallbackSecureStore())) {
      try {
        await _recordTransientKeyChainSubKeyDeletions(<String>[
          topic,
        ], forceIfCutOver: trackTransientKeyDeletions);
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
        keyChainDeleteSucceeded = false;
        _logger.warning(
          'Failed recording transient key deletion for pairing $topic',
          e,
          s,
        );
      }
    }
    if (keyChainDeleteSucceeded && _needsKeyChainPersist) {
      try {
        await _wcClient!.core.crypto.keyChain.persist();
        _needsKeyChainPersist = false;
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
        _logger.warning(
          'Failed persisting keychain after deleting symKey for pairing $topic',
          e,
          s,
        );
      }
    }
    try {
      await _wcClient!.core.expirer.delete(topic);
    } on Object catch (e, s) {
      allLocalDeletesSucceeded = false;
      expirerDeleteSucceeded = false;
      _needsExpirerPersist = true;
      _logger.warning('Failed deleting pairing expirer entry for $topic', e, s);
    }
    if (expirerDeleteSucceeded && _needsExpirerPersist) {
      try {
        await _wcClient!.core.expirer.persist();
        _needsExpirerPersist = false;
      } on Object catch (e, s) {
        allLocalDeletesSucceeded = false;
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

    return allLocalDeletesSucceeded;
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
      final Set<String> purgedTopics = <String>{};
      final Set<String> unfinished = await _disconnectPairingsInternal(
        includeLivePairings: true,
        residualPairings: Set<String>.from(_pendingPairingCleanups),
        interruptSignal: resetWaiter,
        purgedTopicsOut: purgedTopics,
      );
      for (final String topic in purgedTopics) {
        if (!unfinished.contains(topic)) {
          _pendingPairingCleanups.remove(topic);
        }
      }
      _pendingPairingCleanups.addAll(unfinished);

      if (isInterruptedByReset()) {
        throw StateError(
          'WalletConnect reset ran while disconnecting pairings; '
          'reset will complete cleanup',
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
  }) async {
    if (_wcClient == null) {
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
    for (final String topic in ownedSweepTopics) {
      _activePairingSweepTopics[topic] =
          (_activePairingSweepTopics[topic] ?? 0) + 1;
    }

    try {
      for (final PairingInfo pairing in pairingsByTopic.values) {
        for (final Set<String> swept in _inFlightPairSweptTopics) {
          swept.add(pairing.topic);
        }
        final ReownWalletKit? client = _wcClient;
        if (client == null ||
            _isDisposed ||
            (interruptSignal?.isCompleted ?? false)) {
          unfinishedPairings.add(pairing.topic);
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
          continue;
        }

        // Reown's pairing.disconnect removes the pairing record and broadcasts
        // onPairingDelete, but does not delete the topic's symmetric key or
        // expirer entry. Always complete local key/expirer cleanup before
        // treating the pairing as finished.
        final bool purged = await _purgePairingLocally(
          topic: pairing.topic,
          deferRelayUnsubscribe: true,
        );
        if (purged) {
          _topicsNeedingPairingStorePersist.remove(pairing.topic);
          purgedTopicsOut?.add(pairing.topic);
        } else {
          unfinishedPairings.add(pairing.topic);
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
          continue;
        }
        final bool purged = await _purgePairingLocally(
          topic: topic,
          deferRelayUnsubscribe: true,
        );
        if (purged) {
          purgedTopicsOut?.add(topic);
        } else {
          unfinishedPairings.add(topic);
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
        final Map<String, String> residualSessions = !hasSweptOnce
            ? <String, String>{
                ...markerState.pendingSessions,
                ..._pendingSessionCleanups,
              }
            : <String, String>{
                ...unfinishedSessions,
                for (final MapEntry<String, String> entry
                    in _pendingSessionCleanups.entries)
                  if (!attemptedSessionTopics.contains(entry.key))
                    entry.key: entry.value,
              };
        final Set<String> residualPairings = !hasSweptOnce
            ? <String>{
                ...markerState.pendingPairings,
                ..._pendingPairingCleanups,
              }
            : <String>{
                ...unfinishedPairings,
                for (final String topic in _pendingPairingCleanups)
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
        }
      }
      _pendingSessionCleanups.addAll(unfinishedSessions);
      for (final String topic in snapshot.targetPairings) {
        if (!unfinishedPairings.contains(topic)) {
          _pendingPairingCleanups.remove(topic);
        }
      }
      _pendingPairingCleanups.addAll(unfinishedPairings);

      if (_isDisposed || _wcClient == null) {
        break;
      }

      final bool hasNewPendingSessions = _pendingSessionCleanups.keys.any(
        (String topic) => !attemptedSessionTopics.contains(topic),
      );
      final bool hasNewPendingPairings = _pendingPairingCleanups.any(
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
        ...unfinishedSessions,
      };
      final Set<String> remainingPendingPairings = <String>{
        ..._pendingPairingCleanups,
        ...unfinishedPairings,
      };

      if (remainingPendingSessions.isNotEmpty ||
          remainingPendingPairings.isNotEmpty) {
        _hasUnresolvedReset = true;
        if (newerResetRequested) {
          _hasUnresolvedFullReset = true;
        }
        try {
          await _persistPendingResetMarkerLocked(
            fullReset: newerResetRequested,
            pendingSessions: remainingPendingSessions,
            pendingPairings: remainingPendingPairings,
          );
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
      ..._pendingSessionCleanups,
    };
    final Set<String> mergedPairings = <String>{
      ...existingMarker.pendingPairings,
      ..._pendingPairingCleanups,
    };
    await _persistPendingResetMarkerLocked(
      fullReset: true,
      pendingSessions: mergedSessions,
      pendingPairings: mergedPairings,
    );
  }

  Future<void> _persistPendingResetMarkerLocked({
    required bool fullReset,
    Map<String, String> pendingSessions = const <String, String>{},
    Set<String> pendingPairings = const <String>{},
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

    final Map<String, dynamic> payload = <String, dynamic>{
      'pending': true,
      'fullReset': fullReset,
      if (serializedSessions.isNotEmpty) 'pendingSessions': serializedSessions,
      if (serializedPairings.isNotEmpty) 'pendingPairings': serializedPairings,
    };

    try {
      await _wcClient!.core.storage.init();
      await _wcClient!.core.storage.set(pendingResetStorageKey, payload);
      _hasUnconfirmedResetMarkerWrite = false;
      _hasUnconfirmedResetMarkerClear = false;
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
      return _PendingResetState(
        fullReset: fullReset,
        pendingSessions: pendingSessions,
        pendingPairings: pendingPairings,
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

  Future<bool> _clearPendingResetMarkerLocked() async {
    try {
      if (_wcClient != null &&
          (_hasUnconfirmedResetMarkerClear ||
              _wcClient!.core.storage.has(pendingResetStorageKey))) {
        await _wcClient!.core.storage.delete(pendingResetStorageKey);
      }
      _hasUnconfirmedResetMarkerWrite = false;
      _hasUnconfirmedResetMarkerClear = false;
      return true;
    } on Object catch (e, s) {
      _hasUnconfirmedResetMarkerClear = true;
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
        final bool purged = await _purgeSessionLocally(
          topic: topic,
          publicKey: pendingPublicKey,
          deferRelayUnsubscribe: true,
        );
        if (purged) {
          _pendingSessionCleanups.remove(topic);
        }
        if (isInterruptedByReset()) {
          if (purged) {
            _recordPendingRelayUnsubscription(topic);
          }
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        await _unsubscribeTopicInterruptible(topic);
        if (isInterruptedByReset()) {
          throw StateError(
            'WalletConnect reset ran while disconnecting session; '
            'reset will complete cleanup',
          );
        }
        _reloadStores();
        if (!purged) {
          throw StateError(
            'Failed finishing local WalletConnect session cleanup for $topic',
          );
        }
        return;
      }

      final String publicKey =
          (storedSession?.self.publicKey.isNotEmpty ?? false)
          ? storedSession!.self.publicKey
          : (pendingPublicKey ?? '');

      final bool trackTransientKeyDeletions =
          _isUsingNonAuthoritativeFallbackSecureStore();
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
        _pendingSessionCleanups.remove(topic);
        _pendingTransientSessionKeyDeletions.remove(topic);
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
        final bool purged = await _purgeSessionLocally(
          topic: topic,
          publicKey: publicKey,
          deferRelayUnsubscribe: true,
        );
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
          _pendingSessionCleanups[topic] = publicKey;
          if (trackTransientKeyDeletions ||
              _isUsingNonAuthoritativeFallbackSecureStore()) {
            _pendingTransientSessionKeyDeletions[topic] = publicKey;
          }
          _reloadStores();
          rethrow;
        }
        _pendingSessionCleanups.remove(topic);
        _pendingTransientSessionKeyDeletions.remove(topic);
      }

      if (isInterruptedByReset()) {
        throw StateError(
          'WalletConnect reset ran while disconnecting session; '
          'reset will complete cleanup',
        );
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

    _wcClient!.pairings.onSync.subscribe(_onPairingsSync);
    _wcClient!.sessions.onSync.subscribe(_onSessionsSync);

    _wcClient!.onSessionProposal.subscribe(_onSessionProposal);
    _wcClient!.onSessionConnect.subscribe(_onSessionConnect);
    _wcClient!.onSessionRequest.subscribe(_onSessionRequest);
    _wcClient!.onSessionProposalError.subscribe(_onSessionProposalError);
    _wcClient!.onSessionDelete.subscribe(_onSessionDelete);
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

    _wcClient!.pairings.onSync.unsubscribe(_onPairingsSync);
    _wcClient!.sessions.onSync.unsubscribe(_onSessionsSync);

    _wcClient!.onSessionProposal.unsubscribe(_onSessionProposal);
    _wcClient!.onSessionConnect.unsubscribe(_onSessionConnect);
    _wcClient!.onSessionRequest.unsubscribe(_onSessionRequest);
    _wcClient!.onSessionProposalError.unsubscribe(_onSessionProposalError);
    _wcClient!.onSessionDelete.unsubscribe(_onSessionDelete);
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

  void _reloadStores() {
    if (_wcClient == null || _isDisposed) return;

    final List<PairingInfo> updatedPairings = List<PairingInfo>.from(
      _wcClient!.pairings.getAll(),
    );
    final List<SessionData> updatedSessions = List<SessionData>.from(
      _wcClient!.sessions.getAll(),
    );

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
    if (_isResetting || _hasUnresolvedReset || _hasPendingResetMarker()) {
      final _PendingResetState markerState = _readPendingResetMarker();
      if (markerState.fullReset) {
        return true;
      }
      if (pairingTopic == null || pairingTopic.isEmpty) {
        return true;
      }
      return markerState.pendingPairings.contains(pairingTopic) ||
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
                      child: Text(
                        '${AppLocalizations.of(
                              dialogContext,
                            )?.accountsToShare ??
                            'Accounts to share'}:',
                        style: const TextStyle(fontWeight: FontWeight.w600),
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
    final bool addedInFlight = _proposalIdsInFlight.add(id);
    try {
      await resolveHostWindowService().showAndFocus();

      if (_isDisposed ||
          _wcClient == null ||
          _resetGeneration != capturedResetGeneration ||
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

      if (_isDisposed ||
          _wcClient == null ||
          _resetGeneration != capturedResetGeneration ||
          _isProposalBlockedByReset(pairingTopic: pairingTopic)) {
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

  void _onSessionDelete(SessionDelete? args) {
    final String? topic = args?.topic;
    if (topic != null &&
        topic.isNotEmpty &&
        _wcClient != null &&
        !_isDisposed) {
      _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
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
      _provisionalPairingTopics.remove(topic);
      if (_wcClient != null && !_isDisposed) {
        _recordUnconfirmedRelayUnsubscribeIfNeeded(_wcClient!, topic);
      }
    }
    _reloadStores();
  }

  void _onRelayClientConnect(dynamic args) {
    _reloadStores();
    if (_isInitialized && !_isDisposed && !_hasActiveOrPendingReset) {
      unawaited(_reconcilePendingRelayUnsubscriptions());
      unawaited(_drainPendingSessionRequests());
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
  });

  const _PendingResetState.none()
    : fullReset = false,
      pendingSessions = const <String, String>{},
      pendingPairings = const <String>{};

  const _PendingResetState.full()
    : fullReset = true,
      pendingSessions = const <String, String>{},
      pendingPairings = const <String>{};

  final bool fullReset;
  final Map<String, String> pendingSessions;
  final Set<String> pendingPairings;
}
